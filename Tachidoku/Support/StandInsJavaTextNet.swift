//
//  StandInsJavaTextNet.swift
//  Tachidoku
//
//  Text, regular expressions, charsets, encodings, URLs and JSON as Java
//  extensions use them: java.util.regex, java.nio.charset, java.util.Base64,
//  java.net, org.json, android.text.TextUtils and Html.
//

import Foundation

/// A compiled java.util.regex.Pattern.
final class NativePattern {
    let pattern: String
    let flags: Int32

    init(_ pattern: String, flags: Int32 = 0) {
        self.pattern = pattern
        self.flags = flags
    }
}

/// A java.util.regex.Matcher: a pattern, the text, and the last match found.
final class NativeMatcher {
    let pattern: String
    let flags: Int32
    let regex: NSRegularExpression?
    var input: String
    var current: NSTextCheckingResult?
    var cursor = 0

    init(_ pattern: String, flags: Int32, regex: NSRegularExpression?, input: String) {
        self.pattern = pattern
        self.flags = flags
        self.regex = regex
        self.input = input
    }

    var inputLength: Int {
        (input as NSString).length
    }

    func find(from start: Int) -> Bool {
        guard let regex else {
            current = nil
            return false
        }
        let length = inputLength
        let position = min(max(start, 0), length)
        guard position <= length else {
            current = nil
            return false
        }
        let match = regex.firstMatch(
            in: input,
            options: [],
            range: NSRange(location: position, length: length - position)
        )
        guard let match else {
            current = nil
            cursor = length + 1
            return false
        }
        current = match
        if match.range.length == 0 {
            cursor = min(match.range.location + 1, length + 1)
        } else {
            cursor = match.range.location + match.range.length
        }
        return true
    }

    func capture(_ index: Int) -> String? {
        guard let match = current, index >= 0, index < match.numberOfRanges else { return nil }
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return (input as NSString).substring(with: range)
    }

    func replace(_ replacement: String, firstOnly: Bool) -> String {
        guard let regex else { return input }
        let source = input as NSString
        let full = NSRange(location: 0, length: source.length)
        let matches = regex.matches(in: input, options: [], range: full)
        var result = ""
        var last = 0
        var count = 0
        for match in matches {
            if firstOnly, count > 0 { break }
            let range = match.range
            if range.location < last { continue }
            result += source.substring(with: NSRange(location: last, length: range.location - last))
            result += regex.replacementString(for: match, in: input, offset: 0, template: replacement)
            last = range.location + range.length
            count += 1
        }
        result += source.substring(from: last)
        return result
    }
}

/// A java.util.Base64 encoder or decoder.
final class NativeBase64Codec {
    let urlSafe: Bool
    let mime: Bool
    var padded: Bool

    init(urlSafe: Bool = false, mime: Bool = false, padded: Bool = true) {
        self.urlSafe = urlSafe
        self.mime = mime
        self.padded = padded
    }
}

/// A java.net.URL the runtime holds.
final class NativeURL {
    let text: String
    let components: URLComponents?

    init(_ text: String) {
        self.text = text
        components = URLComponents(string: text)
    }
}

/// A java.net.URLConnection for a plain URL.
final class NativeURLConnection {
    let url: NativeURL

    init(_ url: NativeURL) {
        self.url = url
    }
}

extension VirtualMachine {
    // MARK: - Installer

    func installJavaTextNetStandIns() {
        installJavaRegexStandIns()
        installJavaCharsetStandIns()
        installJavaBase64StandIns()
        installJavaNetStandIns()
        installOrgJsonStandIns()
        installAndroidTextStandIns()
    }

    // MARK: - java.util.regex

