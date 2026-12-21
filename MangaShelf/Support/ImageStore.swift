//
//  ImageStore.swift
//  MangaShelf
//
//  Covers and pages: drawn on device, read from disk, or downloaded from a
//  Suwayomi server and cached.
//

import CryptoKit
import UIKit

final class ImageStore {
    static let shared = ImageStore()

    private let cache = NSCache<NSString, UIImage>()
    private let remoteDirectory: URL

    private init() {
        cache.countLimit = 80

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        remoteDirectory = caches.appendingPathComponent("RemoteImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: remoteDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Covers

    func coverImage(for manga: Manga, source: MangaSource?) async -> UIImage {
        let key = "cover|\(manga.id)|\(manga.coverSeed)|\(manga.thumbnailURL?.absoluteString ?? "-")" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }

        var loaded: UIImage?
        if let remote = manga.thumbnailURL {
            loaded = await remoteImage(remote)
        } else if let url = source?.coverURL(for: manga), let local = UIImage(contentsOfFile: url.path) {
            loaded = downsampled(local, maxWidth: 640)
        }

        let image = loaded ?? CoverArt.make(seed: manga.coverSeed, title: manga.title)
        cache.setObject(image, forKey: key)
        return image
    }

    // MARK: - Pages

    func pageImage(for page: PageRef, manga: Manga, chapter: Chapter) async -> UIImage {
        switch page.kind {
        case .generated(let seed):
            let key = "page|\(seed)|\(page.index)|\(manga.id)|\(chapter.url)" as NSString
            if let cached = cache.object(forKey: key) {
                return cached
            }
            let image = PageArt.make(
                seed: seed,
                pageIndex: page.index,
                title: manga.title,
                chapterName: chapter.name
            )
            cache.setObject(image, forKey: key)
            return image

        case .file(let url):
            let key = "file|\(url.path)" as NSString
            if let cached = cache.object(forKey: key) {
                return cached
            }
            let image = UIImage(contentsOfFile: url.path)
                ?? CoverArt.make(seed: page.index, title: manga.title)
            cache.setObject(image, forKey: key)
            return image

        case .remote(let url):
            let key = "remote|\(url.absoluteString)" as NSString
            if let cached = cache.object(forKey: key) {
                return cached
            }

            if let downloaded = await remoteImage(url) {
                let image = downsampled(downloaded, maxWidth: 2000)
                cache.setObject(image, forKey: key)
                return image
            }

            return PageArt.make(
                seed: page.index,
                pageIndex: page.index,
                title: manga.title,
                chapterName: chapter.name
            )

        case .hosted(let sourceID, let index, let url, let imageUrl):
            let key = "hosted|\(sourceID)|\(index)|\(url)|\(imageUrl ?? "")" as NSString
            if let cached = cache.object(forKey: key) {
                return cached
            }

            // Downloaded by the extension itself on the Nobu host, with its headers and cookies.
            if let data = try? await NobuPageImage.data(
                sourceID: sourceID,
                index: index,
                url: url,
                imageUrl: imageUrl
            ), let downloaded = UIImage(data: data) {
                let image = downsampled(downloaded, maxWidth: 2000)
                cache.setObject(image, forKey: key)
                return image
            }

            return PageArt.make(
                seed: index,
                pageIndex: index,
                title: manga.title,
                chapterName: chapter.name
            )
        }
    }

    func clear() {
        cache.removeAllObjects()
        let files = (try? FileManager.default.contentsOfDirectory(
            at: remoteDirectory,
            includingPropertiesForKeys: nil
        )) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    // MARK: - Ahead of the reader

    /// Loads pages into the cache without showing them, so the reader finds
    /// them there when it turns to them.
    func prefetch(pages: [PageRef], manga: Manga, chapter: Chapter) async {
        for page in pages {
            if Task.isCancelled { return }
            _ = await pageImage(for: page, manga: manga, chapter: chapter)
        }
    }

    // MARK: - Downloading

    private let downloads = NSLock()
    private var loading: [String: Task<UIImage?, Never>] = [:]

    private func remoteImage(_ url: URL) async -> UIImage? {
        let file = remoteDirectory.appendingPathComponent(Self.fileName(for: url))

        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            return image
        }

        // One download per address, whether the reader or a page ahead of it
        // asked first: whichever asks second waits for the same bytes.
        let key = url.absoluteString
        downloads.lock()
        let existing = loading[key]
        downloads.unlock()
        if let existing {
            return await existing.value
        }

        let task = Task(priority: .utility) { () -> UIImage? in
            do {
                let (data, response) = try await URLSession.shared.data(from: url)

                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }

                guard let image = UIImage(data: data) else { return nil }
                try? data.write(to: file, options: .atomic)
                return image
            } catch {
                return nil
            }
        }
        downloads.lock()
        if let raced = loading[key] {
            downloads.unlock()
            return await raced.value
        }
        loading[key] = task
        downloads.unlock()

        let image = await task.value
        downloads.lock()
        loading[key] = nil
        downloads.unlock()
        return image
    }

    private static func fileName(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func downsampled(_ image: UIImage, maxWidth: CGFloat) -> UIImage {
        guard image.size.width > maxWidth, image.size.width > 0, image.size.height > 0 else {
            return image
        }

        let scale = maxWidth / image.size.width
        let size = CGSize(width: maxWidth, height: max(image.size.height * scale, 1))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1

        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
