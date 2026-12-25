//
//  ImageStore.swift
//  Yomu
//
//  Covers and pages: drawn on device, read from disk, or downloaded from an
//  extension and cached.
//

import CoreImage
import CryptoKit
import ImageIO
import UIKit

final class ImageStore: @unchecked Sendable {
    static let shared = ImageStore()

    /// How pages are decoded and enlarged: the reader's downsample and upscale settings.
    struct PageProcessing: Equatable, Sendable {
        var downsample = true
        var upscale = false
        var upscaleMaxHeight: CGFloat = 1000
        var upscaleQuality: UpscaleQualityOption = .fast

        var variant: String {
            "\(downsample ? 1 : 0)\(upscale ? 1 : 0)\(Int(upscaleMaxHeight))\(upscaleQuality.rawValue)"
        }

        var decodeWidth: CGFloat {
            downsample ? ImageStore.pageWidth : ImageStore.fullPageWidth
        }
    }

    private let cache = NSCache<NSString, UIImage>()
    private let remoteDirectory: URL
    private let processingLock = NSLock()
    private var processing = PageProcessing()
    private static let ciContext = CIContext(options: nil)

    /// The session covers and pages download on: more connections per host than the shared
    /// session gives, so a grid of covers from one site loads together.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    /// How many images download at the same time: as many as the host has workers, so a
    /// chapter's pages come in together instead of one after another.
    private static let parallelLoads = ExtensionRuntime.workerCount
    /// How many covers a list warms at the same time as it scrolls ahead.
    private static let coverPrefetchLoads = 4
    /// The width pages and covers are kept at: enough to zoom a page, and small enough to hold many.
    static let pageWidth: CGFloat = 2000
    /// The width pages are decoded at when downsampling is turned off.
    private static let fullPageWidth: CGFloat = 20_000
    private static let coverWidth: CGFloat = 512

    func configurePages(_ options: PageProcessing) {
        processingLock.lock()
        processing = options
        processingLock.unlock()
    }

    private var pageProcessing: PageProcessing {
        processingLock.lock()
        defer { processingLock.unlock() }
        return processing
    }

    private func pageKey(_ base: String) -> NSString {
        "\(base)|p\(pageProcessing.variant)" as NSString
    }