    private func installJavaRegexStandIns() {
        libraryStaticFields["java.util.regex.Pattern.UNIX_LINES"] = 1
        libraryStaticFields["java.util.regex.Pattern.CASE_INSENSITIVE"] = 2
        libraryStaticFields["java.util.regex.Pattern.COMMENTS"] = 4
        libraryStaticFields["java.util.regex.Pattern.MULTILINE"] = 8
        libraryStaticFields["java.util.regex.Pattern.LITERAL"] = 16
        libraryStaticFields["java.util.regex.Pattern.DOTALL"] = 32
        libraryStaticFields["java.util.regex.Pattern.UNICODE_CASE"] = 64
        libraryStaticFields["java.util.regex.Pattern.CANON_EQ"] = 128
        libraryStaticFields["java.util.regex.Pattern.UNICODE_CHARACTER_CLASS"] = 256

        register("java.util.regex.Pattern.compile(Ljava/lang/String;)Ljava/util/regex/Pattern;") { vm, args in
            .object(vm.allocateForeign("java.util.regex.Pattern", NativePattern(vm.text(args, 0))))
        }
        register("java.util.regex.Pattern.compile(Ljava/lang/String;I)Ljava/util/regex/Pattern;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.regex.Pattern",
                NativePattern(vm.text(args, 0), flags: vm.int(args, 1))
            ))
        }
        register("java.util.regex.Pattern.matcher(Ljava/lang/CharSequence;)Ljava/util/regex/Matcher;") { vm, args in
            guard let pattern = vm.payload(at: vm.handle(args, 0), as: NativePattern.self) else {
                throw InterpreterError.malformed("Pattern.matcher without a pattern")
            }
            let matcher = NativeMatcher(
                pattern.pattern,
                flags: pattern.flags,
                regex: vm.javaRegex(pattern.pattern, flags: pattern.flags),
                input: vm.broadSequenceText(vm.handle(args, 1))
            )
            return .object(vm.allocateForeign("java.util.regex.Matcher", matcher))
        }
        register("java.util.regex.Pattern.split(Ljava/lang/CharSequence;)[Ljava/lang/String;") { vm, args in
            guard let pattern = vm.payload(at: vm.handle(args, 0), as: NativePattern.self) else {
                return .object(vm.javaStringArray([]))
            }
            return .object(vm.javaStringArray(vm.javaRegexSplit(pattern.pattern, vm.broadSequenceText(vm.handle(args, 1)), limit: 0)))
        }
        register("java.util.regex.Pattern.split(Ljava/lang/CharSequence;I)[Ljava/lang/String;") { vm, args in
            guard let pattern = vm.payload(at: vm.handle(args, 0), as: NativePattern.self) else {
                return .object(vm.javaStringArray([]))
            }
            return .object(vm.javaStringArray(vm.javaRegexSplit(
                pattern.pattern,
                vm.broadSequenceText(vm.handle(args, 1)),
                limit: Int(vm.int(args, 2))
            )))
        }
        register("java.util.regex.Pattern.pattern()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativePattern.self)?.pattern ?? ""))
        }
        register("java.util.regex.Pattern.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativePattern.self)?.pattern ?? ""))
        }
        register("java.util.regex.Pattern.flags()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativePattern.self)?.flags ?? 0)
        }
        register("java.util.regex.Pattern.matches(Ljava/lang/String;Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.javaRegexMatches(vm.text(args, 0), vm.broadSequenceText(vm.handle(args, 1))) ? 1 : 0)
        }
        register("java.util.regex.Pattern.quote(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(NSRegularExpression.escapedPattern(for: vm.text(args, 0))))
        }

        register("java.util.regex.Matcher.find()Z") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) else { return .int(0) }
            return .int(matcher.find(from: matcher.cursor) ? 1 : 0)
        }
        register("java.util.regex.Matcher.find(I)Z") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) else { return .int(0) }
            return .int(matcher.find(from: Int(vm.int(args, 1))) ? 1 : 0)
        }
        register("java.util.regex.Matcher.matches()Z") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) else { return .int(0) }
            let ns = matcher.input as NSString
            let full = NSRange(location: 0, length: ns.length)
            guard let regex = matcher.regex,
                  let match = regex.firstMatch(in: matcher.input, options: [], range: full),
                  match.range.location == 0, match.range.length == full.length else { return .int(0) }
            matcher.current = match
            matcher.cursor = full.length + 1
            return .int(1)
        }
        register("java.util.regex.Matcher.lookingAt()Z") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) else { return .int(0) }
            let ns = matcher.input as NSString
            let full = NSRange(location: 0, length: ns.length)
            guard let regex = matcher.regex,
                  let match = regex.firstMatch(in: matcher.input, options: [.anchored], range: full) else {
                return .int(0)
            }
            matcher.current = match
            return .int(1)
        }
        register("java.util.regex.Matcher.group()Ljava/lang/String;") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let text = matcher.capture(0) else { return .object(0) }
            return .object(vm.stringHandle(text))
        }
        register("java.util.regex.Matcher.group(I)Ljava/lang/String;") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let text = matcher.capture(Int(vm.int(args, 1))) else { return .object(0) }
            return .object(vm.stringHandle(text))
        }
        register("java.util.regex.Matcher.group(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let regex = matcher.regex, let match = matcher.current else { return .object(0) }
            let name = vm.text(args, 1)
            let range = regex.rangeOfFirstMatch(
                in: matcher.input,
                options: [],
                range: match.range
            )
            guard range.location != NSNotFound else { return .object(0) }
            return .object(vm.stringHandle((matcher.input as NSString).substring(with: range)))
        }
        register("java.util.regex.Matcher.groupCount()I") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let regex = matcher.regex else { return .int(0) }
            return .int(Int32(regex.numberOfCaptureGroups))
        }
        register("java.util.regex.Matcher.start()I") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let match = matcher.current else { return .int(-1) }
            return .int(Int32(match.range.location))
        }
        register("java.util.regex.Matcher.start(I)I") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let match = matcher.current else { return .int(-1) }
            let range = match.range(at: Int(vm.int(args, 1)))
            return .int(range.location == NSNotFound ? -1 : Int32(range.location))
        }
        register("java.util.regex.Matcher.end()I") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let match = matcher.current else { return .int(-1) }
            return .int(Int32(match.range.location + match.range.length))
        }
        register("java.util.regex.Matcher.end(I)I") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self),
                  let match = matcher.current else { return .int(-1) }
            let range = match.range(at: Int(vm.int(args, 1)))
            return .int(range.location == NSNotFound ? -1 : Int32(range.location + range.length))
        }
        register("java.util.regex.Matcher.replaceAll(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(matcher.replace(vm.text(args, 1), firstOnly: false)))
        }
        register("java.util.regex.Matcher.replaceFirst(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(matcher.replace(vm.text(args, 1), firstOnly: true)))
        }
        register("java.util.regex.Matcher.reset()Ljava/util/regex/Matcher;") { vm, args in
            if let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) {
                matcher.cursor = 0
                matcher.current = nil
            }
            return .object(vm.handle(args, 0))
        }
        register("java.util.regex.Matcher.reset(Ljava/lang/CharSequence;)Ljava/util/regex/Matcher;") { vm, args in
            if let matcher = vm.payload(at: vm.handle(args, 0), as: NativeMatcher.self) {
                matcher.input = vm.broadSequenceText(vm.handle(args, 1))
                matcher.cursor = 0
                matcher.current = nil
            }
            return .object(vm.handle(args, 0))
        }
        register("java.util.regex.Matcher.quoteReplacement(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "$", with: "\\$")
            return .object(vm.stringHandle(text))
        }
        register("java.util.regex.Matcher.hitEnd()Z") { _, _ in .int(0) }
        register("java.util.regex.Matcher.region(II)Ljava/util/regex/Matcher;") { vm, args in
            .object(vm.handle(args, 0))
        }
    }

    // MARK: - Charset

    private func installJavaCharsetStandIns() {
        let charset = "java.nio.charset.Charset"
        for (field, name) in [
            ("UTF_8", "UTF-8"), ("ISO_8859_1", "ISO-8859-1"), ("US_ASCII", "US-ASCII"),
            ("UTF_16", "UTF-16"), ("UTF_16BE", "UTF-16BE"), ("UTF_16LE", "UTF-16LE"),
        ] {
            let handle = allocateForeign(charset, NativeCharset(name))
            libraryStaticFields["java.nio.charset.StandardCharsets.\(field)"] = UInt64(handle)
            libraryStaticFields["java.nio.charset.Charset.\(field)"] = UInt64(handle)
            libraryStaticFields["kotlin.text.Charsets.\(field)"] = UInt64(handle)
        }
        register("\(charset).forName(Ljava/lang/String;)\(charset);") { vm, args in
            .object(vm.allocateForeign(charset, NativeCharset(vm.broadNormalizedCharset(vm.text(args, 0)))))
        }
        register("\(charset).defaultCharset()\(charset);") { vm, _ in
            .object(vm.allocateForeign(charset, NativeCharset("UTF-8")))
        }
        register("\(charset).isSupported(Ljava/lang/String;)Z") { vm, args in
            let name = vm.broadNormalizedCharset(vm.text(args, 0))
            let supported = ["UTF-8", "ISO-8859-1", "US-ASCII", "UTF-16", "UTF-16BE", "UTF-16LE"]
            return .int(supported.contains(name) ? 1 : 0)
        }
        register("\(charset).name()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.broadCharsetName(vm.handle(args, 0))))
        }
        register("\(charset).displayName()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.broadCharsetName(vm.handle(args, 0))))
        }
        register("\(charset).displayName(Ljava/util/Locale;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.broadCharsetName(vm.handle(args, 0))))
        }
        register("\(charset).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.broadCharsetName(vm.handle(args, 0))))
        }
        register("\(charset).equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.broadCharsetName(vm.handle(args, 0))
            let right = vm.broadCharsetName(vm.handle(args, 1))
            return .int(left.caseInsensitiveCompare(right) == .orderedSame ? 1 : 0)
        }
        register("\(charset).hashCode()I") { vm, args in
            .int(vm.valueHash(vm.stringHandle(vm.broadCharsetName(vm.handle(args, 0)))))
        }
        register("\(charset).compareTo(\(charset);)I") { vm, args in
            let left = vm.broadCharsetName(vm.handle(args, 0))
            let right = vm.broadCharsetName(vm.handle(args, 1))
            return .int(vm.javaCompare(left, right))
        }
        register("\(charset).aliases()Ljava/util/Set;") { vm, args in
            let name = vm.broadCharsetName(vm.handle(args, 0))
            var names = [vm.stringHandle(name)]
            switch vm.broadNormalizedCharset(name) {
            case "UTF-8": names += [vm.stringHandle("UTF8"), vm.stringHandle("utf8")]
            case "ISO-8859-1": names += [vm.stringHandle("ISO8859-1"), vm.stringHandle("latin1")]
            default: break
            }
            return .object(vm.listHandle(names))
        }
        register("\(charset).canEncode()Z") { _, _ in .int(1) }
        register("\(charset).contains(\(charset);)Z") { vm, args in
            let left = vm.broadCharsetName(vm.handle(args, 0)).uppercased()
            let right = vm.broadCharsetName(vm.handle(args, 1)).uppercased()
            return .int(left == right || right == "US-ASCII" || (left == "UTF-8" && right == "ISO-8859-1") ? 1 : 0)
        }
        register("java.nio.charset.StandardCharsets.toString()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("StandardCharsets"))
        }
    }

    // MARK: - Base64

    private func installJavaBase64StandIns() {
        let base64 = "java.util.Base64"
        for (factory, urlSafe, mime, returnType) in [
            ("getEncoder", false, false, "Ljava/util/Base64$Encoder;"),
            ("getDecoder", false, false, "Ljava/util/Base64$Decoder;"),
            ("getUrlEncoder", true, false, "Ljava/util/Base64$Encoder;"),
            ("getUrlDecoder", true, false, "Ljava/util/Base64$Decoder;"),
            ("getMimeEncoder", false, true, "Ljava/util/Base64$Encoder;"),
            ("getMimeDecoder", false, true, "Ljava/util/Base64$Decoder;"),
        ] {
            register("\(base64).\(factory)()\(returnType)") { vm, _ in
                let className = returnType.contains("Encoder") ? "java.util.Base64$Encoder" : "java.util.Base64$Decoder"
                return .object(vm.allocateForeign(className, NativeBase64Codec(urlSafe: urlSafe, mime: mime)))
            }
        }
        for owner in [base64, "\(base64)$Encoder", "\(base64)$Decoder"] {
            register("\(owner).encode([B)[B") { vm, args in
                let codec = vm.payload(at: vm.handle(args, 0), as: NativeBase64Codec.self) ?? NativeBase64Codec()
                return .object(vm.base64Encode(vm, args, codec, asString: false))
            }
            register("\(owner).encodeToString([B)Ljava/lang/String;") { vm, args in
                let codec = vm.payload(at: vm.handle(args, 0), as: NativeBase64Codec.self) ?? NativeBase64Codec()
                return .object(vm.base64Encode(vm, args, codec, asString: true))
            }
            register("\(owner).decode([B)[B") { vm, args in
                let codec = vm.payload(at: vm.handle(args, 0), as: NativeBase64Codec.self) ?? NativeBase64Codec()
                let data = vm.dataFromByteArray(vm.handle(args, 1))
                let decoded = vm.decodeBase64(data, codec: codec)
                return .object(vm.byteArray(decoded))
            }
            register("\(owner).decode(Ljava/lang/String;)[B") { vm, args in
                let codec = vm.payload(at: vm.handle(args, 0), as: NativeBase64Codec.self) ?? NativeBase64Codec()
                let decoded = vm.decodeBase64(Data(vm.text(args, 1).utf8), codec: codec)
                return .object(vm.byteArray(decoded))
            }
            register("\(owner).withoutPadding()Ljava/util/Base64$Encoder;") { vm, args in
                let source = vm.payload(at: vm.handle(args, 0), as: NativeBase64Codec.self) ?? NativeBase64Codec()
                return .object(vm.allocateForeign(
                    "java.util.Base64$Encoder",
                    NativeBase64Codec(urlSafe: source.urlSafe, mime: source.mime, padded: false)
                ))
            }
            register("\(owner).equals(Ljava/lang/Object;)Z") { vm, args in
                .int(vm.handle(args, 0) == vm.handle(args, 1) ? 1 : 0)
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle("java.util.Base64"))
            }
        }
        // android.util.Base64 extras beyond the existing decode/encode.
        for (method, descriptor) in [
            ("encode", "([BI)Ljava/lang/String;"),
            ("encodeToString", "([BI)Ljava/lang/String;"),
        ] {
            register("android.util.Base64.\(method)\(descriptor)") { vm, args in
                let data = vm.dataFromByteArray(vm.handle(args, 0))
                let flags = vm.int(args, 1)
                let urlSafe = flags & 8 != 0
                let noPadding = flags & 1 != 0
                let codec = NativeBase64Codec(urlSafe: urlSafe, padded: !noPadding)
                let text = vm.base64EncodeText(data, codec: codec)
                return .object(vm.stringHandle(text))
            }
        }
    }

    private func dataFromByteArray(_ handle: UInt32) -> Data {
        guard case .array(let array)? = object(at: handle) else { return Data() }
        return Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
    }

    private func base64EncodeText(_ data: Data, codec: NativeBase64Codec) -> String {
        if codec.urlSafe {
            var text = data.base64EncodedString()
            text = text
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
            if !codec.padded { text = text.replacingOccurrences(of: "=", with: "") }
            return text
        }
        var text = data.base64EncodedString()
        if !codec.padded { text = text.replacingOccurrences(of: "=", with: "") }
        if codec.mime {
            var lines: [String] = []
            var remaining = text
            while remaining.count > 76 {
                let line = String(remaining.prefix(76))
                lines.append(line)
                remaining = String(remaining.dropFirst(76))
            }
            if !remaining.isEmpty { lines.append(remaining) }
            text = lines.joined(separator: "\n")
        }
        return text
    }

    private func base64Encode(_ vm: VirtualMachine, _ args: [UInt32], _ codec: NativeBase64Codec, asString: Bool) -> UInt32 {
        let data = vm.dataFromByteArray(vm.handle(args, 1))
        let text = vm.base64EncodeText(data, codec: codec)
        if asString { return vm.stringHandle(text) }
        return vm.byteArray(Data(text.utf8))
    }

    private func decodeBase64(_ data: Data, codec: NativeBase64Codec) -> Data {
        var text = String(decoding: data, as: UTF8.self)
        text = text
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
        if codec.urlSafe {
            text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        }
        while text.count % 4 != 0 { text.append("=") }
        return Data(base64Encoded: text, options: [.ignoreUnknownCharacters]) ?? Data()
    }

    // MARK: - java.net

    private func installJavaNetStandIns() {
        // java.net.URI
        let uri = "java.net.URI"
        register("\(uri).create(Ljava/lang/String;)\(uri);") { vm, args in
            .object(vm.allocateForeign(uri, NativeURI(vm.text(args, 0))))
        }
        register("\(uri).getScheme()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            let scheme = value.text.split(separator: ":", maxSplits: 1).first.map(String.init) ?? ""
            return .object(scheme.isEmpty ? 0 : vm.stringHandle(scheme))
        }
        register("\(uri).getAuthority()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            guard let components = URLComponents(string: value.text), let host = components.host else {
                return .object(0)
            }
            if let user = components.user, let password = components.password {
                return .object(vm.stringHandle("\(user):\(password)@\(host)"))
            }
            if let port = components.port {
                return .object(vm.stringHandle("\(host):\(port)"))
            }
            return .object(vm.stringHandle(host))
        }
        register("\(uri).getHost()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self),
                  let host = URLComponents(string: value.text)?.host else { return .object(0) }
            return .object(vm.stringHandle(host))
        }
        register("\(uri).getPort()I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self),
                  let port = URLComponents(string: value.text)?.port else { return .int(-1) }
            return .int(Int32(port))
        }
        register("\(uri).getUserInfo()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self),
                  let components = URLComponents(string: value.text), let user = components.user else {
                return .object(0)
            }
            return .object(vm.stringHandle(components.password.map { "\(user):\($0)" } ?? user))
        }
        for method in ["getPath", "getRawPath"] {
            register("\(uri).\(method)()Ljava/lang/String;") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.path ?? ""
                return .object(path.isEmpty ? 0 : vm.stringHandle(path))
            }
        }
        for method in ["getQuery", "getRawQuery"] {
            register("\(uri).\(method)()Ljava/lang/String;") { vm, args in
                guard let query = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.query else {
                    return .object(0)
                }
                return .object(vm.stringHandle(query))
            }
        }
        for method in ["getFragment", "getRawFragment"] {
            register("\(uri).\(method)()Ljava/lang/String;") { vm, args in
                guard let fragment = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.fragment else {
                    return .object(0)
                }
                return .object(vm.stringHandle(fragment))
            }
        }
        register("\(uri).getSchemeSpecificPart()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            let text = value.text
            if let colon = text.firstIndex(of: ":") {
                return .object(vm.stringHandle(String(text[text.index(after: colon)...])))
            }
            return .object(vm.stringHandle(text))
        }
        register("\(uri).isAbsolute()Z") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .int(0) }
            return .int(value.text.contains(":") ? 1 : 0)
        }
        register("\(uri).toURL()Ljava/net/URL;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            return .object(vm.allocateForeign("java.net.URL", NativeURL(value.text)))
        }
        register("\(uri).resolve(Ljava/lang/String;)\(uri);") { vm, args in
            let base = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.text ?? ""
            let relative = vm.text(args, 1)
            let resolved = URL(string: relative, relativeTo: URL(string: base))?.absoluteString ?? relative
            return .object(vm.allocateForeign(uri, NativeURI(resolved)))
        }
        register("\(uri).resolve(\(uri);)\(uri);") { vm, args in
            let base = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.text ?? ""
            let relative = vm.payload(at: vm.handle(args, 1), as: NativeURI.self)?.text ?? ""
            let resolved = URL(string: relative, relativeTo: URL(string: base))?.absoluteString ?? relative
            return .object(vm.allocateForeign(uri, NativeURI(resolved)))
        }
        register("\(uri).normalize()\(uri);") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            return .object(vm.allocateForeign(uri, NativeURI(value.text)))
        }
        register("\(uri).equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.text
            let right = vm.payload(at: vm.handle(args, 1), as: NativeURI.self)?.text
            return .int(left != nil && left == right ? 1 : 0)
        }
        register("\(uri).hashCode()I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .int(0) }
            return .int(vm.valueHash(vm.stringHandle(value.text)))
        }
        register("\(uri).compareTo(\(uri);)I") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeURI.self)?.text ?? ""
            let right = vm.payload(at: vm.handle(args, 1), as: NativeURI.self)?.text ?? ""
            return .int(vm.javaCompare(left, right))
        }

        // java.net.URL
        let url = "java.net.URL"
        register("\(url).<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("URL.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeURL(vm.text(args, 1))
            return .void
        }
        register("\(url).<init>(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("URL.<init>") }
            let link = "\(vm.text(args, 1))://\(vm.text(args, 2))\(vm.text(args, 3))"
            vm.foreign[vm.handle(args, 0)] = NativeURL(link)
            return .void
        }
        register("\(url).<init>(Ljava/net/URL;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("URL.<init>") }
            let base = vm.payload(at: vm.handle(args, 1), as: NativeURL.self)?.text
                ?? vm.payload(at: vm.handle(args, 1), as: NativeResourceURL.self).map { "jar:file:///app.apk!/assets/\($0.name)" }
                ?? ""
            let relative = vm.text(args, 2)
            let resolved = URL(string: relative, relativeTo: URL(string: base))?.absoluteString ?? relative
            vm.foreign[vm.handle(args, 0)] = NativeURL(resolved)
            return .void
        }
        register("\(url).<init>(Ljava/net/URL;Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("URL.<init>") }
            let base = vm.payload(at: vm.handle(args, 1), as: NativeURL.self)?.text ?? ""
            let host = vm.text(args, 2)
            let file = vm.text(args, 3)
            let resolved = URL(string: file, relativeTo: URL(string: base))?.absoluteString ?? "\(base)\(file)"
            let oldHost = URL(string: base)?.host ?? ""
            let replaced = oldHost.isEmpty ? resolved : resolved.replacingOccurrences(of: "//\(oldHost)", with: "//\(host)")
            vm.foreign[vm.handle(args, 0)] = NativeURL(replaced)
            return .void
        }
        register("\(url).getProtocol()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self) else { return .object(0) }
            let proto = value.components?.scheme ?? value.text.split(separator: ":").first.map(String.init) ?? ""
            return .object(proto.isEmpty ? 0 : vm.stringHandle(proto))
        }
        register("\(url).getHost()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self),
                  let host = value.components?.host else { return .object(0) }
            return .object(vm.stringHandle(host))
        }
        register("\(url).getPort()I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self) else { return .int(-1) }
            return .int(Int32(value.components?.port ?? -1))
        }
        register("\(url).getDefaultPort()I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self) else { return .int(-1) }
            switch value.components?.scheme?.lowercased() {
            case "http": return .int(80)
            case "https": return .int(443)
            case "ftp": return .int(21)
            default: return .int(-1)
            }
        }
        for method in ["getPath", "getFile", "getQuery", "getRef", "getAuthority", "getUserInfo"] {
            register("\(url).\(method)()Ljava/lang/String;") { vm, args in
                guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self) else { return .object(0) }
                let result: String?
                switch method {
                case "getPath": result = value.components?.path
                case "getFile": result = value.components.map { ($0.path.isEmpty ? "" : $0.path) + ($0.query.map { "?\($0)" } ?? "") }
                case "getQuery": result = value.components?.query
                case "getRef": result = value.components?.fragment
                case "getAuthority":
                    if let host = value.components?.host {
                        result = value.components?.port.map { "\(host):\($0)" } ?? host
                    } else { result = nil }
                case "getUserInfo":
                    result = value.components?.user.map { user in
                        value.components?.password.map { "\(user):\($0)" } ?? user
                    }
                default: result = nil
                }
                guard let result, !result.isEmpty else { return .object(0) }
                return .object(vm.stringHandle(result))
            }
        }
        register("\(url).toString()Ljava/lang/String;") { vm, args in
            let handle = vm.handle(args, 0)
            if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                return .object(vm.stringHandle("jar:file:///app.apk!/assets/\(resource.name)"))
            }
            if let value = vm.payload(at: handle, as: NativeURL.self) {
                return .object(vm.stringHandle(value.text))
            }
            if let value = vm.payload(at: handle, as: NativeURI.self) {
                return .object(vm.stringHandle(value.text))
            }
            return .object(vm.stringHandle(vm.stringValue(of: handle)))
        }
        register("\(url).toExternalForm()Ljava/lang/String;") { vm, args in
            let handle = vm.handle(args, 0)
            if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                return .object(vm.stringHandle("jar:file:///app.apk!/assets/\(resource.name)"))
            }
            if let value = vm.payload(at: handle, as: NativeURL.self) {
                return .object(vm.stringHandle(value.text))
            }
            return .object(vm.stringHandle(vm.stringValue(of: handle)))
        }
        register("\(url).toURI()Ljava/net/URI;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self) else { return .object(0) }
            return .object(vm.allocateForeign(uri, NativeURI(value.text)))
        }
        register("\(url).equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeURL.self)?.text
            let right = vm.payload(at: vm.handle(args, 1), as: NativeURL.self)?.text
            return .int(left != nil && left == right ? 1 : 0)
        }
        register("\(url).hashCode()I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeURL.self) else { return .int(0) }
            return .int(vm.valueHash(vm.stringHandle(value.text)))
        }
        register("\(url).sameFile(Ljava/net/URL;)Z") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeURL.self)?.text
            let right = vm.payload(at: vm.handle(args, 1), as: NativeURL.self)?.text
            return .int(left != nil && left == right ? 1 : 0)
        }
        register("\(url).openStream()Ljava/io/InputStream;") { vm, args in
            let handle = vm.handle(args, 0)
            if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                guard let data = vm.packageResources(resource.name) else { return .object(0) }
                return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
            }
            guard let value = vm.payload(at: handle, as: NativeURL.self),
                  let data = vm.synchronousFetch(value.text) else { return .object(0) }
            return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
        }
        register("\(url).openConnection()Ljava/net/URLConnection;") { vm, args in
            let handle = vm.handle(args, 0)
            if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                return .object(vm.allocateForeign("java.net.URLConnection", resource))
            }
            guard let value = vm.payload(at: handle, as: NativeURL.self) else { return .object(0) }
            return .object(vm.allocateForeign("java.net.URLConnection", NativeURLConnection(value)))
        }
        register("java.net.URLConnection.getInputStream()Ljava/io/InputStream;") { vm, args in
            let handle = vm.handle(args, 0)
            if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                guard let data = vm.packageResources(resource.name) else { return .object(0) }
                return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
            }
            guard let connection = vm.payload(at: handle, as: NativeURLConnection.self),
                  let data = vm.synchronousFetch(connection.url.text) else { return .object(0) }
            return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
        }
        register("java.net.URLConnection.connect()V") { _, _ in .void }
        register("java.net.URLConnection.getURL()Ljava/net/URL;") { vm, args in
            guard let connection = vm.payload(at: vm.handle(args, 0), as: NativeURLConnection.self) else {
                return .object(0)
            }
            return .object(vm.allocateForeign("java.net.URL", connection.url))
        }

        // URLEncoder and URLDecoder
        let encoder = "java.net.URLEncoder"
        let decoder = "java.net.URLDecoder"
        register("\(encoder).encode(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaURLEncode(vm.text(args, 0), charset: "UTF-8")))
        }
        register("\(encoder).encode(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaURLEncode(vm.text(args, 0), charset: vm.text(args, 1))))
        }
        register("\(encoder).encode(Ljava/lang/String;Ljava/nio/charset/Charset;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaURLEncode(vm.text(args, 0), charset: vm.broadCharsetName(vm.handle(args, 1)))))
        }
        register("\(decoder).decode(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaURLDecode(vm.text(args, 0), charset: "UTF-8")))
        }
        register("\(decoder).decode(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaURLDecode(vm.text(args, 0), charset: vm.text(args, 1))))
        }
        register("\(decoder).decode(Ljava/lang/String;Ljava/nio/charset/Charset;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaURLDecode(vm.text(args, 0), charset: vm.broadCharsetName(vm.handle(args, 1)))))
        }
    }

    private func javaURLEncode(_ text: String, charset: String) -> String {
        let bytes = [UInt8](broadEncode(text, charset: charset))
        var result = ""
        let hex = Array("0123456789ABCDEF")
        for byte in bytes {
            switch byte {
            case 0x30...0x39, 0x41...0x5A, 0x61...0x7A, 0x2D, 0x5F, 0x2E, 0x2A:
                result.append(Character(UnicodeScalar(byte)))
            case 0x20:
                result.append("+")
            default:
                result.append("%")
                result.append(hex[Int(byte >> 4)])
                result.append(hex[Int(byte & 0x0F)])
            }
        }
        return result
    }

    private func javaURLDecode(_ text: String, charset: String) -> String {
        let characters = Array(text)
        var bytes: [UInt8] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == "+" {
                bytes.append(0x20)
                index += 1
                continue
            }
            if character == "%", index + 2 < characters.count {
                let hex = String(characters[index + 1...index + 2])
                if let byte = UInt8(hex, radix: 16) {
                    bytes.append(byte)
                    index += 3
                    continue
                }
            }
            bytes.append(contentsOf: Array(String(character).utf8))
            index += 1
        }
        return broadDecode(Data(bytes), charset: charset)
    }

    private func synchronousFetch(_ text: String) -> Data? {
        guard let url = URL(string: text) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var data: Data?
        var request = URLRequest(url: url)
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.dataTask(with: request) { body, _, _ in
            data = body
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 30)
        return data
    }

    // MARK: - org.json

    private func orgJsonHandle(for value: UInt32) -> UInt32 {
        if value == 0 { return jsonNullHandle() }
        if let json = jsonElement(at: value) {
            _ = json
            return value
        }
        if let text = string(at: value) { return jsonStringHandle(text) }
        if let box = payload(at: value, as: NativeBox.self) {
            if case .instance(let instance)? = object(at: value), instance.className == "java.lang.Boolean" {
                return jsonBooleanHandle(box.bits != 0)
            }
            return jsonNumberHandle(String(Int32(bitPattern: box.bits)))
        }
        if let box = payload(at: value, as: NativeLongBox.self) {
            return jsonNumberHandle(String(box.value))
        }
        if let box = payload(at: value, as: NativeDoubleBox.self) {
            return jsonNumberHandle(String(box.value))
        }
        if let list = payload(at: value, as: NativeList.self) {
            let array = NativeJson(kind: .array)
            let handle = allocateForeign("org.json.JSONArray", array)
            array.elements = list.items.map { orgJsonHandle(for: $0) }
            return handle
        }
        if let map = payload(at: value, as: NativeMap.self) {
            let objectJson = NativeJson(kind: .object)
            let handle = allocateForeign("org.json.JSONObject", objectJson)
            for (key, item) in map.entries {
                objectJson.setMember(key, orgJsonHandle(for: item))
            }
            return handle
        }
        if case .array(let array)? = object(at: value) {
            let json = NativeJson(kind: .array)
            let handle = allocateForeign("org.json.JSONArray", json)
            json.elements = array.words.map { orgJsonHandle(for: $0) }
            return handle
        }
        return jsonStringHandle(stringValue(of: value))
    }

    private func orgJavaValue(_ jsonHandle: UInt32) -> UInt32 {
        guard let json = jsonElement(at: jsonHandle) else { return 0 }
        switch json.kind {
        case .object:
            return allocateForeign("org.json.JSONObject", json)
        case .array:
            return allocateForeign("org.json.JSONArray", json)
        case .string:
            return stringHandle(json.string)
        case .number:
            if let value = Int32(json.number) { return boxedInt(value) }
            if let value = Int64(json.number) { return boxedLong(value) }
            if let value = Double(json.number) { return boxedDouble(value) }
            return boxedInt(0)
        case .boolean:
            return allocateForeign("java.lang.Boolean", NativeBox(json.boolean ? 1 : 0))
        case .null:
            return 0
        }
    }

    private func orgJsonStringValue(_ handle: UInt32) -> String? {
        guard let json = jsonElement(at: handle) else { return nil }
        switch json.kind {
        case .string: return json.string
        case .number: return json.number
        case .boolean: return json.boolean ? "true" : "false"
        case .null: return nil
        default: return jsonText(from: handle)
        }
    }

    private func installOrgJsonStandIns() {
        let object = "org.json.JSONObject"
        let array = "org.json.JSONArray"

        register("\(object).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JSONObject.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeJson(kind: .object)
            return .void
        }
        register("\(object).<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JSONObject.<init>") }
            let text = vm.text(args, 1)
            guard let parsed = try? vm.jsonHandle(fromText: text),
                  let json = vm.jsonElement(at: parsed), json.kind == .object else {
                throw InterpreterError.javaException("JSONException: End of input at character 0 of \(text)")
            }
            vm.foreign[vm.handle(args, 0)] = json
            return .void
        }
        register("\(object).<init>(Ljava/util/Map;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JSONObject.<init>") }
            let json = NativeJson(kind: .object)
            if let map = vm.payload(at: vm.handle(args, 1), as: NativeMap.self) {
                for (key, value) in map.entries {
                    json.members.append((key, vm.orgJsonHandle(for: value)))
                }
            }
            vm.foreign[vm.handle(args, 0)] = json
            return .void
        }
        register("\(object).length()I") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .object else {
                return .int(0)
            }
            return .int(Int32(json.members.count))
        }
        register("\(object).has(Ljava/lang/String;)Z") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .object else {
                return .int(0)
            }
            return .int(json.member(vm.text(args, 1)) != nil ? 1 : 0)
        }
        register("\(object).isNull(Ljava/lang/String;)Z") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .object else {
                return .int(1)
            }
            guard let value = json.member(vm.text(args, 1)) else { return .int(1) }
            return .int(vm.jsonElement(at: value)?.kind == .null ? 1 : 0)
        }
        register("\(object).opt(Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                  let value = json.member(vm.text(args, 1)) else { return .object(0) }
            return .object(vm.orgJavaValue(value))
        }
        register("\(object).get(Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                  let value = json.member(vm.text(args, 1)) else {
                throw InterpreterError.javaException("JSONException: No value for \(vm.text(args, 1))")
            }
            return .object(vm.orgJavaValue(value))
        }
        for method in ["getString", "optString"] {
            register("\(object).\(method)(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let key = vm.text(args, 1)
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                      let value = json.member(key) else {
                    if method == "optString" { return .object(vm.stringHandle("")) }
                    throw InterpreterError.javaException("JSONException: No value for \(key)")
                }
                return .object(vm.stringHandle(vm.orgJsonStringValue(value) ?? ""))
            }
        }
        register("\(object).optString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let key = vm.text(args, 1)
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                  let value = json.member(key),
                  let text = vm.orgJsonStringValue(value) else {
                return .object(vm.handle(args, 2))
            }
            return .object(vm.stringHandle(text))
        }
        for (name, returnType, type) in [
            ("Int", "I", "int"), ("Long", "J", "long"), ("Double", "D", "double"), ("Boolean", "Z", "boolean"),
        ] {
            register("\(object).get\(name)(Ljava/lang/String;)\(returnType)") { vm, args in
                let key = vm.text(args, 1)
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                      let value = json.member(key) else {
                    throw InterpreterError.javaException("JSONException: No value for \(key)")
                }
                return vm.orgJsonPrimitive(value, type: type)
            }
            register("\(object).opt\(name)(Ljava/lang/String;)\(returnType)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                      let value = json.member(vm.text(args, 1)) else {
                    return vm.orgJsonDefault(type)
                }
                return vm.orgJsonPrimitive(value, type: type)
            }
            register("\(object).opt\(name)(Ljava/lang/String;\(returnType == "Z" ? "Z" : returnType == "D" ? "D" : returnType == "J" ? "J" : "I"))\(returnType)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                      let value = json.member(vm.text(args, 1)) else {
                    switch type {
                    case "int": return .int(vm.int(args, 2))
                    case "long": return .long(vm.long(args, 2))
                    case "double": return .double(vm.double(args, 2))
                    default: return .int(vm.int(args, 2))
                    }
                }
                let computed = vm.orgJsonPrimitive(value, type: type)
                if case .object(0) = computed {
                    switch type {
                    case "int": return .int(vm.int(args, 2))
                    case "long": return .long(vm.long(args, 2))
                    case "double": return .double(vm.double(args, 2))
                    default: return .int(vm.int(args, 2))
                    }
                }
                return computed
            }
        }
        for (singular, ownerType) in [
            ("JSONObject", "Lorg/json/JSONObject;"),
            ("JSONArray", "Lorg/json/JSONArray;"),
        ] {
            register("\(object).get\(singular)(Ljava/lang/String;)\(ownerType)") { vm, args in
                let key = vm.text(args, 1)
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                      let value = json.member(key) else {
                    throw InterpreterError.javaException("JSONException: No value for \(key)")
                }
                return .object(vm.orgJavaValue(value))
            }
            register("\(object).opt\(singular)(Ljava/lang/String;)\(ownerType)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self),
                      let value = json.member(vm.text(args, 1)) else { return .object(0) }
                return .object(vm.orgJavaValue(value))
            }
        }
        for descriptor in ["(Ljava/lang/String;Ljava/lang/Object;)Lorg/json/JSONObject;",
                           "(Ljava/lang/String;I)Lorg/json/JSONObject;",
                           "(Ljava/lang/String;J)Lorg/json/JSONObject;",
                           "(Ljava/lang/String;D)Lorg/json/JSONObject;",
                           "(Ljava/lang/String;Z)Lorg/json/JSONObject;"] {
            register("\(object).put\(descriptor)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .object else {
                    throw InterpreterError.malformed("JSONObject.put on a value that is not a JSONObject")
                }
                let key = vm.text(args, 1)
                let value: UInt32
                if descriptor.contains("Ljava/lang/Object;") {
                    value = vm.orgJsonHandle(for: vm.handle(args, 2))
                } else if descriptor.contains("I)") {
                    value = vm.jsonNumberHandle(String(vm.int(args, 2)))
                } else if descriptor.contains("J)") {
                    value = vm.jsonNumberHandle(String(vm.long(args, 2)))
                } else if descriptor.contains("D)") {
                    value = vm.jsonNumberHandle(String(vm.double(args, 2)))
                } else {
                    value = vm.jsonBooleanHandle(vm.int(args, 2) != 0)
                }
                json.setMember(key, value)
                return .object(vm.handle(args, 0))
            }
        }
        register("\(object).remove(Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self) else { return .object(0) }
            let key = vm.text(args, 1)
            let previous = json.member(key)
            json.members.removeAll { $0.key == key }
            return .object(previous.map { vm.orgJavaValue($0) } ?? 0)
        }
        register("\(object).keys()Ljava/util/Iterator;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self) else {
                return .object(vm.allocateForeign("java.util.Iterator", NativeIterator([])))
            }
            return .object(vm.allocateForeign(
                "java.util.Iterator",
                NativeIterator(json.members.map { vm.stringHandle($0.key) })
            ))
        }
        register("\(object).names()Lorg/json/JSONArray;") { vm, args in
            let json = NativeJson(kind: .array)
            let handle = vm.allocateForeign("org.json.JSONArray", json)
            if let source = vm.payload(at: vm.handle(args, 0), as: NativeJson.self) {
                json.elements = source.members.map { vm.jsonStringHandle($0.key) }
            }
            return .object(handle)
        }
        register("\(object).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.jsonText(from: vm.handle(args, 0))))
        }
        register("\(object).toString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.jsonText(from: vm.handle(args, 0))))
        }
        register("\(object).equals(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.jsonText(from: vm.handle(args, 0)) == vm.jsonText(from: vm.handle(args, 1)) ? 1 : 0)
        }
        register("\(object).hashCode()I") { vm, args in .int(vm.valueHash(vm.handle(args, 0))) }

        register("\(array).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JSONArray.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeJson(kind: .array)
            return .void
        }
        register("\(array).<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JSONArray.<init>") }
            let text = vm.text(args, 1)
            guard let parsed = try? vm.jsonHandle(fromText: text),
                  let json = vm.jsonElement(at: parsed), json.kind == .array else {
                throw InterpreterError.javaException("JSONException: End of input at character 0 of \(text)")
            }
            vm.foreign[vm.handle(args, 0)] = json
            return .void
        }
        register("\(array).<init>(Ljava/util/Collection;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JSONArray.<init>") }
            let json = NativeJson(kind: .array)
            if let list = vm.payload(at: vm.handle(args, 1), as: NativeList.self) {
                json.elements = list.items.map { vm.orgJsonHandle(for: $0) }
            }
            vm.foreign[vm.handle(args, 0)] = json
            return .void
        }
        register("\(array).length()I") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                return .int(0)
            }
            return .int(Int32(json.elements.count))
        }
        register("\(array).isNull(I)Z") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                return .int(1)
            }
            let index = Int(vm.int(args, 1))
            guard json.elements.indices.contains(index) else { return .int(1) }
            return .int(vm.jsonElement(at: json.elements[index])?.kind == .null ? 1 : 0)
        }
        register("\(array).opt(I)Ljava/lang/Object;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                return .object(0)
            }
            let index = Int(vm.int(args, 1))
            guard json.elements.indices.contains(index) else { return .object(0) }
            return .object(vm.orgJavaValue(json.elements[index]))
        }
        register("\(array).get(I)Ljava/lang/Object;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                throw InterpreterError.javaException("JSONException: Index out of range")
            }
            let index = Int(vm.int(args, 1))
            guard json.elements.indices.contains(index) else {
                throw InterpreterError.javaException("JSONException: Index \(index) out of range")
            }
            return .object(vm.orgJavaValue(json.elements[index]))
        }
        for (method, descriptor) in [
            ("put", "(Ljava/lang/Object;)Lorg/json/JSONArray;"),
            ("put", "(I)Lorg/json/JSONArray;"),
            ("put", "(J)Lorg/json/JSONArray;"),
            ("put", "(D)Lorg/json/JSONArray;"),
            ("put", "(Z)Lorg/json/JSONArray;"),
        ] {
            register("\(array).\(method)\(descriptor)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                    throw InterpreterError.malformed("JSONArray.put on a value that is not a JSONArray")
                }
                let value: UInt32
                switch descriptor {
                case "(Ljava/lang/Object;)Lorg/json/JSONArray;": value = vm.orgJsonHandle(for: vm.handle(args, 1))
                case "(I)Lorg/json/JSONArray;": value = vm.jsonNumberHandle(String(vm.int(args, 1)))
                case "(J)Lorg/json/JSONArray;": value = vm.jsonNumberHandle(String(vm.long(args, 1)))
                case "(D)Lorg/json/JSONArray;": value = vm.jsonNumberHandle(String(vm.double(args, 1)))
                default: value = vm.jsonBooleanHandle(vm.int(args, 1) != 0)
                }
                json.elements.append(value)
                return .object(vm.handle(args, 0))
            }
        }
        register("\(array).put(ILjava/lang/Object;)Lorg/json/JSONArray;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                throw InterpreterError.malformed("JSONArray.put on a value that is not a JSONArray")
            }
            let index = max(Int(vm.int(args, 1)), 0)
            let value = vm.orgJsonHandle(for: vm.handle(args, 2))
            while json.elements.count <= index { json.elements.append(vm.jsonNullHandle()) }
            json.elements[index] = value
            return .object(vm.handle(args, 0))
        }
        register("\(array).remove(I)Ljava/lang/Object;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                return .object(0)
            }
            let index = Int(vm.int(args, 1))
            guard json.elements.indices.contains(index) else { return .object(0) }
            let removed = json.elements.remove(at: index)
            return .object(vm.orgJavaValue(removed))
        }
        for (name, returnType, type) in [
            ("String", "Ljava/lang/String;", "string"), ("Int", "I", "int"),
            ("Long", "J", "long"), ("Double", "D", "double"), ("Boolean", "Z", "boolean"),
        ] {
            register("\(array).get\(name)(I)\(returnType)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                    throw InterpreterError.javaException("JSONException: Index out of range")
                }
                let index = Int(vm.int(args, 1))
                guard json.elements.indices.contains(index) else {
                    throw InterpreterError.javaException("JSONException: Index \(index) out of range")
                }
                let value = json.elements[index]
                if type == "string" {
                    return .object(vm.stringHandle(vm.orgJsonStringValue(value) ?? ""))
                }
                return vm.orgJsonPrimitive(value, type: type)
            }
            register("\(array).opt\(name)(I)\(returnType)") { vm, args in
                guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .array else {
                    return type == "string" ? .object(vm.stringHandle("")) : vm.orgJsonDefault(type)
                }
                let index = Int(vm.int(args, 1))
                guard json.elements.indices.contains(index) else {
                    return type == "string" ? .object(vm.stringHandle("")) : vm.orgJsonDefault(type)
                }
                let value = json.elements[index]
                if type == "string" {
                    return .object(vm.stringHandle(vm.orgJsonStringValue(value) ?? ""))
                }
                return vm.orgJsonPrimitive(value, type: type)
            }
        }
        register("\(array).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.jsonText(from: vm.handle(args, 0))))
        }
        register("\(array).equals(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.jsonText(from: vm.handle(args, 0)) == vm.jsonText(from: vm.handle(args, 1)) ? 1 : 0)
        }
        register("\(array).hashCode()I") { vm, args in .int(vm.valueHash(vm.handle(args, 0))) }
    }

    private func orgJsonDefault(_ type: String) -> RuntimeValue {
        switch type {
        case "int": return .int(0)
        case "long": return .long(0)
        case "double": return .double(0)
        default: return .int(0)
        }
    }

    private func orgJsonPrimitive(_ value: UInt32, type: String) -> RuntimeValue {
        guard let json = jsonElement(at: value) else { return orgJsonDefault(type) }
        switch type {
        case "int":
            if let number = Int32(json.content) { return .int(number) }
            if let double = Double(json.content) { return .int(Int32(double)) }
            return .int(0)
        case "long":
            if let number = Int64(json.content) { return .long(number) }
            if let double = Double(json.content) { return .long(Int64(double)) }
            return .long(0)
        case "double":
            return .double(Double(json.content) ?? 0)
        default:
            return .int(json.content.lowercased() == "true" ? 1 : 0)
        }
    }

    // MARK: - android.text

    private func installAndroidTextStandIns() {
        register("android.text.TextUtils.isEmpty(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.handle(args, 0) == 0 || vm.broadSequenceText(vm.handle(args, 0)).isEmpty ? 1 : 0)
        }
        register("android.text.TextUtils.equals(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.broadSequenceText(vm.handle(args, 0)) == vm.broadSequenceText(vm.handle(args, 1)) ? 1 : 0)
        }
        register("android.text.TextUtils.isDigitsOnly(Ljava/lang/CharSequence;)Z") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            return .int(!text.isEmpty && text.allSatisfy { $0.isNumber } ? 1 : 0)
        }
        register("android.text.TextUtils.getTrimmedLength(Ljava/lang/CharSequence;)I") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            var length = Array(text.utf16).count
            let units = Array(text.utf16)
            while length > 0, CharacterSet.whitespacesAndNewlines.contains(Unicode.Scalar(units[length - 1]) ?? " ") {
                length -= 1
            }
            return .int(Int32(length))
        }
        register("android.text.TextUtils.join(Ljava/lang/CharSequence;Ljava/lang/Iterable;)Ljava/lang/String;") { vm, args in
            let delimiter = vm.broadSequenceText(vm.handle(args, 0))
            let items: [UInt32]
            if let list = vm.payload(at: vm.handle(args, 1), as: NativeList.self) { items = list.items }
            else { items = [] }
            return .object(vm.stringHandle(items.map { vm.broadSequenceText($0) }.joined(separator: delimiter)))
        }
        register("android.text.TextUtils.join(Ljava/lang/CharSequence;[Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            let delimiter = vm.broadSequenceText(vm.handle(args, 0))
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) { items = array.words }
            return .object(vm.stringHandle(items.map { vm.broadSequenceText($0) }.joined(separator: delimiter)))
        }
        register("android.text.TextUtils.concat([Ljava/lang/CharSequence;)Ljava/lang/CharSequence;") { vm, args in
            var text = ""
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                for item in array.words { text += vm.broadSequenceText(item) }
            }
            return .object(vm.stringHandle(text))
        }
        register("android.text.TextUtils.split(Ljava/lang/String;Ljava/lang/String;)[Ljava/lang/String;") { vm, args in
            let pieces = vm.javaRegexSplit(vm.text(args, 1), vm.text(args, 0), limit: 0)
            return .object(vm.javaStringArray(pieces))
        }
        register("android.text.TextUtils.htmlEncode(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&#39;")
            return .object(vm.stringHandle(text))
        }
        register("android.text.TextUtils.htmlDecode(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
            return .object(vm.stringHandle(text))
        }
        register("android.text.TextUtils.ellipsize(Ljava/lang/CharSequence;Landroid/text/TextPaint;FLandroid/text/TextUtils$TruncateAt;)Ljava/lang/CharSequence;") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            let width = vm.float(args, 3)
            guard width > 0 else { return .object(vm.stringHandle(text)) }
            let limit = Int(width / 10)
            guard limit > 0, text.count > limit else { return .object(vm.stringHandle(text)) }
            return .object(vm.stringHandle(String(text.prefix(max(limit - 1, 0))) + "…"))
        }
        for method in ["fromHtml", "toHtml"] {
            for descriptor in [
                "(Ljava/lang/String;)Landroid/text/Spanned;",
                "(Ljava/lang/String;I)Landroid/text/Spanned;",
                "(Ljava/lang/String;ILandroid/text/Html$ImageGetter;Landroid/text/Html$TagHandler;)Landroid/text/Spanned;",
            ] {
                register("android.text.Html.\(method)\(descriptor)") { vm, args in
                    .object(vm.stringHandle(vm.text(args, 0)))
                }
            }
        }
    }
}
