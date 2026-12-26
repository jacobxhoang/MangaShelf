import Foundation
import JavaScriptCore

/// Runs JavaScript extensions: Mangayomi sources, LNReader plugins, Sora modules and Seanime
/// providers. Their sources have ids starting with `js:` and answer the same calls, with the same
/// results, as the extension host's.
///
/// The runtime is `ModuleRuntime.js.txt`, built from `ModuleRuntime/` in the repository. It runs in
/// one JavaScriptCore context on a thread of its own; this file gives it what JavaScriptCore lacks:
/// HTTP (through URLSession, sharing the app's cookies), timers, files and text encodings.
nonisolated final class ModuleRuntime: @unchecked Sendable {
    static let shared = ModuleRuntime()

    /// Source and package names this runtime answers for.
    static let prefix = "js:"

    static func handles(_ params: [String: String]) -> Bool {
        params["source"]?.hasPrefix(prefix) == true || params["package"]?.hasPrefix(prefix) == true
    }

    private static let stackSize = 16 << 20
    private static let bodyCacheLimit = 24
    /// A module call that never answers (a promise that never settles, a loop that never ends)
    /// is handed back as an error instead of holding the screen's spinner up forever.
    private static let callTimeout: TimeInterval = 180

    private let lock = NSCondition()
    private var jobs: [@Sendable () -> Void] = []
    private var context: JSContext?
    private var calls: [Int: CheckedContinuation<Data, Never>] = [:]
    private var nextCall = 1
    private var bodies: [(id: Int, data: Data)] = []
    private let session: URLSession
    private let folder: URL

    private init() {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = .shared
        configuration.httpShouldSetCookies = true
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        session = URLSession(configuration: configuration)
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        folder = support.appendingPathComponent("Modules", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let thread = Thread { [unowned self] in self.loop() }
        thread.name = "ModuleRuntime"
        // cheerio's parser recurses with the depth of the page.
        thread.stackSize = Self.stackSize
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    // MARK: - Calls

    /// Calls a runtime method (the extension host's names and parameters) and decodes its result.
    func call<Result: Decodable>(
        _ method: String,
        _ params: [String: String] = [:],
        as type: Result.Type = Result.self
    ) async throws -> Result {
        switch method {
        case "image":
            return try await image(method: "imageRequest", params: params, as: type)
        case "cover":
            return try await image(method: "coverRequest", params: params, as: type)
        default:
            return try await plainCall(method, params, as: type)
        }
    }

    private func plainCall<Result: Decodable>(_ method: String, _ params: [String: String], as type: Result.Type) async throws -> Result {
        do {
            let paramsJSON = (try? JSONSerialization.data(withJSONObject: params))
                .flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
            let data = await send(method, paramsJSON)
            return try Self.decode(Result.self, from: data)
        } catch {
            let message = AppLogMessage.withoutAddresses(error.localizedDescription)
            AppLogger.plugin.error("A JavaScript extension's \(method, privacy: .public) failed: \(message, privacy: .public)")
            throw error
        }
    }

    /// Gives modules the browser's user agent, as the extension host gets it.
    func setUserAgent(_ agent: String) async {
        let _: String? = try? await plainCall("setUserAgent", ["userAgent": agent], as: String.self)
    }

    private nonisolated struct ImageRequest: Decodable {
        let url: String
        let headers: [String: String]?
    }

    /// Images load here rather than in JavaScript: the module only says where and with which headers.
    private func image<Result: Decodable>(method: String, params: [String: String], as type: Result.Type) async throws -> Result {
        let request: ImageRequest = try await plainCall(method, params, as: ImageRequest.self)
        guard let url = URL(string: request.url) else { throw ExtensionRuntime.RuntimeError.invalidResponse(request.url) }
        var urlRequest = URLRequest(url: url)
        for (name, value) in request.headers ?? [:] { urlRequest.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await session.data(for: urlRequest)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(status) else {
            throw ExtensionRuntime.RuntimeError.host(message: String(localized: "The image didn't load (HTTP \(status))."), type: "IOException")
        }
        let destination: URL
        if let cachePath = params["cachePath"], !cachePath.isEmpty {
            // Straight to the cache file the reader asked for, the same way the extension host
            // writes it: no temporary copy sits beside it for the app to read and copy again.
            destination = URL(fileURLWithPath: cachePath)
            try FileManager.default.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } else {
            destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("module-image-\(UUID().uuidString)")
        }
        try data.write(to: destination, options: .atomic)
        let image = ExtensionImage(path: destination.path, contentType: response.mimeType, size: Int64(data.count))
        let encoded = try JSONEncoder().encode(image)
        return try JSONDecoder().decode(Result.self, from: encoded)
    }

    private nonisolated struct ModuleAnswer: Decodable {
        let error: String?
        let type: String?
        let url: String?
    }

    private nonisolated struct ResultBox<Value: Decodable>: Decodable {
        let result: Value
    }

    private static let resultPrefix = Data(#"{"result":"#.utf8)

    private static func decode<Result: Decodable>(_ type: Result.Type, from data: Data) throws -> Result {
        let decoder = JSONDecoder()
        // A successful answer is wrapped in "result": decode it once, without trying to read
        // it as an error first.
        if data.starts(with: resultPrefix) {
            do {
                return try decoder.decode(ResultBox<Result>.self, from: data).result
            } catch {
                let preview = String(bytes: data.prefix(300), encoding: .utf8) ?? ""
                throw ExtensionRuntime.RuntimeError.invalidResponse("\(error.localizedDescription) \(preview)")
            }
        }
        if let answer = try? decoder.decode(ModuleAnswer.self, from: data), let message = answer.error {
            if answer.type == "CloudflareChallengeException", let url = answer.url.flatMap({ URL(string: $0) }) {
                throw ExtensionRuntime.RuntimeError.cloudflare(url: url, message: message)
            }
            throw ExtensionRuntime.RuntimeError.host(message: message, type: answer.type)
        }
        do {
            return try decoder.decode(ResultBox<Result>.self, from: data).result
        } catch {
            let preview = String(bytes: data.prefix(300), encoding: .utf8) ?? ""
            throw ExtensionRuntime.RuntimeError.invalidResponse("\(error.localizedDescription) \(preview)")
        }
    }

    /// Starts a call in JavaScript and waits for its `done`.
    private func send(_ method: String, _ paramsJSON: String) async -> Data {
        await withCheckedContinuation { continuation in
            lock.lock()
            let id = nextCall
            nextCall += 1
            calls[id] = continuation
            lock.unlock()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + Self.callTimeout) { [weak self] in
                self?.finish(id, Self.failure("The extension took too long to answer.", type: "ModuleException"))
            }
            enqueue { [unowned self] in
                guard let runtime = self.prepared()?.objectForKeyedSubscript("YomuModules"), !runtime.isUndefined else {
                    self.finish(id, Self.failure("The JavaScript runtime didn't load.", type: "ModuleException"))
                    return
                }
                _ = runtime.invokeMethod("call", withArguments: [id, method, paramsJSON])
                // A module that throws before it hands back its promise would never call `done`:
                // the exception is the answer, so the caller hears it instead of waiting.
                if let exception = self.context?.exception {
                    self.context?.exception = nil
                    let message = exception.toString() ?? "The extension failed to start."
                    self.finish(id, Self.failure(message, type: "ModuleException"))
                }
            }
        }
    }

    private static func failure(_ message: String, type: String) -> Data {
        let payload: [String: Any] = ["error": message, "type": type]
        return (try? JSONSerialization.data(withJSONObject: payload))
            ?? Data(#"{"error":"The extension failed.","type":"ModuleException"}"#.utf8)
    }

    private func finish(_ id: Int, _ data: Data) {
        lock.lock()
        let continuation = calls.removeValue(forKey: id)
        lock.unlock()
        continuation?.resume(returning: data)
    }

    // MARK: - The JavaScript thread

    private func enqueue(_ job: @escaping @Sendable () -> Void) {
        lock.lock()
        jobs.append(job)
        lock.signal()
        lock.unlock()
    }

    private func loop() {
        while true {
            lock.lock()
            while jobs.isEmpty { lock.wait() }
            let job = jobs.removeFirst()
            lock.unlock()
            autoreleasepool { job() }
        }
    }

    /// The context, loaded on first use. Only call on the runtime's thread.
    private func prepared() -> JSContext? {
        if let context { return context }
        guard let script = Bundle.main.url(forResource: "ModuleRuntime.js", withExtension: "txt"),
              let source = try? String(contentsOf: script, encoding: .utf8),
              let context = JSContext() else {
            AppLogger.plugin.error("The JavaScript extension runtime isn't in this build.")
            return nil
        }
        context.name = "Yomu modules"
        context.exceptionHandler = { _, exception in
            let text = exception?.toString() ?? "unknown"
            AppLogger.plugin.error("JavaScript extension error: \(text, privacy: .public)")
        }
        if let native = makeNative(in: context) {
            context.setObject(native, forKeyedSubscript: "__yomu" as NSString)
        } else {
            AppLogger.plugin.error("The JavaScript extension runtime's native bridge couldn't be made.")
        }
        context.evaluateScript(source, withSourceURL: script)
        // The exception handler has logged whatever went wrong while the runtime loaded; a
        // leftover exception would otherwise read as every later call having thrown.
        context.exception = nil
        self.context = context
        return context
    }

    /// Calls `YomuModules.<name>(arguments)` on the runtime's thread.
    private func callBack(_ name: String, _ arguments: [any Sendable]) {
        enqueue { [unowned self] in
            _ = self.context?.objectForKeyedSubscript("YomuModules")?.invokeMethod(name, withArguments: arguments.map { $0 as Any })
        }
    }

    // MARK: - Natives (see ModuleRuntime/src/native.js)

    private func makeNative(in context: JSContext) -> JSValue? {
        let request: @convention(block) (Int, String) -> Void = { [unowned self] id, json in self.request(id, json) }
        let body: @convention(block) (Int) -> String? = { [unowned self] id in
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.bodies.last { $0.id == id }?.data.base64EncodedString()
        }
        let timer: @convention(block) (Int, Double) -> Void = { [unowned self] id, milliseconds in
            DispatchQueue.global().asyncAfter(deadline: .now() + max(0, milliseconds) / 1000) {
                self.callBack("fire", [id])
            }
        }
        let log: @convention(block) (String, String) -> Void = { level, text in
            let message = AppLogMessage.withoutAddresses(String(text.prefix(2000)))
            if level == "error" {
                AppLogger.plugin.error("Module: \(message, privacy: .public)")
            } else {
                AppLogger.plugin.debug("Module: \(message, privacy: .public)")
            }
        }
        let read: @convention(block) (String) -> String? = { [unowned self] path in
            guard let file = self.file(path) else { return nil }
            return try? String(contentsOf: file, encoding: .utf8)
        }
        let write: @convention(block) (String, String) -> Void = { [unowned self] path, text in
            guard let file = self.file(path) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: file, options: .atomic)
        }
        let remove: @convention(block) (String) -> Void = { [unowned self] path in
            guard let file = self.file(path) else { return }
            try? FileManager.default.removeItem(at: file)
        }
        let list: @convention(block) (String) -> String = { [unowned self] path in
            guard let folder = self.file(path),
                  let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path),
                  let data = try? JSONSerialization.data(withJSONObject: names) else { return "[]" }
            return String(bytes: data, encoding: .utf8) ?? "[]"
        }
        let decode: @convention(block) (String, String) -> String? = { base64, label in
            guard let data = Data(base64Encoded: base64), let encoding = Self.encoding(label) else { return nil }
            return String(data: data, encoding: encoding)
        }
        let done: @convention(block) (Int, String) -> Void = { [unowned self] id, json in self.finish(id, Data(json.utf8)) }
        guard let native = JSValue(newObjectIn: context) else { return nil }
        let functions: [(String, AnyObject)] = [
            ("request", unsafeBitCast(request, to: AnyObject.self)),
            ("body", unsafeBitCast(body, to: AnyObject.self)),
            ("timer", unsafeBitCast(timer, to: AnyObject.self)),
            ("log", unsafeBitCast(log, to: AnyObject.self)),
            ("read", unsafeBitCast(read, to: AnyObject.self)),
            ("write", unsafeBitCast(write, to: AnyObject.self)),
            ("remove", unsafeBitCast(remove, to: AnyObject.self)),
            ("list", unsafeBitCast(list, to: AnyObject.self)),
            ("decode", unsafeBitCast(decode, to: AnyObject.self)),
            ("done", unsafeBitCast(done, to: AnyObject.self))
        ]
        for (name, function) in functions {
            native.setObject(function, forKeyedSubscript: name as NSString)
        }
        return native
    }

    /// A path inside the runtime's folder; nil for one that leaves it.
    private func file(_ relative: String) -> URL? {
        let file = folder.appendingPathComponent(relative).standardizedFileURL
        return file.path.hasPrefix(folder.standardizedFileURL.path) ? file : nil
    }

    private static func encoding(_ label: String) -> String.Encoding? {
        let name = label.trimmingCharacters(in: .whitespaces) as CFString
        let cfEncoding = CFStringConvertIANACharSetNameToEncoding(name)
        guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    // MARK: - HTTP

    private nonisolated struct RequestOptions: Decodable {
        let url: String
        let method: String?
        let headers: [String: String]?
        let body: String?
        let bodyBase64: String?
        let followRedirects: Bool?
        let timeout: Double?
        let encoding: String?
    }

    /// Stops at a redirect and returns it. The completion handler form: the compiler crashes building the
    /// Objective-C thunk of the async one.
    nonisolated private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private func request(_ id: Int, _ json: String) {
        Task { [session] in
            let answer: [String: Any]
            do {
                let options = try JSONDecoder().decode(RequestOptions.self, from: Data(json.utf8))
                guard let url = URL(string: options.url) ?? URL(string: options.url.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else {
                    throw URLError(.badURL)
                }
                var request = URLRequest(url: url)
                request.httpMethod = (options.method ?? "GET").uppercased()
                request.timeoutInterval = options.timeout ?? 60
                for (name, value) in options.headers ?? [:] where name.lowercased() != "accept-encoding" {
                    request.setValue(value, forHTTPHeaderField: name)
                }
                if let base64 = options.bodyBase64 {
                    request.httpBody = Data(base64Encoded: base64)
                } else if let body = options.body {
                    request.httpBody = Data(body.utf8)
                }
                let delegate = options.followRedirects == false ? NoRedirects() : nil
                let (data, response) = try await session.data(for: request, delegate: delegate)
                let http = response as? HTTPURLResponse
                let status = http?.statusCode ?? 200
                var headers: [[String]] = []
                for (name, value) in http?.allHeaderFields ?? [:] {
                    headers.append(["\(name)".lowercased(), "\(value)"])
                }
                let text = Self.text(data, label: options.encoding ?? http?.textEncodingName)
                let server = (http?.value(forHTTPHeaderField: "Server") ?? "").lowercased()
                let challenge = (status == 403 || status == 503) && server.contains("cloudflare")
                    && (text.contains("Just a moment") || text.contains("cf-chl") || text.contains("challenge-platform"))
                answer = [
                    "id": id,
                    "status": status,
                    "statusText": HTTPURLResponse.localizedString(forStatusCode: status),
                    "url": response.url?.absoluteString ?? options.url,
                    "headers": headers,
                    "text": text,
                    "redirected": response.url != nil && response.url != url,
                    "cloudflare": challenge
                ]
                self.remember(id, data)
            } catch {
                answer = ["error": error.localizedDescription]
            }
            let json = (try? JSONSerialization.data(withJSONObject: answer)).flatMap { String(bytes: $0, encoding: .utf8) }
                ?? #"{"error":"The response couldn't be read."}"#
            self.callBack("settle", [id, json])
        }
    }

    /// Keeps the last responses' bytes, for modules that read a body as bytes.
    private func remember(_ id: Int, _ data: Data) {
        lock.lock()
        bodies.append((id, data))
        if bodies.count > Self.bodyCacheLimit { bodies.removeFirst() }
        lock.unlock()
    }

    private static func text(_ data: Data, label: String?) -> String {
        if let label, let encoding = encoding(label), let text = String(data: data, encoding: encoding) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        // A page with a few broken bytes still reads, with replacement characters for them.
        return String(decoding: data, as: UTF8.self) // swiftlint:disable:this optional_data_string_conversion
    }
}