    private init() {
        cache.countLimit = 400
        // Counted in decoded bytes: a page takes tens of megabytes in memory, and the
        // reader keeps the pages it is about to scroll to in hand.
        cache.totalCostLimit = 384 << 20

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        remoteDirectory = caches.appendingPathComponent("RemoteImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: remoteDirectory, withIntermediateDirectories: true)
    }

    /// The host-side source behind a source, when it has one: a host source itself, or the
    /// host fallback of a combined source that runs on the interpreter first.
    private static func hostRuntimeSource(for source: MangaSource?) -> YomuRuntimeSource? {
        if let host = source as? YomuRuntimeSource { return host }
        if let combined = source as? FallbackSource { return combined.fallback as? YomuRuntimeSource }
        return nil
    }

    /// The interpreter-side source behind a source, when it has one.
    private static func interpreterSource(for source: MangaSource?) -> RuntimeSource? {
        if let runtime = source as? RuntimeSource { return runtime }
        if let combined = source as? FallbackSource { return combined.primary as? RuntimeSource }
        return nil
    }

    // MARK: - Covers

    private func coverKey(for manga: Manga) -> NSString {
        "cover|\(manga.id)|\(manga.coverSeed)|\(manga.thumbnailURL?.absoluteString ?? "-")" as NSString
    }

    func coverImage(for manga: Manga, source: MangaSource?) async -> UIImage {
        let key = coverKey(for: manga)
        if let cached = cache.object(forKey: key) {
            return cached
        }

        var loaded: UIImage?
        if let remote = manga.thumbnailURL {
            let headers = source?.coverHeaders(for: remote) ?? [:]
            loaded = await remoteImage(remote, maxWidth: Self.coverWidth, headers: headers)
            // A site that refuses direct covers (hotlink checks, cookies, Cloudflare) is asked
            // through the extension's own client, as Mihon does.
            if loaded == nil, let runtime = Self.interpreterSource(for: source) {
                loaded = await interpretedCoverImage(runtime: runtime, url: remote)
            }
            if loaded == nil, let runtime = Self.hostRuntimeSource(for: source) {
                loaded = await hostedCoverImage(
                    sourceID: runtime.sourceID,
                    packageName: runtime.packageName,
                    url: remote
                )
            }
        } else if let url = source?.coverURL(for: manga) {
            loaded = await Task.detached(priority: .userInitiated) { [self] in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return self.prepared(data, maxWidth: Self.coverWidth)
            }.value
        }

        let image = loaded ?? CoverArt.make(seed: manga.coverSeed, title: manga.title)
        store(image, forKey: key)
        return image
    }

    /// A repository's extension icon, for the lists: small, and kept like a cover.
    /// A long catalogue scrolls rows back into view: the picture is decoded once and
    /// comes from memory after that instead of the disk and ImageIO again.
    func extensionIcon(for url: URL) async -> UIImage? {
        let key = "remote|120|\(url.absoluteString)" as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let image = await remoteImage(url, maxWidth: 120) else { return nil }
        store(image, forKey: key)
        return image
    }

    // MARK: - Pages

    func pageImage(for page: PageRef, manga: Manga, chapter: Chapter) async -> UIImage {
        let options = pageProcessing
        switch page.kind {
        case .generated(let seed):
            let key = pageKey("page|\(seed)|\(page.index)|\(manga.id)|\(chapter.url)")
            if let cached = cache.object(forKey: key) {
                return cached
            }
            let image = processPage(
                PageArt.make(
                    seed: seed,
                    pageIndex: page.index,
                    title: manga.title,
                    chapterName: chapter.name
                ),
                options: options
            )
            store(image, forKey: key)
            return image

        case .file(let url):
            let key = pageKey("file|\(url.path)")
            if let cached = cache.object(forKey: key) {
                return cached
            }
            let image = await Task.detached(priority: .userInitiated) { [self] in
                if let shrunk = self.prepared(contentsOf: url, maxWidth: options.decodeWidth) {
                    return self.processPage(shrunk, options: options)
                }
                let fallback = UIImage(contentsOfFile: url.path)
                let usable = fallback?.preparingForDisplay() ?? fallback
                return self.processPage(
                    usable ?? CoverArt.make(seed: page.index, title: manga.title),
                    options: options
                )
            }.value
            store(image, forKey: key)
            return image

        case .remote(let url):
            let key = pageKey("remote|\(url.absoluteString)")
            if let cached = cache.object(forKey: key) {
                return cached
            }

            if let downloaded = await remoteImage(url, maxWidth: options.decodeWidth) {
                let image = processPage(downloaded, options: options)
                store(image, forKey: key)
                return image
            }

            return processPage(
                PageArt.make(
                    seed: page.index,
                    pageIndex: page.index,
                    title: manga.title,
                    chapterName: chapter.name
                ),
                options: options
            )

        case .remoteAuth(let url, let headers):
            let key = pageKey("remote|\(url.absoluteString)")
            if let cached = cache.object(forKey: key) {
                return cached
            }

            if let downloaded = await remoteImage(
                url,
                maxWidth: options.decodeWidth,
                headers: headers
            ) {
                let image = processPage(downloaded, options: options)
                store(image, forKey: key)
                return image
            }

            return processPage(
                PageArt.make(
                    seed: page.index,
                    pageIndex: page.index,
                    title: manga.title,
                    chapterName: chapter.name
                ),
                options: options
            )

        case .hosted(let sourceID, let packageName, let index, let url, let imageUrl):
            let key = pageKey("hosted|\(sourceID)|\(index)|\(url)|\(imageUrl ?? "")")
            if let cached = cache.object(forKey: key) {
                return cached
            }

            // Downloaded by the extension itself on the Yomu host, with its headers and cookies.
            if let image = await hostedPageImage(
                sourceID: sourceID,
                packageName: packageName,
                index: index,
                url: url,
                imageUrl: imageUrl,
                key: key as String,
                maxWidth: options.decodeWidth
            ) {
                let result = processPage(image, options: options)
                store(result, forKey: key)
                return result
            }

            return processPage(
                PageArt.make(
                    seed: index,
                    pageIndex: index,
                    title: manga.title,
                    chapterName: chapter.name
                ),
                options: options
            )

        case .interpreted(let packageName, let packageURL, let sourceClass, let sourceIndex, let index, let url, let imageUrl):
            let key = pageKey("interpreted|\(packageName)|\(sourceClass)|\(sourceIndex)|\(index)|\(url)|\(imageUrl ?? "")")
            if let cached = cache.object(forKey: key) {
                return cached
            }

            if let image = await interpretedPageImage(
                packageURL: packageURL,
                sourceClass: sourceClass,
                sourceIndex: sourceIndex,
                index: index,
                url: url,
                imageUrl: imageUrl,
                key: key as String,
                maxWidth: options.decodeWidth
            ) {
                let result = processPage(image, options: options)
                store(result, forKey: key)
                return result
            }

            return processPage(
                PageArt.make(
                    seed: page.index,
                    pageIndex: page.index,
                    title: manga.title,
                    chapterName: chapter.name
                ),
                options: options
            )
        }
    }

    /// A page already decoded in memory, without waiting: the reader draws a page it
    /// prefetched on the very frame it scrolls to it, with no placeholder before it.
    func cachedPageImage(for page: PageRef, manga: Manga, chapter: Chapter) -> UIImage? {
        switch page.kind {
        case .generated(let seed):
            return cache.object(forKey: pageKey("page|\(seed)|\(page.index)|\(manga.id)|\(chapter.url)"))
        case .file(let url):
            return cache.object(forKey: pageKey("file|\(url.path)"))
        case .remote(let url):
            return cache.object(forKey: pageKey("remote|\(url.absoluteString)"))
        case .remoteAuth(let url, _):
            return cache.object(forKey: pageKey("remote|\(url.absoluteString)"))
        case .hosted(let sourceID, _, let index, let url, let imageUrl):
            return cache.object(forKey: pageKey("hosted|\(sourceID)|\(index)|\(url)|\(imageUrl ?? "")"))
        case .interpreted(let packageName, _, let sourceClass, let sourceIndex, let index, let url, let imageUrl):
            return cache.object(forKey: pageKey("interpreted|\(packageName)|\(sourceClass)|\(sourceIndex)|\(index)|\(url)|\(imageUrl ?? "")"))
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

    /// What the pictures kept on disk take up, for the storage row in More.
    var diskUsage: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: remoteDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        )) ?? []

        return files.reduce(into: Int64.zero) { total, file in
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
    }

    // MARK: - Keeping the disk in hand

    /// Past this much on disk, the oldest pictures are dropped: the cache is a convenience,
    /// not an archive, and iOS deletes it anyway when storage runs low.
    private static let diskLimit: Int64 = 512 * 1024 * 1024
    private static let pruneEvery = 40

    private let pruneLock = NSLock()
    private var writesSincePrune = 0

    /// Counts a written file and, every so often, trims the cache back to its limit.
    private func noteWrite() {
        pruneLock.lock()
        writesSincePrune += 1
        let due = writesSincePrune >= Self.pruneEvery
        if due { writesSincePrune = 0 }
        pruneLock.unlock()

        guard due else { return }

        let directory = remoteDirectory
        Task.detached(priority: .utility) {
            Self.prune(directory)
        }
    }

    /// Deletes the least recently written files until the cache is under its limit.
    private static func prune(_ directory: URL) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }

