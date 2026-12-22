//
//  ExtensionRepository.swift
//  Yomu
//
//  Mihon extension repositories: an index.min.json listing every extension a
//  repository offers, with the .apk to download for each.
//

import Foundation
import Observation

struct RepositoryExtension: Identifiable, Hashable {
    var id: String { packageName }

    let packageName: String
    let name: String
    let language: String
    let version: String
    let versionCode: Int
    let sourceCount: Int
    let apkURL: URL?
    /// The extension's icon on the repository, when it publishes one.
    let iconURL: URL?
}

enum RepositoryError: LocalizedError {
    case badAddress
    case badResponse(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .badAddress:
            return "That doesn’t look like a web address for an index file."
        case .badResponse(let status):
            return "The repository answered with status \(status)."
        case .unreadable:
            return "The index could not be read. It should be a repository’s index.min.json."
        }
    }
}

@Observable
final class ExtensionRepositories {
    struct Repository: Identifiable, Codable, Hashable {
        var id: String { urlString }

        let urlString: String
        var addedAt: Date

        /// The catalogue the app ships with, always listed.
        var isBuiltIn: Bool { urlString == ExtensionRepositories.defaultAddress }

        var hostLine: String {
            guard let url = URL(string: urlString) else { return urlString }
            return url.host ?? urlString
        }

        var title: String {
            isBuiltIn ? "Keiyoushi" : hostLine
        }
    }

    /// The repository the app carries: its catalogue is embedded, so it is
    /// there on the first launch without being added.
    static let defaultAddress = "https://github.com/keiyoushi/extensions/raw/repo/index.pb"

    private(set) var repositories: [Repository] = []
    private(set) var entries: [String: [RepositoryExtension]] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var loading: Set<String> = []

    /// When each repository's index was last read: the Extensions list asks for
    /// a fresh one when it is old, instead of downloading every index on each visit.
    private var refreshedAt: [String: Date] = [:]

    private let storeURL: URL

    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    init(storeURL: URL) {
        self.storeURL = storeURL
        try? FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        load()
        installDefaultRepository()
    }

    // MARK: - The embedded repository

    /// The built-in catalogue, read on a thread of its own when the app starts: parsing the
    /// whole catalogue on the main thread held up the first screen.
    private var builtInTask: Task<[RepositoryExtension]?, Never>?

    /// Puts the shipped catalogue in place: its repository first in the list, with the index it
    /// came with, until a refresh fetches a newer one.
    private func installDefaultRepository() {
        let repository = Repository(
            urlString: Self.defaultAddress,
            addedAt: Date(timeIntervalSince1970: 0)
        )
        if !repositories.contains(where: { $0.id == repository.id }) {
            repositories.insert(repository, at: 0)
        }
        if entries[repository.id] == nil, builtInTask == nil {
            builtInTask = Task.detached(priority: .userInitiated) {
                Self.bundledIndex()
            }
        }
    }

    /// Puts the built-in catalogue in place once its background read is done, so a screen that
    /// lists it waits for that instead of fetching the index over the network again.
    @MainActor
    func loadBuiltIn() async {
        guard entries[Self.defaultAddress] == nil, let builtInTask else { return }
        if let bundled = await builtInTask.value {
            entries[Self.defaultAddress] = bundled
            refreshedAt[Self.defaultAddress] = Date()
        }
    }

