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
    /// The repository's prebuilt JAR, when it publishes one: the host runs it as it is
    /// instead of converting the APK's bytecode.
    let jarURL: URL?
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
            return "The index could not be read. It should be a repository’s index.min.json, index.json or index.pb."
        }
    }
}

@Observable
final class ExtensionRepositories {
    struct Repository: Identifiable, Codable, Hashable {
        var id: String { urlString }

        let urlString: String
        var addedAt: Date
        /// The key the repository signs its packages with, as its index names it: the
        /// extension host checks each package against it.
        var signingKey: String? = nil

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

    /// Where a package sits in the catalogues, by its package name: built once
    /// for the whole list instead of scanning every entry for each row.
    private var packageIndex: [String: (repository: Repository, entry: RepositoryExtension)]?

    private let storeURL: URL
    private var didLoad = false

    private static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    init(storeURL: URL) {
        self.storeURL = storeURL
        try? FileManager.default.createDirectory(
            at: storeURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        installDefaultRepository()
    }

    /// Reads the repositories added before off the main thread: the built-in catalogue is
    /// listed from the start, and the others join it when the file is read.
    @MainActor
    func loadSaved() async {
        guard !didLoad else { return }
        didLoad = true

        let storeURL = self.storeURL
        let saved = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: storeURL),
                  let payload = try? JSONDecoder().decode(Payload.self, from: data)
            else { return [Repository]() }
            return payload.repositories
        }.value

        let known = Set(repositories.map(\.id))
        let additions = saved.filter { !known.contains($0.id) }
        guard !additions.isEmpty else { return }
        repositories.append(contentsOf: additions)
        packageIndex = nil
    }

    // MARK: - The embedded repository