        var total: Int64 = 0
        var entries: [(url: URL, date: Date, size: Int64)] = []
        for file in files {
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let size = Int64(values?.fileSize ?? 0)
            total += size
            entries.append((file, values?.contentModificationDate ?? .distantPast, size))
        }

        guard total > diskLimit else { return }

        for entry in entries.sorted(by: { $0.date < $1.date }) {
            guard total > diskLimit else { break }
            try? manager.removeItem(at: entry.url)
            total -= entry.size
        }
    }


    // MARK: - Ahead of the reader

    /// Loads pages into the cache without showing them, so the reader finds
    /// them there when it turns to them. Pages load a few at a time, nearest first.
    func prefetch(pages: [PageRef], manga: Manga, chapter: Chapter) async {
        // Already in hand: nothing to fetch, and no tasks made for pages that are there.
        let pending = pages.filter { cachedPageImage(for: $0, manga: manga, chapter: chapter) == nil }
        var index = 0
        while index < pending.count {
            if Task.isCancelled { return }
            let end = min(index + Self.parallelLoads, pending.count)
            let chunk = pending[index..<end]
            index = end

            await withTaskGroup(of: Void.self) { group in
                for page in chunk {
                    group.addTask { [self] in
                        _ = await self.pageImage(for: page, manga: manga, chapter: chapter)
                    }
                }
            }
        }
    }

    /// Starts loading a list's covers into the cache without waiting for them, so the rows of
    /// a listing are already drawn as the grid scrolls down to them.
    func prefetchCoversInBackground(_ mangas: [Manga], source: MangaSource?) {
        guard !mangas.isEmpty else { return }
        Task(priority: .utility) { [self] in
            await prefetchCovers(for: mangas, source: source)
        }
    }

    /// Loads covers a few at a time, in the order the list shows them, leaving out the ones
    /// already in memory.
    func prefetchCovers(for mangas: [Manga], source: MangaSource?) async {
        let pending = mangas.filter { cache.object(forKey: coverKey(for: $0)) == nil }
        var index = 0
        while index < pending.count {
            if Task.isCancelled { return }
            let end = min(index + Self.coverPrefetchLoads, pending.count)
            let chunk = pending[index..<end]
            index = end

            await withTaskGroup(of: Void.self) { group in
                for manga in chunk {
                    group.addTask { [self] in
                        _ = await self.coverImage(for: manga, source: source)
                    }
                }
            }
        }
    }

    // MARK: - Downloading

    /// A cover or page from the network, or from the cache on disk, shrunk to `maxWidth`.
    /// One download per address: whoever asks second waits for the same task.
    private func remoteImage(_ url: URL, maxWidth: CGFloat, headers: [String: String] = [:]) async -> UIImage? {
        let file = remoteDirectory.appendingPathComponent(Self.fileName(for: url.absoluteString))
        return await image(for: "remote|\(Int(maxWidth))|\(url.absoluteString)") { [self] in
            if let image = self.prepared(contentsOf: file, maxWidth: maxWidth) {
                return image
            }
            do {
                let result: (Data, URLResponse)
                if headers.isEmpty {
                    result = try await Self.session.data(from: url)
                } else {
                    var request = URLRequest(url: url)
                    for (key, value) in headers {
                        request.setValue(value, forHTTPHeaderField: key)
                    }
                    result = try await Self.session.data(for: request)
                }
                let (data, response) = result

                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }

                guard let image = self.prepared(data, maxWidth: maxWidth) else { return nil }
                try? data.write(to: file, options: .atomic)
                self.noteWrite()
                return image
            } catch {
                return nil
            }
        }
    }

    /// A cover the interpreter's extension client downloads: its interceptors, headers and
    /// cookies apply, as they do to a page.
    private func interpretedCoverImage(runtime: RuntimeSource, url: URL) async -> UIImage? {
        let key = "interpcover|\(runtime.id)|\(url.absoluteString)"
        let file = remoteDirectory.appendingPathComponent(Self.fileName(for: key))
        return await image(for: key) { [self] in
            if let image = self.prepared(contentsOf: file, maxWidth: Self.coverWidth) {
                return image
            }
            do {
                let data = try await runtime.fetchCoverData(url: url)
                guard let image = self.prepared(data, maxWidth: Self.coverWidth) else { return nil }
                try? data.write(to: file, options: .atomic)
                self.noteWrite()
                return image
            } catch {
                return nil
            }
        }
    }

    /// A page the extension downloads through its own client on the interpreter: interceptors,
    /// headers, cookies and any lazy image address all happen there.
    private func interpretedPageImage(
        packageURL: URL,
        sourceClass: String,
        sourceIndex: Int,
        index: Int,
        url: String,
        imageUrl: String?,
        key: String,
        maxWidth: CGFloat
    ) async -> UIImage? {
        let file = remoteDirectory.appendingPathComponent(Self.fileName(for: key))
        return await image(for: key) { [self] in
            if let image = self.prepared(contentsOf: file, maxWidth: maxWidth) {
                return image
            }
            do {
                let data = try await RuntimeSource.fetchImageData(
                    packageURL: packageURL,
                    sourceClass: sourceClass,
                    sourceIndex: sourceIndex,
                    index: index,
                    pageURL: url,
                    imageURL: imageUrl
                )
                guard let image = self.prepared(data, maxWidth: maxWidth) else { return nil }
                try? data.write(to: file, options: .atomic)
                self.noteWrite()
                return image
            } catch {
                return nil
            }
        }
    }

    /// A cover the extension's own client downloads (headers, cookies, Cloudflare clearance),
    /// kept on disk so the next launch does not ask the host again.
    private func hostedCoverImage(sourceID: String, packageName: String, url: URL) async -> UIImage? {
        let key = "hostcover|\(sourceID)|\(url.absoluteString)"
        let file = remoteDirectory.appendingPathComponent(Self.fileName(for: key))
        return await image(for: key) { [self] in
            if let image = self.prepared(contentsOf: file, maxWidth: Self.coverWidth) {
                return image
            }
            do {
                let cover: YomuImage = try await yomuSourceCall(
                    "cover",
                    [
                        "source": sourceID,
                        "package": packageName,
                        "url": url.absoluteString,
                        "cachePath": file.path,
                    ]
                )
                let saved = URL(fileURLWithPath: cover.path)
                let source = saved.standardizedFileURL == file.standardizedFileURL ? file : saved
                guard let image = self.prepared(contentsOf: source, maxWidth: Self.coverWidth) else { return nil }
                if source != file {
                    try? FileManager.default.removeItem(at: file)
                    try? FileManager.default.copyItem(at: source, to: file)
                }
                self.noteWrite()
                return image
            } catch {
                return nil
            }
        }
    }

    /// A page the extension downloads itself on the host: its client, headers, cookies and
    /// unscrambling. The host writes the image straight into the app's cache folder, so the
    /// reader decodes it without a second file, and turning back costs no network.
    private func hostedPageImage(
        sourceID: String,
        packageName: String,
        index: Int,
        url: String,
        imageUrl: String?,
        key: String,
        maxWidth: CGFloat
    ) async -> UIImage? {
        let file = remoteDirectory.appendingPathComponent(Self.fileName(for: key))
        return await image(for: key) { [self] in
            if let image = self.prepared(contentsOf: file, maxWidth: maxWidth) {
                return image
            }
            do {
                let downloaded = try await YomuPageImage.file(
                    sourceID: sourceID,
                    packageName: packageName,
                    index: index,
                    url: url,
                    imageUrl: imageUrl,
                    destination: file
                )
                let source = downloaded.standardizedFileURL == file.standardizedFileURL ? file : downloaded
                guard let image = self.prepared(contentsOf: source, maxWidth: maxWidth) else {
                    if source == file { try? FileManager.default.removeItem(at: file) }
                    return nil
                }
                if source != file {
                    // A host without the direct destination still works: keep its bytes here.
                    try? FileManager.default.removeItem(at: file)
                    try? FileManager.default.copyItem(at: source, to: file)
                }
                self.noteWrite()
                return image
            } catch {
                // Don't leave a partial download where the next open would mistake it for cached.
                try? FileManager.default.removeItem(at: file)
                return nil
            }
        }
    }

    // MARK: - One load at a time

    private let downloads = NSLock()
    private var loading: [String: Task<UIImage?, Never>] = [:]

    /// Loads one image once at a time: a caller asking for one already loading waits for the
    /// same task instead of downloading it again.
    private func image(
        for key: String,
        download: @escaping @Sendable () async -> UIImage?
    ) async -> UIImage? {
        downloads.lock()
        let existing = loading[key]
        downloads.unlock()
        if let existing {
            return await existing.value
        }

        let task = Task(priority: .userInitiated) { await download() }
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

    // MARK: - Images in memory

    /// Decodes image data straight to a picture no wider than `maxWidth`: the full-size picture
    /// is never decoded, so a large scan takes a fraction of the memory and time.
    /// Called away from the main thread.
    private func prepared(_ data: Data, maxWidth: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return decoded(source, maxWidth: maxWidth) {
            let image = UIImage(data: data)
            let cooked = image?.preparingForDisplay() ?? image
            guard let cooked else { return nil }
            return downsampled(cooked, maxWidth: maxWidth)
        }
    }

    /// The same decode straight from a file: ImageIO reads the file itself, without the whole
    /// picture ever sitting in a `Data` first.
    private func prepared(contentsOf url: URL, maxWidth: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return decoded(source, maxWidth: maxWidth) {
            let image = UIImage(contentsOfFile: url.path)
            let cooked = image?.preparingForDisplay() ?? image
            guard let cooked else { return nil }
            return downsampled(cooked, maxWidth: maxWidth)
        }
    }

    private func decoded(_ source: CGImageSource, maxWidth: CGFloat, fallback: () -> UIImage?) -> UIImage? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0

        guard width > 0, height > 0 else { return fallback() }

        // The thumbnail's size is its longer side: scaled so the width lands on `maxWidth`,
        // or kept at the picture's own size when it is small enough already. Decoded now on
        // this thread instead of on the main one when the screen first draws it.
        let longer = width > Double(maxWidth)
            ? max(width, height) * Double(maxWidth) / width
            : max(width, height)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longer.rounded()),
            kCGImageSourceShouldCacheImmediately: true,
        ]

        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return UIImage(cgImage: thumbnail)
        }

        return fallback()
    }

    /// Pages shorter than the chosen height can be enlarged on device: Fast uses smooth
    /// interpolation, Best uses Lanczos resampling through Core Image, and Waifu2x and WaifuXL
    /// run bundled Core ML models over the page.
    private func processPage(_ image: UIImage, options: PageProcessing) -> UIImage {
        guard options.upscale else { return image }
        let pixelWidth = CGFloat(image.cgImage?.width ?? Int(image.size.width * image.scale))
        let pixelHeight = CGFloat(image.cgImage?.height ?? Int(image.size.height * image.scale))
        guard pixelWidth > 0, pixelHeight > 0, pixelHeight < options.upscaleMaxHeight else { return image }
        let scale = min(options.upscaleMaxHeight / pixelHeight, 4)
        guard scale > 1.01 else { return image }
        let targetWidth = max(Int((pixelWidth * scale).rounded()), 1)
        let targetHeight = max(Int((pixelHeight * scale).rounded()), 1)

        if PageUpscaler.handles(options.upscaleQuality),
           let upscaled = PageUpscaler.shared.upscale(image, quality: options.upscaleQuality) {
            if let cgImage = upscaled.cgImage,
               cgImage.width == targetWidth,
               cgImage.height == targetHeight {
                return upscaled
            }
            return Self.resized(upscaled, width: targetWidth, height: targetHeight) ?? upscaled
        }

        let useLanczos = options.upscaleQuality != .fast
        if useLanczos, let cgImage = image.cgImage,
           let filter = CIFilter(name: "CILanczosScaleTransform") {
            filter.setValue(CIImage(cgImage: cgImage), forKey: kCIInputImageKey)
            filter.setValue(scale, forKey: kCIInputScaleKey)
            filter.setValue(1.0, forKey: kCIInputAspectRatioKey)
            if let output = filter.outputImage,
               let scaledImage = Self.ciContext.createCGImage(output, from: output.extent) {
                return UIImage(cgImage: scaledImage)
            }
        }

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(
            size: CGSize(width: targetWidth, height: targetHeight),
            format: format
        ).image { context in
            context.cgContext.interpolationQuality = useLanczos ? .high : .medium
            image.draw(in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        }
    }

    /// Resamples an upscaled page to the size the height setting asks for.
    private static func resized(_ image: UIImage, width: Int, height: Int) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(
            size: CGSize(width: width, height: height),
            format: format
        ).image { context in
            context.cgContext.interpolationQuality = .high
            UIImage(cgImage: cgImage).draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    /// Whether a page is light enough to want dark text and a light background around it.
    static func isLight(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: &pixel,
            width: 1,
            height: 1,
            bitsPerComponent: 8,
            bytesPerRow: 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return false }
        context.interpolationQuality = .low
        context.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let red = Double(pixel[0]) / 255
        let green = Double(pixel[1]) / 255
        let blue = Double(pixel[2]) / 255
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue > 0.55
    }

    private func store(_ image: UIImage, forKey key: NSString) {
        cache.setObject(image, forKey: key, cost: Self.cost(of: image))
    }

    /// The decoded size of an image in bytes, to keep the cache within its memory limit.
    private static func cost(of image: UIImage) -> Int {
        if let cg = image.cgImage {
            return cg.bytesPerRow * cg.height
        }
        let scale = image.scale
        return Int(image.size.width * scale * image.size.height * scale * 4)
    }

    private static func fileName(for key: String) -> String {
        let digest = SHA256.hash(data: Data(key.utf8))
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
