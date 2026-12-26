import Foundation

/// Runs Mihon (manga) and Aniyomi (anime) extensions through the Java runtime embedded in the app.
///
/// The runtime is OpenJDK's iOS port (an interpreter, since iOS forbids generated code) running
/// the extension host from `ExtensionHost/`; the app talks to it through `YomuJVM.c`. Every call
/// runs on one of a few long-lived threads with large stacks, because the interpreter recurses
/// deeply and JNI keeps each thread attached to the VM.
///
/// Builds without the runtime (anything but the iOS workflow's IPA) report `isBundled == false`.
nonisolated final class ExtensionRuntime: @unchecked Sendable {
    static let shared = ExtensionRuntime()

    nonisolated enum RuntimeError: LocalizedError {
        case notBundled
        case host(message: String, type: String?)
        /// The site showed a Cloudflare challenge: pass it in a web view (CloudflareView), then retry.
        case cloudflare(url: URL, message: String)
        case invalidResponse(String)

        var errorDescription: String? {
            switch self {
            case .notBundled:
                return String(localized: "This build doesn't include the extension runtime.")
            case let .host(message, type):
                return ExtensionFailure.describe(message: message, type: type)
            case let .cloudflare(_, message):
                return message
            case let .invalidResponse(detail):
                return String(localized: "The extension runtime returned something unexpected: \(detail)")
            }
        }
    }

    /// Whether this build carries the Java runtime.
    var isBundled: Bool { yomu_jvm_is_bundled() }

    /// Whether a host call failed because what it tried to download is no longer at its address.
    static func isMissingDownload(_ error: Error) -> Bool {
        guard case let RuntimeError.host(message, type) = error else { return false }
        if case .http(404) = ExtensionFailure(message: message, type: type) { return true }
        return false
    }

    /// Extension calls run on these threads. Some parse pages with deep recursion, which in the
    /// interpreter-only JVM needs up to 32 MB; the memory is only used as the stack grows.
    /// Eight, so a chapter's pages, a title's details and its chapter list, and several
    /// library updates go to the host side by side: most of each call is the site's answer,
    /// with the JVM and the extension's client waiting on it.
    nonisolated static let workerCount = 8
    /// Threads of their own for the calls a person is waiting on (a title opening, a chapter's
    /// pages), so cover downloads and background updates never queue them.
    private static let priorityWorkerCount = 2
    private static let workerStackSize = 64 << 20
    private static let maxHeapMB: Int32 = 768

    private let lock = NSLock()
    private var jobs: [@Sendable () -> Void] = []
    private let jobAvailable = DispatchSemaphore(value: 0)
    /// Quick calls of their own threads: opening a title or a chapter never waits behind the
    /// extension loading or cover downloads that may keep every worker busy.
    private var priorityJobs: [@Sendable () -> Void] = []
    private let priorityAvailable = DispatchSemaphore(value: 0)
    private var events: [@Sendable () -> Void] = []
    private let eventAvailable = DispatchSemaphore(value: 0)
    private var startTask: Task<Void, Error>?

    private init() {
        for index in 0..<Self.workerCount {
            let thread = Thread { [unowned self] in self.workLoop() }
            thread.name = "ExtensionRuntime-\(index)"
            thread.stackSize = Self.workerStackSize
            thread.qualityOfService = .userInitiated
            thread.start()
        }
        for index in 0..<Self.priorityWorkerCount {
            let priorityThread = Thread { [unowned self] in self.priorityLoop() }
            priorityThread.name = "ExtensionRuntime-priority-\(index)"
            priorityThread.stackSize = Self.workerStackSize
            priorityThread.qualityOfService = .userInitiated
            priorityThread.start()
        }
        // Web view events have a thread of their own: every worker may be waiting for one.
        let eventThread = Thread { [unowned self] in self.eventLoop() }
        eventThread.name = "ExtensionRuntime-events"
        eventThread.stackSize = Self.workerStackSize
        eventThread.qualityOfService = .userInitiated
        eventThread.start()
    }

    // MARK: - Calls

    /// Starts the runtime if needed. Safe to call repeatedly; a failed start is retried next time.
    func start() async throws {
        let task: Task<Void, Error> = lock.withLock {
            if let startTask { return startTask }
            let task = Task { try await self.boot() }
            startTask = task
            return task
        }
        do {
            try await task.value
        } catch {
            lock.withLock { startTask = nil }
            throw error
        }
    }

    /// Waits for the host to answer at all. The first screen stays behind its loading screen
    /// only until this returns: the host's environment and self-test start beside it.
    func waitUntilReady() async {
        _ = try? await call("ready", as: HostReadyAnswer.self, priority: true)
    }

    /// Calls a host method (see HostApi in the extension host) and decodes its JSON result.
    /// With `priority`, the call runs on its own thread instead of behind the worker queue.
    func call<Result: Decodable>(
        _ method: String,
        _ params: [String: String] = [:],
        as type: Result.Type = Result.self,
        priority: Bool = false
    ) async throws -> Result {
        // JavaScript extensions run in their own runtime.
        if ModuleRuntime.handles(params) { return try await ModuleRuntime.shared.call(method, params, as: type) }
        do {
            try await start()
            // Foundation's JSON writer is enough for the flat URL-parameter maps the host takes.
            let paramsJSON = (try? JSONSerialization.data(withJSONObject: params))
                .flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
            let data = await run(priority: priority) { Self.take(yomu_jvm_call(method, paramsJSON)) }
            return try Self.decode(Result.self, from: data)
        } catch {
            let message = AppLogMessage.withoutAddresses(error.localizedDescription)
            AppLogger.plugin.error("The extension host's \(method, privacy: .public) failed: \(message, privacy: .public)")
            throw error
        }
    }

    /// Sends the host an event, in order, and passes its JSON answer to `then` on the event thread.
    func postEvent(_ method: String, _ params: [String: String], then: @escaping @Sendable (String) -> Void) {
        let json = (try? JSONSerialization.data(withJSONObject: params))
            .flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
        lock.withLock {
            events.append {
                let data = Self.take(yomu_jvm_call(method, json))
                then(String(bytes: data, encoding: .utf8) ?? "null")
            }
        }
        eventAvailable.signal()
    }

    // MARK: - Startup

    private func boot() async throws {
        guard isBundled else { throw RuntimeError.notBundled }

        let fileManager = FileManager.default
        // <app>/Runtime holds java-home.aar (the VM's java.home, packed) and the host's JARs in app/.
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Runtime", isDirectory: true)
        let jars = try fileManager.contentsOfDirectory(
            at: bundled.appendingPathComponent("app", isDirectory: true),
            includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "jar" }
        // The host's own JAR first: its classes replace library ones of the same name (QuickJS on
        // Rhino instead of AndroidCompat's GraalJS version), as on a desktop class path.
        .sorted { lhs, rhs in
            let lhsHost = lhs.lastPathComponent.hasPrefix("host")
            let rhsHost = rhs.lastPathComponent.hasPrefix("host")
            if lhsHost != rhsHost { return lhsHost }
            return lhs.lastPathComponent < rhs.lastPathComponent
        }
        .map(\.path)
        guard !jars.isEmpty else { throw RuntimeError.invalidResponse("no extension host JARs in the app") }

        let support = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let javaHome = try JavaHome.unpack(
            bundled.appendingPathComponent("java-home.aar"),
            into: support.appendingPathComponent("Runtime", isDirectory: true)
        )
        // The VM reads java.home from JAVA_HOME (a patch in .github/ios/patch-java-home.sh).
        setenv("JAVA_HOME", javaHome.path, 1)

        let dataDirectory = support.appendingPathComponent("ExtensionHost", isDirectory: true)
        let tmpDirectory = fileManager.temporaryDirectory.appendingPathComponent("ExtensionHost", isDirectory: true)
        try fileManager.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: tmpDirectory, withIntermediateDirectories: true)

        HostWebViews.install()
        HostTls.install()
        yomu_install_image_services()
        let classPath = jars.joined(separator: ":")
        let data = await run {
            Self.take(yomu_jvm_start(classPath, dataDirectory.path, tmpDirectory.path, Self.maxHeapMB))
        }
        _ = try Self.decode(StartResult.self, from: data)
    }

    private nonisolated struct StartResult: Decodable {
        let ok: Bool
    }

    /// The host's answer to the ready call: only that it answered matters here.
    private nonisolated struct HostReadyAnswer: Decodable {
        let ok: Bool
    }

    private nonisolated struct HostError: Decodable {
        let error: String
        let type: String?
        let url: String?
    }

    /// Every host error starts with this pair (`error` is the first ErrorDto field). Checking it
    /// first avoids trying to decode every successful result as an error before decoding it.
    private static let errorPrefix = Data(#"{"error":"#.utf8)

    private static func decode<Result: Decodable>(_ type: Result.Type, from data: Data) throws -> Result {
        let decoder = JSONDecoder()
        if data.starts(with: Self.errorPrefix),
           let error = try? decoder.decode(HostError.self, from: data) {
            if error.type == "CloudflareChallengeException", let url = error.url.flatMap({ URL(string: $0) }) {
                throw RuntimeError.cloudflare(url: url, message: error.error)
            }
            throw RuntimeError.host(message: error.error, type: error.type)
        }
        do {
            return try decoder.decode(Result.self, from: data)
        } catch {
            let preview = String(bytes: data.prefix(300), encoding: .utf8) ?? "(not UTF-8)"
            throw RuntimeError.invalidResponse("\(Self.describe(error)) \(preview)")
        }
    }

    /// A decoding error with the key it failed at, so the logs show which field was wrong.
    static func describe(_ error: any Error) -> String {
        guard let error = error as? DecodingError else { return error.localizedDescription }
        let context: DecodingError.Context
        switch error {
        case let .typeMismatch(_, found), let .valueNotFound(_, found), let .keyNotFound(_, found):
            context = found
        case let .dataCorrupted(found):
            context = found
        @unknown default:
            return error.localizedDescription
        }
        let path = context.codingPath.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        let key: String
        if case let .keyNotFound(missing, _) = error {
            key = path.isEmpty ? missing.stringValue : "\(path).\(missing.stringValue)"
        } else {
            key = path
        }
        return key.isEmpty ? context.debugDescription : "\(context.debugDescription) (at \(key))"
    }

    /// Copies a string the native side allocated into `Data` and frees it.
    private static func take(_ pointer: UnsafeMutablePointer<CChar>?) -> Data {
        guard let pointer else { return Data() }
        defer { yomu_jvm_free(pointer) }
        return Data(bytes: pointer, count: strlen(pointer))
    }

    // MARK: - Worker threads

    private func run<T: Sendable>(priority: Bool = false, _ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            if priority {
                enqueuePriority { continuation.resume(returning: body()) }
            } else {
                enqueue { continuation.resume(returning: body()) }
            }
        }
    }

    private func enqueue(_ job: @escaping @Sendable () -> Void) {
        lock.withLock { jobs.append(job) }
        jobAvailable.signal()
    }

    private func enqueuePriority(_ job: @escaping @Sendable () -> Void) {
        lock.withLock { priorityJobs.append(job) }
        priorityAvailable.signal()
    }

    private func priorityLoop() {
        while true {
            priorityAvailable.wait()
            let job: (@Sendable () -> Void)? = lock.withLock { priorityJobs.isEmpty ? nil : priorityJobs.removeFirst() }
            job?()
        }
    }

    private func eventLoop() {
        while true {
            eventAvailable.wait()
            let event: (@Sendable () -> Void)? = lock.withLock { events.isEmpty ? nil : events.removeFirst() }
            event?()
        }
    }

    private func workLoop() {
        while true {
            jobAvailable.wait()
            let job: (@Sendable () -> Void)? = lock.withLock { jobs.isEmpty ? nil : jobs.removeFirst() }
            job?()
        }
    }
}
