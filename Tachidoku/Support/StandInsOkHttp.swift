//
//  StandInsOkHttp.swift
//  Yomu
//
//  OkHttp as an extension calls it: a request builder and URL that really
//  build a URL, and a call that really makes the request with URLSession.
//

import Foundation

/// What a request without a User-Agent of its own is sent as.
///
/// A browser agent, which is what a site's pages expect — and what the bot checks in front of
/// many of them look for. An API that refuses a browser agent (MangaDex's edge challenge answers
/// one with a redirect and a 403) is sent the app's own agent instead: `perform` asks again with
/// it and remembers the host, so the rest of the session goes straight through.
let browserUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

/// The app's own agent, for the hosts that want a client rather than a browser.
let defaultUserAgent = "Tachidoku/1.3 (Mihon extension host)"

// MARK: - Payloads

final class NativeCacheControl {
    var maxAgeSeconds: Int32 = 0
    var noStore = false
}

final class NativeFormBody {
    var fields: [(String, String)] = []
}

final class NativeRequestBody {
    let data: Data
    let contentType: String?

    init(_ data: Data, contentType: String? = nil) {
        self.data = data
        self.contentType = contentType
    }
}

final class NativeSource {
    var data: Data
    var offset = 0
    /// A file this sink writes to, when it came from `File.sink()`.
    var fileURL: URL?

    init(_ data: Data, fileURL: URL? = nil) {
        self.data = data
        self.fileURL = fileURL
    }

    var remaining: Data {
        offset < data.count ? data.subdata(in: offset..<data.count) : Data()
    }

    func persist() {
        guard let fileURL else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}

final class NativeHeaders {
    var entries: [(String, String)] = []

    func value(_ name: String) -> String? {
        entries.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    func set(_ name: String, _ value: String) {
        entries.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
        entries.append((name, value))
    }
}

final class NativeHttpUrl {
    var scheme: String
    var host: String
    var port: Int?
    var segments: [String]
    var query: [(String, String)]
    var fragment: String?

    init(
        scheme: String,
        host: String,
        port: Int? = nil,
        segments: [String] = [],
        query: [(String, String)] = [],
        fragment: String? = nil
    ) {
        self.scheme = scheme
        self.host = host
        self.port = port
        self.segments = segments
        self.query = query
        self.fragment = fragment
    }

    convenience init?(_ text: String) {
        guard let components = URLComponents(string: text),
              let scheme = components.scheme,
              let host = components.host
        else { return nil }

        var segments: [String] = []
        if !components.path.isEmpty {
            segments = components.path.split(separator: "/").map(String.init)
        }

        let query = (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        self.init(
            scheme: scheme,
            host: host,
            port: components.port,
            segments: segments,
            query: query,
            fragment: components.fragment
        )
    }

    var string: String {
        var text = "\(scheme)://\(host)"
        if let port, !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) {
            text += ":\(port)"
        }
        for segment in segments {
            text += "/" + NativeHttpUrl.encode(segment)
        }
        if !query.isEmpty {
            text += "?" + query.map { "\(NativeHttpUrl.encode($0.0))=\(NativeHttpUrl.encode($0.1))" }.joined(separator: "&")
        }
        if let fragment, !fragment.isEmpty {
            text += "#" + NativeHttpUrl.encode(fragment)
        }
        return text
    }

    static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}

final class NativeCookieBuilder {
    var name = ""
    var value = ""
    var domain = ""
    var path = "/"
    var expiresAt: Int64?
    var secure = false
    var httpOnly = false
}

final class NativeRequest {
    var url: NativeHttpUrl
    var method: String = "GET"
    var headers = NativeHeaders()
    var body: Data?
    var contentType: String?
    /// Tags are filed under the class they were set for, as OkHttp keeps them:
    /// asking for one class's tag doesn't hand back another's.
    var tags: [String: UInt32] = [:]

    init(url: NativeHttpUrl = NativeHttpUrl(scheme: "https", host: "")) {
        self.url = url
    }

    func copy() -> NativeRequest {
        let copy = NativeRequest(url: NativeHttpUrl(
            scheme: url.scheme,
            host: url.host,
            port: url.port,
            segments: url.segments,
            query: url.query,
            fragment: url.fragment
        ))
        copy.method = method
        copy.headers.entries = headers.entries
        copy.body = body
        copy.contentType = contentType
        copy.tags = tags
        return copy
    }
}

final class NativeResponse {
    var code: Int
    var message: String
    var headers: NativeHeaders
    var body: Data
    var request: UInt32

    init(code: Int, message: String, headers: NativeHeaders, body: Data, request: UInt32) {
        self.code = code
        self.message = message
        self.headers = headers
        self.body = body
        self.request = request
    }
}

final class NativeCall {
    let request: UInt32
    let client: NativeClient?
    var cancelled = false

    init(request: UInt32, client: NativeClient? = nil) {
        self.request = request
        self.client = client
    }
}

final class NativeClient {
    var interceptors: [UInt32] = []
    var networkInterceptors: [UInt32] = []
    var dispatcher: UInt32 = 0
}

/// OkHttp's Dispatcher: how many calls may run at once. Worth keeping so an
/// extension that sets the limits on its own client finds them again.
final class NativeDispatcher {
    var maxRequests = 64
    var maxRequestsPerHost = 5
}

final class NativeChain {
    let client: NativeClient
    let interceptors: [UInt32]
    let index: Int
    let request: UInt32

    init(client: NativeClient, interceptors: [UInt32], index: Int, request: UInt32) {
        self.client = client
        self.interceptors = interceptors
        self.index = index
        self.request = request
    }
}

/// The connection an interceptor's chain is on, as far as its route goes: the
/// host and port the request was sent to.
final class NativeConnection {
    let host: String
    let port: Int

