//
//  LocalSource.swift
//  MangaShelf
//
//  Reads folders of images that the user imported from the Files app. Every
//  import is copied into the app's own container so the originals can move.
//

import Foundation

final class LocalSource: MangaSource {
    let id = "local"
    let name = "Local files"
    let summary = "Folders of images you imported. Each subfolder becomes a chapter."
    let symbol = "folder"

    private let root: URL
    private let fileManager = FileManager.default

    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif",
    ]

    /// Archives picked from Files: one collection each, images in natural order.
    private static let archiveExtensions: Set<String> = ["cbz", "zip"]

    init(root: URL) {
        self.root = root
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] {
        collections()
    }

    func search(_ query: String) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return collections() }
        return collections().filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        let collection = root.appendingPathComponent(manga.url, isDirectory: true)
        let folders = chapterFolders(in: collection)

        if folders.isEmpty {
            guard !imageFiles(in: collection).isEmpty else { return [] }
            return [
                Chapter(
                    mangaID: manga.id,
                    url: "",
                    name: "Chapter 1",
                    number: 1,
                    dateUpload: modificationDate(of: collection)
                ),
            ]
        }

        return folders.enumerated().map { index, folder in
            Chapter(
                mangaID: manga.id,
                url: folder.lastPathComponent,
                name: folder.lastPathComponent,
                number: Double(index + 1),
                dateUpload: modificationDate(of: folder)
            )
        }
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        let collection = root.appendingPathComponent(manga.url, isDirectory: true)
        let folder = chapter.url.isEmpty ? collection : collection.appendingPathComponent(chapter.url, isDirectory: true)
        let files = imageFiles(in: folder)

        return files.enumerated().map { index, file in
            PageRef(id: "\(chapter.id)#\(index)", index: index, kind: .file(file))
        }
    }

    func coverURL(for manga: Manga) -> URL? {
        let collection = root.appendingPathComponent(manga.url, isDirectory: true)
        if let first = chapterFolders(in: collection).first, let image = imageFiles(in: first).first {
            return image
        }
        return imageFiles(in: collection).first
    }

    // MARK: - Reading local content

    func collections() -> [Manga] {
        let items = (try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? []

        return items
            .filter { isDirectory($0) }
            .compactMap { folder -> Manga? in
                let metadata = folder.appendingPathComponent("manga.json")
                guard let data = try? Data(contentsOf: metadata) else { return nil }
                return try? JSONDecoder().decode(Manga.self, from: data)
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var collectionCount: Int {
        collections().count
    }

    func remove(_ manga: Manga) {
        try? fileManager.removeItem(at: root.appendingPathComponent(manga.url, isDirectory: true))
    }

    // MARK: - Importing

    /// Copies the picked files in as collections. With `scoped` they are already inside a
    /// security scope the caller holds, so it is not taken again here.
    func importURLs(_ urls: [URL], scoped: Bool = false) throws -> [Manga] {
        var imported: [Manga] = []

        // Files picked on their own become one collection with a single chapter.
        // They are copied inside their own security scope, which ends with the loop.
        var imageCollection: URL?
        var imageCount = 0

        for url in urls {
            let access = scoped ? false : url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }

            var isDir: ObjCBool = false
            guard fileManager.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                imported.append(try importFolder(url))
            } else if Self.archiveExtensions.contains(url.pathExtension.lowercased()) {
                imported.append(try importArchive(url))
            } else if Self.imageExtensions.contains(url.pathExtension.lowercased()) {
                if imageCollection == nil {
                    let collectionID = UUID().uuidString
                    let collection = root.appendingPathComponent(collectionID, isDirectory: true)
                    try fileManager.createDirectory(
                        at: collection.appendingPathComponent("Chapter 1", isDirectory: true),
                        withIntermediateDirectories: true
                    )
                    imageCollection = collection
                }

                guard let collection = imageCollection else { continue }

                imageCount += 1
                let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased()
                let name = String(format: "%04d", imageCount) + "." + ext
                let target = collection
                    .appendingPathComponent("Chapter 1", isDirectory: true)
                    .appendingPathComponent(name)
                try fileManager.copyItem(at: url, to: target)
            }
        }

        if let collection = imageCollection {
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            imported.append(try writeMetadata(
                in: collection,
                id: collection.lastPathComponent,
                title: "Imported \(formatter.string(from: Date()))"
            ))
        }

        return imported
    }

    private func importFolder(_ folder: URL) throws -> Manga {
        let collectionID = UUID().uuidString
        let collection = root.appendingPathComponent(collectionID, isDirectory: true)
        try fileManager.createDirectory(at: collection, withIntermediateDirectories: true)

        let chapters = chapterFolders(in: folder)
        if chapters.isEmpty {
            guard !imageFiles(in: folder).isEmpty else {
                throw ImportError.emptyFolder(folder.lastPathComponent)
            }
            try copyImages(from: folder, to: collection.appendingPathComponent("Chapter 1", isDirectory: true))
        } else {
            for chapter in chapters {
                try copyImages(
                    from: chapter,
                    to: collection.appendingPathComponent(chapter.lastPathComponent, isDirectory: true)
                )
            }
        }

        return try writeMetadata(in: collection, id: collectionID, title: folder.lastPathComponent)
    }

    /// A .cbz or .zip becomes one collection with one chapter: its image
    /// entries, in natural name order.
    private func importArchive(_ archiveURL: URL) throws -> Manga {
        let data = try Data(contentsOf: archiveURL)
        let archive = try ZipArchive(data: data)

        let images = archive.entries
            .filter { entry in
                guard !entry.name.hasSuffix("/") else { return false }
                guard !entry.name.hasPrefix("__MACOSX/") else { return false }

                let parts = entry.name.split(separator: "/")
                guard !parts.contains(where: { $0.hasPrefix(".") }) else { return false }

                let ext = (entry.name as NSString).pathExtension.lowercased()
                return Self.imageExtensions.contains(ext)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        guard !images.isEmpty else {
            throw ImportError.emptyArchive(archiveURL.lastPathComponent)
        }

        let collectionID = UUID().uuidString
        let collection = root.appendingPathComponent(collectionID, isDirectory: true)
        let chapter = collection.appendingPathComponent("Chapter 1", isDirectory: true)
        try fileManager.createDirectory(at: chapter, withIntermediateDirectories: true)

        for (index, entry) in images.enumerated() {
            let ext = (entry.name as NSString).pathExtension.lowercased()
            let name = String(format: "%04d", index + 1) + "." + (ext.isEmpty ? "jpg" : ext)
            let target = chapter.appendingPathComponent(name)
            try archive.data(for: entry).write(to: target, options: .atomic)
        }

        return try writeMetadata(
            in: collection,
            id: collectionID,
            title: archiveURL.deletingPathExtension().lastPathComponent
        )
    }

    private func writeMetadata(in collection: URL, id: String, title: String) throws -> Manga {
        let manga = Manga(
            sourceID: self.id,
            url: id,
            title: title,
            author: "",
            artist: "",
            summary: "Imported from the Files app.",
            genres: ["Local"],
            status: .unknown,
            coverSeed: DemoSource.stableSeed(title)
        )
        let data = try JSONEncoder().encode(manga)
        try data.write(to: collection.appendingPathComponent("manga.json"), options: .atomic)
        return manga
    }

    private func copyImages(from folder: URL, to destination: URL) throws {
        try copyImages(files: imageFiles(in: folder), to: destination)
    }

    private func copyImages(files: [URL], to destination: URL) throws {
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)

        for (index, file) in files.enumerated() {
            let ext = file.pathExtension.isEmpty ? "jpg" : file.pathExtension.lowercased()
            let name = String(format: "%04d", index + 1) + "." + ext
            let target = destination.appendingPathComponent(name)
            if fileManager.fileExists(atPath: target.path) {
                try? fileManager.removeItem(at: target)
            }
            try fileManager.copyItem(at: file, to: target)
        }
    }

    // MARK: - File helpers

    private func chapterFolders(in folder: URL) -> [URL] {
        let items = (try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []

        return items
            .filter { isDirectory($0) && !imageFiles(in: $0).isEmpty }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func imageFiles(in folder: URL) -> [URL] {
        let items = (try? fileManager.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey]
        )) ?? []

        return items
            .filter { !isDirectory($0) && Self.imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fileManager.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func modificationDate(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
    }

    enum ImportError: LocalizedError {
        case emptyFolder(String)
        case emptyArchive(String)

        var errorDescription: String? {
            switch self {
            case .emptyFolder(let name):
                return "“\(name)” doesn’t contain any images."
            case .emptyArchive(let name):
                return "“\(name)” doesn’t contain any images."
            }
        }
    }
}