    /// The built-in catalogue, read on a thread of its own when the app starts: parsing the
    /// whole catalogue on the main thread held up the first screen.
    private struct BundledIndex {
        let entries: [RepositoryExtension]
        let signingKey: String?
    }
    private var builtInTask: Task<BundledIndex?, Never>?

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
            // The shipped catalogue is as old as the build that put it on the device, not as
            // new as this launch: a build installed a while ago reads the repository's index
            // the first time a list of it opens, since its release downloads move on.
            let bundled = Bundle.main.url(forResource: "keiyoushi-index", withExtension: "pb")
            let shipped = bundled.flatMap {
                try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            refreshedAt[repository.id] = shipped ?? .distantPast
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
            entries[Self.defaultAddress] = bundled.entries
            if let signingKey = bundled.signingKey,
               let index = repositories.firstIndex(where: { $0.id == Self.defaultAddress }),
               repositories[index].signingKey != signingKey {
                repositories[index].signingKey = signingKey
            }
            packageIndex = nil
        }
    }

    private static func bundledIndex() -> BundledIndex? {
        guard let url = Bundle.main.url(forResource: "keiyoushi-index", withExtension: "pb"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        // The icons sit beside the repository's indexes: the built-in repository's folder.
        let base = URL(string: defaultAddress)?.deletingLastPathComponent()
        guard let entries = try? protobufIndex(data: data, baseURL: base) else { return nil }
        return BundledIndex(entries: entries, signingKey: protobufSigningKey(data: data))
    }

    // MARK: - Reading

    func extensions(for repository: Repository) -> [RepositoryExtension] {
        entries[repository.id] ?? []
    }

    /// The icon a repository shows for an extension, for the lists that show what is installed.
    func iconURL(for packageName: String) -> URL? {
        entry(for: packageName)?.entry.iconURL
    }

    /// The repository that lists a package and its entry, in repository order.
    func entry(for packageName: String) -> (repository: Repository, entry: RepositoryExtension)? {
        if let packageIndex { return packageIndex[packageName] }
        var index: [String: (repository: Repository, entry: RepositoryExtension)] = [:]
        for repository in repositories {
            for entry in entries[repository.id] ?? [] where index[entry.packageName] == nil {
                index[entry.packageName] = (repository, entry)
            }
        }
        packageIndex = index
        return index[packageName]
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
        var repository = Repository(urlString: address, addedAt: Date())
        repository.signingKey = fetched.signingKey

        if let existing = repositories.firstIndex(where: { $0.id == repository.id }) {
            if fetched.signingKey != nil, repositories[existing].signingKey != fetched.signingKey {
                repositories[existing].signingKey = fetched.signingKey
                save()
            }
        } else {
            repositories.append(repository)
            save()
        }

        entries[repository.id] = fetched.entries
        errors[repository.id] = nil
        refreshedAt[repository.id] = Date()
        packageIndex = nil
    }

    func refresh(_ repository: Repository) async {
        guard !loading.contains(repository.id), let url = URL(string: repository.urlString) else {
            return
        }

        loading.insert(repository.id)
        defer { loading.remove(repository.id) }

        do {
            let fetched = try await Self.fetchIndex(url: url)
            entries[repository.id] = fetched.entries
            if let signingKey = fetched.signingKey,
               let index = repositories.firstIndex(where: { $0.id == repository.id }),
               repositories[index].signingKey != signingKey {
                repositories[index].signingKey = signingKey
                save()
            }
            errors[repository.id] = nil
            refreshedAt[repository.id] = Date()
            packageIndex = nil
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
        packageIndex = nil
        save()
    }

    // MARK: - The index

    /// An index as a repository publishes it: its extensions, and the key it signs them with
    /// when it names one.
    struct RepositoryIndex {
        let entries: [RepositoryExtension]
        let signingKey: String?
    }

    static func fetchIndex(url: URL) async throws -> RepositoryIndex {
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

        // Repositories publish index.json or index.min.json, or index.pb — a protobuf
        // catalogue, sometimes gzipped. Pick the reader by what actually arrived.
        if Gzip.isGzip(data) || isProtobuf(data) {
            return RepositoryIndex(
                entries: try protobufIndex(data: data, baseURL: url.deletingLastPathComponent()),
                signingKey: protobufSigningKey(data: data)
            )
        }

        return RepositoryIndex(
            entries: try jsonIndex(data: data, baseURL: url),
            signingKey: jsonSigningKey(data: data)
        )
    }

    // MARK: - JSON index

    static func jsonIndex(data: Data, baseURL: URL) throws -> [RepositoryExtension] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw RepositoryError.unreadable
        }

        // Two shapes: older repositories publish a plain array of extensions, and newer
        // ones — Keiyoushi's index.json among them — wrap the same list in
        // extensionList.extensions with each package's resources in their own object.
        let entries: [[String: Any]]
        if let list = root as? [[String: Any]] {
            entries = list
        } else if let object = root as? [String: Any],
                  let list = object["extensionList"] as? [String: Any],
                  let extensions = list["extensions"] as? [[String: Any]] {
            entries = extensions
        } else {
            throw RepositoryError.unreadable
        }

        // An entry's "apk" is relative to the folder the index lives in.
        let base = baseURL.deletingLastPathComponent().appendingPathComponent("")

        return entries
            .compactMap { entry -> RepositoryExtension? in
                guard let packageName = entry["pkg"] as? String ?? entry["packageName"] as? String,
                      !packageName.isEmpty else { return nil }

                let name = (entry["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? packageName
                let version = entry["version"] as? String ?? entry["versionName"] as? String ?? ""
                let versionCode = integer(entry["code"]) ?? integer(entry["versionCode"]) ?? 0

                let sources = entry["sources"] as? [[String: Any]] ?? []
                let sourceLanguages = sources.compactMap {
                    $0["language"] as? String ?? $0["lang"] as? String
                }
                let language = entry["lang"] as? String
                    ?? Self.language(of: packageName, sources: sourceLanguages)

                let resources = entry["resources"] as? [String: Any]
                let apk = entry["apk"] as? String ?? resources?["apkUrl"] as? String
                let jar = entry["jar"] as? String ?? resources?["jarUrl"] as? String
                let icon = entry["icon"] as? String ?? resources?["iconUrl"] as? String

                return RepositoryExtension(
                    packageName: packageName,
                    name: name,
                    language: language,
                    version: version,
                    versionCode: versionCode,
                    sourceCount: sources.count,
                    apkURL: resolved(apk, base: base) ?? resolved(jar, base: base),
                    jarURL: resolved(jar, base: base),
                    // A repository that names its icons in the index is followed; the
                    // classic ones keep one beside the index for each package.
                    iconURL: resolved(icon, base: base)
                        ?? URL(string: "icon/\(packageName).png", relativeTo: base)?.absoluteURL
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func jsonSigningKey(data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = root["signingKey"] as? String,
              !key.isEmpty
        else { return nil }
        return key.lowercased()
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String { return Int(text) }
        return nil
    }

    // MARK: - Protobuf index

    /// Field layout of index.pb (Mihon's catalogue message):
    ///   1 name, 2 package, 3 hosts, 4 extension library, 5 version code, 6 version name,
    ///   7 content warning, 8 sources; inside a host: 1 apk, 2 icon, 501 jar; inside a
    ///   source: 1 id, 2 name, 3 language, 4 home page.
    private enum CatalogueField {
        static let name = 1
        static let package = 2
        static let hosts = 3
        static let extensionLib = 4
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

    private enum SourceField {
        static let language = 3
    }

    /// The index's own top-level fields (outside the catalogue): 1 name, 2 badge, 3 signing key.
    private enum MetadataField {
        static let signingKey = 3
    }

    private static func isProtobuf(_ data: Data) -> Bool {
        guard let first = data.first else { return false }
        let wireType = Int(first & 0x07)
        return wireType == 2 && first & 0x80 == 0
    }

    /// Reads an index.pb — a protobuf catalogue — into its entries. An icon or package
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

                guard let packageName = text(CatalogueField.package) else { return nil }

                let name = text(CatalogueField.name) ?? packageName
                let hosts = fields.filter { $0.number == CatalogueField.hosts }
                let host = hosts.first?.fields ?? []

                let apk = host.first { $0.number == HostField.apk }?.string
                let jar = host.first { $0.number == HostField.jar }?.string

                // The catalogue's own icon, when it names one; otherwise the one repositories
                // keep beside their indexes.
                let namedIcon = resolved(host.first { $0.number == HostField.icon }?.string, base: baseURL)
                let conventional = baseURL.flatMap {
                    URL(string: "icon/\(packageName).png", relativeTo: $0)?.absoluteURL
                }

                let sourceFields = fields.filter { $0.number == CatalogueField.sources }
                let sourceLanguages = sourceFields.compactMap {
                    $0.fields.first { $0.number == SourceField.language }?.string
                }

                return RepositoryExtension(
                    packageName: packageName,
                    name: name,
                    language: Self.language(of: packageName, sources: sourceLanguages),
                    version: text(CatalogueField.version) ?? "",
                    versionCode: fields.first { $0.number == CatalogueField.versionCode }?.integer ?? 0,
                    sourceCount: sourceFields.count,
                    apkURL: resolved(apk, base: baseURL) ?? resolved(jar, base: baseURL),
                    jarURL: resolved(jar, base: baseURL),
                    iconURL: namedIcon ?? conventional
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The key a protobuf repository index names at its top level (field 3).
    private static func protobufSigningKey(data: Data) -> String? {
        let payload: Data
        if Gzip.isGzip(data) {
            guard let unpacked = try? Gzip.decompress(data) else { return nil }
            payload = unpacked
        } else {
            payload = data
        }
        guard let top = try? ProtobufReader.fields(in: payload),
              let key = top.first(where: { $0.number == MetadataField.signingKey })?.string,
              !key.isEmpty
        else { return nil }
        return key.lowercased()
    }

    /// An address the index gives: a full URL as it is, or a path beside the repository
    /// folder when that is known.
    private static func resolved(_ value: String?, base: URL?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if let absolute = URL(string: value), absolute.scheme != nil { return absolute }
        guard let base else { return nil }
        return URL(string: value, relativeTo: base)?.absoluteURL
    }

    /// The language a repository lists an extension under. Newer indexes leave it out
    /// of the entry and name each source's language instead: the package's own segment
    /// (`...extension.en.name`) says it when it follows Mihon's naming, and otherwise
    /// the languages its sources name do.
    private static func language(of packageName: String, sources: [String]) -> String {
        let parts = packageName.split(separator: ".")
        if let position = parts.firstIndex(of: "extension"), position + 1 < parts.count {
            return String(parts[position + 1])
        }
        let languages = Set(sources.filter { !$0.isEmpty })
        if languages.count == 1, let only = languages.first { return only }
        if languages.isEmpty { return "" }
        return languages.contains("all") ? "all" : languages.sorted().joined(separator: ",")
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

    private func save() {
        guard let data = try? JSONEncoder().encode(Payload(repositories: repositories)) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}