    private static func bundledIndex() -> [RepositoryExtension]? {
        guard let url = Bundle.main.url(forResource: "keiyoushi-index", withExtension: "pb"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        // The icons sit beside the repository's indexes: the built-in repository's folder.
        let base = URL(string: defaultAddress)?.deletingLastPathComponent()
        return try? protobufIndex(data: data, baseURL: base)
    }

    // MARK: - Reading

    func extensions(for repository: Repository) -> [RepositoryExtension] {
        entries[repository.id] ?? []
    }

    /// The icon a repository shows for an extension, for the lists that show what is installed.
    func iconURL(for packageName: String) -> URL? {
        for repository in repositories {
            if let entry = entries[repository.id]?.first(where: { $0.packageName == packageName }) {
                return entry.iconURL
            }
        }
        return nil
    }

    func error(for repository: Repository) -> String? {
        errors[repository.id]
    }

    func isRefreshing(_ repository: Repository) -> Bool {
        loading.contains(repository.id)
    }

    // MARK: - Editing

    /// Fetches first, so a wrong address is reported before it is remembered.
    func add(_ rawAddress: String) async throws {
        let address = Self.normalize(rawAddress)

        guard let url = URL(string: address), url.scheme?.hasPrefix("http") == true else {
            throw RepositoryError.badAddress
        }

        let fetched = try await Self.fetchIndex(url: url)
        let repository = Repository(urlString: address, addedAt: Date())

        if !repositories.contains(where: { $0.id == repository.id }) {
            repositories.append(repository)
            save()
        }

        entries[repository.id] = fetched
        errors[repository.id] = nil
        refreshedAt[repository.id] = Date()
    }

    func refresh(_ repository: Repository) async {
        guard !loading.contains(repository.id), let url = URL(string: repository.urlString) else {
            return
        }

        loading.insert(repository.id)
        defer { loading.remove(repository.id) }

        do {
            entries[repository.id] = try await Self.fetchIndex(url: url)
            errors[repository.id] = nil
            refreshedAt[repository.id] = Date()
        } catch {
            errors[repository.id] = error.localizedDescription
        }
    }

    /// Refreshes a repository only when its index is old or missing: opening the
    /// Extensions list should not fetch and parse every catalogue on the way to
    /// adding one. Pulling the repository down reads it again whatever its age.
    func refreshIfStale(_ repository: Repository, within age: TimeInterval = 600) async {
        if let read = refreshedAt[repository.id],
           Date().timeIntervalSince(read) < age,
           entries[repository.id] != nil {
            return
        }
        await refresh(repository)
    }

    func remove(_ repository: Repository) {
        guard !repository.isBuiltIn else { return }
        repositories.removeAll { $0.id == repository.id }
        entries[repository.id] = nil
        errors[repository.id] = nil
        refreshedAt[repository.id] = nil
        save()
    }

    // MARK: - The index

    static func fetchIndex(url: URL) async throws -> [RepositoryExtension] {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue(
            url.pathExtension.lowercased() == "pb" ? "application/octet-stream" : "application/json",
            forHTTPHeaderField: "Accept"
        )
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw RepositoryError.badAddress
        }

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RepositoryError.badResponse(http.statusCode)
        }

        // Repositories publish either index.min.json or index.pb — a gzipped
        // protobuf catalogue. Pick the reader by what actually arrived.
        if Gzip.isGzip(data) || isProtobuf(data) {
            return try protobufIndex(data: data, baseURL: url.deletingLastPathComponent())
        }

