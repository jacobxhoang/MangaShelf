//
//  ExtensionRepository.swift
//  Yomu
//
//  Mihon extension repositories: an index.min.json listing every extension a
//  repository offers, with the .apk to download for each.
//

import Foundation
import Observation

struct RepositoryExtension: Identifiable, Hashable, Sendable {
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

    /// An Aniyomi anime extension (its package names the animeextension segment).
    var isAnime: Bool { packageName.contains(".animeextension.") }
}

/// An Aniyomi extension repository the guide recommends, offered in the Extensions screen.
struct SuggestedRepository: Identifiable, Hashable, Sendable {
    var id: String { urlString }

    let name: String
    let urlString: String
    let note: String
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
    struct Repository: Identifiable, Codable, Hashable, Sendable {
        var id: String { urlString }

        let urlString: String
        var addedAt: Date
        /// The name the repository gives itself in its repo.json, when it has one.
        var name: String? = nil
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
            if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return name
            }
            if isBuiltIn { return "Keiyoushi" }
            if let suggested = ExtensionRepositories.suggestedRepositories.first(where: { $0.urlString == urlString }) {
                return suggested.name
            }
            guard let url = URL(string: urlString) else { return urlString }
            let pieces = url.pathComponents.filter { $0 != "/" }
            if let host = url.host,
               host.contains("github") || host.contains("codeberg"),
               pieces.count >= 2 {
                return "\(pieces[0])/\(pieces[1])"
            }
            return url.host ?? urlString
        }
    }

    /// The repository the app carries: its catalogue is embedded, so it is
    /// there on the first launch without being added.
    static let defaultAddress = "https://github.com/keiyoushi/extensions/raw/repo/index.pb"

    /// Manga extension repositories offered by name with their index addresses: adding one
    /// takes a tap, and its extensions appear alongside the built-in catalogue's.
    static let suggestedMangaRepositories: [SuggestedRepository] = [
        SuggestedRepository(
            name: "Cursed Yūzōnō",
            urlString: "https://raw.githubusercontent.com/yuzono/cursed-manga-repo/repo/index.json",
            note: "Manga extensions for Komikku and Mihon forks"
        ),
    ]

    /// Aniyomi extension repositories from the EverythingMoe Aniyomi repo guide, offered by name
    /// with their index addresses: adding one takes a tap, and its anime extensions appear
    /// alongside manga ones.
    static let aniyomiSuggestions: [SuggestedRepository] = [
        SuggestedRepository(
            name: "Yūzōnō",
            urlString: "https://raw.githubusercontent.com/yuzono/anime-repo/repo/index.min.json",
            note: "Aniyomi anime extensions, all languages"
        ),
        SuggestedRepository(
            name: "salmanbappi",
            urlString: "https://raw.githubusercontent.com/salmanbappi/extensions-repo/main/index.min.json",
            note: "Aniyomi anime extensions, all languages"
        ),
        SuggestedRepository(
            name: "Secozzi",
            urlString: "https://raw.githubusercontent.com/Secozzi/aniyomi-extensions/repo/index.min.json",
            note: "Aniyomi extensions"
        ),
        SuggestedRepository(
            name: "hollow (FR)",
            urlString: "https://codeberg.org/hollow/aniyomi-extensions-fr/raw/branch/repo/index.min.json",
            note: "French anime extensions"
        ),
        SuggestedRepository(
            name: "Claudemirovsky (PT, TR)",
            urlString: "https://raw.githubusercontent.com/Claudemirovsky/cursedyomi-extensions/repo/index.min.json",
            note: "Portuguese and Turkish anime extensions"
        ),
    ]

    /// Every suggested repository, manga and anime, in the order their sections list them.
    static var suggestedRepositories: [SuggestedRepository] {
        suggestedMangaRepositories + aniyomiSuggestions
    }

    private(set) var repositories: [Repository] = []
    private(set) var entries: [String: [RepositoryExtension]] = [:]
    private(set) var errors: [String: String] = [:]
    private(set) var loading: Set<String> = []
    /// Bumped whenever the catalogues or repositories change, so the app store's source
    /// summaries pick up a new language or a removed repository without asking again.
    private(set) var revision = 0

    /// When each repository's index was last read: the Extensions list asks for
    /// a fresh one when it is old, instead of downloading every index on each visit.
    private var refreshedAt: [String: Date] = [:]

    /// Where a package sits in the catalogues, by its package name: built once
    /// for the whole list instead of scanning every entry for each row.
    private var packageIndex: [String: (repository: Repository, entry: RepositoryExtension)]?

    /// Icons remembered by package name across launches: a repository's index is not kept on
    /// disk, so without them Browse could show only the bundled catalogue's icons after a restart.
    private var savedIcons: [String: String] = [:]
    @ObservationIgnored private let iconsQueue = DispatchQueue(label: "yomu.extension-icons", qos: .utility)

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
        let loaded = await Task.detached(priority: .utility) {
            () -> ([Repository], [String: String]) in
            let repositories = (try? Data(contentsOf: storeURL)).flatMap {
                try? JSONDecoder().decode(Payload.self, from: $0)
            }?.repositories ?? []
            let iconsURL = storeURL.deletingLastPathComponent().appendingPathComponent("extension-icons.json")
            let icons = (try? Data(contentsOf: iconsURL)).flatMap {
                try? JSONDecoder().decode([String: String].self, from: $0)
            } ?? [:]
            return (repositories, icons)
        }.value

        if savedIcons.isEmpty {
            savedIcons = loaded.1
        } else {
            for (packageName, icon) in loaded.1 where savedIcons[packageName] == nil {
                savedIcons[packageName] = icon
            }
        }

        let known = Set(repositories.map(\.id))
        let additions = loaded.0.filter { !known.contains($0.id) }
        guard !additions.isEmpty else { return }
        repositories.append(contentsOf: additions)
        packageIndex = nil
        revision += 1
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
            if let index = repositories.firstIndex(where: { $0.id == Self.defaultAddress }),
               repositories[index].name != "Keiyoushi" {
                repositories[index].name = "Keiyoushi"
            }
            if let signingKey = bundled.signingKey,
               let index = repositories.firstIndex(where: { $0.id == Self.defaultAddress }),
               repositories[index].signingKey != signingKey {
                repositories[index].signingKey = signingKey
            }
            rememberIcons(from: bundled.entries)
            packageIndex = nil
            revision += 1
        }
    }

    private static func bundledIndex() -> BundledIndex? {
        guard let url = Bundle.main.url(forResource: "keiyoushi-index", withExtension: "pb"),
              let data = try? Data(contentsOf: url)
        else { return nil }
        // The icons sit beside the repository's indexes: the built-in repository's folder.
        let base = URL(string: defaultAddress)?.deletingLastPathComponent()
        guard let parsed = try? protobufIndexDetails(data: data, baseURL: base) else { return nil }
        return BundledIndex(entries: parsed.entries, signingKey: parsed.signingKey)
    }

    // MARK: - Reading

    func extensions(for repository: Repository) -> [RepositoryExtension] {
        entries[repository.id] ?? []
    }

    /// The icon a repository shows for an extension, for the lists that show what is installed.
    func iconURL(for packageName: String) -> URL? {
        if let url = entry(for: packageName)?.entry.iconURL { return url }
        if let text = savedIcons[packageName] { return URL(string: text) }
        return nil
    }

    /// Keeps the icon addresses of a catalogue on disk, so the sources of extensions installed
    /// from it still show their pictures after a restart, before the index is fetched again.
    private func rememberIcons(from list: [RepositoryExtension]) {
        var changed = false
        for entry in list {
            guard let icon = entry.iconURL?.absoluteString else { continue }
            if savedIcons[entry.packageName] != icon {
                savedIcons[entry.packageName] = icon
                changed = true
            }
        }
        guard changed else { return }
        let snapshot = savedIcons
        let url = storeURL.deletingLastPathComponent().appendingPathComponent("extension-icons.json")
        iconsQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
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
        repository.name = fetched.name
        repository.signingKey = fetched.signingKey

        if let existing = repositories.firstIndex(where: { $0.id == repository.id }) {
            var changed = false
            if let name = fetched.name, repositories[existing].name != name {
                repositories[existing].name = name
                changed = true
            }
            if fetched.signingKey != nil, repositories[existing].signingKey != fetched.signingKey {
                repositories[existing].signingKey = fetched.signingKey
                changed = true
            }
            if changed { save() }
        } else {
            repositories.append(repository)
            save()
        }

        entries[repository.id] = fetched.entries
        rememberIcons(from: fetched.entries)
        errors[repository.id] = nil
        refreshedAt[repository.id] = Date()
        packageIndex = nil
        revision += 1
    }

    func refresh(_ repository: Repository) async {
        guard !loading.contains(repository.id), let url = URL(string: repository.urlString) else {
            return
        }

        loading.insert(repository.id)
        defer { loading.remove(repository.id) }

        do {
            let fetched = try await Self.fetchIndex(url: url)
            apply(.success(fetched), to: repository)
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

    private struct RefreshError: LocalizedError, Sendable {
        let message: String

        var errorDescription: String? { message }
    }

    /// Refreshes every repository whose index is old or missing at once, so several
    /// repositories do not wait for their downloads one after another.
    @MainActor
    func refreshAllIfStale(within age: TimeInterval = 600) async {
        let stale = repositories.filter { repository in
            if loading.contains(repository.id) { return false }
            if let read = refreshedAt[repository.id],
               Date().timeIntervalSince(read) < age,
               entries[repository.id] != nil {
                return false
            }
            return true
        }
        guard !stale.isEmpty else { return }
        for repository in stale { loading.insert(repository.id) }

        await withTaskGroup(of: (Repository, Result<RepositoryIndex, RefreshError>).self) { group in
            for repository in stale {
                group.addTask {
                    guard let url = URL(string: repository.urlString) else {
                        return (repository, .failure(
                            RefreshError(message: RepositoryError.badAddress.localizedDescription)
                        ))
                    }
                    do {
                        return (repository, .success(try await Self.fetchIndex(url: url)))
                    } catch {
                        return (repository, .failure(RefreshError(message: error.localizedDescription)))
                    }
                }
            }
            for await (repository, result) in group {
                loading.remove(repository.id)
                apply(result, to: repository)
            }
        }
    }

    private func apply(_ result: Result<RepositoryIndex, RefreshError>, to repository: Repository) {
        switch result {
        case .success(let fetched):
            entries[repository.id] = fetched.entries
            rememberIcons(from: fetched.entries)
            var changed = false
            if let index = repositories.firstIndex(where: { $0.id == repository.id }) {
                if let name = fetched.name, repositories[index].name != name {
                    repositories[index].name = name
                    changed = true
                }
                if let signingKey = fetched.signingKey, repositories[index].signingKey != signingKey {
                    repositories[index].signingKey = signingKey
                    changed = true
                }
            }
            if changed { save() }
            errors[repository.id] = nil
            refreshedAt[repository.id] = Date()
            packageIndex = nil
            revision += 1
        case .failure(let error):
            errors[repository.id] = error.localizedDescription
        }
    }

    func remove(_ repository: Repository) {
        guard !repository.isBuiltIn else { return }
        repositories.removeAll { $0.id == repository.id }
        entries[repository.id] = nil
        errors[repository.id] = nil
        refreshedAt[repository.id] = nil
        packageIndex = nil
        revision += 1
        save()
    }

    // MARK: - The index

    /// An index as a repository publishes it: its extensions, and the key it signs them with
    /// when it names one.
    struct RepositoryIndex: Sendable {
        let entries: [RepositoryExtension]
        let signingKey: String?
        let name: String?
    }

    static func fetchIndex(url: URL) async throws -> RepositoryIndex {
        let base = url.deletingLastPathComponent()
        async let metadataTask = repositoryMetadata(baseURL: base)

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

        let metadata = await metadataTask

        // Repositories publish index.json or index.min.json, or index.pb — a protobuf
        // catalogue, sometimes gzipped. Pick the reader by what actually arrived, and read
        // each catalogue once: an index can be megabytes of JSON or protobuf.
        if Gzip.isGzip(data) || isProtobuf(data) {
            let parsed = try protobufIndexDetails(data: data, baseURL: base)
            return RepositoryIndex(
                entries: parsed.entries,
                signingKey: parsed.signingKey ?? metadata.signingKey,
                name: metadata.name
            )
        }

        let parsed = try jsonIndexDetails(data: data, baseURL: url)
        return RepositoryIndex(
            entries: parsed.entries,
            signingKey: parsed.signingKey ?? metadata.signingKey,
            name: metadata.name ?? parsed.name
        )
    }

    /// A repository's repo.json names it and gives the key it signs its packages with: classic
    /// Aniyomi repositories keep the key there rather than in their index.
    private static func repositoryMetadata(baseURL: URL) async -> (name: String?, signingKey: String?) {
        let metaURL = baseURL.appendingPathComponent("repo.json")
        var request = URLRequest(url: metaURL)
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let meta = root["meta"] as? [String: Any]
        else { return (nil, nil) }

        let name = (meta["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = (meta["signingKeyFingerprint"] as? String)?.lowercased()
        return (
            name?.isEmpty == false ? name : nil,
            key?.isEmpty == false ? key : nil
        )
    }

    // MARK: - JSON index

    private struct ParsedJSONIndex {
        let entries: [RepositoryExtension]
        let signingKey: String?
        let name: String?
    }

    static func jsonIndex(data: Data, baseURL: URL) throws -> [RepositoryExtension] {
        try jsonIndexDetails(data: data, baseURL: baseURL).entries
    }

    /// Reads the JSON catalogue once: its entries, its name and the key it signs packages with
    /// all come from the same parse.
    private static func jsonIndexDetails(data: Data, baseURL: URL) throws -> ParsedJSONIndex {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw RepositoryError.unreadable
        }
        let entries = try jsonEntries(from: root, baseURL: baseURL)
        let object = root as? [String: Any]
        let key = (object?["signingKey"] as? String).flatMap { $0.isEmpty ? nil : $0.lowercased() }
        let name = (object?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return ParsedJSONIndex(entries: entries, signingKey: key, name: name)
    }

    private static func jsonEntries(from root: Any, baseURL: URL) throws -> [RepositoryExtension] {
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

                let rawName = (entry["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? packageName
                let name = displayName(rawName) ?? packageName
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
                    apkURL: resolvedPackage(apk, base: base) ?? resolved(jar, base: base),
                    jarURL: resolved(jar, base: base),
                    // A repository that names its icons in the index is followed; the
                    // classic ones keep one beside the index for each package.
                    iconURL: resolved(icon, base: base)
                        ?? URL(string: "icon/\(packageName).png", relativeTo: base)
                            .map { contentURL($0.absoluteURL) }
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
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

    private struct ParsedProtobufIndex {
        let entries: [RepositoryExtension]
        let signingKey: String?
    }

    /// Reads an index.pb — a protobuf catalogue — into its entries. An icon or package
    /// the catalogue names by a path alone is resolved against `baseURL`, the repository folder.
    static func protobufIndex(data: Data, baseURL: URL? = nil) throws -> [RepositoryExtension] {
        try protobufIndexDetails(data: data, baseURL: baseURL).entries
    }

    /// Reads the whole index once: its entries and the key it signs packages with come from the
    /// same parse, and a gzipped index is unpacked only once.
    private static func protobufIndexDetails(data: Data, baseURL: URL?) throws -> ParsedProtobufIndex {
        let payload = Gzip.isGzip(data) ? try Gzip.decompress(data) : data

        let top: [ProtobufField]
        do {
            top = try ProtobufReader.fields(in: payload)
        } catch {
            throw RepositoryError.unreadable
        }

        let key = top.first { $0.number == MetadataField.signingKey }?.string?.lowercased()

        guard let catalogue = top.first(where: { $0.number == CatalogueField.catalogue }) else {
            throw RepositoryError.unreadable
        }

        let entries = catalogue.fields.filter { $0.number == 1 }
        guard !entries.isEmpty else { throw RepositoryError.unreadable }

        let built = entries
            .compactMap { field -> RepositoryExtension? in
                let fields = field.fields

                func text(_ number: Int) -> String? {
                    fields.first { $0.number == number }?.string
                }

                guard let packageName = text(CatalogueField.package) else { return nil }

                let name = displayName(text(CatalogueField.name) ?? packageName) ?? packageName
                let hosts = fields.filter { $0.number == CatalogueField.hosts }
                let host = hosts.first?.fields ?? []

                let apk = host.first { $0.number == HostField.apk }?.string
                let jar = host.first { $0.number == HostField.jar }?.string

                // The catalogue's own icon, when it names one; otherwise the one repositories
                // keep beside their indexes.
                let namedIcon = resolved(host.first { $0.number == HostField.icon }?.string, base: baseURL)
                let conventional = baseURL.flatMap {
                    URL(string: "icon/\(packageName).png", relativeTo: $0)
                        .map { contentURL($0.absoluteURL) }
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
        return ParsedProtobufIndex(entries: built, signingKey: key?.isEmpty == false ? key : nil)
    }

    /// Some repositories (Codeberg) keep packages and icons in Git LFS: their raw file address
    /// returns a small LFS pointer instead of the file, while the media address serves the file.
    static func contentURL(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(), host == "codeberg.org",
              url.path.contains("/raw/branch/"),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        components.path = components.path.replacingOccurrences(of: "/raw/branch/", with: "/media/branch/")
        return components.url ?? url
    }

    /// An address the index gives: a full URL as it is, or a path beside the repository
    /// folder when that is known.
    private static func resolved(_ value: String?, base: URL?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if let absolute = URL(string: value), absolute.scheme != nil { return contentURL(absolute) }
        guard let base else { return nil }
        guard let url = URL(string: value, relativeTo: base)?.absoluteURL else { return nil }
        return contentURL(url)
    }

    /// The package an index names: a full URL as it is, a path beside the repository folder, or
    /// a bare file name, which classic Aniyomi indexes leave to the `apk` folder beside them.
    private static func resolvedPackage(_ value: String?, base: URL?) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if let absolute = URL(string: value), absolute.scheme != nil { return contentURL(absolute) }
        guard let base else { return nil }
        let path = value.contains("/") ? value : "apk/\(value)"
        guard let url = URL(string: path, relativeTo: base)?.absoluteURL else { return nil }
        return contentURL(url)
    }

    /// The name an extension shows under: Mihon and Aniyomi indexes prefix it with the app it is
    /// for ("Tachiyomi: ..." or "Aniyomi: ..."), which the repo list leaves off.
    private static func displayName(_ raw: String) -> String? {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Tachiyomi: ", "Aniyomi: "] where name.hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return name.isEmpty ? nil : name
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
