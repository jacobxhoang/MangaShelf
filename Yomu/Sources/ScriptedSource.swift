//
//  ScriptedSource.swift
//  Yomu
//
//  An on-device source: a JavaScript file, presented to the app as a
//  MangaSource like any other.
//

import Foundation

struct ScriptManga: Decodable {
    let url: String
    let title: String
    var thumbnail: String?
    var author: String?
    var artist: String?
    var description: String?
    var genres: [String]?
    var status: String?
}

struct ScriptChapter: Decodable {
    let url: String
    let name: String
    var number: Double?
    var date: Double?
}

final class ScriptedSource: MangaSource, Identifiable {
    let scriptID: String
    let id: String
    let name: String
    let summary: String
    let symbol = "curlybraces"
    let language: String
    let fileURL: URL?
    let isBuiltIn: Bool

    private let runtime: ScriptRuntime

    init(descriptor: ScriptRuntime.Descriptor, runtime: ScriptRuntime, fileURL: URL?, isBuiltIn: Bool) {
        scriptID = descriptor.id
        id = "js:\(descriptor.id)"
        name = descriptor.name
        language = descriptor.language
        summary = "JavaScript source · " + (descriptor.language.isEmpty ? "all languages" : descriptor.language)
        self.runtime = runtime
        self.fileURL = fileURL
        self.isBuiltIn = isBuiltIn
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] {
        try await list(function: "popular", arguments: [1])
    }

    func search(_ query: String) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return try await popular()
        }
        return try await list(function: "search", arguments: [trimmed, 1])
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        let value = try await runtime.invoke(
            sourceID: scriptID,
            function: "chapters",
            arguments: [manga.url]
        )
        let items = try decode([ScriptChapter].self, from: value)

        return items.enumerated().map { index, item in
            Chapter(
                mangaID: manga.id,
                url: item.url,
                name: item.name,
                number: item.number ?? Double(items.count - index),
                dateUpload: item.date.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date()
            )
        }
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        let value = try await runtime.invoke(
            sourceID: scriptID,
            function: "pages",
            arguments: [chapter.url]
        )
        let items = try decode([String].self, from: value)

        guard !items.isEmpty else {
            throw ScriptError(message: "The source returned no pages for this chapter.")
        }

        return items.enumerated().map { index, item in
            let pageID = "\(chapter.id)#\(index)"

            if item.hasPrefix("demo:") {
                let seed = Int(item.dropFirst("demo:".count)) ?? (index + 1)
                return PageRef(id: pageID, index: index, kind: .generated(seed: seed))
            }

            if let url = URL(string: item) {
                return PageRef(id: pageID, index: index, kind: .remote(url))
            }

            return PageRef(id: pageID, index: index, kind: .generated(seed: index + 1))
        }
    }

    // MARK: - Helpers

    private func list(function: String, arguments: [Any]) async throws -> [Manga] {
        let value = try await runtime.invoke(
            sourceID: scriptID,
            function: function,
            arguments: arguments
        )
        let items = try decode([ScriptManga].self, from: value)

        return items.map { item in
            Manga(
                sourceID: id,
                url: item.url,
                title: item.title,
                author: Manga.plainNames(item.author ?? ""),
                artist: Manga.plainNames(item.artist ?? item.author ?? ""),
                summary: item.description ?? "",
                genres: item.genres ?? [],
                status: Manga.Status.from(item.status),
                coverSeed: DemoSource.stableSeed(item.title),
                thumbnailURL: item.thumbnail.flatMap { URL(string: $0) }
            )
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, from value: Any) throws -> T {
        guard JSONSerialization.isValidJSONObject(value) else {
            throw ScriptError(message: "The source returned a value the app could not read.")
        }

        do {
            let data = try JSONSerialization.data(withJSONObject: value)
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw ScriptError(message: "The source returned data in an unexpected shape.")
        }
    }
}

// MARK: - Storage

/// Installed sources live as .js files in the app's container.
final class ScriptLibrary {
    private let root: URL
    private let runtime: ScriptRuntime?

    init(root: URL, runtime: ScriptRuntime?) {
        self.root = root
        self.runtime = runtime
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func loadAll() -> (sources: [ScriptedSource], errors: [String]) {
        var sources: [ScriptedSource] = []
        var errors: [String] = []

        guard let runtime else {
            return ([], ["The JavaScript engine could not start."])
        }

        // The bundled example always exists, so the app has an on-device source.
        do {
            let descriptor = try runtime.load(sourceCode: BundledScripts.example)
            sources.append(ScriptedSource(descriptor: descriptor, runtime: runtime, fileURL: nil, isBuiltIn: true))
        } catch {
            errors.append("Example source: \(error.localizedDescription)")
        }

        let files = (try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        )) ?? []

        for file in files where file.pathExtension.lowercased() == "js" {
            do {
                let code = try String(contentsOf: file, encoding: .utf8)
                let descriptor = try runtime.load(sourceCode: code)
                sources.append(ScriptedSource(descriptor: descriptor, runtime: runtime, fileURL: file, isBuiltIn: false))
            } catch {
                errors.append("\(file.deletingPathExtension().lastPathComponent): \(error.localizedDescription)")
            }
        }

        return (sources, errors)
    }

    /// Copies a .js file into the container and loads it.
    func install(fileURL: URL) throws -> ScriptedSource {
        guard let runtime else {
            throw ScriptError(message: "The JavaScript engine could not start.")
        }

        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        let code = try String(contentsOf: fileURL, encoding: .utf8)
        let descriptor = try runtime.load(sourceCode: code)

        let name = descriptor.id.replacingOccurrences(of: "/", with: "-")
        let target = root.appendingPathComponent("\(name).js")
        try code.write(to: target, atomically: true, encoding: .utf8)

        return ScriptedSource(descriptor: descriptor, runtime: runtime, fileURL: target, isBuiltIn: false)
    }

    func remove(_ source: ScriptedSource) {
        guard let fileURL = source.fileURL else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }
}