        return try jsonIndex(data: data, baseURL: url)
    }

    // MARK: - JSON index

    private struct IndexEntry: Decodable {
        struct Source: Decodable {
            let name: String?
            let lang: String?
        }

        let name: String
        let pkg: String
        let apk: String
        let lang: String?
        let code: Int?
        let versionCode: Int?
        let version: String?
        let nsfw: Int?
        let sources: [Source]?
    }

    private static func jsonIndex(data: Data, baseURL: URL) throws -> [RepositoryExtension] {
        guard let index = try? JSONDecoder().decode([IndexEntry].self, from: data) else {
            throw RepositoryError.unreadable
        }

        // An entry's "apk" is relative to the folder the index lives in.
        let base = baseURL.deletingLastPathComponent().appendingPathComponent("")

        return index
            .map { entry in
                RepositoryExtension(
                    packageName: entry.pkg,
                    name: entry.name,
                    language: entry.lang ?? "",
                    version: entry.version ?? "",
                    versionCode: entry.code ?? entry.versionCode ?? 0,
                    sourceCount: entry.sources?.count ?? 0,
                    apkURL: URL(string: entry.apk, relativeTo: base)?.absoluteURL,
                    // Classic repositories keep each icon beside their indexes, one per package.
                    iconURL: URL(string: "icon/\(entry.pkg).png", relativeTo: base)?.absoluteURL
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Protobuf index

    /// Field layout of index.pb (Mihon's catalogue message):
    ///   1 name, 2 package, 3 hosts, 4 language, 5 version code, 6 version name,
    ///   7 content warning, 8 sources; and inside a host: 1 apk, 2 icon, 501 jar.
    private enum CatalogueField {
        static let name = 1
        static let package = 2
        static let hosts = 3
        static let language = 4
        static let versionCode = 5
        static let version = 6
        static let sources = 8
        static let catalogue = 101
    }

    private enum HostField {
        static let apk = 1
        static let icon = 2
        static let jar = 501
    }

    private static func isProtobuf(_ data: Data) -> Bool {
        guard let first = data.first else { return false }
        let wireType = Int(first & 0x07)
        return wireType == 2 && first & 0x80 == 0
    }

    /// Reads an index.pb — a gzipped protobuf catalogue — into its entries. An icon or package
    /// the catalogue names by a path alone is resolved against `baseURL`, the repository folder.
    static func protobufIndex(data: Data, baseURL: URL? = nil) throws -> [RepositoryExtension] {
        let payload = Gzip.isGzip(data) ? try Gzip.decompress(data) : data

        let top: [ProtobufField]
        do {
            top = try ProtobufReader.fields(in: payload)
        } catch {
            throw RepositoryError.unreadable
        }

        guard let catalogue = top.first(where: { $0.number == CatalogueField.catalogue }) else {
            throw RepositoryError.unreadable
        }

        let entries = catalogue.fields.filter { $0.number == 1 }
        guard !entries.isEmpty else { throw RepositoryError.unreadable }

        return entries
            .compactMap { field -> RepositoryExtension? in
                let fields = field.fields

                func text(_ number: Int) -> String? {
                    fields.first { $0.number == number }?.string
                }

                /// An address the catalogue gives: a full URL as it is, a path beside the
                /// repository folder when that is known.
                func resolved(_ value: String?) -> URL? {
                    guard let value, !value.isEmpty else { return nil }
                    if let absolute = URL(string: value), absolute.scheme != nil { return absolute }
                    guard let baseURL else { return nil }
                    return URL(string: value, relativeTo: baseURL)?.absoluteURL
                }

                guard let packageName = text(CatalogueField.package) else { return nil }

                let name = text(CatalogueField.name) ?? packageName
                let hosts = fields.filter { $0.number == CatalogueField.hosts }
                let host = hosts.first?.fields ?? []

                let apk = host.first { $0.number == HostField.apk }?.string
                    ?? host.first { $0.number == HostField.jar }?.string

                // The catalogue's own icon, when it names one; otherwise the one repositories
                // keep beside their indexes.
                let namedIcon = resolved(host.first { $0.number == HostField.icon }?.string)
                let conventional = baseURL.flatMap {
                    URL(string: "icon/\(packageName).png", relativeTo: $0)?.absoluteURL
                }

                return RepositoryExtension(
                    packageName: packageName,
                    name: name,
                    language: text(CatalogueField.language) ?? "",
                    version: text(CatalogueField.version) ?? "",
                    versionCode: fields.first { $0.number == CatalogueField.versionCode }?.integer ?? 0,
                    sourceCount: fields.filter { $0.number == CatalogueField.sources }.count,
                    apkURL: resolved(apk),
                    iconURL: namedIcon ?? conventional
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func normalize(_ raw: String) -> String {
        var address = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, !address.contains("://") {
            address = "https://" + address
        }
        return address
    }

    // MARK: - Persistence

    private struct Payload: Codable {
        var repositories: [Repository]
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return
        }
        repositories = payload.repositories
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Payload(repositories: repositories)) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