    init(host: String, port: Int) {
        self.host = host
        self.port = port
    }
}

// MARK: - OkHttp

extension VirtualMachine {
    func installOkHttpStandIns() {
        // HttpUrl
        register("okhttp3.HttpUrl$Companion.get(Ljava/lang/String;)Lokhttp3/HttpUrl;") { vm, args in
            vm.urlHandle(vm.text(args, 1))
        }
        register("okhttp3.HttpUrl$Companion.parse(Ljava/lang/String;)Lokhttp3/HttpUrl;") { vm, args in
            vm.urlHandle(vm.text(args, 1))
        }
        register("okhttp3.HttpUrl$Companion.toHttpUrl(Ljava/lang/String;)Lokhttp3/HttpUrl;") { vm, args in
            let text = vm.text(args, 1)
            guard let url = NativeHttpUrl(text) else {
                throw InterpreterError.javaException("IllegalArgumentException: Expected URL scheme 'http' or 'https' but found: \(text)")
            }
            return .object(vm.allocateForeign("okhttp3.HttpUrl", url))
        }
        register("okhttp3.HttpUrl$Companion.toHttpUrlOrNull(Ljava/lang/String;)Lokhttp3/HttpUrl;") { vm, args in
            vm.urlHandle(vm.text(args, 1))
        }
        register("okhttp3.HttpUrl$Companion.defaultPort(Ljava/lang/String;)I") { vm, args in
            .int(vm.text(args, 0).lowercased() == "http" ? 80 : 443)
        }
        register("okhttp3.HttpUrl.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.url(args, 0, "HttpUrl.toString").string))
        }
        register("okhttp3.HttpUrl.host()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.url(args, 0, "HttpUrl.host").host))
        }
        register("okhttp3.HttpUrl.scheme()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.url(args, 0, "HttpUrl.scheme").scheme))
        }
        register("okhttp3.HttpUrl.port()I") { vm, args in
            .int(Int32(try vm.url(args, 0, "HttpUrl.port").port ?? 443))
        }
        register("okhttp3.HttpUrl.isHttps()Z") { vm, args in
            .int(try vm.url(args, 0, "HttpUrl.isHttps").scheme == "https" ? 1 : 0)
        }
        register("okhttp3.HttpUrl.pathSegments()Ljava/util/List;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.pathSegments")
            return .object(vm.listHandle(url.segments.map { vm.stringHandle($0) }))
        }
        register("okhttp3.HttpUrl.fragment()Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.fragment")
            guard let fragment = url.fragment else { return .object(0) }
            return .object(vm.stringHandle(fragment))
        }
        register("okhttp3.HttpUrl.queryParameter(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.queryParameter")
            let name = vm.text(args, 1)
            guard let value = url.query.first(where: { $0.0 == name })?.1 else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("okhttp3.HttpUrl.encodedPath()Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.encodedPath")
            let path = url.segments.map { NativeHttpUrl.encode($0) }.joined(separator: "/")
            return .object(vm.stringHandle("/" + path))
        }
        register("okhttp3.HttpUrl.encodedQuery()Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.encodedQuery")
            guard !url.query.isEmpty else { return .object(0) }
            let text = url.query
                .map { "\(NativeHttpUrl.encode($0.0))=\(NativeHttpUrl.encode($0.1))" }
                .joined(separator: "&")
            return .object(vm.stringHandle(text))
        }
        register("okhttp3.HttpUrl.query()Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.query")
            guard !url.query.isEmpty else { return .object(0) }
            let text = url.query
                .map { "\($0.0)=\($0.1)" }
                .joined(separator: "&")
            return .object(vm.stringHandle(text))
        }
        register("okhttp3.HttpUrl.encodedFragment()Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.encodedFragment")
            guard let fragment = url.fragment else { return .object(0) }
            return .object(vm.stringHandle(NativeHttpUrl.encode(fragment)))
        }
        register("okhttp3.HttpUrl.queryParameterNames()Ljava/util/Set;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.queryParameterNames")
            return .object(vm.listHandle(url.query.map { vm.stringHandle($0.0) }))
        }
        register("okhttp3.HttpUrl.topPrivateDomain()Ljava/lang/String;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.topPrivateDomain")
            let parts = url.host.split(separator: ".")
            let tail = parts.suffix(2).joined(separator: ".")
            return .object(vm.stringHandle(tail.isEmpty ? url.host : tail))
        }
        register("okhttp3.HttpUrl.resolve(Ljava/lang/String;)Lokhttp3/HttpUrl;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.resolve")
            guard let base = URL(string: url.string),
                  let resolved = URL(string: vm.text(args, 1), relativeTo: base)?.absoluteURL,
                  let target = NativeHttpUrl(resolved.absoluteString)
            else { return .object(0) }
            return .object(vm.allocateForeign("okhttp3.HttpUrl", target))
        }
        register("okhttp3.HttpUrl$Builder.query(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.query")
            let text = vm.text(args, 1)
            builder.query = text.split(separator: "&").compactMap { piece in
                let parts = piece.split(separator: "=", maxSplits: 1).map(String.init)
                guard let name = parts.first?.removingPercentEncoding else { return nil }
                let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : ""
                return (name, value)
            }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.encodedQuery(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.encodedQuery")
            let text = vm.text(args, 1)
            builder.query = text.split(separator: "&").compactMap { piece in
                let parts = piece.split(separator: "=", maxSplits: 1).map(String.init)
                guard let name = parts.first?.removingPercentEncoding else { return nil }
                let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : ""
                return (name, value)
            }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.setQueryParameter(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.setQueryParameter")
            let name = vm.text(args, 1)
            builder.query.removeAll { $0.0 == name }
            builder.query.append((name, vm.text(args, 2)))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.removeAllQueryParameters(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.removeAllQueryParameters")
            let name = vm.text(args, 1)
            builder.query.removeAll { $0.0 == name }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.fragment(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.fragment")
            builder.fragment = vm.handle(args, 1) == 0 ? nil : vm.text(args, 1)
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.encodedPath(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.encodedPath")
            let path = vm.text(args, 1)
            builder.segments = path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
            return .object(vm.handle(args, 0))
        }
        for field in ["username", "password"] {
            register("okhttp3.HttpUrl$Builder.\(field)(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
                _ = try vm.url(args, 0, "HttpUrl.Builder.\(field)")
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.HttpUrl.newBuilder()Lokhttp3/HttpUrl$Builder;") { vm, args in
            let url = try vm.url(args, 0, "HttpUrl.newBuilder")
            let builder = NativeHttpUrl(
                scheme: url.scheme,
                host: url.host,
                port: url.port,
                segments: url.segments,
                query: url.query,
                fragment: url.fragment
            )
            return .object(vm.allocateForeign("okhttp3.HttpUrl$Builder", builder))
        }
        register("okhttp3.HttpUrl$Builder.addQueryParameter(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.addQueryParameter")
            builder.query.append((vm.text(args, 1), vm.text(args, 2)))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.addPathSegment(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.addPathSegment")
            builder.segments.append(vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.addPathSegments(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.addPathSegments")
            let path = vm.text(args, 1)
            builder.segments += path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.setPathSegment(ILjava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.setPathSegment")
            let index = Int(vm.int(args, 1))
            let segment = vm.text(args, 2)
            if index >= 0 {
                while builder.segments.count <= index { builder.segments.append("") }
                builder.segments[index] = segment
            }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.build()Lokhttp3/HttpUrl;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.build")
            let url = NativeHttpUrl(
                scheme: builder.scheme,
                host: builder.host,
                port: builder.port,
                segments: builder.segments,
                query: builder.query,
                fragment: builder.fragment
            )
            return .object(vm.allocateForeign("okhttp3.HttpUrl", url))
        }
        for method in ["scheme", "host"] {
            register("okhttp3.HttpUrl$Builder.\(method)(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
                let builder = try vm.url(args, 0, "HttpUrl.Builder.\(method)")
                if method == "scheme" { builder.scheme = vm.text(args, 1) } else { builder.host = vm.text(args, 1) }
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.HttpUrl$Builder.port(I)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.port")
            builder.port = Int(vm.int(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.addEncodedQueryParameter(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.addEncodedQueryParameter")
            builder.query.append((
                vm.text(args, 1).removingPercentEncoding ?? vm.text(args, 1),
                vm.text(args, 2).removingPercentEncoding ?? vm.text(args, 2)
            ))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.setEncodedQueryParameter(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.setEncodedQueryParameter")
            let name = vm.text(args, 1).removingPercentEncoding ?? vm.text(args, 1)
            builder.query.removeAll { $0.0 == name }
            builder.query.append((name, vm.text(args, 2).removingPercentEncoding ?? vm.text(args, 2)))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.addEncodedPathSegments(Ljava/lang/String;)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.addEncodedPathSegments")
            let path = vm.text(args, 1)
            builder.segments += path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.HttpUrl$Builder.toString()Ljava/lang/String;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.toString")
            return .object(vm.stringHandle(builder.string))
        }
        register("okhttp3.HttpUrl$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("HttpUrl.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeHttpUrl(scheme: "https", host: "")
            return .void
        }
        register("okhttp3.HttpUrl$Builder.removePathSegment(I)Lokhttp3/HttpUrl$Builder;") { vm, args in
            let builder = try vm.url(args, 0, "HttpUrl.Builder.removePathSegment")
            let index = Int(vm.int(args, 1))
            if builder.segments.indices.contains(index) { builder.segments.remove(at: index) }
            return .object(vm.handle(args, 0))
        }

        // Headers
        register("okhttp3.Headers.newBuilder()Lokhttp3/Headers$Builder;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.newBuilder")
            let builder = NativeHeaders()
            builder.entries = headers.entries
            return .object(vm.allocateForeign("okhttp3.Headers$Builder", builder))
        }
        register("okhttp3.Headers$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Headers.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeHeaders()
            return .void
        }
        register("okhttp3.Headers$Builder.add(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/Headers$Builder;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.Builder.add")
            headers.entries.append((vm.text(args, 1), vm.text(args, 2)))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Headers$Builder.set(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/Headers$Builder;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.Builder.set")
            headers.set(vm.text(args, 1), vm.text(args, 2))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Headers$Builder.removeAll(Ljava/lang/String;)Lokhttp3/Headers$Builder;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.Builder.removeAll")
            let name = vm.text(args, 1)
            headers.entries.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Headers$Builder.removeAll()Lokhttp3/Headers$Builder;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.Builder.removeAll")
            headers.entries.removeAll()
            return .object(vm.handle(args, 0))
        }
        for type in ["Lokhttp3/Headers;", "Lokhttp3/Headers$Builder;"] {
            register("okhttp3.Headers$Builder.addAll(\(type))Lokhttp3/Headers$Builder;") { vm, args in
                let headers = try vm.headers(args, 0, "Headers.Builder.addAll")
                if let other = vm.payload(at: vm.handle(args, 1), as: NativeHeaders.self) {
                    headers.entries.append(contentsOf: other.entries)
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.Headers$Builder.get(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.Builder.get")
            guard let value = headers.value(vm.text(args, 1)) else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("okhttp3.Headers$Builder.build()Lokhttp3/Headers;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.Builder.build")
            let copy = NativeHeaders()
            copy.entries = headers.entries
            return .object(vm.allocateForeign("okhttp3.Headers", copy))
        }
        register("okhttp3.Headers.get(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.get")
            guard let value = headers.value(vm.text(args, 1)) else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("okhttp3.Headers.values(Ljava/lang/String;)Ljava/util/List;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.values")
            let name = vm.text(args, 1)
            let matches = headers.entries
                .filter { $0.0.caseInsensitiveCompare(name) == .orderedSame }
                .map { vm.stringHandle($0.1) }
            return .object(vm.listHandle(matches))
        }
        register("okhttp3.Headers.size()I") { vm, args in
            .int(Int32(try vm.headers(args, 0, "Headers.size").entries.count))
        }
        register("okhttp3.Headers.iterator()Ljava/util/Iterator;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.iterator")
            let pairs = headers.entries.map { entry in
                vm.allocateForeign(
                    "kotlin.Pair",
                    NativePair(vm.stringHandle(entry.0), vm.stringHandle(entry.1))
                )
            }
            return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(pairs)))
        }
        register("okhttp3.Headers.name(I)Ljava/lang/String;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.name")
            let index = Int(vm.int(args, 1))
            return .object(vm.stringHandle(headers.entries.indices.contains(index) ? headers.entries[index].0 : ""))
        }
        register("okhttp3.Headers.value(I)Ljava/lang/String;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.value")
            let index = Int(vm.int(args, 1))
            return .object(vm.stringHandle(headers.entries.indices.contains(index) ? headers.entries[index].1 : ""))
        }
        register("okhttp3.Headers.names()Ljava/util/Set;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.names")
            var seen = Set<String>()
            var names: [UInt32] = []
            for entry in headers.entries {
                let key = entry.0.lowercased()
                if seen.insert(key).inserted { names.append(vm.stringHandle(entry.0)) }
            }
            return .object(vm.listHandle(names, className: "java.util.LinkedHashSet"))
        }
        register("okhttp3.Headers.values()Ljava/util/List;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.values")
            return .object(vm.listHandle(headers.entries.map { vm.stringHandle($0.1) }))
        }
        register("okhttp3.Headers.toString()Ljava/lang/String;") { vm, args in
            let headers = try vm.headers(args, 0, "Headers.toString")
            let text = headers.entries.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
            return .object(vm.stringHandle(text))
        }

        // Request
        register("okhttp3.Request$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Request.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeRequest()
            return .void
        }
        register("okhttp3.Request$Builder.url(Lokhttp3/HttpUrl;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.url")
            let url = try vm.url(args, 1, "Request.Builder.url")
            request.url = url
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.url(Ljava/lang/String;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.url")
            guard let url = NativeHttpUrl(vm.text(args, 1)) else {
                throw InterpreterError.javaException("IllegalArgumentException: unexpected url")
            }
            request.url = url
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.header(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.header")
            request.headers.set(vm.text(args, 1), vm.text(args, 2))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.addHeader(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.addHeader")
            request.headers.entries.append((vm.text(args, 1), vm.text(args, 2)))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.removeHeader(Ljava/lang/String;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.removeHeader")
            let name = vm.text(args, 1)
            request.headers.entries.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.headers(Lokhttp3/Headers;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.headers")
            if let headers = vm.payload(at: vm.handle(args, 1), as: NativeHeaders.self) {
                request.headers.entries = headers.entries
            }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.cacheControl(Lokhttp3/CacheControl;)Lokhttp3/Request$Builder;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.method(Ljava/lang/String;Lokhttp3/RequestBody;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.method")
            request.method = vm.text(args, 1)
            if let body = vm.requestBodyPieces(vm.handle(args, 2)) {
                request.body = body.data
                request.contentType = body.contentType
            }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.tag(Ljava/lang/Class;Ljava/lang/Object;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.tag")
            request.tags[vm.tagKey(vm.handle(args, 1))] = vm.handle(args, 2)
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.tag(Ljava/lang/Object;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.tag")
            let tag = vm.handle(args, 1)
            if let object = vm.object(at: tag) {
                request.tags[vm.runtimeClassName(of: object)] = tag
            }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.get()Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.get")
            request.method = "GET"
            request.body = nil
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Request$Builder.post(Lokhttp3/RequestBody;)Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.post")
            request.method = "POST"
            if let body = vm.requestBodyPieces(vm.handle(args, 1)) {
                request.body = body.data
                request.contentType = body.contentType
            }
            return .object(vm.handle(args, 0))
        }
        for method in ["delete", "head"] {
            register("okhttp3.Request$Builder.\(method)()Lokhttp3/Request$Builder;") { vm, args in
                let request = try vm.request(args, 0, "Request.Builder.\(method)")
                request.method = method.uppercased()
                request.body = nil
                return .object(vm.handle(args, 0))
            }
        }
        for method in ["put", "patch", "delete"] {
            register("okhttp3.Request$Builder.\(method)(Lokhttp3/RequestBody;)Lokhttp3/Request$Builder;") { vm, args in
                let request = try vm.request(args, 0, "Request.Builder.\(method)")
                request.method = method.uppercased()
                if let body = vm.requestBodyPieces(vm.handle(args, 1)) {
                    request.body = body.data
                    request.contentType = body.contentType
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.Request$Builder.build()Lokhttp3/Request;") { vm, args in
            let request = try vm.request(args, 0, "Request.Builder.build")
            return .object(vm.allocateForeign("okhttp3.Request", request.copy()))
        }
        register("okhttp3.Request.url()Lokhttp3/HttpUrl;") { vm, args in
            let request = try vm.request(args, 0, "Request.url")
            return .object(vm.allocateForeign("okhttp3.HttpUrl", request.url))
        }
        register("okhttp3.Request.header(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let request = try vm.request(args, 0, "Request.header")
            guard let value = request.headers.value(vm.text(args, 1)) else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("okhttp3.Request.headers()Lokhttp3/Headers;") { vm, args in
            let request = try vm.request(args, 0, "Request.headers")
            let headers = NativeHeaders()
            headers.entries = request.headers.entries
            return .object(vm.allocateForeign("okhttp3.Headers", headers))
        }
        register("okhttp3.Request.method()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.request(args, 0, "Request.method").method))
        }
        register("okhttp3.Request.tag(Ljava/lang/Class;)Ljava/lang/Object;") { vm, args in
            let request = try vm.request(args, 0, "Request.tag")
            return .object(request.tags[vm.tagKey(vm.handle(args, 1))] ?? 0)
        }
        register("okhttp3.Request.tag()Ljava/lang/Object;") { vm, args in
            let request = try vm.request(args, 0, "Request.tag")
            return .object(request.tags.values.first(where: { $0 != 0 }) ?? 0)
        }
        register("okhttp3.Request.cacheControl()Lokhttp3/CacheControl;") { vm, args in
            .object(vm.runtimeInstance("okhttp3.CacheControl"))
        }
        register("okhttp3.CacheControl$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CacheControl.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeCacheControl()
            return .void
        }
        register("okhttp3.CacheControl$Builder.maxAge-LRDsOJo(J)Lokhttp3/CacheControl$Builder;") { vm, args in
            let cache = try vm.cacheControlBuilder(args, 0, "CacheControl.Builder.maxAge")
            cache.maxAgeSeconds = Int32(clamping: vm.long(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.CacheControl$Builder.maxAge(ILjava/util/concurrent/TimeUnit;)Lokhttp3/CacheControl$Builder;") { vm, args in
            let cache = try vm.cacheControlBuilder(args, 0, "CacheControl.Builder.maxAge")
            cache.maxAgeSeconds = vm.int(args, 1)
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.CacheControl$Builder.noStore()Lokhttp3/CacheControl$Builder;") { vm, args in
            let cache = try vm.cacheControlBuilder(args, 0, "CacheControl.Builder.noStore")
            cache.noStore = true
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.CacheControl$Builder.build()Lokhttp3/CacheControl;") { vm, args in
            let builder = try vm.cacheControlBuilder(args, 0, "CacheControl.Builder.build")
            let cache = NativeCacheControl()
            cache.maxAgeSeconds = builder.maxAgeSeconds
            cache.noStore = builder.noStore
            return .object(vm.allocateForeign("okhttp3.CacheControl", cache))
        }
        register("okhttp3.CacheControl.maxAgeSeconds()I") { vm, args in
            let cache = vm.payload(at: vm.handle(args, 0), as: NativeCacheControl.self)
            return .int(cache?.maxAgeSeconds ?? 0)
        }
        register("okhttp3.CacheControl.toString()Ljava/lang/String;") { vm, args in
            let cache = vm.payload(at: vm.handle(args, 0), as: NativeCacheControl.self)
            return .object(vm.stringHandle("maxAge=\(cache?.maxAgeSeconds ?? 0)s"))
        }
        register("okhttp3.Request.body()Lokhttp3/RequestBody;") { vm, args in
            let request = try vm.request(args, 0, "Request.body")
            guard let body = request.body else { return .object(0) }
            return .object(vm.allocateForeign(
                "okhttp3.RequestBody",
                NativeRequestBody(body, contentType: request.contentType)
            ))
        }
        register("okhttp3.Request.newBuilder()Lokhttp3/Request$Builder;") { vm, args in
            let request = try vm.request(args, 0, "Request.newBuilder")
            return .object(vm.allocateForeign("okhttp3.Request$Builder", request.copy()))
        }
        register("okhttp3.Request.toString()Ljava/lang/String;") { vm, args in
            let request = try vm.request(args, 0, "Request.toString")
            return .object(vm.stringHandle("\(request.method) \(request.url.string)"))
        }

        // Response
        register("okhttp3.Response.code()I") { vm, args in
            .int(Int32(try vm.response(args, 0, "Response.code").code))
        }
        register("okhttp3.Response.message()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.response(args, 0, "Response.message").message))
        }
        register("okhttp3.Response.isSuccessful()Z") { vm, args in
            let response = try vm.response(args, 0, "Response.isSuccessful")
            return .int((200..<300).contains(response.code) ? 1 : 0)
        }
        register("okhttp3.Response.body()Lokhttp3/ResponseBody;") { vm, args in
            let response = try vm.response(args, 0, "Response.body")
            return .object(vm.allocateForeign("okhttp3.ResponseBody", response.body))
        }
        register("okhttp3.Response.headers()Lokhttp3/Headers;") { vm, args in
            .object(vm.allocateForeign("okhttp3.Headers", try vm.response(args, 0, "Response.headers").headers))
        }
        register("okhttp3.Response.headers(Ljava/lang/String;)Lokhttp3/Headers;") { vm, args in
            let response = try vm.response(args, 0, "Response.headers")
            let name = vm.text(args, 1)
            let headers = NativeHeaders()
            headers.entries = response.headers.entries.filter { $0.0.caseInsensitiveCompare(name) == .orderedSame }
            return .object(vm.allocateForeign("okhttp3.Headers", headers))
        }
        register("okhttp3.Response.headers(Ljava/lang/String;)Ljava/util/List;") { vm, args in
            let response = try vm.response(args, 0, "Response.headers")
            let name = vm.text(args, 1)
            let values = response.headers.entries
                .filter { $0.0.caseInsensitiveCompare(name) == .orderedSame }
                .map { vm.stringHandle($0.1) }
            return .object(vm.listHandle(values))
        }
        register("okhttp3.Response.peekBody(J)Lokhttp3/ResponseBody;") { vm, args in
            let response = try vm.response(args, 0, "Response.peekBody")
            let count = max(Int(clamping: vm.long(args, 1)), 0)
            return .object(vm.allocateForeign("okhttp3.ResponseBody", Data(response.body.prefix(count))))
        }
        register("okhttp3.Response.header(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let response = try vm.response(args, 0, "Response.header")
            guard let value = response.headers.value(vm.text(args, 1)) else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("okhttp3.Response.header$default(Lokhttp3/Response;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let response = try vm.response(args, 0, "Response.header")
            if let value = response.headers.value(vm.text(args, 1)) {
                return .object(vm.stringHandle(value))
            }
            if vm.int(args, 3) & 2 != 0 { return .object(vm.stringHandle("")) }
            return .object(vm.handle(args, 2))
        }
        register("okhttp3.Request.header$default(Lokhttp3/Request;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let request = try vm.request(args, 0, "Request.header")
            if let value = request.headers.value(vm.text(args, 1)) {
                return .object(vm.stringHandle(value))
            }
            if vm.int(args, 3) & 2 != 0 { return .object(vm.stringHandle("")) }
            return .object(vm.handle(args, 2))
        }
        register("okhttp3.Response.request()Lokhttp3/Request;") { vm, args in
            let response = try vm.response(args, 0, "Response.request")
            return .object(response.request)
        }
        register("okhttp3.Response.close()V") { _, _ in .void }
        register("okhttp3.Response.isRedirect()Z") { vm, args in
            let response = try vm.response(args, 0, "Response.isRedirect")
            let redirect = (300..<400).contains(response.code) && response.headers.value("Location") != nil
            return .int(redirect ? 1 : 0)
        }
        register("okhttp3.Response.protocol()Lokhttp3/Protocol;") { vm, args in
            _ = try vm.response(args, 0, "Response.protocol")
            return .object(UInt32(truncatingIfNeeded: vm.libraryStaticFields["okhttp3.Protocol.HTTP_1_1"] ?? 0))
        }
        for name in ["priorResponse", "cacheResponse", "networkResponse"] {
            register("okhttp3.Response.\(name)()Lokhttp3/Response;") { _, _ in .object(0) }
        }
        register("okhttp3.Response.handshake()Lokhttp3/Handshake;") { _, _ in .object(0) }
        for (name, suffix) in [("sentRequestAtMillis", "sent"), ("receivedResponseAtMillis", "received")] {
            register("okhttp3.Response.\(name)()J") { vm, args in
                _ = try vm.response(args, 0, "Response.\(name)")
                return .long(Int64((Date().timeIntervalSince1970 * 1000).rounded()))
            }
        }
        register("okhttp3.Response.newBuilder()Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.newBuilder")
            let builder = NativeResponse(
                code: response.code,
                message: response.message,
                headers: response.headers,
                body: response.body,
                request: response.request
            )
            return .object(vm.allocateForeign("okhttp3.Response$Builder", builder))
        }
        register("okhttp3.Response$Builder.header(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.header")
            response.headers.set(vm.text(args, 1), vm.text(args, 2))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Response$Builder.code(I)Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.code")
            response.code = Int(vm.int(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Response$Builder.message(Ljava/lang/String;)Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.message")
            response.message = vm.text(args, 1)
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Response$Builder.body(Lokhttp3/ResponseBody;)Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.body")
            response.body = vm.payload(at: vm.handle(args, 1), as: Data.self) ?? Data()
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Response$Builder.request(Lokhttp3/Request;)Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.request")
            response.request = vm.handle(args, 1)
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Response$Builder.removeHeader(Ljava/lang/String;)Lokhttp3/Response$Builder;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.removeHeader")
            let name = vm.text(args, 1)
            response.headers.entries.removeAll { $0.0.caseInsensitiveCompare(name) == .orderedSame }
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.Cache.<init>(Ljava/io/File;J)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Cache.<init>") }
            vm.foreign[vm.handle(args, 0)] = NSNull()
            return .void
        }
        register("okhttp3.Response$Builder.build()Lokhttp3/Response;") { vm, args in
            let response = try vm.response(args, 0, "Response.Builder.build")
            let copy = NativeResponse(
                code: response.code,
                message: response.message,
                headers: response.headers,
                body: response.body,
                request: response.request
            )
            return .object(vm.allocateForeign("okhttp3.Response", copy))
        }

        // Request bodies: the base constructor an extension's body subclasses
        // call, the strings and forms they build, and the form builder.
        register("okhttp3.RequestBody.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("RequestBody.<init>")
            }
            return .void
        }
        register("okhttp3.RequestBody.create(Ljava/lang/String;Lokhttp3/MediaType;)Lokhttp3/RequestBody;") { vm, args in
            let text = vm.string(at: vm.handle(args, 0)) ?? ""
            let type = vm.payload(at: vm.handle(args, 1), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(Data(text.utf8), contentType: type)))
        }
        register("okhttp3.RequestBody.create(Lokhttp3/MediaType;Ljava/lang/String;)Lokhttp3/RequestBody;") { vm, args in
            let text = vm.string(at: vm.handle(args, 1)) ?? ""
            let type = vm.payload(at: vm.handle(args, 0), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(Data(text.utf8), contentType: type)))
        }
        register("okhttp3.RequestBody.create([BLokhttp3/MediaType;)Lokhttp3/RequestBody;") { vm, args in
            var data = Data()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            let type = vm.payload(at: vm.handle(args, 1), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(data, contentType: type)))
        }

        register("okhttp3.FormBody$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("FormBody.Builder")
            }
            vm.foreign[vm.handle(args, 0)] = NativeFormBody()
            return .void
        }
        register("okhttp3.FormBody$Builder.<init>(Ljava/nio/charset/Charset;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("FormBody.Builder")
            }
            vm.foreign[vm.handle(args, 0)] = NativeFormBody()
            return .void
        }
        register("okhttp3.FormBody$Builder.<init>(Ljava/nio/charset/Charset;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("FormBody.Builder")
            }
            vm.foreign[vm.handle(args, 0)] = NativeFormBody()
            return .void
        }
        for method in ["add", "addEncoded"] {
            register("okhttp3.FormBody$Builder.\(method)(Ljava/lang/String;Ljava/lang/String;)Lokhttp3/FormBody$Builder;") { vm, args in
                guard let body = vm.payload(at: vm.handle(args, 0), as: NativeFormBody.self) else {
                    throw InterpreterError.malformed("FormBody.Builder.\(method)")
                }
                body.fields.append((vm.text(args, 1), vm.text(args, 2)))
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.FormBody$Builder.build()Lokhttp3/FormBody;") { vm, args in
            guard let body = vm.payload(at: vm.handle(args, 0), as: NativeFormBody.self) else {
                throw InterpreterError.malformed("FormBody.Builder.build")
            }
            let text = body.fields
                .map { "\(NativeHttpUrl.encode($0.0))=\(NativeHttpUrl.encode($0.1))" }
                .joined(separator: "&")
            return .object(vm.allocateForeign(
                "okhttp3.FormBody",
                NativeRequestBody(Data(text.utf8), contentType: "application/x-www-form-urlencoded")
            ))
        }

        // ResponseBody
        register("okhttp3.ResponseBody.string()Ljava/lang/String;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: Data.self) ?? Data()
            return .object(vm.stringHandle(String(decoding: data, as: UTF8.self)))
        }
        register("okhttp3.ResponseBody.bytes()[B") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: Data.self) ?? Data()
            let units = data.map { UInt16($0) }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: units.map { UInt32($0) }))))
        }
        register("okhttp3.ResponseBody.byteStream()Ljava/io/InputStream;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: Data.self) ?? Data()
            return .object(vm.allocateForeign("java.io.InputStream", data))
        }
        register("okhttp3.ResponseBody.contentType()Lokhttp3/MediaType;") { vm, args in
            .object(vm.allocateForeign("okhttp3.MediaType", NativeBox(0)))
        }
        register("okhttp3.ResponseBody.close()V") { _, _ in .void }

        // Calls
        register("okhttp3.OkHttpClient.newCall(Lokhttp3/Request;)Lokhttp3/Call;") { vm, args in
            let client = vm.payload(at: vm.handle(args, 0), as: NativeClient.self)
            return .object(vm.allocateForeign("okhttp3.Call", NativeCall(request: vm.handle(args, 1), client: client)))
        }
        register("okhttp3.Call.cancel()V") { vm, args in
            if let call = vm.payload(at: vm.handle(args, 0), as: NativeCall.self) { call.cancelled = true }
            return .void
        }
        register("okhttp3.Call.isCanceled()Z") { vm, args in
            let call = vm.payload(at: vm.handle(args, 0), as: NativeCall.self)
            return .int(call?.cancelled == true ? 1 : 0)
        }
        register("okhttp3.Call.request()Lokhttp3/Request;") { vm, args in
            guard let call = vm.payload(at: vm.handle(args, 0), as: NativeCall.self) else { return .object(0) }
            return .object(call.request)
        }
        register("okhttp3.Call.execute()Lokhttp3/Response;") { vm, args in
            guard let call = vm.payload(at: vm.handle(args, 0), as: NativeCall.self) else {
                throw InterpreterError.nullReference("Call.execute")
            }
            return .object(try vm.runCall(call))
        }
        register("okhttp3.Call.enqueue(Lokhttp3/Callback;)V") { vm, args in
            guard let call = vm.payload(at: vm.handle(args, 0), as: NativeCall.self) else {
                throw InterpreterError.nullReference("Call.enqueue")
            }
            let callback = vm.handle(args, 1)
            do {
                let response = try vm.runCall(call)
                _ = try vm.call(
                    method: "onResponse",
                    descriptor: "(Lokhttp3/Call;Lokhttp3/Response;)V",
                    on: callback,
                    arguments: [.object(vm.handle(args, 0)), .object(response)]
                )
            } catch {
                let failure = vm.makeThrowable("java.io.IOException", error.localizedDescription)
                _ = try? vm.call(
                    method: "onFailure",
                    descriptor: "(Lokhttp3/Call;Ljava/io/IOException;)V",
                    on: callback,
                    arguments: [.object(vm.handle(args, 0)), .object(failure)]
                )
            }
            return .void
        }

        // The client and its builder
        register("okhttp3.OkHttpClient$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("OkHttpClient.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeClient()
            return .void
        }
        register("okhttp3.OkHttpClient$Builder.addInterceptor(Lokhttp3/Interceptor;)Lokhttp3/OkHttpClient$Builder;") { vm, args in
            let client = try vm.client(args, 0, "OkHttpClient.Builder.addInterceptor")
            client.interceptors.append(vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.OkHttpClient$Builder.addNetworkInterceptor(Lokhttp3/Interceptor;)Lokhttp3/OkHttpClient$Builder;") { vm, args in
            let client = try vm.client(args, 0, "OkHttpClient.Builder.addNetworkInterceptor")
            client.networkInterceptors.append(vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("okhttp3.OkHttpClient$Builder.interceptors()Ljava/util/List;") { vm, args in
            let client = try vm.client(args, 0, "OkHttpClient.Builder.interceptors")
            return .object(vm.listHandle(client.interceptors))
        }
        register("okhttp3.OkHttpClient$Builder.networkInterceptors()Ljava/util/List;") { vm, args in
            let client = try vm.client(args, 0, "OkHttpClient.Builder.networkInterceptors")
            return .object(vm.listHandle(client.networkInterceptors))
        }
        register("okhttp3.OkHttpClient$Builder.build()Lokhttp3/OkHttpClient;") { vm, args in
            let builder = try vm.client(args, 0, "OkHttpClient.Builder.build")
            let client = NativeClient()
            client.interceptors = builder.interceptors
            client.networkInterceptors = builder.networkInterceptors
            client.dispatcher = builder.dispatcher
            return .object(vm.allocateForeign("okhttp3.OkHttpClient", client))
        }
        register("okhttp3.OkHttpClient$Builder.dispatcher(Lokhttp3/Dispatcher;)Lokhttp3/OkHttpClient$Builder;") { vm, args in
            let client = try vm.client(args, 0, "OkHttpClient.Builder.dispatcher")
            client.dispatcher = vm.handle(args, 1)
            return .object(vm.handle(args, 0))
        }
        // The settings a client is built with: they only have to answer the
        // builder itself, as the requests go through URLSession.
        for method in [
            "dns(Lokhttp3/Dns;)",
            "followRedirects(Z)",
            "followSslRedirects(Z)",
            "retryOnConnectionFailure(Z)",
            "cookieJar(Lokhttp3/CookieJar;)",
            "proxy(Ljava/net/Proxy;)",
            "connectTimeout(JLjava/util/concurrent/TimeUnit;)",
            "readTimeout(JLjava/util/concurrent/TimeUnit;)",
            "writeTimeout(JLjava/util/concurrent/TimeUnit;)",
            "callTimeout(JLjava/util/concurrent/TimeUnit;)",
            "connectTimeout-LRDsOJo(J)",
            "readTimeout-LRDsOJo(J)",
            "writeTimeout-LRDsOJo(J)",
            "callTimeout-LRDsOJo(J)",
            "pingInterval(JLjava/util/concurrent/TimeUnit;)",
            "pingInterval-LRDsOJo(J)",
            "protocols(Ljava/util/List;)",
            "connectionSpecs(Ljava/util/List;)",
            "socketFactory(Ljavax/net/SocketFactory;)",
            "sslSocketFactory(Ljavax/net/ssl/SSLSocketFactory;Ljavax/net/ssl/X509TrustManager;)",
            "sslSocketFactory(Ljavax/net/ssl/SSLSocketFactory;Ljavax/net/ssl/X509TrustManager;Lorg/conscrypt/ConscryptEngineSocket;)",
            "hostnameVerifier(Ljavax/net/ssl/HostnameVerifier;)",
            "certificatePinner(Lokhttp3/CertificatePinner;)",
            "authenticator(Lokhttp3/Authenticator;)",
            "proxyAuthenticator(Lokhttp3/Authenticator;)",
            "eventListener(Lokhttp3/EventListener;)",
            "eventListenerFactory(Lokhttp3/EventListener$Factory;)",
            "cache(Lokhttp3/Cache;)",
            "connectionPool(Lokhttp3/ConnectionPool;)",
            "minWebSocketMessageSize(J)",
        ] {
            register("okhttp3.OkHttpClient$Builder.\(method)Lokhttp3/OkHttpClient$Builder;") { vm, args in
                _ = try vm.client(args, 0, "OkHttpClient.Builder.\(method)")
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.OkHttpClient.interceptors()Ljava/util/List;") { vm, args in
            let client = vm.payload(at: vm.handle(args, 0), as: NativeClient.self)
            return .object(vm.listHandle(client?.interceptors ?? []))
        }
        register("okhttp3.OkHttpClient.newBuilder()Lokhttp3/OkHttpClient$Builder;") { vm, args in
            let client = vm.payload(at: vm.handle(args, 0), as: NativeClient.self)
            let builder = NativeClient()
            builder.interceptors = client?.interceptors ?? []
            builder.networkInterceptors = client?.networkInterceptors ?? []
            builder.dispatcher = client?.dispatcher ?? 0
            return .object(vm.allocateForeign("okhttp3.OkHttpClient$Builder", builder))
        }
        register("okhttp3.Dispatcher.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Dispatcher.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeDispatcher()
            return .void
        }
        for pair in [("getMaxRequests", "maxRequests"), ("getMaxRequestsPerHost", "maxRequestsPerHost")] {
            register("okhttp3.Dispatcher.\(pair.0)()I") { vm, args in
                let dispatcher = vm.payload(at: vm.handle(args, 0), as: NativeDispatcher.self)
                let value = pair.1 == "maxRequests" ? dispatcher?.maxRequests ?? 64 : dispatcher?.maxRequestsPerHost ?? 5
                return .int(Int32(value))
            }
        }
        for pair in [("setMaxRequests", "maxRequests"), ("setMaxRequestsPerHost", "maxRequestsPerHost")] {
            register("okhttp3.Dispatcher.\(pair.0)(I)V") { vm, args in
                if let dispatcher = vm.payload(at: vm.handle(args, 0), as: NativeDispatcher.self) {
                    if pair.1 == "maxRequests" { dispatcher.maxRequests = Int(vm.int(args, 1)) }
                    else { dispatcher.maxRequestsPerHost = Int(vm.int(args, 1)) }
                }
                return .void
            }
        }
        register("okhttp3.Dispatcher.cancelAll()V") { _, _ in .void }
        register("okhttp3.OkHttpClient.dispatcher()Lokhttp3/Dispatcher;") { vm, args in
            let client = vm.payload(at: vm.handle(args, 0), as: NativeClient.self)
            if let handle = client?.dispatcher, handle != 0 { return .object(handle) }
            let handle = vm.allocateForeign("okhttp3.Dispatcher", NativeDispatcher())
            client?.dispatcher = handle
            return .object(handle)
        }

        register("okhttp3.Credentials.basic(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = "\(vm.text(args, 0)):\(vm.text(args, 1))"
            return .object(vm.stringHandle("Basic " + Data(text.utf8).base64EncodedString()))
        }
        register("okhttp3.Credentials.basic$default(Ljava/lang/String;Ljava/lang/String;Ljava/nio/charset/Charset;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = "\(vm.text(args, 0)):\(vm.text(args, 1))"
            return .object(vm.stringHandle("Basic " + Data(text.utf8).base64EncodedString()))
        }

        // The source-api side OkHttp calls: the helper behind the client and the
        // headers a source sends.
        register("eu.kanade.tachiyomi.source.online.HttpSource.getNetwork()Leu/kanade/tachiyomi/network/NetworkHelper;") { vm, _ in
            .object(vm.allocateForeign("eu.kanade.tachiyomi.network.NetworkHelper", NSNull()))
        }
        register("eu.kanade.tachiyomi.network.NetworkHelper.getClient()Lokhttp3/OkHttpClient;") { vm, _ in
            let client = NativeClient()
            client.interceptors = [
                vm.allocateForeign("eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor", NSNull()),
                vm.allocateForeign("eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor", NSNull()),
                vm.allocateForeign("eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor", NSNull()),
            ]
            return .object(vm.allocateForeign("okhttp3.OkHttpClient", client))
        }
        for name in ["UncaughtExceptionInterceptor", "UserAgentInterceptor", "CloudflareInterceptor"] {
            let className = "eu.kanade.tachiyomi.network.interceptor.\(name)"
            register("\(className).intercept(Lokhttp3/Interceptor$Chain;)Lokhttp3/Response;") { vm, args in
                guard let chain = vm.payload(at: vm.handle(args, 1), as: NativeChain.self) else {
                    throw InterpreterError.malformed("\(name).intercept")
                }
                return .object(try vm.chainProceed(vm.handle(args, 1), request: chain.request))
            }
        }

        register("okhttp3.CompressionInterceptor.<init>([Lokhttp3/CompressionInterceptor$DecompressionAlgorithm;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("CompressionInterceptor.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NSNull()
            return .void
        }
        register("okhttp3.CompressionInterceptor.intercept(Lokhttp3/Interceptor$Chain;)Lokhttp3/Response;") { vm, args in
            guard let chain = vm.payload(at: vm.handle(args, 1), as: NativeChain.self) else {
                throw InterpreterError.malformed("CompressionInterceptor.intercept")
            }
            return .object(try vm.chainProceed(vm.handle(args, 1), request: chain.request))
        }
        register("eu.kanade.tachiyomi.source.online.HttpSource.getHeaders()Lokhttp3/Headers;") { vm, _ in
            let headers = NativeHeaders()
            headers.entries.append(("User-Agent", browserUserAgent))
            return .object(vm.allocateForeign("okhttp3.Headers", headers))
        }

        // The chain an interceptor is handed
        register("okhttp3.Interceptor$Chain.request()Lokhttp3/Request;") { vm, args in
            guard let chain = vm.payload(at: vm.handle(args, 0), as: NativeChain.self) else {
                throw InterpreterError.malformed("Chain.request")
            }
            return .object(chain.request)
        }
        register("okhttp3.Interceptor$Chain.proceed(Lokhttp3/Request;)Lokhttp3/Response;") { vm, args in
            .object(try vm.chainProceed(vm.handle(args, 0), request: vm.handle(args, 1)))
        }
        register("okhttp3.Interceptor$Chain.call()Lokhttp3/Call;") { vm, args in
            guard let chain = vm.payload(at: vm.handle(args, 0), as: NativeChain.self) else { return .object(0) }
            return .object(vm.allocateForeign("okhttp3.Call", NativeCall(request: chain.request)))
        }
        register("okhttp3.Interceptor$Chain.connection()Lokhttp3/Connection;") { vm, args in
            guard let chain = vm.payload(at: vm.handle(args, 0), as: NativeChain.self) else { return .object(0) }
            let url = vm.payload(at: chain.request, as: NativeRequest.self)?.url
            let connection = NativeConnection(
                host: url?.host ?? "",
                port: url?.port ?? (url?.scheme == "http" ? 80 : 443)
            )
            return .object(vm.allocateForeign("okhttp3.Connection", connection))
        }
        register("okhttp3.Connection.route()Lokhttp3.Route;") { vm, args in
            guard let connection = vm.payload(at: vm.handle(args, 0), as: NativeConnection.self) else { return .object(0) }
            return .object(vm.allocateForeign("okhttp3.Route", connection))
        }
        register("okhttp3.Route.socketAddress()Ljava/net/InetSocketAddress;") { vm, args in
            guard let connection = vm.payload(at: vm.handle(args, 0), as: NativeConnection.self) else { return .object(0) }
            return .object(vm.allocateForeign("java.net.InetSocketAddress", connection))
        }
        register("okhttp3.Route.address()Lokhttp3/Address;") { vm, args in
            guard let connection = vm.payload(at: vm.handle(args, 0), as: NativeConnection.self) else { return .object(0) }
            return .object(vm.allocateForeign("okhttp3.Address", connection))
        }
        register("okhttp3.Address.host()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeConnection.self)?.host ?? ""))
        }
        register("okhttp3.Address.port()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeConnection.self)?.port ?? 0))
        }
        register("java.net.InetSocketAddress.getHostString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeConnection.self)?.host ?? ""))
        }
        register("java.net.InetSocketAddress.getHostName()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeConnection.self)?.host ?? ""))
        }
        register("java.net.InetSocketAddress.getPort()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeConnection.self)?.port ?? 0))
        }
        register("java.net.InetSocketAddress.getAddress()Ljava/net/InetAddress;") { vm, args in
            guard let connection = vm.payload(at: vm.handle(args, 0), as: NativeConnection.self) else { return .object(0) }
            return .object(vm.allocateForeign("java.net.InetAddress", connection))
        }
        register("java.net.InetAddress.getHostAddress()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeConnection.self)?.host ?? ""))
        }
        // The protocol a connection is on: HTTP/1.1, and the constants a
        // source compares it with.
        for (ordinal, name) in ["HTTP_1_0", "HTTP_1_1", "SPDY_3", "HTTP_2", "H2_PRIOR_KNOWLEDGE", "QUIC"].enumerated() {
            libraryStaticFields["okhttp3.Protocol.\(name)"] = UInt64(
                allocateForeign("okhttp3.Protocol", NativeEnum(name, Int32(ordinal)))
            )
        }
        register("okhttp3.Connection.protocol()Lokhttp3/Protocol;") { vm, _ in
            .object(UInt32(truncatingIfNeeded: vm.libraryStaticFields["okhttp3.Protocol.HTTP_1_1"] ?? 0))
        }

        for (method, part) in [("type", 0), ("subtype", 1)] {
            register("okhttp3.MediaType.\(method)()Ljava/lang/String;") { vm, args in
                let text = vm.payload(at: vm.handle(args, 0), as: String.self) ?? ""
                let pieces = text.split(separator: ";").first.map { String($0) }?.split(separator: "/", maxSplits: 1).map(String.init) ?? []
                return .object(vm.stringHandle(part < pieces.count ? pieces[part] : ""))
            }
        }
        register("okhttp3.MediaType.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: String.self) ?? ""))
        }
        register("okhttp3.MediaType$Companion.get(Ljava/lang/String;)Lokhttp3/MediaType;") { vm, args in
            .object(vm.allocateForeign("okhttp3.MediaType", vm.text(args, 1)))
        }
        register("okhttp3.MediaType$Companion.toMediaType(Ljava/lang/String;)Lokhttp3/MediaType;") { vm, args in
            .object(vm.allocateForeign("okhttp3.MediaType", vm.text(args, 1)))
        }
        register("okhttp3.MediaType$Companion.toMediaTypeOrNull(Ljava/lang/String;)Lokhttp3/MediaType;") { vm, args in
            let text = vm.text(args, 1)
            guard text.contains("/") else { return .object(0) }
            return .object(vm.allocateForeign("okhttp3.MediaType", text))
        }
        register("okhttp3.RequestBody$Companion.create(Ljava/lang/String;Lokhttp3/MediaType;)Lokhttp3/RequestBody;") { vm, args in
            let text = vm.string(at: vm.handle(args, 1)) ?? ""
            let type = vm.payload(at: vm.handle(args, 2), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(Data(text.utf8), contentType: type)))
        }
        register("okhttp3.RequestBody$Companion.create([BLokhttp3/MediaType;II)Lokhttp3/RequestBody;") { vm, args in
            var data = Data()
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            let type = vm.payload(at: vm.handle(args, 2), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(data, contentType: type)))
        }
        register("okhttp3.RequestBody$Companion.create$default(Lokhttp3/RequestBody$Companion;[BLokhttp3/MediaType;IIILjava/lang/Object;)Lokhttp3/RequestBody;") { vm, args in
            var data = Data()
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            let type = vm.payload(at: vm.handle(args, 2), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(data, contentType: type)))
        }
        register("okhttp3.RequestBody$Companion.create$default(Lokhttp3/RequestBody$Companion;Ljava/lang/String;Lokhttp3/MediaType;IILjava/lang/Object;)Lokhttp3/RequestBody;") { vm, args in
            let text = vm.string(at: vm.handle(args, 1)) ?? ""
            let type = vm.payload(at: vm.handle(args, 2), as: String.self)
            return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(Data(text.utf8), contentType: type)))
        }
        for suffix in ["", "$default"] {
            let extra = suffix.isEmpty ? "" : "ILjava/lang/Object;"
            register("okhttp3.RequestBody$Companion.toRequestBody\(suffix)(Lokhttp3/RequestBody$Companion;Ljava/lang/String;Lokhttp3/MediaType;\(extra))Lokhttp3/RequestBody;") { vm, args in
                let text = vm.string(at: vm.handle(args, 1)) ?? ""
                let type = vm.payload(at: vm.handle(args, 2), as: String.self)
                return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(Data(text.utf8), contentType: type)))
            }
            register("okhttp3.RequestBody$Companion.toRequestBody\(suffix)(Lokhttp3/RequestBody$Companion;[BLokhttp3/MediaType;\(extra))Lokhttp3/RequestBody;") { vm, args in
                var data = Data()
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
                }
                let type = vm.payload(at: vm.handle(args, 2), as: String.self)
                return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(data, contentType: type)))
            }
            register("okhttp3.RequestBody$Companion.toRequestBody\(suffix)(Lokhttp3/RequestBody$Companion;Lokio/ByteString;Lokhttp3/MediaType;\(extra))Lokhttp3/RequestBody;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 1), as: NativeSource.self)?.data ?? Data()
                let type = vm.payload(at: vm.handle(args, 2), as: String.self)
                return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(data, contentType: type)))
            }
            register("okhttp3.RequestBody$Companion.toRequestBody\(suffix)(Lokhttp3/RequestBody$Companion;[BLokhttp3/MediaType;II\(extra))Lokhttp3/RequestBody;") { vm, args in
                var data = Data()
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    let offset = Int(vm.int(args, 3))
                    let count = Int(vm.int(args, 4))
                    let words = array.words
                    if offset >= 0, count >= 0, offset + count <= words.count {
                        data = Data(words[offset..<(offset + count)].map { UInt8(truncatingIfNeeded: $0) })
                    } else {
                        data = Data(words.map { UInt8(truncatingIfNeeded: $0) })
                    }
                }
                let type = vm.payload(at: vm.handle(args, 2), as: String.self)
                return .object(vm.allocateForeign("okhttp3.RequestBody", NativeRequestBody(data, contentType: type)))
            }
        }
        for owner in ["okhttp3.internal._UtilJvmKt", "okhttp3.internal.UtilKt", "okhttp3.internal.InternalKt", "okhttp3.internal.Util"] {
            register("\(owner).getCommonEmptyRequestBody()Lokhttp3/RequestBody;") { vm, _ in
                .object(vm.allocateForeign(
                    "okhttp3.RequestBody",
                    NativeRequestBody(Data(), contentType: nil)
                ))
            }
        }
        register("okhttp3.Headers$Companion.headersOf([Ljava/lang/String;)Lokhttp3/Headers;") { vm, args in
            let headers = NativeHeaders()
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                var index = 0
                while index + 1 < array.words.count {
                    headers.entries.append((vm.text(array.words, index), vm.text(array.words, index + 1)))
                    index += 2
                }
            }
            return .object(vm.allocateForeign("okhttp3.Headers", headers))
        }
        register("okhttp3.ResponseBody$Companion.create(Lokio/BufferedSource;Lokhttp3/MediaType;J)Lokhttp3/ResponseBody;") { vm, args in
            var data = Data()
            if let source = vm.payload(at: vm.handle(args, 1), as: NativeSource.self) {
                data = source.data
            } else if let direct = vm.payload(at: vm.handle(args, 1), as: Data.self) {
                data = direct
            }
            return .object(vm.allocateForeign("okhttp3.ResponseBody", data))
        }
        register("okhttp3.ResponseBody$Companion.create(Ljava/lang/String;Lokhttp3/MediaType;)Lokhttp3/ResponseBody;") { vm, args in
            let text = vm.string(at: vm.handle(args, 1)) ?? ""
            return .object(vm.allocateForeign("okhttp3.ResponseBody", Data(text.utf8)))
        }
        register("okhttp3.OkHttpClient.cookieJar()Lokhttp3/CookieJar;") { vm, _ in
            .object(vm.runtimeInstance("okhttp3.CookieJar"))
        }
        register("okhttp3.CookieJar.loadForRequest(Lokhttp3/HttpUrl;)Ljava/util/List;") { vm, args in
            let url = try vm.url(args, 1, "CookieJar.loadForRequest")
            guard let parsed = URL(string: url.string) else { return .object(vm.listHandle([])) }
            let handles = WebCookieStore.shared.cookies(for: parsed).map { cookie in
                vm.allocateForeign("okhttp3.Cookie", NativeCookie(cookie))
            }
            return .object(vm.listHandle(handles))
        }
        register("okhttp3.CookieJar.saveFromResponse(Lokhttp3/HttpUrl;Ljava/util/List;)V") { vm, args in
            let list = try vm.list(args, 2, "CookieJar.saveFromResponse")
            for item in list.items {
                guard let cookie = vm.payload(at: item, as: NativeCookie.self) else { continue }
                WebCookieStore.shared.store(cookie.stored)
            }
            return .void
        }
        register("okhttp3.Cookie$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Cookie.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeCookieBuilder()
            return .void
        }
        for field in ["name", "value", "domain", "path"] {
            register("okhttp3.Cookie$Builder.\(field)(Ljava/lang/String;)Lokhttp3/Cookie$Builder;") { vm, args in
                guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeCookieBuilder.self) else {
                    throw InterpreterError.malformed("Cookie.Builder.\(field)")
                }
                let text = vm.text(args, 1)
                switch field {
                case "name": builder.name = text
                case "value": builder.value = text
                case "domain": builder.domain = text
                case "path": builder.path = text
                default: break
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.Cookie$Builder.expiresAt(J)Lokhttp3/Cookie$Builder;") { vm, args in
            guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeCookieBuilder.self) else {
                throw InterpreterError.malformed("Cookie.Builder.expiresAt")
            }
            builder.expiresAt = vm.long(args, 1)
            return .object(vm.handle(args, 0))
        }
        for field in ["secure", "httpOnly"] {
            register("okhttp3.Cookie$Builder.\(field)()Lokhttp3/Cookie$Builder;") { vm, args in
                guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeCookieBuilder.self) else {
                    throw InterpreterError.malformed("Cookie.Builder.\(field)")
                }
                if field == "secure" { builder.secure = true } else { builder.httpOnly = true }
                return .object(vm.handle(args, 0))
            }
        }
        register("okhttp3.Cookie$Builder.build()Lokhttp3/Cookie;") { vm, args in
            guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeCookieBuilder.self) else {
                throw InterpreterError.malformed("Cookie.Builder.build")
            }
            let stored = StoredCookie(
                name: builder.name,
                value: builder.value,
                domain: builder.domain,
                path: builder.path.isEmpty ? "/" : builder.path,
                expiresAt: builder.expiresAt.map { Double($0) / 1000 },
                secure: builder.secure,
                httpOnly: builder.httpOnly
            )
            return .object(vm.allocateForeign("okhttp3.Cookie", NativeCookie(stored)))
        }
        for owner in ["okhttp3.Cookie"] {
            register("\(owner).name()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.name ?? ""))
            }
            register("\(owner).getName()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.name ?? ""))
            }
            register("\(owner).value()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.value ?? ""))
            }
            register("\(owner).getValue()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.value ?? ""))
            }
            register("\(owner).domain()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.domain ?? ""))
            }
            register("\(owner).path()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.path ?? "/"))
            }
            register("\(owner).expiresAt()J") { vm, args in
                guard let cookie = vm.payload(at: vm.handle(args, 0), as: NativeCookie.self),
                      let expires = cookie.stored.expiresAt
                else { return .long(0) }
                return .long(Int64(expires * 1000))
            }
            register("\(owner).secure()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.secure == true ? 1 : 0)
            }
            register("\(owner).httpOnly()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.httpOnly == true ? 1 : 0)
            }
            register("\(owner).persistent()Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self)?.stored.expiresAt != nil ? 1 : 0)
            }
            register("\(owner).matches(Lokhttp3/HttpUrl;)Z") { vm, args in
                .int(vm.payload(at: vm.handle(args, 0), as: NativeCookie.self) != nil ? 1 : 0)
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                guard let cookie = vm.payload(at: vm.handle(args, 0), as: NativeCookie.self) else {
                    return .object(vm.stringHandle(""))
                }
                return .object(vm.stringHandle("\(cookie.stored.name)=\(cookie.stored.value)"))
            }
        }

        // The headers a source sends before its own are added.
        register("eu.kanade.tachiyomi.source.online.HttpSource.headersBuilder()Lokhttp3/Headers$Builder;") { vm, _ in
            let headers = NativeHeaders()
            headers.entries.append(("User-Agent", browserUserAgent))
            return .object(vm.allocateForeign("okhttp3.Headers$Builder", headers))
        }

        // A response body read as a stream, for extensions that use Okio.
        register("okhttp3.ResponseBody.source()Lokio/BufferedSource;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: Data.self) ?? Data()
            return .object(vm.allocateForeign("okio.BufferedSource", NativeSource(data)))
        }
        for owner in ["okio.BufferedSource", "okio.Buffer"] {
            register("\(owner).readUtf8()Ljava/lang/String;") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .object(0) }
                let text = String(decoding: source.remaining, as: UTF8.self)
                source.offset = source.data.count
                return .object(vm.stringHandle(text))
            }
            register("\(owner).readUtf8Line()Ljava/lang/String;") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .object(0) }
                guard source.offset < source.data.count else { return .object(0) }
                let rest = [UInt8](source.remaining)
                if let newline = rest.firstIndex(of: 0x0A) {
                    let line = String(decoding: rest[..<newline], as: UTF8.self)
                    source.offset += newline + 1
                    return .object(vm.stringHandle(line))
                }
                source.offset = source.data.count
                return .object(vm.stringHandle(String(decoding: rest, as: UTF8.self)))
            }
            register("\(owner).exhausted()Z") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .int(1) }
                return .int(source.offset >= source.data.count ? 1 : 0)
            }
            register("\(owner).readByteArray()[B") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .object(0) }
                let words = [UInt8](source.remaining).map { UInt32($0) }
                source.offset = source.data.count
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: words))))
            }
            register("\(owner).close()V") { _, _ in .void }
            register("\(owner).readString(Ljava/nio/charset/Charset;)Ljava/lang/String;") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .object(0) }
                let text = String(decoding: source.remaining, as: UTF8.self)
                source.offset = source.data.count
                return .object(vm.stringHandle(text))
            }
            register("\(owner).readByteString()Lokio/ByteString;") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .object(0) }
                let bytes = source.remaining
                source.offset = source.data.count
                return .object(vm.allocateForeign("okio.ByteString", NativeSource(bytes)))
            }
        }
        register("okio.BufferedSource.buffer()Lokio/Buffer;") { vm, args in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
            return .object(vm.allocateForeign("okio.Buffer", NativeSource(source)))
        }
        register("okio.BufferedSource.inputStream()Ljava/io/InputStream;") { vm, args in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
            return .object(vm.allocateForeign("java.io.InputStream", source))
        }
        register("okio.BufferedSource.peek()Lokio/BufferedSource;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("okio.BufferedSource.request(J)Z") { vm, args in
            guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .int(0) }
            let wanted = vm.long(args, 1)
            return .int(Int64(source.data.count - source.offset) >= wanted ? 1 : 0)
        }
        register("okio.ByteString$Companion.encodeUtf8(Ljava/lang/String;)Lokio/ByteString;") { vm, args in
            .object(vm.allocateForeign("okio.ByteString", NativeSource(Data(vm.text(args, 0).utf8))))
        }
        register("okio.ByteString.encodeUtf8()Lokio/ByteString;") { vm, args in
            .object(vm.allocateForeign("okio.ByteString", NativeSource(Data(vm.text(args, 0).utf8))))
        }
        for (name, algorithm) in [("sha256", "SHA-256"), ("sha512", "SHA-512"), ("sha1", "SHA-1"), ("md5", "MD5")] {
            register("okio.ByteString.\(name)()Lokio/ByteString;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
                let digest = NativeDigest(algorithm)
                digest.data = data
                return .object(vm.allocateForeign("okio.ByteString", NativeSource(Data(digest.value))))
            }
        }
        register("okio.ByteString.utf8()Ljava/lang/String;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
            return .object(vm.stringHandle(String(decoding: data, as: UTF8.self)))
        }
        register("okio.ByteString.toByteArray()[B") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
            let words = data.map { UInt32($0) }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: words))))
        }
        register("okio.ByteString.hex()Ljava/lang/String;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
            return .object(vm.stringHandle(data.map { String(format: "%02x", $0) }.joined()))
        }
        register("okio.ByteString.size()I") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
            return .int(Int32(data.count))
        }
        register("okio.ByteString.base64()Ljava/lang/String;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
            return .object(vm.stringHandle(data.base64EncodedString()))
        }
        for owner in ["okio.Buffer", "okio.BufferedSink"] {
            register("\(owner).writeUtf8(Ljava/lang/String;)Lokio/Buffer;") { vm, args in
                let text = vm.text(args, 1)
                if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                    source.data.append(Data(text.utf8))
                }
                return .object(vm.handle(args, 0))
            }
            register("\(owner).write(Ljava/lang/String;Ljava/nio/charset/Charset;)Lokio/Buffer;") { vm, args in
                let text = vm.text(args, 1)
                if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                    source.data.append(Data(text.utf8))
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("okio.Buffer.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Buffer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSource(Data())
            return .void
        }
        register("okio.Buffer.write([B)Lokio/Buffer;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self),
               case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                source.data.append(Data(array.words.map { UInt8(truncatingIfNeeded: $0) }))
            }
            return .object(vm.handle(args, 0))
        }
        register("okio.Buffer.writeByte(I)Lokio/Buffer;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                source.data.append(UInt8(truncatingIfNeeded: vm.int(args, 1)))
            }
            return .object(vm.handle(args, 0))
        }
        register("okio.Buffer.write(Lokio/ByteString;)Lokio/Buffer;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self),
               let bytes = vm.payload(at: vm.handle(args, 1), as: NativeSource.self) {
                source.data.append(bytes.data)
            }
            return .object(vm.handle(args, 0))
        }
        register("okio.Buffer.size()J") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.data ?? Data()
            return .long(Int64(data.count))
        }
        register("okio.Buffer.clear()Lokio/Buffer;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                source.data = Data()
                source.offset = 0
            }
            return .object(vm.handle(args, 0))
        }
        register("okio.Buffer.flush()V") { _, _ in .void }
        for (method, kind) in [
            ("write([B)Lokio/BufferedSink;", "bytes"),
            ("write(Lokio/ByteString;)Lokio/BufferedSink;", "byteString"),
            ("writeByte(I)Lokio/BufferedSink;", "byte"),
            ("writeUtf8(Ljava/lang/String;)Lokio/BufferedSink;", "utf8"),
        ] {
            register("okio.BufferedSink.\(method)") { vm, args in
                guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else {
                    return .object(vm.handle(args, 0))
                }
                switch kind {
                case "bytes":
                    if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                        source.data.append(contentsOf: array.words.map { UInt8(truncatingIfNeeded: $0) })
                    }
                case "byteString":
                    if let bytes = vm.payload(at: vm.handle(args, 1), as: NativeSource.self) {
                        source.data.append(bytes.data)
                    }
                case "byte":
                    source.data.append(UInt8(truncatingIfNeeded: vm.int(args, 1)))
                default:
                    source.data.append(Data(vm.text(args, 1).utf8))
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("okio.Buffer.readByte()B") { vm, args in
            guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self),
                  source.offset < source.data.count
            else { return .int(-1) }
            let byte = source.data[source.offset]
            source.offset += 1
            return .int(Int32(Int8(bitPattern: byte)))
        }
        register("okio.Buffer.read([BJ)J") { vm, args in
            guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self),
                  case .array(let array)? = vm.object(at: vm.handle(args, 1))
            else { return .long(-1) }
            let count = Int(min(vm.long(args, 2), Int64(array.words.count)))
            let available = max(source.data.count - source.offset, 0)
            let taken = min(count, available)
            if taken == 0 { return .long(-1) }
            let slice = [UInt8](source.data[source.offset..<(source.offset + taken)])
            for (index, byte) in slice.enumerated() {
                array.words[index] = UInt32(byte)
            }
            source.offset += taken
            return .long(Int64(taken))
        }
        register("okio.Buffer.skip(J)V") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                source.offset = min(source.data.count, source.offset + Int(vm.long(args, 1)))
            }
            return .void
        }
        register("okio.Okio.buffer(Lokio/Source;)Lokio/BufferedSource;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                return .object(vm.allocateForeign("okio.BufferedSource", NativeSource(source.remaining)))
            }
            if let data = vm.payload(at: vm.handle(args, 0), as: Data.self) {
                return .object(vm.allocateForeign("okio.BufferedSource", NativeSource(data)))
            }
            return .object(0)
        }
        register("okio.Buffer.getByte(J)B") { vm, args in
            guard let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) else { return .int(0) }
            let index = Int(vm.long(args, 1))
            guard source.data.indices.contains(index) else { return .int(0) }
            return .int(Int32(Int8(bitPattern: source.data[index])))
        }
        register("okio.BufferedSource.getBuffer()Lokio/Buffer;") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
            return .object(vm.allocateForeign("okio.Buffer", NativeSource(data)))
        }
        register("okio.InflaterSource.<init>(Lokio/Source;Ljava/util/zip/Inflater;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("InflaterSource.<init>") }
            vm.foreign[vm.handle(args, 0)] = NSNull()
            return .void
        }
        register("okio.Okio.sink$default(Ljava/io/File;ZILjava/lang/Object;)Lokio/Sink;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            return .object(vm.allocateForeign(
                "okio.Sink",
                NativeSource(Data(), fileURL: URL(fileURLWithPath: path))
            ))
        }
        register("okio.Okio.sink(Ljava/io/File;Z)Lokio/Sink;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            return .object(vm.allocateForeign(
                "okio.Sink",
                NativeSource(Data(), fileURL: URL(fileURLWithPath: path))
            ))
        }
        register("okio.Okio.buffer(Lokio/Sink;)Lokio/BufferedSink;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                return .object(vm.allocateForeign("okio.Buffer", source))
            }
            return .object(vm.allocateForeign("okio.Buffer", NativeSource(Data())))
        }
        register("okio.Okio.source(Ljava/io/File;)Lokio/Source;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
            return .object(vm.allocateForeign("okio.Source", NativeSource(data)))
        }
        register("com.squareup.zstd.okio.OkioZstd.zstdCompress(Lokio/Sink;)Lokio/Sink;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("com.squareup.zstd.okio.OkioZstd.zstdDecompress(Lokio/Source;)Lokio/Source;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("okio.Okio.source(Ljava/io/InputStream;)Lokio/Source;") { vm, args in
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self) {
                return .object(vm.allocateForeign("okio.Source", NativeSource(source.remaining)))
            }
            if let data = vm.payload(at: vm.handle(args, 0), as: Data.self) {
                return .object(vm.allocateForeign("okio.Source", NativeSource(data)))
            }
            return .object(0)
        }
    }

    // MARK: - Helpers

    func url(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeHttpUrl {
        guard let url = payload(at: handle(arguments, index), as: NativeHttpUrl.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a URL")
        }
        return url
    }

    func urlHandle(_ text: String) -> RuntimeValue {
        guard let url = NativeHttpUrl(text) else { return .object(0) }
        return .object(allocateForeign("okhttp3.HttpUrl", url))
    }

    /// The key a request's tags are filed under: the descriptor of the class
    /// the tag is asked for, and "" for a tag set without one.
    func tagKey(_ handle: UInt32) -> String {
        if case .classObject(let descriptor)? = object(at: handle) { return descriptor }
        return ""
    }

    /// What a request body holds — its bytes and the type it is sent as —
    /// from the runtime's own body, or from one an extension wrote itself:
    /// a subclass of RequestBody is asked for its type and its bytes.
    func requestBodyPieces(_ handle: UInt32) -> (data: Data, contentType: String?)? {
        if handle == 0 { return nil }
        if let body = payload(at: handle, as: NativeRequestBody.self) { return (body.data, body.contentType) }
        if let data = payload(at: handle, as: Data.self) { return (data, nil) }
        if let text = string(at: handle) { return (Data(text.utf8), nil) }
        guard case .instance? = object(at: handle) else { return nil }

        var type: String? = nil
        if let outcome = try? call(method: "contentType", descriptor: "()Lokhttp3/MediaType;", on: handle),
           case .object(let mediaType) = outcome.value, mediaType != 0 {
            type = payload(at: mediaType, as: String.self)
        }
        let buffer = allocateForeign("okio.Buffer", NativeSource(Data()))
        do {
            _ = try call(
                method: "writeTo",
                descriptor: "(Lokio/BufferedSink;)V",
                on: handle,
                arguments: [.object(buffer)]
            )
        } catch {
            if trace { recentOperations.append("writeTo failed: \(error.localizedDescription)") }
            if ProcessInfo.processInfo.environment["YOMU_HTTP_TRACE"] != nil {
                print("[http] a request body's writeTo failed: \(error.localizedDescription) at \(lastFailureStack.joined(separator: " <- "))")
            }
        }
        let data = payload(at: buffer, as: NativeSource.self)?.data ?? Data()
        return (data, type)
    }

    func headers(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeHeaders {
        guard let headers = payload(at: handle(arguments, index), as: NativeHeaders.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not headers")
        }
        return headers
    }

    func request(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeRequest {
        guard let request = payload(at: handle(arguments, index), as: NativeRequest.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a request")
        }
        return request
    }

    func response(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeResponse {
        guard let response = payload(at: handle(arguments, index), as: NativeResponse.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a response")
        }
        return response
    }

    func cacheControlBuilder(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeCacheControl {
        guard let cache = payload(at: handle(arguments, index), as: NativeCacheControl.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a CacheControl builder")
        }
        return cache
    }

    func client(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeClient {
        guard let client = payload(at: handle(arguments, index), as: NativeClient.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a client")
        }
        return client
    }

    /// Runs a call through the client's interceptors, then the network.
    func runCall(_ call: NativeCall) throws -> UInt32 {
        let client = call.client ?? NativeClient()
        let interceptors = client.interceptors + client.networkInterceptors
        guard !interceptors.isEmpty else {
            return try perform(requestHandle: call.request)
        }
        let chain = NativeChain(
            client: client,
            interceptors: interceptors,
            index: 0,
            request: call.request
        )
        let chainHandle = allocateForeign("okhttp3.Interceptor$Chain", chain)
        return try chainProceed(chainHandle, request: call.request)
    }

    func chainProceed(_ chainHandle: UInt32, request: UInt32) throws -> UInt32 {
        guard let chain = payload(at: chainHandle, as: NativeChain.self) else {
            throw InterpreterError.malformed("Chain.proceed")
        }
        if chain.index < chain.interceptors.count {
            let interceptor = chain.interceptors[chain.index]
            let next = NativeChain(
                client: chain.client,
                interceptors: chain.interceptors,
                index: chain.index + 1,
                request: request
            )
            let nextHandle = allocateForeign("okhttp3.Interceptor$Chain", next)
            let outcome = try call(
                method: "intercept",
                descriptor: "(Lokhttp3/Interceptor$Chain;)Lokhttp3/Response;",
                on: interceptor,
                arguments: [.object(nextHandle)]
            )
            guard case .object(let response) = outcome.value else {
                throw InterpreterError.malformed("An interceptor returned \(outcome.text)")
            }
            return response
        }
        return try perform(requestHandle: request)
    }

    /// Makes the request for real: URLSession, synchronously, so a suspend
    /// function the interpreter is running can carry straight on. The cookies
    /// the store holds go out with it and the ones it sets stay; a page
    /// behind a challenge is opened in a browser view and asked again.
    func perform(requestHandle: UInt32) throws -> UInt32 {
        guard let request = payload(at: requestHandle, as: NativeRequest.self) else {
            throw InterpreterError.malformed("A call with a request that is not a request")
        }
        guard let url = URL(string: request.url.string) else {
            throw InterpreterError.javaException("IllegalArgumentException: unexpected url \(request.url.string)")
        }

        var result = try fetch(request: request, url: url, requestHandle: requestHandle)
        if looksLikeChallenge(result), let solve = webChallenge {
            let userAgent = request.headers.value("User-Agent") ?? browserUserAgent
            if let outcome = solve(url.absoluteString, userAgent) {
                for cookie in outcome.cookies {
                    WebCookieStore.shared.store(cookie)
                }
                result = try fetch(request: request, url: url, requestHandle: requestHandle)
            }
        }
        return allocateForeign("okhttp3.Response", result)
    }

    /// One trip to the network: the headers, the cookies either way, and the
    /// response as the extension reads it.
    private func fetch(request: NativeRequest, url: URL, requestHandle: UInt32) throws -> NativeResponse {
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method
        for (name, value) in request.headers.entries {
            urlRequest.addValue(value, forHTTPHeaderField: name)
        }
        if let body = request.body {
            urlRequest.httpBody = body
        }
        if let type = request.contentType, request.headers.value("Content-Type") == nil {
            urlRequest.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        if request.headers.value("User-Agent") == nil {
            urlRequest.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        }
        if request.headers.value("Cookie") == nil, let cookies = WebCookieStore.shared.header(for: url) {
            urlRequest.setValue(cookies, forHTTPHeaderField: "Cookie")
        }
        if ProcessInfo.processInfo.environment["YOMU_HTTP_TRACE"] != nil {
            var line = "[http] \(request.method) \(request.url.string) type=\(request.contentType ?? "-") headers=\(request.headers.entries.map { "\($0.0)=\($0.1)" }.joined(separator: "; "))"
            if let body = request.body {
                line += " body=\(String(decoding: body.prefix(400), as: UTF8.self).debugDescription)"
            }
            print(line)
        }

        let semaphore = DispatchSemaphore(value: 0)
        var result: NativeResponse?
        var responseURL: URLResponse?

        let task = URLSession.shared.dataTask(with: urlRequest) { data, response, error in
            defer { semaphore.signal() }
            responseURL = response

            guard let http = response as? HTTPURLResponse else {
                if let error {
                    result = NativeResponse(
                        code: 0,
                        message: error.localizedDescription,
                        headers: NativeHeaders(),
                        body: Data(),
                        request: requestHandle
                    )
                }
                return
            }

            let headers = NativeHeaders()
            for (key, value) in http.allHeaderFields {
                headers.entries.append(("\(key)", "\(value)"))
            }

            result = NativeResponse(
                code: http.statusCode,
                message: HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                headers: headers,
                body: data ?? Data(),
                request: requestHandle
            )
        }
        task.resume()
        semaphore.wait()

        guard let result else {
            throw InterpreterError.javaException("IOException: the request did not complete")
        }
        if ProcessInfo.processInfo.environment["YOMU_HTTP_TRACE"] != nil {
            print("[http] \(result.code) \(result.body.count) bytes <- \(request.url.string)")
        }
        // A redirect leaves the request that was answered standing at the
        // address it was answered from, the way OkHttp reports it.
        if let finalURL = (responseURL as? HTTPURLResponse)?.url,
           finalURL.absoluteString != url.absoluteString,
           let parsed = NativeHttpUrl(finalURL.absoluteString) {
            let redirected = request.copy()
            redirected.url = parsed
            result.request = allocateForeign("okhttp3.Request", redirected)
        }
        WebCookieStore.shared.store(response: responseURL, for: url)
        return result
    }

    /// Whether a response is the challenge page a browser has to clear — the
    /// 403 or 503 Cloudflare sends, or the 200 page some sites put in its place.
    private func looksLikeChallenge(_ response: NativeResponse) -> Bool {
        if response.headers.value("cf-mitigated")?.lowercased() == "challenge" { return true }
        let text = String(decoding: response.body.prefix(8192), as: UTF8.self).lowercased()
        if text.contains("challenge-platform") || text.contains("cf-chl")
            || text.contains("just a moment") || text.contains("checking your browser") {
            return response.code == 0 || response.code == 200 || response.code == 403 || response.code == 503
        }
        guard response.code == 403 || response.code == 503 else { return false }
        if text.contains("attention required") || text.contains("enable javascript and cookies") {
            return true
        }
        let server = response.headers.value("server")?.lowercased() ?? ""
        if text.contains("cloudflare") && (server.contains("cloudflare") || response.headers.value("cf-ray") != nil) {
            return true
        }
        return false
    }
}
