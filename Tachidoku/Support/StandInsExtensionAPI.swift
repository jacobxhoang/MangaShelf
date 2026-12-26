//
//  StandInsExtensionAPI.swift
//  Tachidoku
//
//  The extension libraries' own surface: the requests and parsing helpers Mihon extensions are
//  written against, the HttpSource/ParsedHttpSource base classes, the closeable and RxJava 1
//  pieces old sources still use, and the hand-off between an extension's answers and the app.
//

import Foundation
import CryptoKit

/// A function object for a direct SMangaUpdate constructor, so reading its callback still works.
final class DirectFunction {
    let result: UInt32

    init(result: UInt32) {
        self.result = result
    }
}

/// What one source object keeps between calls: its client, its headers and its network helper.
final class ExtensionSourceState {
    var network: UInt32 = 0
    var client: UInt32 = 0
    var headers: UInt32 = 0
}

extension VirtualMachine {
    func sourceState(_ handle: UInt32) -> ExtensionSourceState {
        if let state = hostState[handle] as? ExtensionSourceState { return state }
        let state = ExtensionSourceState()
        hostState[handle] = state
        return state
    }

    func installExtensionAPIs() {
        installRequestHelpers()
        installJsoupHelpers()
        installCloseableHelpers()
        installExtensionSourceBase()
        installParsedExtensionSourceBase()
        installRxJava1Helpers()
        installAnimeSourceAPIs()
        installPreferenceStandIns()

        register("kotlin.jvm.functions.Function1.invoke(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            if let direct = vm.payload(at: vm.handle(args, 0), as: DirectFunction.self) {
                return .object(direct.result)
            }
            return try vm.callLambda(vm.handle(args, 0), [.object(vm.handle(args, 1))])
        }

        // The CancellableContinuation interface methods, as the inline suspend helpers call them.
        for owner in ["kotlinx.coroutines.CancellableContinuation"] {
            register("\(owner).invokeOnCancellation(Lkotlin/jvm/functions/Function1;)V") { _, _ in .void }
            register("\(owner).isCancelled()Z") { vm, args in
                .int((try? vm.continuation(args, 0, "isCancelled"))?.cancelled == true ? 1 : 0)
            }
            register("\(owner).isActive()Z") { vm, args in
                .int((try? vm.continuation(args, 0, "isActive"))?.cancelled == true ? 0 : 1)
            }
            register("\(owner).resume(Ljava/lang/Object;Lkotlin/jvm/functions/Function3;)V") { vm, args in
                try vm.continuation(args, 0, "resume").result = vm.handle(args, 1)
                return .void
            }
            register("\(owner).resumeWith(Ljava/lang/Object;)V") { vm, args in
                let continuation = try vm.continuation(args, 0, "resumeWith")
                let value = vm.handle(args, 1)
                if let failure = vm.payload(at: value, as: NativeFailure.self) {
                    continuation.failure = failure.throwable
                } else {
                    continuation.result = value
                }
                return .void
            }
            register("\(owner).resumeWithException(Ljava/lang/Throwable;)V") { vm, args in
                let continuation = try vm.continuation(args, 0, "resumeWithException")
                continuation.failure = vm.handle(args, 1)
                return .void
            }
        }
    }

    // MARK: - Shared helpers

    /// Calls a method on an extension object when it has one: the extension's own code first,
    /// then the library class's stand-in.
    func extensionCall(
        _ source: UInt32,
        _ name: String,
        _ descriptor: String,
        _ arguments: [RuntimeValue] = []
    ) -> RuntimeValue? {
        guard responds(to: name, descriptor: descriptor, on: source) else { return nil }
        return try? call(method: name, descriptor: descriptor, on: source, arguments: arguments).value
    }

    func extensionString(_ source: UInt32, _ name: String, _ descriptor: String) -> String? {
        guard case .object(let handle)? = extensionCall(source, name, descriptor) else { return nil }
        return string(at: handle)
    }

    /// Runs an OkHttp call for a source: its own client when it has one (KeiSource configures
    /// interceptors, headers and cookies there), and a network client otherwise.
    func executeSourceRequest(_ source: UInt32, request: UInt32) throws -> UInt32 {
        let client = try sourceClient(source)
        guard case .object(let callHandle) = try call(
            method: "newCall",
            descriptor: "(Lokhttp3/Request;)Lokhttp3/Call;",
            on: client,
            arguments: [.object(request)]
        ).value else {
            throw InterpreterError.malformed("source client made no call")
        }
        guard case .object(let response) = try call(
            method: "execute",
            descriptor: "()Lokhttp3/Response;",
            on: callHandle
        ).value else {
            throw InterpreterError.malformed("source call returned no response")
        }
        return response
    }

    func sourceClient(_ source: UInt32) throws -> UInt32 {
        if case .object(let handle)? = try? call(
            method: "getClient",
            descriptor: "()Lokhttp3/OkHttpClient;",
            on: source
        ).value, handle != 0 {
            return handle
        }
        let state = sourceState(source)
        if state.client != 0 { return state.client }
        let client = allocateForeign("okhttp3.OkHttpClient", NativeClient())
        state.client = client
        return client
    }

    func sourceNetwork(_ source: UInt32) -> UInt32 {
        let state = sourceState(source)
        if state.network != 0 { return state.network }
        let network = allocateForeign("eu.kanade.tachiyomi.network.NetworkHelper", NSNull())
        state.network = network
        return network
    }

    func sourceHeaders(_ source: UInt32) -> UInt32 {
        let state = sourceState(source)
        if state.headers != 0 { return state.headers }
        if let builder = try? call(
            method: "headersBuilder",
            descriptor: "()Lokhttp3/Headers$Builder;",
            on: source
        ), case .object(let builderHandle) = builder.value,
           let built = try? call(
               method: "build",
               descriptor: "()Lokhttp3/Headers;",
               on: builderHandle
           ), case .object(let headers) = built.value,
           headers != 0 {
            state.headers = headers
            return headers
        }
        let headers = allocateForeign("okhttp3.Headers", NativeHeaders())
        state.headers = headers
        return headers
    }

    func sourceBaseUrl(_ source: UInt32) -> String {
        extensionString(source, "getBaseUrl", "()Ljava/lang/String;") ?? ""
    }

    /// A path an extension keeps on its title or chapter, made whole: a page address that is
    /// already complete stays as it is, and a path joins the source's base the way Mihon joins it.
    func sourceURL(_ source: UInt32, path: String) -> String {
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            return path
        }
        return sourceBaseUrl(source) + path
    }

    /// A full address without its scheme and host, as HttpSource keeps a title's or chapter's url.
    func urlWithoutDomain(_ text: String) -> String {
        guard let url = URL(string: text), let host = url.host, !host.isEmpty else { return text }
        var components = URLComponents()
        components.path = url.path
        components.query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.query
        components.fragment = url.fragment
        let path = components.path
        var result = path.isEmpty ? "/" : path
        if let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery {
            result += "?" + query
        }
        if let fragment = url.fragment { result += "#" + fragment }
        return result
    }

    /// The id an HttpSource gives itself when it does not override `id`: the first 63 bits of the
    /// MD5 of `"<name>/<lang>/<versionId>"`, as the extension libraries generate it.
    func generateSourceId(name: String, lang: String, versionId: Int) -> Int64 {
        let digest = Array(Insecure.MD5.hash(data: Data("\(name.lowercased())/\(lang)/\(versionId)".utf8)))
        var value: Int64 = 0
        for byte in digest.prefix(8) {
            value = (value << 8) | Int64(byte)
        }
        return value & Int64.max
    }

    func defaultSourceId(_ source: UInt32) -> Int64 {
        let name = extensionString(source, "getName", "()Ljava/lang/String;") ?? ""
        let lang = extensionString(source, "getLang", "()Ljava/lang/String;") ?? ""
        var versionId = 1
        if let outcome = try? call(method: "getVersionId", descriptor: "()I", on: source),
           case .int(let value) = outcome.value {
            versionId = Int(value)
        }
        return generateSourceId(name: name, lang: lang, versionId: versionId)
    }

    func installSourceIdentityDefaults(on owner: String) {
        register("\(owner).getVersionId()I") { _, _ in .int(1) }
        register("\(owner).getId()J") { vm, args in
            .long(vm.defaultSourceId(vm.handle(args, 0)))
        }
        register("\(owner).generateId(Ljava/lang/String;Ljava/lang/String;I)J") { vm, args in
            .long(vm.generateSourceId(
                name: vm.text(args, 1),
                lang: vm.text(args, 2),
                versionId: Int(vm.int(args, 3))
            ))
        }
    }

    /// Runs an OkHttp call and returns the response, throwing when the server refused it.
    func executeClientCall(_ client: UInt32, request: UInt32) throws -> UInt32 {
        guard case .object(let callHandle) = try call(
            method: "newCall",
            descriptor: "(Lokhttp3/Request;)Lokhttp3/Call;",
            on: client,
            arguments: [.object(request)]
        ).value, callHandle != 0 else {
            throw InterpreterError.malformed("the client made no call")
        }
        guard case .object(let response) = try call(
            method: "execute",
            descriptor: "()Lokhttp3/Response;",
            on: callHandle
        ).value, response != 0 else {
            throw InterpreterError.malformed("the call returned no response")
        }
        if let payload = payload(at: response, as: NativeResponse.self), !(200..<300).contains(payload.code) {
            let code = payload.code
            closeResponse(response)
            throw InterpreterError.javaException("HttpException: HTTP \(code)")
        }
        return response
    }

    func makeExtensionRequest(
        source: UInt32,
        url: String,
        method: String = "GET",
        body: Data? = nil,
        contentType: String? = nil
    ) -> UInt32 {
        guard let parsed = NativeHttpUrl(url) else {
            return allocateForeign("okhttp3.Request", NativeRequest())
        }
        let request = NativeRequest(url: parsed)
        request.method = method
        if let headers = payload(at: sourceHeaders(source), as: NativeHeaders.self) {
            request.headers.entries = headers.entries
        }
        request.body = body
        request.contentType = contentType
        return allocateForeign("okhttp3.Request", request)
    }

    /// Resolves an SMangaUpdate's manga and chapters, running the callbacks a tachiyomix 1.7
    /// update handed back when it was made with them.
    func resolveMangaUpdate(_ handle: UInt32) throws -> (manga: UInt32, chapters: UInt32)? {
        guard let update = payload(at: handle, as: NativeMangaUpdate.self) else { return nil }
        var manga = update.manga
        var chapters = update.chapters
        if update.mangaThunk != 0 {
            if let value = try? callLambda(update.mangaThunk, [.object(0)]) {
                manga = runtimeHandle(value)
            } else if let value = try? call(
                method: "invoke",
                descriptor: "(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: update.mangaThunk,
                arguments: [.object(0)]
            ).value {
                manga = runtimeHandle(value)
            }
        }
        if update.chaptersThunk != 0 {
            if let value = try? callLambda(update.chaptersThunk, [.object(0)]) {
                chapters = runtimeHandle(value)
            } else if let value = try? call(
                method: "invoke",
                descriptor: "(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: update.chaptersThunk,
                arguments: [.object(0)]
            ).value {
                chapters = runtimeHandle(value)
            }
        }
        return (manga, chapters)
    }

    func responseDocument(_ responseHandle: UInt32, html: String? = nil) throws -> UInt32 {
        guard let response = payload(at: responseHandle, as: NativeResponse.self) else {
            return documentHandle(HtmlParser.parse(html ?? ""), baseUri: "")
        }
        let text = html ?? String(decoding: response.body, as: UTF8.self)
        let request = payload(at: response.request, as: NativeRequest.self)
        return documentHandle(HtmlParser.parse(text), baseUri: request?.url.string ?? "")
    }

    func makeMangasPage(_ mangas: [UInt32], hasNextPage: Bool) -> UInt32 {
        allocateForeign(
            "eu.kanade.tachiyomi.source.model.MangasPage",
            NativeMangasPage(mangas: listHandle(mangas), hasNextPage: hasNextPage)
        )
    }

    // MARK: - Requests.kt

    private func installRequestHelpers() {
        let owner = "eu.kanade.tachiyomi.network.RequestsKt"

        func build(
            method: String,
            urlHandle: UInt32,
            headersHandle: UInt32,
            bodyHandle: UInt32 = 0,
            cacheHandle: UInt32 = 0
        ) -> RuntimeValue {
            let url: NativeHttpUrl
            if let existing = payload(at: urlHandle, as: NativeHttpUrl.self) {
                url = NativeHttpUrl(
                    scheme: existing.scheme,
                    host: existing.host,
                    port: existing.port,
                    segments: existing.segments,
                    query: existing.query,
                    fragment: existing.fragment
                )
            } else if let text = string(at: urlHandle), let parsed = NativeHttpUrl(text) {
                url = parsed
            } else {
                url = NativeHttpUrl(scheme: "https", host: "")
            }
            let request = NativeRequest(url: url)
            request.method = method
            if let headers = payload(at: headersHandle, as: NativeHeaders.self) {
                request.headers.entries = headers.entries
            }
            if bodyHandle != 0, let body = requestBodyPieces(bodyHandle) {
                request.body = body.data
                request.contentType = body.contentType
            }
            return .object(allocateForeign("okhttp3.Request", request))
        }

        for (method, hasBody) in [("GET", false), ("POST", true), ("PUT", true), ("DELETE", true)] {
            let fullString = "(Ljava/lang/String;Lokhttp3/Headers;" + (hasBody ? "Lokhttp3/RequestBody;" : "") + "Lokhttp3/CacheControl;)Lokhttp3/Request;"
            let fullUrl = "(Lokhttp3/HttpUrl;Lokhttp3/Headers;" + (hasBody ? "Lokhttp3/RequestBody;" : "") + "Lokhttp3/CacheControl;)Lokhttp3/Request;"
            let maskString = "(Ljava/lang/String;Lokhttp3/Headers;" + (hasBody ? "Lokhttp3/RequestBody;" : "") + "Lokhttp3/CacheControl;ILjava/lang/Object;)Lokhttp3/Request;"
            let maskUrl = "(Lokhttp3/HttpUrl;Lokhttp3/Headers;" + (hasBody ? "Lokhttp3/RequestBody;" : "") + "Lokhttp3/CacheControl;ILjava/lang/Object;)Lokhttp3/Request;"
            let headersIndex = 1
            let bodyIndex = hasBody ? 2 : 0
            let cacheIndex = hasBody ? 3 : 2
            register("\(owner).\(method)\(fullString)") { vm, args in
                build(
                    method: method,
                    urlHandle: vm.handle(args, 0),
                    headersHandle: vm.handle(args, headersIndex),
                    bodyHandle: hasBody ? vm.handle(args, bodyIndex) : 0,
                    cacheHandle: vm.handle(args, cacheIndex)
                )
            }
            register("\(owner).\(method)\(fullUrl)") { vm, args in
                build(
                    method: method,
                    urlHandle: vm.handle(args, 0),
                    headersHandle: vm.handle(args, headersIndex),
                    bodyHandle: hasBody ? vm.handle(args, bodyIndex) : 0,
                    cacheHandle: vm.handle(args, cacheIndex)
                )
            }
            register("\(owner).\(method)$default\(maskString)") { vm, args in
                build(
                    method: method,
                    urlHandle: vm.handle(args, 0),
                    headersHandle: vm.handle(args, headersIndex),
                    bodyHandle: hasBody ? vm.handle(args, bodyIndex) : 0,
                    cacheHandle: vm.handle(args, cacheIndex)
                )
            }
            register("\(owner).\(method)$default\(maskUrl)") { vm, args in
                build(
                    method: method,
                    urlHandle: vm.handle(args, 0),
                    headersHandle: vm.handle(args, headersIndex),
                    bodyHandle: hasBody ? vm.handle(args, bodyIndex) : 0,
                    cacheHandle: vm.handle(args, cacheIndex)
                )
            }
        }

        // The suspend request helpers Aniyomi's extensions-lib 16 adds to the same class:
        // client.get(url), client.post(url, body), and their siblings.
        func request(
            _ vm: VirtualMachine,
            method: String,
            urlHandle: UInt32,
            headersHandle: UInt32,
            bodyHandle: UInt32
        ) -> UInt32 {
            let url: NativeHttpUrl
            if let existing = vm.payload(at: urlHandle, as: NativeHttpUrl.self) {
                url = NativeHttpUrl(
                    scheme: existing.scheme,
                    host: existing.host,
                    port: existing.port,
                    segments: existing.segments,
                    query: existing.query,
                    fragment: existing.fragment
                )
            } else if let text = vm.string(at: urlHandle), let parsed = NativeHttpUrl(text) {
                url = parsed
            } else {
                url = NativeHttpUrl(scheme: "https", host: "")
            }
            let payload = NativeRequest(url: url)
            payload.method = method
            if let headers = vm.payload(at: headersHandle, as: NativeHeaders.self) {
                payload.headers.entries = headers.entries
            }
            if bodyHandle != 0, let body = vm.requestBodyPieces(bodyHandle) {
                payload.body = body.data
                payload.contentType = body.contentType
            }
            return vm.allocateForeign("okhttp3.Request", payload)
        }

        for (method, hasBody) in [("get", false), ("post", true), ("put", true), ("delete", true)] {
            let body = hasBody ? "Lokhttp3/RequestBody;" : ""
            let prefix = "(Lokhttp3/OkHttpClient;"
            for (urlType, urlLabel) in [("Ljava/lang/String;", "string"), ("Lokhttp3/HttpUrl;", "url")] {
                let full = "\(prefix)\(urlType)Lokhttp3/Headers;\(body)Lokhttp3/CacheControl;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;"
                let defaults = "\(prefix)\(urlType)Lokhttp3/Headers;\(body)Lokhttp3/CacheControl;Lkotlin/coroutines/Continuation;ILjava/lang/Object;)Ljava/lang/Object;"
                let handler: Native = { vm, args in
                    let client = vm.handle(args, 0)
                    let urlHandle = vm.handle(args, 1)
                    let headersHandle = vm.handle(args, 2)
                    let bodyHandle = hasBody ? vm.handle(args, 3) : 0
                    let built = request(
                        vm,
                        method: method.uppercased(),
                        urlHandle: urlHandle,
                        headersHandle: headersHandle,
                        bodyHandle: bodyHandle
                    )
                    return .object(try vm.executeClientCall(client, request: built))
                }
                register("\(owner).\(method)\(full)") { vm, args in
                    try handler(vm, args)
                }
                register("\(owner).\(method)$default\(defaults)") { vm, args in
                    try handler(vm, args)
                }
                _ = urlLabel
            }
        }

        register("eu.kanade.tachiyomi.network.NetworkHelper.getDefaultUserAgentProvider()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(browserUserAgent))
        }
        register("eu.kanade.tachiyomi.network.NetworkHelper.defaultUserAgentProvider()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(browserUserAgent))
        }
        register("eu.kanade.tachiyomi.network.NetworkHelper.getCloudflareClient()Lokhttp3/OkHttpClient;") { vm, _ in
            .object(vm.allocateForeign("okhttp3.OkHttpClient", NativeClient()))
        }
    }

    // MARK: - Jsoup helpers and closeable use

    private func installJsoupHelpers() {
        func parseResponse(_ vm: VirtualMachine, _ args: [UInt32], htmlIndex: Int?) throws -> RuntimeValue {
            let response = vm.handle(args, 0)
            var html: String?
            if let htmlIndex, htmlIndex < args.count {
                let handle = vm.handle(args, htmlIndex)
                if handle != 0 {
                    html = vm.string(at: handle) ?? ""
                }
            }
            return .object(try vm.responseDocument(response, html: html))
        }

        let util = "eu.kanade.tachiyomi.util.JsoupExtensionsKt"
        register("\(util).asJsoup(Lokhttp3/Response;Ljava/lang/String;)Lorg/jsoup/nodes/Document;") { vm, args in
            try parseResponse(vm, args, htmlIndex: 1)
        }
        register("\(util).asJsoup$default(Lokhttp3/Response;Ljava/lang/String;ILjava/lang/Object;)Lorg/jsoup/nodes/Document;") { vm, args in
            let masked = vm.int(args, 2) & 2 != 0
            return try parseResponse(vm, args, htmlIndex: masked ? nil : 1)
        }
        register("\(util).selectText(Lorg/jsoup/nodes/Element;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let selected = try vm.extensionCall(
                vm.handle(args, 0),
                "selectFirst",
                "(Ljava/lang/String;)Lorg/jsoup/nodes/Element;",
                [.object(vm.handle(args, 1))]
            ) else { return .object(0) }
            if case .object(let handle) = selected, handle != 0,
               let text = try vm.extensionCall(handle, "text", "()Ljava/lang/String;"),
               case .object(let textHandle) = text,
               vm.handle(args, 2) == 0 || !(vm.string(at: textHandle) ?? "").isEmpty {
                return .object(textHandle)
            }
            return .object(vm.handle(args, 2))
        }
        register("\(util).attrOrText(Lorg/jsoup/nodes/Element;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let element = vm.handle(args, 0)
            let css = vm.text(args, 1)
            if css == "text", let text = try vm.extensionCall(element, "text", "()Ljava/lang/String;") {
                return text
            }
            if let attr = try vm.extensionCall(element, "attr", "(Ljava/lang/String;)Ljava/lang/String;", [.object(vm.stringHandle(css))]) {
                return attr
            }
            return .object(vm.stringHandle(""))
        }
        let kei = "keiyoushi.utils.JsoupKt"
        register("\(kei).asJsoup(Lokhttp3/Response;)Lorg/jsoup/nodes/Document;") { vm, args in
            try parseResponse(vm, args, htmlIndex: nil)
        }
    }

    private func installCloseableHelpers() {
        for (owner, descriptor) in [
            ("kotlin.io.CloseableKt", "Ljava/io/Closeable;"),
            ("kotlin.AutoCloseableKt", "Ljava/lang/AutoCloseable;"),
        ] {
            register("\(owner).use(\(descriptor)Lkotlin/jvm/functions/Function1;)Ljava/lang/Object;") { vm, args in
                let resource = vm.handle(args, 0)
                var outcome: RuntimeValue = .object(0)
                var failure: Error?
                do {
                    outcome = try vm.callLambda(vm.handle(args, 1), [.object(resource)])
                } catch {
                    failure = error
                }
                if resource != 0 {
                    _ = try? vm.call(method: "close", descriptor: "()V", on: resource)
                }
                if let failure { throw failure }
                return outcome
            }
        }
    }

    // MARK: - HttpSource and ParsedHttpSource

    private func installExtensionSourceBase() {
        let owner = "eu.kanade.tachiyomi.source.online.HttpSource"
        installSourceIdentityDefaults(on: owner)

        register("\(owner).getNetwork()Leu/kanade/tachiyomi/network/NetworkHelper;") { vm, args in
            .object(vm.sourceNetwork(vm.handle(args, 0)))
        }
        register("\(owner).getClient()Lokhttp3/OkHttpClient;") { vm, args in
            let source = vm.handle(args, 0)
            let state = vm.sourceState(source)
            if state.client != 0 { return .object(state.client) }
            let network = vm.sourceNetwork(source)
            if let outcome = try? vm.call(
                method: "getClient",
                descriptor: "()Lokhttp3/OkHttpClient;",
                on: network
            ), case .object(let client) = outcome.value, client != 0 {
                state.client = client
                return .object(client)
            }
            let client = vm.allocateForeign("okhttp3.OkHttpClient", NativeClient())
            state.client = client
            return .object(client)
        }
        register("\(owner).getHeaders()Lokhttp3/Headers;") { vm, args in
            .object(vm.sourceHeaders(vm.handle(args, 0)))
        }
        register("\(owner).headersBuilder()Lokhttp3/Headers$Builder;") { vm, _ in
            let headers = NativeHeaders()
            headers.entries.append(("User-Agent", browserUserAgent))
            return .object(vm.allocateForeign("okhttp3.Headers$Builder", headers))
        }
        register("\(owner).getHomeUrl()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.sourceBaseUrl(vm.handle(args, 0))))
        }
        register("\(owner).getFilterList()Leu/kanade/tachiyomi/source/model/FilterList;") { vm, _ in
            .object(vm.allocateForeign("eu.kanade.tachiyomi.source.model.FilterList", NativeList([])))
        }
        register("\(owner).prepareNewChapter(Leu/kanade/tachiyomi/source/model/SChapter;Leu/kanade/tachiyomi/source/model/SManga;)V") { _, _ in .void }
        register("\(owner).setUrlWithoutDomain(Leu/kanade/tachiyomi/source/model/SChapter;Ljava/lang/String;)V") { vm, args in
            let chapter = try vm.chapter(args, 1, "HttpSource.setUrlWithoutDomain")
            chapter.url = vm.stringHandle(vm.urlWithoutDomain(vm.text(args, 2)))
            return .void
        }
        register("\(owner).setUrlWithoutDomain(Leu/kanade/tachiyomi/source/model/SManga;Ljava/lang/String;)V") { vm, args in
            let manga = try vm.manga(args, 1, "HttpSource.setUrlWithoutDomain")
            manga.url = vm.stringHandle(vm.urlWithoutDomain(vm.text(args, 2)))
            return .void
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            let name = vm.extensionString(source, "getName", "()Ljava/lang/String;") ?? ""
            let lang = vm.extensionString(source, "getLang", "()Ljava/lang/String;") ?? ""
            return .object(vm.stringHandle("\(name) (\(lang.uppercased()))"))
        }
        register("\(owner).getMangaDetails(Leu/kanade/tachiyomi/source/model/SManga;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let manga = vm.handle(args, 1)
            let outcome = try vm.call(
                method: "getMangaUpdate",
                descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(manga), .object(vm.listHandle([])), .int(1), .int(0), .object(0)]
            )
            if case .object(let updateHandle) = outcome.value,
               let parts = try vm.resolveMangaUpdate(updateHandle) {
                return .object(parts.manga)
            }
            return .object(manga)
        }
        register("\(owner).getChapterList(Leu/kanade/tachiyomi/source/model/SManga;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let manga = vm.handle(args, 1)
            let outcome = try vm.call(
                method: "getMangaUpdate",
                descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(manga), .object(vm.listHandle([])), .int(0), .int(1), .object(0)]
            )
            if case .object(let updateHandle) = outcome.value,
               let parts = try vm.resolveMangaUpdate(updateHandle) {
                return .object(parts.chapters)
            }
            return .object(vm.listHandle([]))
        }
        register("\(owner).getMangaUrl(Leu/kanade/tachiyomi/source/model/SManga;)Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            if let request = vm.extensionCall(source, "mangaDetailsRequest", "(Leu/kanade/tachiyomi/source/model/SManga;)Lokhttp3/Request;", [.object(vm.handle(args, 1))]),
               case .object(let requestHandle) = request,
               let payload = vm.payload(at: requestHandle, as: NativeRequest.self) {
                return .object(vm.stringHandle(payload.url.string))
            }
            let url = vm.payload(at: vm.handle(args, 1), as: NativeManga.self).flatMap { vm.string(at: $0.url) } ?? ""
            return .object(vm.stringHandle(vm.sourceURL(source, path: url)))
        }
        register("\(owner).getChapterUrl(Leu/kanade/tachiyomi/source/model/SChapter;)Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            if let request = vm.extensionCall(source, "pageListRequest", "(Leu/kanade/tachiyomi/source/model/SChapter;)Lokhttp3/Request;", [.object(vm.handle(args, 1))]),
               case .object(let requestHandle) = request,
               let payload = vm.payload(at: requestHandle, as: NativeRequest.self) {
                return .object(vm.stringHandle(payload.url.string))
            }
            let url = vm.payload(at: vm.handle(args, 1), as: NativeChapter.self).flatMap { vm.string(at: $0.url) } ?? ""
            return .object(vm.stringHandle(vm.sourceURL(source, path: url)))
        }

        register("\(owner).getPopularManga(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.int(args, 1)
            if let request = vm.extensionCall(source, "popularMangaRequest", "(I)Lokhttp3/Request;", [.int(page)]),
               case .object(let requestHandle) = request {
                let response = try vm.executeSourceRequest(source, request: requestHandle)
                defer { vm.closeResponse(response) }
                if let parsed = try vm.extensionCall(source, "popularMangaParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/MangasPage;", [.object(response)]) {
                    return parsed
                }
                throw InterpreterError.missingMethod("popularMangaParse(Response)")
            }
            return try vm.rxFetchPage(source, method: "fetchPopularManga", arguments: [.int(page)])
        }
        register("\(owner).getLatestUpdates(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.int(args, 1)
            if let request = vm.extensionCall(source, "latestUpdatesRequest", "(I)Lokhttp3/Request;", [.int(page)]),
               case .object(let requestHandle) = request {
                let response = try vm.executeSourceRequest(source, request: requestHandle)
                defer { vm.closeResponse(response) }
                if let parsed = try vm.extensionCall(source, "latestUpdatesParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/MangasPage;", [.object(response)]) {
                    return parsed
                }
                throw InterpreterError.missingMethod("latestUpdatesParse(Response)")
            }
            return try vm.rxFetchPage(source, method: "fetchLatestUpdates", arguments: [.int(page)])
        }
        register("\(owner).getSearchManga(ILjava/lang/String;Leu/kanade/tachiyomi/source/model/FilterList;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.int(args, 1)
            let query = vm.handle(args, 2)
            let filters = vm.handle(args, 3)
            if let request = vm.extensionCall(
                source,
                "searchMangaRequest",
                "(ILjava/lang/String;Leu/kanade/tachiyomi/source/model/FilterList;)Lokhttp3/Request;",
                [.int(page), .object(query), .object(filters)]
            ), case .object(let requestHandle) = request {
                let response = try vm.executeSourceRequest(source, request: requestHandle)
                defer { vm.closeResponse(response) }
                if let parsed = try vm.extensionCall(source, "searchMangaParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/MangasPage;", [.object(response)]) {
                    return parsed
                }
                throw InterpreterError.missingMethod("searchMangaParse(Response)")
            }
            return try vm.rxFetchPage(
                source,
                method: "fetchSearchManga",
                arguments: [.int(page), .object(query), .object(filters)]
            )
        }
        register("\(owner).getMangaUpdate(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let input = vm.handle(args, 1)
            let existing = vm.handle(args, 2)
            let fetchDetails = vm.int(args, 3) != 0
            let fetchChapters = vm.int(args, 4) != 0

            var details = input
            var chapters = existing
            if fetchDetails {
                if let request = vm.extensionCall(source, "mangaDetailsRequest", "(Leu/kanade/tachiyomi/source/model/SManga;)Lokhttp3/Request;", [.object(input)]),
                   case .object(let requestHandle) = request {
                    let response = try vm.executeSourceRequest(source, request: requestHandle)
                    defer { vm.closeResponse(response) }
                    if let parsed = try vm.extensionCall(source, "mangaDetailsParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/SManga;", [.object(response)]) {
                        details = vm.runtimeHandle(parsed)
                    } else {
                        throw InterpreterError.missingMethod("mangaDetailsParse(Response)")
                    }
                } else if let fetched = try vm.rxFetchOne(source, method: "fetchMangaDetails", arguments: [.object(input)]) {
                    details = vm.runtimeHandle(fetched)
                } else {
                    let url = vm.payload(at: input, as: NativeManga.self).flatMap { vm.string(at: $0.url) } ?? ""
                    let request = vm.makeExtensionRequest(source: source, url: vm.sourceURL(source, path: url))
                    let response = try vm.executeSourceRequest(source, request: request)
                    defer { vm.closeResponse(response) }
                    if let parsed = try vm.extensionCall(source, "mangaDetailsParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/SManga;", [.object(response)]) {
                        details = vm.runtimeHandle(parsed)
                    } else {
                        details = input
                    }
                }
            }
            if fetchChapters {
                if let request = vm.extensionCall(source, "chapterListRequest", "(Leu/kanade/tachiyomi/source/model/SManga;)Lokhttp3/Request;", [.object(input)]),
                   case .object(let requestHandle) = request {
                    let response = try vm.executeSourceRequest(source, request: requestHandle)
                    defer { vm.closeResponse(response) }
                    if let parsed = try vm.extensionCall(source, "chapterListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                        chapters = vm.runtimeHandle(parsed)
                    } else {
                        throw InterpreterError.missingMethod("chapterListParse(Response)")
                    }
                } else if let fetched = try vm.rxFetchOne(source, method: "fetchChapterList", arguments: [.object(input)]) {
                    chapters = vm.runtimeHandle(fetched)
                } else {
                    let url = vm.payload(at: input, as: NativeManga.self).flatMap { vm.string(at: $0.url) } ?? ""
                    let request = vm.makeExtensionRequest(source: source, url: vm.sourceURL(source, path: url))
                    let response = try vm.executeSourceRequest(source, request: request)
                    defer { vm.closeResponse(response) }
                    if let parsed = try vm.extensionCall(source, "chapterListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                        chapters = vm.runtimeHandle(parsed)
                    } else {
                        chapters = existing
                    }
                }
            }
            return .object(vm.allocateForeign(
                "eu.kanade.tachiyomi.source.model.SMangaUpdate",
                NativeMangaUpdate(manga: details, chapters: chapters)
            ))
        }
        register("\(owner).getPageList(Leu/kanade/tachiyomi/source/model/SChapter;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let chapter = vm.handle(args, 1)
            if let request = vm.extensionCall(source, "pageListRequest", "(Leu/kanade/tachiyomi/source/model/SChapter;)Lokhttp3/Request;", [.object(chapter)]),
               case .object(let requestHandle) = request {
                let response = try vm.executeSourceRequest(source, request: requestHandle)
                defer { vm.closeResponse(response) }
                if let parsed = try vm.extensionCall(source, "pageListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                    return parsed
                }
                throw InterpreterError.missingMethod("pageListParse(Response)")
            }
            if let fetched = try vm.rxFetchOne(source, method: "fetchPageList", arguments: [.object(chapter)]) {
                return fetched
            }
            var path = ""
            if let outcome = try? vm.call(
                method: "pageListUrl",
                descriptor: "(Leu/kanade/tachiyomi/source/model/SChapter;)Ljava/lang/String;",
                on: source,
                arguments: [.object(chapter)]
            ), case .object(let handle) = outcome.value, let text = vm.string(at: handle), !text.isEmpty {
                path = text
            } else {
                path = vm.payload(at: chapter, as: NativeChapter.self).flatMap { vm.string(at: $0.url) } ?? ""
            }
            let request = vm.makeExtensionRequest(source: source, url: vm.sourceURL(source, path: path))
            let response = try vm.executeSourceRequest(source, request: request)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "pageListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                return parsed
            }
            return .object(vm.listHandle([]))
        }
        register("\(owner).getImageUrl(Leu/kanade/tachiyomi/source/model/Page;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.handle(args, 1)
            if let fetched = try vm.rxFetchOne(source, method: "fetchImageUrl", arguments: [.object(page)]) {
                return fetched
            }
            if let request = vm.extensionCall(source, "imageUrlRequest", "(Leu/kanade/tachiyomi/source/model/Page;)Lokhttp3/Request;", [.object(page)]),
               case .object(let requestHandle) = request {
                let response = try vm.executeSourceRequest(source, request: requestHandle)
                defer { vm.closeResponse(response) }
                if let parsed = try vm.extensionCall(source, "imageUrlParse", "(Lokhttp3/Response;)Ljava/lang/String;", [.object(response)]) {
                    return parsed
                }
            }
            let payload = vm.payload(at: page, as: NativePage.self)
            let address = payload.flatMap { vm.string(at: $0.imageUrl) }
                ?? payload.flatMap { vm.string(at: $0.url) }
                ?? ""
            guard !address.isEmpty else { return .object(vm.stringHandle("")) }
            let request = vm.makeExtensionRequest(source: source, url: address)
            let response = try vm.executeSourceRequest(source, request: request)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "imageUrlParse", "(Lokhttp3/Response;)Ljava/lang/String;", [.object(response)]) {
                return parsed
            }
            return .object(vm.stringHandle(""))
        }
    }

    func closeResponse(_ response: UInt32) {
        _ = try? call(method: "close", descriptor: "()V", on: response)
    }

    private func installParsedExtensionSourceBase() {
        let owner = "eu.kanade.tachiyomi.source.online.ParsedHttpSource"

        func select(_ vm: VirtualMachine, document: UInt32, selector: String) -> [UInt32] {
            guard case .object(let elements)? = try? vm.call(
                method: "select",
                descriptor: "(Ljava/lang/String;)Lorg/jsoup/select/Elements;",
                on: document,
                arguments: [.object(vm.stringHandle(selector))]
            ).value else { return [] }
            return vm.elements(of: elements) ?? []
        }

        func hasNext(_ vm: VirtualMachine, source: UInt32, document: UInt32, selectorMethod: String) -> Bool {
            guard let selector = vm.extensionString(source, selectorMethod, "()Ljava/lang/String;"), !selector.isEmpty else {
                return false
            }
            guard case .object(let next)? = try? vm.call(
                method: "selectFirst",
                descriptor: "(Ljava/lang/String;)Lorg/jsoup/nodes/Element;",
                on: document,
                arguments: [.object(vm.stringHandle(selector))]
            ).value else { return false }
            return next != 0
        }

        func parseList(
            _ vm: VirtualMachine,
            _ source: UInt32,
            response: UInt32,
            selectorMethod: String,
            elementMethod: String
        ) throws -> RuntimeValue {
            let document = try vm.responseDocument(response)
            guard let selector = vm.extensionString(source, selectorMethod, "()Ljava/lang/String;") else {
                return .object(vm.makeMangasPage([], hasNextPage: false))
            }
            let elements = select(vm, document: document, selector: selector)
            var items: [UInt32] = []
            for element in elements {
                if let item = vm.extensionCall(source, elementMethod, "(Lorg/jsoup/nodes/Element;)Leu/kanade/tachiyomi/source/model/SManga;", [.object(element)]),
                   case .object(let handle) = item, handle != 0 {
                    items.append(handle)
                }
            }
            let next = hasNext(vm, source: source, document: document, selectorMethod: selectorMethod.replacingOccurrences(of: "Selector", with: "NextPageSelector"))
            return .object(vm.makeMangasPage(items, hasNextPage: next))
        }

        register("\(owner).popularMangaParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/MangasPage;") { vm, args in
            try parseList(
                vm, vm.handle(args, 0),
                response: vm.handle(args, 1),
                selectorMethod: "popularMangaSelector",
                elementMethod: "popularMangaFromElement"
            )
        }
        register("\(owner).latestUpdatesParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/MangasPage;") { vm, args in
            try parseList(
                vm, vm.handle(args, 0),
                response: vm.handle(args, 1),
                selectorMethod: "latestUpdatesSelector",
                elementMethod: "latestUpdatesFromElement"
            )
        }
        register("\(owner).searchMangaParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/MangasPage;") { vm, args in
            try parseList(
                vm, vm.handle(args, 0),
                response: vm.handle(args, 1),
                selectorMethod: "searchMangaSelector",
                elementMethod: "searchMangaFromElement"
            )
        }
        register("\(owner).mangaDetailsParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/source/model/SManga;") { vm, args in
            let source = vm.handle(args, 0)
            let document = try vm.responseDocument(vm.handle(args, 1))
            if let result = try vm.extensionCall(source, "mangaDetailsParse", "(Lorg/jsoup/nodes/Document;)Leu/kanade/tachiyomi/source/model/SManga;", [.object(document)]) {
                return result
            }
            throw InterpreterError.missingMethod("mangaDetailsParse(Document)")
        }
        register("\(owner).chapterListParse(Lokhttp3/Response;)Ljava/util/List;") { vm, args in
            let source = vm.handle(args, 0)
            let document = try vm.responseDocument(vm.handle(args, 1))
            guard let selector = vm.extensionString(source, "chapterListSelector", "()Ljava/lang/String;") else {
                return .object(vm.listHandle([]))
            }
            let elements = select(vm, document: document, selector: selector)
            var items: [UInt32] = []
            for element in elements {
                if let item = vm.extensionCall(source, "chapterFromElement", "(Lorg/jsoup/nodes/Element;)Leu/kanade/tachiyomi/source/model/SChapter;", [.object(element)]),
                   case .object(let handle) = item, handle != 0 {
                    items.append(handle)
                }
            }
            return .object(vm.listHandle(items))
        }
        register("\(owner).pageListParse(Lokhttp3/Response;)Ljava/util/List;") { vm, args in
            let source = vm.handle(args, 0)
            let document = try vm.responseDocument(vm.handle(args, 1))
            if let result = try vm.extensionCall(source, "pageListParse", "(Lorg/jsoup/nodes/Document;)Ljava/util/List;", [.object(document)]) {
                return result
            }
            let elements: [UInt32]
            if let selector = vm.extensionString(source, "pageListSelector", "()Ljava/lang/String;") {
                elements = select(vm, document: document, selector: selector)
            } else {
                elements = select(vm, document: document, selector: "img")
            }
            var pages: [UInt32] = []
            for (index, element) in elements.enumerated() {
                if vm.responds(to: "pageFromElement", descriptor: "(Lorg/jsoup/nodes/Element;)Leu/kanade/tachiyomi/source/model/Page;", on: source),
                   let created = vm.extensionCall(source, "pageFromElement", "(Lorg/jsoup/nodes/Element;)Leu/kanade/tachiyomi/source/model/Page;", [.object(element)]),
                   case .object(let handle) = created, handle != 0 {
                    pages.append(handle)
                    continue
                }
                let address = try vm.extensionCall(element, "attr", "(Ljava/lang/String;)Ljava/lang/String;", [.object(vm.stringHandle("src"))])
                let addressHandle: UInt32
                if case .object(let handle)? = address { addressHandle = handle } else { addressHandle = 0 }
                pages.append(vm.allocateForeign(
                    "eu.kanade.tachiyomi.source.model.Page",
                    NativePage(index: Int32(index), url: 0, imageUrl: addressHandle)
                ))
            }
            return .object(vm.listHandle(pages))
        }
        register("\(owner).imageUrlParse(Lokhttp3/Response;)Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            let document = try vm.responseDocument(vm.handle(args, 1))
            if let result = try vm.extensionCall(source, "imageUrlParse", "(Lorg/jsoup/nodes/Document;)Ljava/lang/String;", [.object(document)]) {
                return result
            }
            if let selector = vm.extensionString(source, "imageUrlSelector", "()Ljava/lang/String;"),
               let selected = try vm.extensionCall(document, "selectFirst", "(Ljava/lang/String;)Lorg/jsoup/nodes/Element;", [.object(vm.stringHandle(selector))]),
               case .object(let element) = selected {
                if let attr = try vm.extensionCall(element, "attr", "(Ljava/lang/String;)Ljava/lang/String;", [.object(vm.stringHandle("src"))]) {
                    return attr
                }
            }
            throw InterpreterError.missingMethod("imageUrlParse(Document)")
        }
    }

    // MARK: - RxJava 1 and old fetch methods

    private func installRxJava1Helpers() {
        let observable = "rx.Observable"
        let single = "rx.Single"
        let observableD = "Lrx/Observable;"
        let singleD = "Lrx/Single;"
        installRxSubscriberCollector()

        func streamHandle(_ owner: String, _ stream: NativeRxStream) -> RuntimeValue {
            .object(allocateForeign(owner, stream))
        }

        func methodCall(_ value: UInt32, _ descriptor: String) throws -> UInt32 {
            runtimeHandle(try callLambda(value, [.object(0)]))
        }

        register("eu.kanade.tachiyomi.network.OkHttpExtensionsKt.asObservable(Lokhttp3/Call;)Lrx/Observable;") { vm, args in
            let callHandle = vm.handle(args, 0)
            let stream = NativeRxStream { vm in
                guard let call = vm.payload(at: callHandle, as: NativeCall.self) else {
                    throw InterpreterError.nullReference("Call")
                }
                return [try vm.runCall(call)]
            }
            return streamHandle(observable, stream)
        }
        register("eu.kanade.tachiyomi.network.OkHttpExtensionsKt.asObservableSuccess(Lokhttp3/Call;)Lrx/Observable;") { vm, args in
            let callHandle = vm.handle(args, 0)
            let stream = NativeRxStream { vm in
                guard let call = vm.payload(at: callHandle, as: NativeCall.self) else {
                    throw InterpreterError.nullReference("Call")
                }
                let response = try vm.runCall(call)
                guard let payload = vm.payload(at: response, as: NativeResponse.self),
                      (200..<300).contains(payload.code) else {
                    let code = vm.payload(at: response, as: NativeResponse.self)?.code ?? 0
                    vm.closeResponse(response)
                    throw InterpreterError.javaException("HttpException: HTTP \(code)")
                }
                return [response]
            }
            return streamHandle(observable, stream)
        }

        for owner in [observable, "rx.Flowable"] {
            let ownerD = owner == observable ? observableD : "Lrx/Flowable;"
            register("\(owner).map(Lrx/functions/Func1;)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let mapper = vm.handle(args, 1)
                return streamHandle(owner, NativeRxStream { vm in
                    try stream.producer(vm).map { try vm.runtimeHandle(vm.callLambda(mapper, [.object($0)])) }
                })
            }
            register("\(owner).filter(Lrx/functions/Func1;)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let predicate = vm.handle(args, 1)
                return streamHandle(owner, NativeRxStream { vm in
                    try stream.producer(vm).filter {
                        vm.boolOf(try vm.runtimeHandle(vm.callLambda(predicate, [.object($0)])))
                    }
                })
            }
            register("\(owner).doOnNext(Lrx/functions/Action1;)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let action = vm.handle(args, 1)
                return streamHandle(owner, NativeRxStream { vm in
                    let values = try stream.producer(vm)
                    for value in values {
                        _ = try vm.callLambda(action, [.object(value)])
                    }
                    return values
                })
            }
            register("\(owner).subscribe(Lrx/functions/Action1;)Lrx/Subscription;") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let action = vm.handle(args, 1)
                _ = try stream.producer(vm).map { _ = try vm.callLambda(action, [.object($0)]) }
                return .object(vm.allocateForeign("rx.Subscription", NativeRxDisposable()))
            }
            register("\(owner).subscribe(Lrx/functions/Action1;Lrx/functions/Action1;)Lrx/Subscription;") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let onNext = vm.handle(args, 1)
                let onError = vm.handle(args, 2)
                do {
                    for value in try stream.producer(vm) {
                        _ = try vm.callLambda(onNext, [.object(value)])
                    }
                } catch {
                    _ = try vm.callLambda(onError, [.object(vm.rxThrowable(for: error))])
                }
                return .object(vm.allocateForeign("rx.Subscription", NativeRxDisposable()))
            }
            register("\(owner).subscribe(Lrx/functions/Action1;Lrx/functions/Action1;Lrx/functions/Action0;)Lrx/Subscription;") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let onNext = vm.handle(args, 1)
                let onError = vm.handle(args, 2)
                let onComplete = vm.handle(args, 3)
                do {
                    for value in try stream.producer(vm) {
                        _ = try vm.callLambda(onNext, [.object(value)])
                    }
                    _ = try vm.callLambda(onComplete, [])
                } catch {
                    _ = try vm.callLambda(onError, [.object(vm.rxThrowable(for: error))])
                }
                return .object(vm.allocateForeign("rx.Subscription", NativeRxDisposable()))
            }
            register("\(owner).subscribe(Lrx/Subscriber;)V") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let subscriber = vm.handle(args, 1)
                do {
                    for value in try stream.producer(vm) {
                        _ = try vm.call(method: "onNext", descriptor: "(Ljava/lang/Object;)V", on: subscriber, arguments: [.object(value)])
                    }
                    _ = try vm.call(method: "onCompleted", descriptor: "()V", on: subscriber)
                } catch {
                    let failure = vm.rxThrowable(for: error)
                    _ = try? vm.call(method: "onError", descriptor: "(Ljava/lang/Throwable;)V", on: subscriber, arguments: [.object(failure)])
                }
                return .void
            }
            register("\(owner).flatMap(Lrx/functions/Func1;)\(ownerD)") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                let mapper = vm.handle(args, 1)
                return streamHandle(owner, NativeRxStream { vm in
                    var out: [UInt32] = []
                    for value in try stream.producer(vm) {
                        let produced = try vm.runtimeHandle(vm.callLambda(mapper, [.object(value)]))
                        if let inner = try? vm.rxStream(produced) {
                            out.append(contentsOf: try inner.producer(vm))
                        } else if produced != 0 {
                            out.append(produced)
                        }
                    }
                    return out
                })
            }
        }
        register("rx.Observable.fromCallable(Ljava/util/concurrent/Callable;)Lrx/Observable;") { vm, args in
            let callable = vm.handle(args, 0)
            return streamHandle(observable, NativeRxStream { vm in
                [vm.runtimeHandle(try vm.callLambda(callable, []))]
            })
        }
        register("rx.Observable.just(Ljava/lang/Object;)Lrx/Observable;") { vm, args in
            let value = vm.handle(args, 0)
            return streamHandle(observable, NativeRxStream { _ in [value] })
        }
        register("rx.Observable.empty()Lrx/Observable;") { vm, _ in
            streamHandle(observable, NativeRxStream { _ in [] })
        }
        register("rx.Observable.error(Ljava/lang/Throwable;)Lrx/Observable;") { vm, args in
            let failure = vm.rxError(from: vm.handle(args, 0))
            return streamHandle(observable, NativeRxStream { _ in throw failure })
        }
        register("rx.Observable.defer(Lrx/functions/Func0;)Lrx/Observable;") { vm, args in
            let factory = vm.handle(args, 0)
            return streamHandle(observable, NativeRxStream { vm in
                let inner = vm.runtimeHandle(try vm.callLambda(factory, []))
                return try vm.rxStream(inner).producer(vm)
            })
        }
        func createObservable(_ vm: VirtualMachine, _ args: [UInt32]) throws -> RuntimeValue {
            let source = vm.handle(args, 0)
            return streamHandle(observable, NativeRxStream { vm in
                let collector = NativeRxSubscriberCollector()
                let subscriber = vm.allocateForeign("rx.Subscriber", collector)
                if let value = try? vm.call(
                    method: "call",
                    descriptor: "(Lrx/Subscriber;)V",
                    on: source,
                    arguments: [.object(subscriber)]
                ) {
                    _ = value
                } else {
                    _ = try vm.callLambda(source, [.object(subscriber)])
                }
                return collector.values
            })
        }
        for name in ["create", "unsafeCreate"] {
            register("rx.Observable.\(name)(Lrx/Observable$OnSubscribe;)Lrx/Observable;") { vm, args in
                try createObservable(vm, args)
            }
        }
        for name in ["io", "computation", "newThread", "immediate", "trampoline"] {
            register("rx.schedulers.Schedulers.\(name)()Lrx/Scheduler;") { vm, _ in
                .object(vm.allocateForeign("rx.Scheduler", NativeRxScheduler(name)))
            }
        }
        register("rx.android.schedulers.AndroidSchedulers.mainThread()Lrx/Scheduler;") { vm, _ in
            .object(vm.allocateForeign("rx.Scheduler", NativeRxScheduler("main")))
        }
        register("rx.Observable.onErrorResumeNext(Lrx/functions/Func1;)Lrx/Observable;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let mapper = vm.handle(args, 1)
            return streamHandle(observable, NativeRxStream { vm in
                do { return try stream.producer(vm) } catch {
                    let mapped = vm.runtimeHandle(try vm.callLambda(mapper, [.object(vm.rxThrowable(for: error))]))
                    if let inner = try? vm.rxStream(mapped) { return try inner.producer(vm) }
                    return mapped == 0 ? [] : [mapped]
                }
            })
        }
        register("rx.Observable.onErrorReturn(Lrx/functions/Func1;)Lrx/Observable;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let mapper = vm.handle(args, 1)
            return streamHandle(observable, NativeRxStream { vm in
                do { return try stream.producer(vm) } catch {
                    let mapped = vm.runtimeHandle(try vm.callLambda(mapper, [.object(vm.rxThrowable(for: error))]))
                    return mapped == 0 ? [] : [mapped]
                }
            })
        }
        register("rx.Observable.doOnSubscribe(Lrx/functions/Action1;)Lrx/Observable;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let action = vm.handle(args, 1)
            return streamHandle(observable, NativeRxStream { vm in
                if action != 0 {
                    let subscription = vm.allocateForeign("rx.Subscription", NativeRxDisposable())
                    _ = try vm.callLambda(action, [.object(subscription)])
                }
                return try stream.producer(vm)
            })
        }
        register("rx.Single.subscribeOn(Lrx/Scheduler;)Lrx/Single;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Single.observeOn(Lrx/Scheduler;)Lrx/Single;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Single.doOnSuccess(Lrx/functions/Action1;)Lrx/Single;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Single.doOnError(Lrx/functions/Action1;)Lrx/Single;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Observable.blockingFirst()Ljava/lang/Object;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            return .object(try stream.producer(vm).first ?? 0)
        }
        register("rx.Observable.toBlocking()Lrx/observers/BlockingFirstObserver;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Observable.subscribeOn(Lrx/Scheduler;)Lrx/Observable;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Observable.observeOn(Lrx/Scheduler;)Lrx/Observable;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Observable.doOnError(Lrx/functions/Action1;)Lrx/Observable;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let action = vm.handle(args, 1)
            return streamHandle(observable, NativeRxStream { vm in
                do { return try stream.producer(vm) } catch {
                    _ = try vm.callLambda(action, [.object(vm.rxThrowable(for: error))])
                    throw error
                }
            })
        }
        register("rx.Observable.doOnCompleted(Lrx/functions/Action0;)Lrx/Observable;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let action = vm.handle(args, 1)
            return streamHandle(observable, NativeRxStream { vm in
                let values = try stream.producer(vm)
                _ = try vm.callLambda(action, [])
                return values
            })
        }

        register("rx.Subscriber.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Subscriber.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRxSubscriberCollector()
            return .void
        }
        register("rx.Subscriber.isUnsubscribed()Z") { _, _ in .int(0) }
        register("rx.Subscriber.unsubscribe()V") { _, _ in .void }
        register("rx.Subscriber.add(Lrx/Subscription;)V") { _, _ in .void }
        register("rx.Subscriber.setProducer(Lrx/Producer;)V") { vm, args in
            let producer = vm.handle(args, 1)
            _ = try? vm.call(method: "request", descriptor: "(J)V", on: producer, arguments: [.long(Int64.max)])
            return .void
        }

        register("rx.Single.fromCallable(Ljava/util/concurrent/Callable;)Lrx/Single;") { vm, args in
            let callable = vm.handle(args, 0)
            return streamHandle(single, NativeRxStream { vm in
                [vm.runtimeHandle(try vm.callLambda(callable, []))]
            })
        }
        register("rx.Single.just(Ljava/lang/Object;)Lrx/Single;") { vm, args in
            let value = vm.handle(args, 0)
            return streamHandle(single, NativeRxStream { _ in [value] })
        }
        register("rx.Single.map(Lrx/functions/Func1;)Lrx/Single;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let mapper = vm.handle(args, 1)
            return streamHandle(single, NativeRxStream { vm in
                try stream.producer(vm).map { try vm.runtimeHandle(vm.callLambda(mapper, [.object($0)])) }
            })
        }
        register("rx.Single.flatMap(Lrx/functions/Func1;)Lrx/Single;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let mapper = vm.handle(args, 1)
            return streamHandle(single, NativeRxStream { vm in
                var out: [UInt32] = []
                for value in try stream.producer(vm) {
                    let produced = try vm.runtimeHandle(vm.callLambda(mapper, [.object(value)]))
                    if let inner = try? vm.rxStream(produced) {
                        out.append(contentsOf: try inner.producer(vm))
                    } else if produced != 0 {
                        out.append(produced)
                    }
                }
                return out
            })
        }
        register("rx.Single.blockingGet()Ljava/lang/Object;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            return .object(try stream.producer(vm).first ?? 0)
        }

        // The helper classes extension-lib 17 calls for JSON, Rx bridges and sort order.
        register("eu.kanade.tachiyomi.util.JsonExtensionsKt.getDefaultJson()Lkotlinx/serialization/json/Json;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.Json", NativeJsonBuilder()))
        }
        register("eu.kanade.tachiyomi.util.AniyomiUtilKt.getDefaultJson()Lkotlinx/serialization/json/Json;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.Json", NativeJsonBuilder()))
        }
        for owner in [
            "eu.kanade.tachiyomi.util.AniyomiUtilKt",
            "eu.kanade.tachiyomi.util.RxExtensionKt",
            "tachiyomi.core.common.util.lang.RxCoroutineBridgeKt",
            "suwayomi.tachidesk.manga.impl.util.lang.RxCoroutineBridgeKt",
        ] {
            register("\(owner).awaitSingle(Lrx/Observable;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                guard let value = try stream.producer(vm).first else { return .object(0) }
                return .object(value)
            }
        }
        register("mihon.core.common.extensions.JsonObjectKt.getJsonObjectEmpty()Lkotlinx/serialization/json/JsonObject;") { vm, _ in
            .object(vm.emptyJSONObject())
        }
        register("mihon.core.common.extensions.JsonObjectKt.getJsonObjectEmptyBytes()[B") { vm, _ in
            .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: [UInt32(123), UInt32(125)]))))
        }
        register("tachiyomi.core.common.util.lang.SortUtilKt.compareToWithCollator(Ljava/lang/String;Ljava/lang/String;)I") { vm, args in
            let left = vm.text(args, 0)
            let right = vm.text(args, 1)
            if left == right { return .int(0) }
            return .int(left.compare(right) == .orderedAscending ? -1 : 1)
        }
        register("tachiyomi.core.common.util.lang.BooleanExtensionsKt.toLong(Z)J") { vm, args in
            .long(vm.int(args, 0) != 0 ? 1 : 0)
        }
        register("rx.Single.subscribe(Lrx/functions/Action1;)Lrx/Subscription;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let action = vm.handle(args, 1)
            if let value = try stream.producer(vm).first {
                _ = try vm.callLambda(action, [.object(value)])
            }
            return .object(vm.allocateForeign("rx.Subscription", NativeRxDisposable()))
        }
        register("rx.Single.subscribe(Lrx/SingleSubscriber;)V") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            let subscriber = vm.handle(args, 1)
            if let value = try stream.producer(vm).first {
                _ = try vm.call(method: "onSuccess", descriptor: "(Ljava/lang/Object;)V", on: subscriber, arguments: [.object(value)])
            }
            return .void
        }
        register("rx.Single.toObservable()Lrx/Observable;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Observable.singleOrError()Lrx/Single;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("rx.Observable.firstOrError()Lrx/Single;") { vm, args in
            .object(vm.handle(args, 0))
        }

        for owner in [
            "eu.kanade.tachiyomi.util.RxExtensionKt",
            "suwayomi.tachidesk.manga.impl.util.lang.RxCoroutineBridgeKt",
        ] {
            register("\(owner).awaitSingle(Lrx/Observable;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
                let stream = try vm.rxStream(vm.handle(args, 0))
                guard let value = try stream.producer(vm).first else { return .object(0) }
                return .object(value)
            }
        }
        register("eu.kanade.tachiyomi.network.OkHttpExtensionsKt.await(Lokhttp3/Call;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let callHandle = vm.handle(args, 0)
            guard let call = vm.payload(at: callHandle, as: NativeCall.self) else {
                throw InterpreterError.nullReference("Call")
            }
            return .object(try vm.runCall(call))
        }
        register("eu.kanade.tachiyomi.network.OkHttpExtensionsKt.awaitSuccess(Lokhttp3/Call;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let callHandle = vm.handle(args, 0)
            guard let call = vm.payload(at: callHandle, as: NativeCall.self) else {
                throw InterpreterError.nullReference("Call")
            }
            let response = try vm.runCall(call)
            guard let payload = vm.payload(at: response, as: NativeResponse.self),
                  (200..<300).contains(payload.code) else {
                let code = vm.payload(at: response, as: NativeResponse.self)?.code ?? 0
                vm.closeResponse(response)
                throw InterpreterError.javaException("HttpException: HTTP \(code)")
            }
            return .object(response)
        }
        register("eu.kanade.tachiyomi.network.OkHttpExtensionsKt.newCachelessCallWithProgress(Lokhttp3/OkHttpClient;Lokhttp3/Request;Leu/kanade/tachiyomi/network/ProgressListener;)Lokhttp3/Call;") { vm, args in
            let client = vm.handle(args, 0)
            let request = vm.handle(args, 1)
            return try vm.call(
                method: "newCall",
                descriptor: "(Lokhttp3/Request;)Lokhttp3/Call;",
                on: client,
                arguments: [.object(request)]
            ).value
        }
        register("rx.Observable.blockingFirst(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            let stream = try vm.rxStream(vm.handle(args, 0))
            return .object(try stream.producer(vm).first ?? vm.handle(args, 1))
        }
    }

    /// Turns an old `fetch...` Observable into the first value, the way the coroutine bridge did.
    func rxFetchOne(
        _ source: UInt32,
        method: String,
        arguments: [RuntimeValue]
    ) throws -> RuntimeValue? {
        let descriptor: String
        switch (method, arguments.count) {
        case ("fetchPopularManga", _), ("fetchLatestUpdates", _):
            descriptor = "(I)Lrx/Observable;"
        case ("fetchSearchManga", _):
            descriptor = "(ILjava/lang/String;Leu/kanade/tachiyomi/source/model/FilterList;)Lrx/Observable;"
        case ("fetchMangaDetails", _), ("fetchImageUrl", _):
            descriptor = "(L\(arguments.count > 0 ? "eu/kanade/tachiyomi/source/model/SManga" : "");)Lrx/Observable;"
        case ("fetchChapterList", _), ("fetchPageList", _):
            descriptor = "(L\(arguments.count > 0 ? "eu/kanade/tachiyomi/source/model/SChapter" : "");)Lrx/Observable;"
        default:
            return nil
        }
        let realDescriptor: String
        if method == "fetchMangaDetails" { realDescriptor = "(Leu/kanade/tachiyomi/source/model/SManga;)Lrx/Observable;" }
        else if method == "fetchChapterList" { realDescriptor = "(Leu/kanade/tachiyomi/source/model/SManga;)Lrx/Observable;" }
        else if method == "fetchPageList" { realDescriptor = "(Leu/kanade/tachiyomi/source/model/SChapter;)Lrx/Observable;" }
        else if method == "fetchImageUrl" { realDescriptor = "(Leu/kanade/tachiyomi/source/model/Page;)Lrx/Observable;" }
        else { realDescriptor = descriptor }
        guard responds(to: method, descriptor: realDescriptor, on: source) else { return nil }
        let outcome = try call(method: method, descriptor: realDescriptor, on: source, arguments: arguments)
        guard case .object(let handle) = outcome.value else { return nil }
        let stream = try rxStream(handle)
        return try stream.producer(self).first.map { .object($0) }
    }

    func rxFetchPage(_ source: UInt32, method: String, arguments: [RuntimeValue]) throws -> RuntimeValue {
        let descriptor: String
        if method == "fetchSearchManga" {
            descriptor = "(ILjava/lang/String;Leu/kanade/tachiyomi/source/model/FilterList;)Lrx/Observable;"
        } else {
            descriptor = "(I)Lrx/Observable;"
        }
        guard responds(to: method, descriptor: descriptor, on: source) else {
            return .object(makeMangasPage([], hasNextPage: false))
        }
        let outcome = try call(method: method, descriptor: descriptor, on: source, arguments: arguments)
        guard case .object(let handle) = outcome.value else {
            return .object(makeMangasPage([], hasNextPage: false))
        }
        let stream = try rxStream(handle)
        return .object(try stream.producer(self).first ?? makeMangasPage([], hasNextPage: false))
    }
}

final class NativeRxSubscriberCollector {
    var values: [UInt32] = []
    var unsubscribed = false
}

extension VirtualMachine {
    /// Registers the method a `Subscriber` calls on itself when a value arrives, keeping it in
    /// the collector an `unsafeCreate` stream reads back.
    func installRxSubscriberCollector() {
        for owner in ["rx.Subscriber", "rx.observers.SafeSubscriber"] {
            register("\(owner).onNext(Ljava/lang/Object;)V") { vm, args in
                if let collector = vm.payload(at: vm.handle(args, 0), as: NativeRxSubscriberCollector.self) {
                    collector.values.append(vm.handle(args, 1))
                }
                return .void
            }
            register("\(owner).onCompleted()V") { _, _ in .void }
            register("\(owner).onError(Ljava/lang/Throwable;)V") { _, _ in .void }
        }
    }
}
