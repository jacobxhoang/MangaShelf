//
//  StandIns.swift
//  Yomu
//
//  What the interpreter answers when an extension calls a library: the Kotlin
//  standard library as compiled code uses it, java.lang and java.util types,
//  and the coroutine machinery a suspend function is compiled into. Each one
//  is deliberately small: it does what the extension's code needs of it and
//  reports anything else by name.
//

import Foundation
import CryptoKit

// MARK: - Payloads

final class NativeList {
    var items: [UInt32]
    var namedGroups: [String: UInt32] = [:]

    init(_ items: [UInt32] = []) {
        self.items = items
    }
}

final class NativeIterator {
    let items: [UInt32]
    var position = 0

    init(_ items: [UInt32]) {
        self.items = items
    }
}

final class NativeMap {
    var entries: [String: UInt32] = [:]
    /// The key object each entry was put with, when it was not a plain string:
    /// a map keyed by Int hands the boxed Int back from keySet and entrySet.
    var keyHandles: [String: UInt32] = [:]
}

final class NativeSequence {
    let items: [UInt32]

    init(_ items: [UInt32]) {
        self.items = items
    }
}

final class NativeStringBuilder {
    var text: String

    init(_ text: String = "") {
        self.text = text
    }
}

final class NativePair {
    let first: UInt32
    let second: UInt32

    init(_ first: UInt32, _ second: UInt32) {
        self.first = first
        self.second = second
    }
}

final class NativeLazy {
    let initializer: UInt32
    var value: UInt32?

    init(_ initializer: UInt32) {
        self.initializer = initializer
    }
}

final class NativeRegex {
    let pattern: String
    let regex: NSRegularExpression?
    let namedGroups: [String: Int]

    init(_ pattern: String, options: NSRegularExpression.Options = []) {
        self.pattern = pattern
        regex = try? NSRegularExpression(pattern: pattern, options: options)
        namedGroups = NativeRegex.captureNames(in: pattern)
    }

    /// The named capturing groups of a pattern, mapped to the group number ICU gives them.
    private static func captureNames(in pattern: String) -> [String: Int] {
        var names: [String: Int] = [:]
        let characters = Array(pattern)
        var capture = 0
        var index = 0
        var inClass = false
        while index < characters.count {
            let character = characters[index]
            if character == "\\" {
                index += 2
                continue
            }
            if inClass {
                if character == "]" { inClass = false }
                index += 1
                continue
            }
            if character == "[" {
                inClass = true
                index += 1
                continue
            }
            if character == "(" {
                if index + 1 < characters.count, characters[index + 1] == "?" {
                    if index + 3 < characters.count, characters[index + 2] == "<",
                       characters[index + 3] != "=", characters[index + 3] != "!" {
                        var cursor = index + 3
                        var name = ""
                        while cursor < characters.count, characters[cursor] != ">" {
                            name.append(characters[cursor])
                            cursor += 1
                        }
                        if cursor < characters.count {
                            capture += 1
                            names[name] = capture
                            index = cursor + 1
                            continue
                        }
                    }
                } else {
                    capture += 1
                }
            }
            index += 1
        }
        return names
    }
}

final class NativeMatchResult {
    let groups: [String]
    let namedGroups: [String: Int]

    init(_ groups: [String], namedGroups: [String: Int] = [:]) {
        self.groups = groups
        self.namedGroups = namedGroups
    }
}

/// One group of a match, as `MatchResult.groups` hands it out.
final class NativeMatchGroup {
    let value: String?

    init(_ value: String?) {
        self.value = value
    }
}

/// The destructuring a MatchResult hands out: its groups, one by one.
final class NativeMatchDestructured {
    let result: NativeMatchResult
    let matchHandle: UInt32

    init(_ result: NativeMatchResult, matchHandle: UInt32) {
        self.result = result
        self.matchHandle = matchHandle
    }
}

final class NativeThrowable {
    let message: String?

    init(_ message: String?) {
        self.message = message
    }
}

final class NativeFailure {
    let throwable: UInt32

    init(_ throwable: UInt32) {
        self.throwable = throwable
    }
}

final class NativeEnum {
    let name: String
    let ordinal: Int32

    init(_ name: String, _ ordinal: Int32) {
        self.name = name
        self.ordinal = ordinal
    }
}

final class NativeBox {
    let bits: UInt32

    init(_ bits: UInt32) {
        self.bits = bits
    }
}

/// A BigDecimal: the number a site gave as text, kept as it was written.
final class NativeDecimal {
    let text: String
    let value: Decimal

    init(_ text: String) {
        self.text = text
        value = Decimal(string: text) ?? 0
    }

    init(_ value: Decimal) {
        self.value = value
        text = NSDecimalNumber(decimal: value).stringValue
    }
}

final class NativeDuration {
    let nanoseconds: Int64

    init(_ nanoseconds: Int64) {
        self.nanoseconds = nanoseconds
    }
}

final class NativeContinuation {
    let continuation: UInt32
    var result: UInt32?
    var failure: UInt32?
    var cancelled = false

    init(_ continuation: UInt32) {
        self.continuation = continuation
    }
}

final class NativeJsonObject {
    let map: UInt32

    init(_ map: UInt32) {
        self.map = map
    }
}

/// A Deferred that is already complete: the work it stands for ran synchronously.
final class NativeDeferred {
    var result: UInt32 = 0
    var failure: String?
}

/// An item in a list with the place it holds, as `withIndex` hands it over.
final class NativeIndexedValue {
    let index: Int32
    let value: UInt32

    init(_ index: Int32, _ value: UInt32) {
        self.index = index
        self.value = value
    }
}

/// A Triple: three values Kotlin keeps together.
final class NativeTriple {
    let first: UInt32
    let second: UInt32
    let third: UInt32

    init(_ first: UInt32, _ second: UInt32, _ third: UInt32) {
        self.first = first
        self.second = second
        self.third = third
    }
}

/// A message digest being fed bytes, for the checks an extension signs with.
final class NativeDigest {
    let algorithm: String
    var data = Data()

    init(_ algorithm: String) {
        self.algorithm = algorithm
    }

    var value: [UInt8] {
        switch algorithm.uppercased() {
        case "MD5": return Array(Insecure.MD5.hash(data: data))
        case "SHA-1": return Array(Insecure.SHA1.hash(data: data))
        case "SHA-256": return Array(SHA256.hash(data: data))
        case "SHA-512": return Array(SHA512.hash(data: data))
        default: return Array(Insecure.MD5.hash(data: data))
        }
    }
}

/// A Point: the x and y a screen's corner is asked for.
final class NativePoint {
    let x: Int32
    let y: Int32

    init(x: Int32, y: Int32) {
        self.x = x
        self.y = y
    }
}

/// A method a reflection lookup found: the class and name to call, and the
/// descriptor its arguments and return type are read from.
final class NativeReflectMethod {
    let owner: String
    let name: String
    let parameters: String
    let descriptor: String

    init(owner: String, name: String, parameters: String, descriptor: String) {
        self.owner = owner
        self.name = name
        self.parameters = parameters
        self.descriptor = descriptor
    }
}

/// A NumberFormat: the grouped numbers a site prints for a count.
final class NativeNumberFormat {
    let fractionDigits: Int

    init(fractionDigits: Int = 0) {
        self.fractionDigits = fractionDigits
    }

    func text(_ number: Double) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US")
        formatter.usesGroupingSeparator = true
        formatter.maximumFractionDigits = fractionDigits
        formatter.minimumFractionDigits = fractionDigits
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }
}

final class NativePreferences {
    var booleans: [String: Bool] = [:]
    var strings: [String: String] = [:]
    var integers: [String: Int32] = [:]
    var longs: [String: Int64] = [:]
    var stringSets: [String: [String]] = [:]
    var storageKey: String = ""
}

final class NativeLocale {
    let tag: String

    init(_ tag: String) {
        self.tag = tag
    }

    var language: String {
        tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? tag
    }

    var country: String {
        let parts = tag.split(whereSeparator: { $0 == "-" || $0 == "_" })
        return parts.count > 1 ? String(parts[1]) : ""
    }
}

/// The names a locale answers with: "English", "Japanese (Japan)" — what an extension shows
/// when it lists the languages it has.
enum LocaleNames {
    static func displayName(of locale: NativeLocale) -> String {
        let language = Locale(identifier: locale.tag).localizedString(forLanguageCode: locale.language)
            ?? locale.language
        let name = language.isEmpty
            ? locale.tag
            : language.prefix(1).uppercased() + language.dropFirst()

        guard !locale.country.isEmpty else { return name }
        let region = Locale(identifier: locale.tag).localizedString(forRegionCode: locale.country)
            ?? locale.country
        return "\(name) (\(region))"
    }
}

/// A Locale.Builder: the language and region a locale is put together from.
final class NativeLocaleBuilder {
    var language = ""
    var region = ""
    var tag = ""

    var localeTag: String {
        if !tag.isEmpty { return tag }
        return [language, region].filter { !$0.isEmpty }.joined(separator: "-")
    }
}

/// Java's `String.format`, as extensions use it: the conversion is given a value and writes it
/// as Java would. Kept apart from the machine so the formatting can be checked on its own.
enum JavaFormat {
    struct Argument {
        var text: String = ""
        var number: Int64 = 0
        var real: Double = 0
        var flag: Bool = false
    }

    static func format(
        _ pattern: String,
        count: Int,
        argument: (Int) -> Argument
    ) -> String {
        var out = ""
        var next = 0
        var index = pattern.startIndex

        func value() -> Argument {
            defer { next += 1 }
            return argument(next)
        }

        while index < pattern.endIndex {
            guard pattern[index] == "%" else {
                out.append(pattern[index])
                index = pattern.index(after: index)
                continue
            }

            var cursor = pattern.index(after: index)
            guard cursor < pattern.endIndex else {
                out.append("%")
                break
            }

            var flags = ""
            while cursor < pattern.endIndex, "-+ 0,#(".contains(pattern[cursor]) {
                flags.append(pattern[cursor])
                cursor = pattern.index(after: cursor)
            }
            var width = ""
            while cursor < pattern.endIndex, pattern[cursor].isNumber {
                width.append(pattern[cursor])
                cursor = pattern.index(after: cursor)
            }
            var precision: Int?
            if cursor < pattern.endIndex, pattern[cursor] == "." {
                cursor = pattern.index(after: cursor)
                var digits = ""
                while cursor < pattern.endIndex, pattern[cursor].isNumber {
                    digits.append(pattern[cursor])
                    cursor = pattern.index(after: cursor)
                }
                precision = Int(digits)
            }
            guard cursor < pattern.endIndex else {
                out += pattern[index...]
                break
            }
            let conversion = pattern[cursor]
            index = pattern.index(after: cursor)

            var piece: String
            var numeric = false
            switch conversion {
            case "%":
                out.append("%")
                continue
            case "n":
                out.append("\n")
                continue
            case "s", "S":
                piece = value().text
                if conversion == "S" { piece = piece.uppercased() }
            case "d", "o", "x", "X":
                let number = value().number
                numeric = true
                switch conversion {
                case "o": piece = String(number, radix: 8)
                case "x": piece = String(number, radix: 16)
                case "X": piece = String(number, radix: 16).uppercased()
                default: piece = String(number)
                }
                if number >= 0, flags.contains("+") { piece = "+" + piece }
            case "f", "e", "E", "g", "G":
                let real = value().real
                numeric = true
                let digits = precision ?? 6
                switch conversion {
                case "e", "E":
                    piece = String(format: "%.\(digits)e", real)
                    if conversion == "E" { piece = piece.uppercased() }
                case "g", "G":
                    piece = String(format: "%.\(digits)g", real)
                    if conversion == "G" { piece = piece.uppercased() }
                default:
                    piece = String(format: "%.\(digits)f", real)
                }
            case "b", "B":
                let flag = value().flag
                piece = flag ? "true" : "false"
                if conversion == "B" { piece = piece.uppercased() }
            case "c", "C":
                let scalar = Unicode.Scalar(UInt32(truncatingIfNeeded: value().number)) ?? " "
                piece = String(scalar)
                if conversion == "C" { piece = piece.uppercased() }
            default:
                // An unknown conversion stands as it was written.
                piece = "%" + flags + width + String(conversion)
            }

            if let size = Int(width), piece.count < size {
                let padding = size - piece.count
                if flags.contains("0"), numeric {
                    // Zero padding goes inside the sign, as Java writes it.
                    let sign = piece.hasPrefix("-") || piece.hasPrefix("+") ? String(piece.removeFirst()) : ""
                    piece = sign + String(repeating: "0", count: padding) + piece
                } else {
                    let pad = String(repeating: " ", count: padding)
                    piece = flags.contains("-") ? piece + pad : pad + piece
                }
            }
            out += piece
        }
        return out
    }
}

final class NativeURI {
    let text: String
    var path: String
    var query: String?
    var fragment: String?

    init(_ text: String) {
        self.text = text
        let components = URLComponents(string: text)
        path = components?.path ?? ""
        query = components?.query
        fragment = components?.fragment
    }
}

// MARK: - Helpers

extension VirtualMachine {
    func installStandIns() {
        installKotlinStandIns()
        installOkHttpStandIns()
        installJsoupStandIns()
        installSourceStandIns()
        installTimeStandIns()
        installSerializationStandIns()
        installResourceStandIns()
        installWebViewStandIns()
        installRxStandIns()
        installKotlinExtraStandIns()
        installAndroidSurfaceStandIns()
        installExtensionAPIs()
        installJavaExtraStandIns()
        installJavaCoreStandIns()
        installJavaTextNetStandIns()
        installJavaCollectionsStandIns()
        installJavaMoreStandIns()
        installJavaBigIntegerStandIns()
        installCryptoAndroidStandIns()
        installStreamStandIns()
    }

    func handle(_ arguments: [UInt32], _ index: Int) -> UInt32 {
        arguments.indices.contains(index) ? arguments[index] : 0
    }

    func int(_ arguments: [UInt32], _ index: Int) -> Int32 {
        Int32(bitPattern: handle(arguments, index))
    }

    func long(_ arguments: [UInt32], _ index: Int) -> Int64 {
        let low = handle(arguments, index)
        let high = handle(arguments, index + 1)
        return Int64(bitPattern: UInt64(low) | UInt64(high) << 32)
    }

    func text(_ arguments: [UInt32], _ index: Int) -> String {
        string(at: handle(arguments, index)) ?? ""
    }

    /// Java's `String.format`: the conversions extensions use to build a URL or a label —
    /// `%s`, `%d`, `%f` with its precision and width — with `%%` and `%n` as literals.
    func formatted(_ pattern: String, items: [UInt32]) -> String {
        JavaFormat.format(pattern, count: items.count) { index in
            let handle = items.indices.contains(index) ? items[index] : 0
            return JavaFormat.Argument(
                text: stringValue(of: handle),
                number: primitiveLong(handle),
                real: primitiveDouble(handle),
                flag: primitiveBooleanish(handle) ?? (handle != 0)
            )
        }
    }

    /// A boxed boolean's value, when the object is one: `%b` reads any object as "true".
    private func primitiveBooleanish(_ handle: UInt32) -> Bool? {
        guard let box = payload(at: handle, as: NativeBox.self) else { return nil }
        return box.bits != 0
    }

    func list(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeList {
        let listHandle = handle(arguments, index)
        if let list = payload(at: listHandle, as: NativeList.self) { return list }
        // A JsonArray is a list too: its elements answer the reads.
        if let json = jsonElement(at: listHandle), json.kind == .array {
            return NativeList(json.elements)
        }
        // And an array answers as a list: Kotlin's helpers hand one over
        // where a List is asked for.
        if case .array(let array)? = object(at: listHandle) {
            return NativeList(array.words)
        }
        // A progression is a list of its numbers: `(10 downTo 1).toList()`.
        if let range = payload(at: listHandle, as: NativeRange.self) {
            var items: [UInt32] = []
            var value = range.first
            if range.step > 0 {
                while value <= range.last {
                    items.append(boxedInt(value))
                    value = value &+ range.step
                }
            } else {
                while value >= range.last {
                    items.append(boxedInt(value))
                    value = value &+ range.step
                }
            }
            return NativeList(items)
        }
        throw InterpreterError.malformed("\(name) on a value that is not a list")
    }

    func builder(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeStringBuilder {
        guard let builder = payload(at: handle(arguments, index), as: NativeStringBuilder.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a StringBuilder")
        }
        return builder
    }

    func listHandle(_ items: [UInt32], className: String = "java.util.ArrayList") -> UInt32 {
        allocateForeign(className, NativeList(items))
    }

    func textHandle(_ text: String) -> UInt32 {
        stringHandle(text)
    }

    /// A failure value the interpreter raised itself, at the name given.
    func makeThrowable(_ className: String, _ message: String?) -> UInt32 {
        allocateForeign(className, NativeThrowable(message))
    }
}

// MARK: - Kotlin and java.lang

extension VirtualMachine {
    func installKotlinStandIns() {
        installStringStandIns()
        installCollectionStandIns()
        installCoroutineStandIns()
        installMiscKotlinStandIns()
        installRangeStandIns()
    }

    private func installStringStandIns() {
        register("java.lang.StringBuilder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("StringBuilder.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NativeStringBuilder()
            return .void
        }
        register("java.lang.StringBuilder.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("StringBuilder.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NativeStringBuilder(vm.text(args, 1))
            return .void
        }
        register("java.lang.StringBuilder.append(Ljava/lang/String;)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            // A handle that isn't a string still answers its own text rather than "null".
            builder.text += vm.stringValue(of: vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(Ljava/lang/Object;)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            builder.text += vm.stringValue(of: vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(I)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            builder.text += String(vm.int(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(J)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            builder.text += String(vm.long(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(Z)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            builder.text += vm.int(args, 1) != 0 ? "true" : "false"
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(D)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            builder.text += String(vm.double(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(F)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            builder.text += String(Float(bitPattern: vm.handle(args, 1)))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(Ljava/lang/CharSequence;)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            // A StringBuilder is a CharSequence too: its own text is what is appended.
            builder.text += vm.stringValue(of: vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(C)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            if let scalar = Unicode.Scalar(vm.handle(args, 1)) {
                builder.text.unicodeScalars.append(scalar)
            }
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.append(C)Ljava/lang/Appendable;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.append")
            if let scalar = Unicode.Scalar(vm.handle(args, 1)) {
                builder.text.unicodeScalars.append(scalar)
            }
            return .object(vm.handle(args, 0))
        }
        register("java.lang.StringBuilder.toString()Ljava/lang/String;") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.toString")
            return .object(vm.stringHandle(builder.text))
        }
        register("java.lang.StringBuilder.length()I") { vm, args in
            let builder = try vm.builder(args, 0, "StringBuilder.length")
            return .int(Int32(builder.text.utf16.count))
        }

        // String
        register("java.lang.String.toString()Ljava/lang/String;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("java.lang.String.hashCode()I") { vm, args in
            guard let units = vm.utf16(at: vm.handle(args, 0)) else { return .int(0) }
            var hash: Int32 = 0
            for unit in units {
                hash = 31 &* hash &+ Int32(unit)
            }
            return .int(hash)
        }
        register("java.lang.String.toUpperCase()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).uppercased()))
        }
        register("java.lang.String.toLowerCase()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).lowercased()))
        }
        register("java.lang.String.toLowerCase(Ljava/util/Locale;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).lowercased()))
        }
        register("java.lang.String.trim()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        register("java.lang.String.substring(I)Ljava/lang/String;") { vm, args in
            guard let characters = vm.utf16(at: vm.handle(args, 0)) else {
                return .object(vm.stringHandle(""))
            }
            let start = min(max(Int(vm.int(args, 1)), 0), characters.count)
            return .object(vm.stringHandle(String(decoding: characters[start...], as: UTF16.self)))
        }
        register("java.lang.String.substring(II)Ljava/lang/String;") { vm, args in
            guard let characters = vm.utf16(at: vm.handle(args, 0)) else {
                return .object(vm.stringHandle(""))
            }
            let start = min(max(Int(vm.int(args, 1)), 0), characters.count)
            let end = min(max(Int(vm.int(args, 2)), start), characters.count)
            return .object(vm.stringHandle(String(decoding: characters[start..<end], as: UTF16.self)))
        }
        register("java.lang.String.startsWith(Ljava/lang/String;)Z") { vm, args in
            .int(vm.text(args, 0).hasPrefix(vm.text(args, 1)) ? 1 : 0)
        }
        register("java.lang.String.endsWith(Ljava/lang/String;)Z") { vm, args in
            .int(vm.text(args, 0).hasSuffix(vm.text(args, 1)) ? 1 : 0)
        }
        register("java.lang.String.contains(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.text(args, 0).contains(vm.text(args, 1)) ? 1 : 0)
        }
        register("java.lang.String.indexOf(Ljava/lang/String;)I") { vm, args in
            let text = vm.text(args, 0)
            let needle = vm.text(args, 1)
            guard let range = text.range(of: needle) else { return .int(-1) }
            return .int(Int32(text.distance(from: text.startIndex, to: range.lowerBound)))
        }
        register("java.lang.String.charAt(I)C") { vm, args in
            guard let units = vm.utf16(at: vm.handle(args, 0)) else { return .int(0) }
            let index = Int(vm.int(args, 1))
            guard index >= 0, index < units.count else { return .int(0) }
            return .int(Int32(units[index]))
        }
        register("java.lang.String.replace(Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).replacingOccurrences(of: vm.text(args, 1), with: vm.text(args, 2))))
        }
        register("java.lang.String.concat(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0) + vm.text(args, 1)))
        }
        register("java.lang.String.format(Ljava/util/Locale;Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            let pattern = vm.text(args, 1)
            let items: [UInt32]
            if case .array(let array)? = vm.object(at: vm.handle(args, 2)) {
                items = array.words
            } else {
                items = []
            }
            return .object(vm.stringHandle(vm.formatted(pattern, items: items)))
        }
        register("java.lang.String.format(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            let pattern = vm.text(args, 0)
            let items: [UInt32]
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                items = array.words
            } else {
                items = []
            }
            return .object(vm.stringHandle(vm.formatted(pattern, items: items)))
        }
        register("java.lang.String.valueOf(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.int(args, 0))))
        }
        register("java.lang.String.valueOf(D)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.double(args, 0))))
        }
        register("java.lang.String.valueOf(J)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.long(args, 0))))
        }
        register("java.lang.String.valueOf(Z)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.int(args, 0) != 0 ? "true" : "false"))
        }
        register("java.lang.String.valueOf(C)Ljava/lang/String;") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .object(vm.stringHandle(String(scalar)))
        }
        register("java.lang.String.valueOf(F)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(Float(bitPattern: vm.handle(args, 0)))))
        }
        register("java.lang.String.valueOf(J)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.long(args, 0))))
        }
        register("java.lang.String.valueOf(Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.stringValue(of: vm.handle(args, 0))))
        }
        register("java.lang.CharSequence.length()I") { vm, args in
            .int(Int32(vm.text(args, 0).utf16.count))
        }

        // kotlin.text
        register("kotlin.text.StringsKt.trim(Ljava/lang/CharSequence;)Ljava/lang/CharSequence;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        register("kotlin.text.StringsKt.trimEnd(Ljava/lang/CharSequence;)Ljava/lang/CharSequence;") { vm, args in
            var scalars = Array(vm.text(args, 0).unicodeScalars)
            while let last = scalars.last, CharacterSet.whitespacesAndNewlines.contains(last) { scalars.removeLast() }
            return .object(vm.stringHandle(String(String.UnicodeScalarView(scalars))))
        }
        register("kotlin.text.StringsKt.trimStart(Ljava/lang/CharSequence;)Ljava/lang/CharSequence;") { vm, args in
            var scalars = Array(vm.text(args, 0).unicodeScalars)
            while let first = scalars.first, CharacterSet.whitespacesAndNewlines.contains(first) { scalars.removeFirst() }
            return .object(vm.stringHandle(String(String.UnicodeScalarView(scalars))))
        }
        register("kotlin.text.StringsKt.isBlank(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.text(args, 0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 1 : 0)
        }
        register("kotlin.text.StringsKt.isNotBlank(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.text(args, 0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1)
        }
        register("kotlin.text.StringsKt.contains$default(Ljava/lang/CharSequence;Ljava/lang/CharSequence;ZILjava/lang/Object;)Z") { vm, args in
            let text = vm.text(args, 0)
            let other = vm.text(args, 1)
            let ignoreCase = vm.int(args, 2) != 0
            let found = ignoreCase
                ? text.range(of: other, options: .caseInsensitive) != nil
                : text.contains(other)
            return .int(found ? 1 : 0)
        }
        register("kotlin.text.StringsKt.contains$default(Ljava/lang/CharSequence;CZILjava/lang/Object;)Z") { vm, args in
            let text = vm.text(args, 0)
            guard let character = Unicode.Scalar(vm.handle(args, 1)).map(Character.init) else { return .int(0) }
            let ignoreCase = vm.int(args, 2) != 0
            if ignoreCase {
                return .int(text.lowercased().contains(String(character).lowercased()) ? 1 : 0)
            }
            return .int(text.contains(character) ? 1 : 0)
        }
        register("kotlin.text.StringsKt.contains(Ljava/lang/CharSequence;CZ)Z") { vm, args in
            let text = vm.text(args, 0)
            guard let character = Unicode.Scalar(vm.handle(args, 1)).map(Character.init) else { return .int(0) }
            let ignoreCase = vm.int(args, 2) != 0
            if ignoreCase {
                return .int(text.lowercased().contains(String(character).lowercased()) ? 1 : 0)
            }
            return .int(text.contains(character) ? 1 : 0)
        }
        register("kotlin.text.StringsKt.contains(Ljava/lang/CharSequence;Ljava/lang/CharSequence;Z)Z") { vm, args in
            let text = vm.text(args, 0)
            let other = vm.text(args, 1)
            let ignoreCase = vm.int(args, 2) != 0
            let found = ignoreCase
                ? text.range(of: other, options: .caseInsensitive) != nil
                : text.contains(other)
            return .int(found ? 1 : 0)
        }
        register("kotlin.text.StringsKt.startsWith$default(Ljava/lang/String;Ljava/lang/String;ZILjava/lang/Object;)Z") { vm, args in
            let text = vm.text(args, 0)
            let prefix = vm.text(args, 1)
            let ignoreCase = vm.int(args, 2) != 0
            let found = ignoreCase
                ? text.lowercased().hasPrefix(prefix.lowercased())
                : text.hasPrefix(prefix)
            return .int(found ? 1 : 0)
        }
        register("kotlin.text.StringsKt.startsWith(Ljava/lang/String;Ljava/lang/String;Z)Z") { vm, args in
            let text = vm.text(args, 0)
            let prefix = vm.text(args, 1)
            let ignoreCase = vm.int(args, 2) != 0
            let found = ignoreCase
                ? text.lowercased().hasPrefix(prefix.lowercased())
                : text.hasPrefix(prefix)
            return .int(found ? 1 : 0)
        }
        register("kotlin.text.StringsKt.endsWith$default(Ljava/lang/String;Ljava/lang/String;ZILjava/lang/Object;)Z") { vm, args in
            let text = vm.text(args, 0)
            let suffix = vm.text(args, 1)
            let ignoreCase = vm.int(args, 2) != 0
            let found = ignoreCase
                ? text.lowercased().hasSuffix(suffix.lowercased())
                : text.hasSuffix(suffix)
            return .int(found ? 1 : 0)
        }
        register("kotlin.text.StringsKt.endsWith(Ljava/lang/String;Ljava/lang/String;Z)Z") { vm, args in
            let text = vm.text(args, 0)
            let suffix = vm.text(args, 1)
            let ignoreCase = vm.int(args, 2) != 0
            let found = ignoreCase
                ? text.lowercased().hasSuffix(suffix.lowercased())
                : text.hasSuffix(suffix)
            return .int(found ? 1 : 0)
        }
        for (method, atStart) in [("startsWith", true), ("endsWith", false)] {
            for owner in ["Ljava/lang/CharSequence;", "Ljava/lang/String;"] {
                for tail in ["CZILjava/lang/Object;)Z", "CZ)Z"] {
                    let key = tail == "CZ)Z" ? "\(method)(\(owner)\(tail)" : "\(method)$default(\(owner)\(tail)"
                    register("kotlin.text.StringsKt.\(key)") { vm, args in
                        let text = vm.text(args, 0)
                        let character = Character(UnicodeScalar(vm.handle(args, 1)) ?? " ")
                        let ignoreCase = vm.int(args, 2) != 0
                        let edge: Character? = atStart ? text.first : text.last
                        guard let edge else { return .int(0) }
                        if ignoreCase {
                            return .int(String(edge).lowercased() == String(character).lowercased() ? 1 : 0)
                        }
                        return .int(edge == character ? 1 : 0)
                    }
                }
            }
        }
        register("kotlin.text.HexExtensionsKt.toHexString$default([BLkotlin/text/HexFormat;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let hex = vm.hexString(vm.handle(args, 0))
            return .object(vm.stringHandle(hex))
        }
        register("kotlin.text.HexExtensionsKt.toHexString([BLkotlin/text/HexFormat;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.hexString(vm.handle(args, 0))))
        }
        register("kotlin.text.HexExtensionsKt.hexToByteArray$default(Ljava/lang/String;Lkotlin/text/HexFormat;ILjava/lang/Object;)[B") { vm, args in
            .object(vm.hexBytes(vm.text(args, 0)))
        }
        register("kotlin.text.HexExtensionsKt.hexToByteArray(Ljava/lang/String;Lkotlin/text/HexFormat;)[B") { vm, args in
            .object(vm.hexBytes(vm.text(args, 0)))
        }
        register("kotlin.text.HexFormat$Companion.getDefault()Lkotlin/text/HexFormat;") { vm, _ in
            .object(vm.allocateForeign("kotlin.text.HexFormat", NSNull()))
        }
        register("kotlin.text.StringsKt.equals(Ljava/lang/String;Ljava/lang/String;Z)Z") { vm, args in
            let lhs = vm.text(args, 0)
            let rhs = vm.string(at: vm.handle(args, 1))
            let ignoreCase = vm.int(args, 2) != 0
            let equal = ignoreCase ? lhs.lowercased() == rhs?.lowercased() : lhs == rhs
            return .int(equal ? 1 : 0)
        }
        register("kotlin.text.StringsKt.replace$default(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ZILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let old = vm.text(args, 1)
            let new = vm.text(args, 2)
            let ignoreCase = vm.int(args, 3) != 0
            let result = ignoreCase
                ? text.replacingOccurrences(of: old, with: new, options: .caseInsensitive)
                : text.replacingOccurrences(of: old, with: new)
            return .object(vm.stringHandle(result))
        }
        register("kotlin.text.StringsKt.replace$default(Ljava/lang/String;CCZILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let old = String(UnicodeScalar(vm.handle(args, 1)) ?? " ")
            let new = String(UnicodeScalar(vm.handle(args, 2)) ?? " ")
            let ignoreCase = vm.int(args, 3) != 0
            let result = ignoreCase
                ? text.replacingOccurrences(of: old, with: new, options: .caseInsensitive)
                : text.replacingOccurrences(of: old, with: new)
            return .object(vm.stringHandle(result))
        }
        register("kotlin.text.StringsKt.replace(Ljava/lang/String;CC)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let old = String(UnicodeScalar(vm.handle(args, 1)) ?? " ")
            let new = String(UnicodeScalar(vm.handle(args, 2)) ?? " ")
            return .object(vm.stringHandle(text.replacingOccurrences(of: old, with: new)))
        }
        register("kotlin.text.StringsKt.padStart(Ljava/lang/String;IC)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let length = Int(vm.int(args, 1))
            let pad = String(UnicodeScalar(vm.handle(args, 2)) ?? " ")
            let missing = length - text.count
            return .object(vm.stringHandle(missing > 0 ? String(repeating: pad, count: missing) + text : text))
        }
        register("kotlin.text.StringsKt.padEnd(Ljava/lang/String;IC)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let length = Int(vm.int(args, 1))
            let pad = String(UnicodeScalar(vm.handle(args, 2)) ?? " ")
            let missing = length - text.count
            return .object(vm.stringHandle(missing > 0 ? text + String(repeating: pad, count: missing) : text))
        }
        register("kotlin.text.StringsKt.replaceAfterLast$default(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let delimiter = vm.text(args, 1)
            let replacement = vm.text(args, 2)
            var missing = vm.text(args, 3)
            // The mask counts the value parameters from 0: the missing value is bit 4.
            if vm.int(args, 4) & 4 != 0 { missing = text }
            guard let range = text.range(of: delimiter, options: .backwards) else {
                return .object(vm.stringHandle(missing))
            }
            return .object(vm.stringHandle(String(text[..<range.upperBound]) + replacement))
        }
        register("kotlin.text.StringsKt.encodeToByteArray(Ljava/lang/String;)[B") { vm, args in
            let bytes = Array(vm.text(args, 0).utf8).map { UInt32($0) }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: bytes))))
        }
        register("kotlin.text.StringsKt.split$default(Ljava/lang/CharSequence;[CZIILjava/lang/Object;)Ljava/util/List;") { vm, args in
            let text = vm.text(args, 0)
            var separators: [String] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for word in array.words {
                    if let scalar = Unicode.Scalar(word) { separators.append(String(scalar)) }
                }
            }
            let ignoreCase = vm.int(args, 2) != 0
            let limit = Int(vm.int(args, 3))
            var pieces: [String] = []
            if separators.isEmpty {
                pieces = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            } else {
                var remaining = text
                while true {
                    var earliest: String.Index?
                    var matched = ""
                    for separator in separators where !separator.isEmpty {
                        let options: String.CompareOptions = ignoreCase ? .caseInsensitive : []
                        if let range = remaining.range(of: separator, options: options) {
                            if let current = earliest {
                                if range.lowerBound < current {
                                    earliest = range.lowerBound
                                    matched = separator
                                }
                            } else {
                                earliest = range.lowerBound
                                matched = separator
                            }
                        }
                    }
                    guard let found = earliest else { break }
                    pieces.append(String(remaining[..<found]))
                    let length = remaining[found...].prefix(matched.count).count
                    remaining = String(remaining[remaining.index(found, offsetBy: length)...])
                    if limit > 0, pieces.count + 1 >= limit { break }
                }
                pieces.append(remaining)
            }
            return .object(vm.listHandle(pieces.map { vm.stringHandle($0) }))
        }
        register("kotlin.text.StringsKt.split$default(Ljava/lang/CharSequence;[Ljava/lang/String;ZIILjava/lang/Object;)Ljava/util/List;") { vm, args in
            let text = vm.text(args, 0)
            var separators: [String] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for word in array.words {
                    separators.append(vm.string(at: word) ?? "")
                }
            }
            let pieces: [String]
            if separators.isEmpty {
                pieces = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            } else if separators.count == 1 {
                pieces = text.components(separatedBy: separators[0])
            } else {
                var result = [text]
                for separator in separators {
                    result = result.flatMap { $0.components(separatedBy: separator) }
                }
                pieces = result
            }
            return .object(vm.listHandle(pieces.map { vm.stringHandle($0) }))
        }
        register("kotlin.text.StringsKt.toIntOrNull(Ljava/lang/String;)Ljava/lang/Integer;") { vm, args in
            guard let value = Int32(vm.text(args, 0).trimmingCharacters(in: .whitespaces)) else {
                return .object(0)
            }
            return .object(vm.allocateForeign("java.lang.Integer", NativeBox(UInt32(bitPattern: value))))
        }
        register("kotlin.text.StringsKt.removeSurrounding(Ljava/lang/String;Ljava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            var text = vm.text(args, 0)
            let around = vm.text(args, 1)
            if !around.isEmpty, text.hasPrefix(around), text.hasSuffix(around), text.count >= around.count * 2 {
                text = String(text.dropFirst(around.count).dropLast(around.count))
            }
            return .object(vm.stringHandle(text))
        }
        register("kotlin.text.StringsKt.removeSurrounding(Ljava/lang/String;Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            var text = vm.text(args, 0)
            let prefix = vm.text(args, 1)
            let suffix = vm.text(args, 2)
            if !prefix.isEmpty, text.hasPrefix(prefix), text.hasSuffix(suffix), text.count >= prefix.count + suffix.count {
                text = String(text.dropFirst(prefix.count).dropLast(suffix.count))
            }
            return .object(vm.stringHandle(text))
        }
        register("kotlin.text.StringsKt.removePrefix(Ljava/lang/String;Ljava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let prefix = vm.text(args, 1)
            if !prefix.isEmpty, text.hasPrefix(prefix) {
                return .object(vm.stringHandle(String(text.dropFirst(prefix.count))))
            }
            return .object(vm.stringHandle(text))
        }
        register("kotlin.text.StringsKt.removeSuffix(Ljava/lang/String;Ljava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let suffix = vm.text(args, 1)
            if !suffix.isEmpty, text.hasSuffix(suffix) {
                return .object(vm.stringHandle(String(text.dropLast(suffix.count))))
            }
            return .object(vm.stringHandle(text))
        }
        for (method, isLast, isAfter) in [
            ("substringAfterLast", true, true),
            ("substringAfter", false, true),
            ("substringBeforeLast", true, false),
            ("substringBefore", false, false),
        ] {
            for (suffix, separatorType) in [("$default(Ljava/lang/String;CLjava/lang/String;ILjava/lang/Object;)Ljava/lang/String;", true), ("(Ljava/lang/String;CLjava/lang/String;)Ljava/lang/String;", true), ("$default(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Ljava/lang/String;", false), ("(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;", false)] {
                register("kotlin.text.StringsKt.\(method)\(suffix)") { vm, args in
                    let text = vm.text(args, 0)
                    let separator = separatorType ? String(UnicodeScalar(vm.handle(args, 1)) ?? " ") : vm.text(args, 1)
                    var missing = vm.text(args, 2)
                    // The mask counts the value parameters from 0: the missing
                    // value, the second one, is bit 2.
                    if suffix.hasPrefix("$default"), vm.int(args, 3) & 2 != 0 {
                        missing = text
                    }
                    let result = Self.substring(text, separator: separator, missing: missing, last: isLast, after: isAfter)
                    return .object(vm.stringHandle(result))
                }
            }
        }
        register("kotlin.text.StringsKt.repeat(Ljava/lang/CharSequence;I)Ljava/lang/CharSequence;") { vm, args in
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(String(repeating: vm.text(args, 0), count: count)))
        }
        register("kotlin.text.StringsKt.repeat(Ljava/lang/CharSequence;I)Ljava/lang/String;") { vm, args in
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(String(repeating: vm.text(args, 0), count: count)))
        }
        register("kotlin.text.StringsKt.trimIndent(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let lines = vm.text(args, 0).split(separator: "\n", omittingEmptySubsequences: false)
            let indents = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { line in line.prefix(while: { $0 == " " || $0 == "\t" }).count }
            let minimum = indents.min() ?? 0
            let trimmed = lines.map { line -> String in
                let blank = line.trimmingCharacters(in: .whitespaces).isEmpty
                let text = String(line)
                return blank ? "" : String(text.dropFirst(Swift.min(minimum, text.count)))
            }
            let joined = trimmed.joined(separator: "\n")
                .trimmingCharacters(in: CharacterSet(charactersIn: "\n"))
            return .object(vm.stringHandle(joined))
        }
        for (method, atStart, atEnd) in [("trim", true, true), ("trimStart", true, false), ("trimEnd", false, true)] {
            for suffix in ["(Ljava/lang/String;[C)Ljava/lang/String;", "$default(Ljava/lang/String;[CILjava/lang/Object;)Ljava/lang/String;"] {
                register("kotlin.text.StringsKt.\(method)\(suffix)") { vm, args in
                    var chars: Set<UInt32>
                    if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                        chars = Set(array.words.map { UInt32(bitPattern: Int32(truncatingIfNeeded: $0)) })
                    } else {
                        chars = []
                    }
                    // The default, with no characters named, trims white space.
                    if suffix.hasPrefix("$default"), vm.int(args, 2) & 2 != 0 {
                        chars = Set(" \t\n\r\u{0B}\u{0C}".unicodeScalars.map(\.value))
                    }
                    var scalars = Array(vm.text(args, 0).unicodeScalars)
                    if atStart {
                        while let first = scalars.first, chars.contains(first.value) { scalars.removeFirst() }
                    }
                    if atEnd {
                        while let last = scalars.last, chars.contains(last.value) { scalars.removeLast() }
                    }
                    return .object(vm.stringHandle(String(String.UnicodeScalarView(scalars))))
                }
            }
        }
        register("kotlin.text.StringsKt.indexOf$default(Ljava/lang/CharSequence;CIZILjava/lang/Object;)I") { vm, args in
            let text = vm.text(args, 0)
            let character = Character(UnicodeScalar(vm.handle(args, 1)) ?? " ")
            let start = Swift.max(Int(vm.int(args, 2)), 0)
            let ignoreCase = vm.int(args, 3) != 0
            guard start <= text.count else { return .int(-1) }
            let tail = String(text.dropFirst(start))
            if ignoreCase {
                if let range = tail.lowercased().firstIndex(of: Character(character.lowercased())) {
                    return .int(Int32(start + tail.distance(from: tail.startIndex, to: range)))
                }
                return .int(-1)
            }
            guard let range = tail.firstIndex(of: character) else { return .int(-1) }
            return .int(Int32(start + tail.distance(from: tail.startIndex, to: range)))
        }
        register("kotlin.text.StringsKt.indexOf$default(Ljava/lang/CharSequence;Ljava/lang/String;IZILjava/lang/Object;)I") { vm, args in
            let text = vm.text(args, 0)
            let other = vm.text(args, 1)
            let start = Swift.max(Int(vm.int(args, 2)), 0)
            let ignoreCase = vm.int(args, 3) != 0
            guard start <= text.count else { return .int(-1) }
            let tail = String(text.dropFirst(start))
            guard let range = ignoreCase
                ? tail.range(of: other, options: .caseInsensitive)
                : tail.range(of: other)
            else { return .int(-1) }
            return .int(Int32(start + tail.distance(from: tail.startIndex, to: range.lowerBound)))
        }
        register("kotlin.text.StringsKt.lastIndexOf$default(Ljava/lang/CharSequence;CIZILjava/lang/Object;)I") { vm, args in
            let text = vm.text(args, 0)
            let character = Character(UnicodeScalar(vm.handle(args, 1)) ?? " ")
            let start = Int(vm.int(args, 2))
            let limit = start < 0 ? text.count : Swift.min(start, text.count)
            let head = String(text.prefix(limit))
            guard let range = head.lastIndex(of: character) else { return .int(-1) }
            return .int(Int32(head.distance(from: head.startIndex, to: range)))
        }
        register("kotlin.text.StringsKt.substringAfterLast$default(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let separator = vm.text(args, 1)
            var missing = vm.text(args, 2)
            if vm.int(args, 3) & 2 != 0 { missing = text }
            return .object(vm.stringHandle(Self.substring(text, separator: separator, missing: missing, last: true, after: true)))
        }
        register("kotlin.text.StringsKt.drop(Ljava/lang/String;I)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(count >= text.count ? "" : String(text.dropFirst(count))))
        }
        register("kotlin.text.StringsKt.dropLast(Ljava/lang/String;I)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(count >= text.count ? "" : String(text.dropLast(count))))
        }
        register("kotlin.text.StringsKt.take(Ljava/lang/String;I)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(count >= text.count ? text : String(text.prefix(count))))
        }
        register("kotlin.text.StringsKt.takeLast(Ljava/lang/String;I)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(count >= text.count ? text : String(text.suffix(count))))
        }
        register("kotlin.text.StringsKt.reversed(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.text(args, 0).reversed())))
        }

        // kotlin.text.Regex
        register("kotlin.text.Regex.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Regex.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRegex(vm.text(args, 1))
            return .void
        }
        register("kotlin.text.Regex.<init>(Ljava/lang/String;Lkotlin/text/RegexOption;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Regex.<init>") }
            let option = vm.payload(at: vm.handle(args, 2), as: NativeEnum.self)?.name ?? ""
            let options: NSRegularExpression.Options = option == "DOT_MATCHES_ALL" || option == "COMMENTS"
                ? (option == "DOT_MATCHES_ALL" ? [.dotMatchesLineSeparators] : [.allowCommentsAndWhitespace])
                : []
            vm.foreign[vm.handle(args, 0)] = NativeRegex(vm.text(args, 1), options: options)
            return .void
        }
        register("kotlin.text.Regex.<init>(Ljava/lang/String;Ljava/util/Set;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Regex.<init>") }
            let options = (vm.elements(of: vm.handle(args, 2)) ?? []).compactMap {
                vm.payload(at: $0, as: NativeEnum.self)?.name
            }
            var flags: NSRegularExpression.Options = []
            if options.contains("DOT_MATCHES_ALL") { flags.insert(.dotMatchesLineSeparators) }
            if options.contains("COMMENTS") { flags.insert(.allowCommentsAndWhitespace) }
            if options.contains("IGNORE_CASE") { flags.insert(.caseInsensitive) }
            if options.contains("MULTILINE") { flags.insert(.anchorsMatchLines) }
            vm.foreign[vm.handle(args, 0)] = NativeRegex(vm.text(args, 1), options: flags)
            return .void
        }
        register("kotlin.text.Regex.replace(Ljava/lang/CharSequence;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else {
                throw InterpreterError.malformed("Regex.replace without a pattern")
            }
            let input = vm.text(args, 1)
            let template = vm.text(args, 2)
            let range = NSRange(input.startIndex..., in: input)
            let replaced = expression.stringByReplacingMatches(in: input, range: range, withTemplate: template)
            return .object(vm.stringHandle(replaced))
        }
        register("kotlin.text.Regex.replace(Ljava/lang/CharSequence;Lkotlin/jvm/functions/Function1;)Ljava/lang/String;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else {
                throw InterpreterError.malformed("Regex.replace without a pattern")
            }
            let input = vm.text(args, 1)
            let function = vm.handle(args, 2)
            let range = NSRange(input.startIndex..., in: input)
            var result = ""
            var cursor = input.startIndex
            for match in expression.matches(in: input, range: range) {
                guard let found = Range(match.range, in: input) else { continue }
                result += input[cursor..<found.lowerBound]
                let groups = (0..<match.numberOfRanges).map { index -> String in
                    guard let group = Range(match.range(at: index), in: input) else { return "" }
                    return String(input[group])
                }
                let matchResult = vm.allocateForeign(
                    "kotlin.text.MatchResult",
                    NativeMatchResult(groups, namedGroups: regex.namedGroups)
                )
                let outcome = try vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                    on: function,
                    arguments: [.object(matchResult)]
                )
                if case .object(let handle) = outcome.value, let replacement = vm.string(at: handle) {
                    result += replacement
                }
                cursor = found.upperBound
            }
            result += input[cursor...]
            return .object(vm.stringHandle(result))
        }
        register("kotlin.text.Regex.containsMatchIn(Ljava/lang/CharSequence;)Z") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.containsMatchIn without a pattern") }
            let input = vm.text(args, 1)
            let range = NSRange(input.startIndex..., in: input)
            return .int(expression.firstMatch(in: input, range: range) != nil ? 1 : 0)
        }
        register("kotlin.text.Regex.find$default(Lkotlin/text/Regex;Ljava/lang/CharSequence;IILjava/lang/Object;)Lkotlin/text/MatchResult;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.find without a pattern") }
            let input = vm.text(args, 1)
            let start = min(max(Int(vm.int(args, 2)), 0), input.count)
            let index = input.index(input.startIndex, offsetBy: start)
            let range = NSRange(index..., in: input)
            guard let match = expression.firstMatch(in: input, range: range) else {
                return .object(0)
            }
            let groups = (0..<match.numberOfRanges).map { index -> String in
                guard let range = Range(match.range(at: index), in: input) else { return "" }
                return String(input[range])
            }
            return .object(vm.allocateForeign(
                "kotlin.text.MatchResult",
                NativeMatchResult(groups, namedGroups: regex.namedGroups)
            ))
        }
        register("kotlin.text.Regex.matches(Ljava/lang/CharSequence;)Z") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.matches without a pattern") }
            let input = vm.text(args, 1)
            let range = NSRange(input.startIndex..., in: input)
            return .int(expression.firstMatch(in: input, range: range)?.range == range ? 1 : 0)
        }
        register("kotlin.text.Regex.matchEntire(Ljava/lang/CharSequence;)Lkotlin/text/MatchResult;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.matchEntire without a pattern") }
            let input = vm.text(args, 1)
            let range = NSRange(input.startIndex..., in: input)
            guard let match = expression.firstMatch(in: input, range: range), match.range == range else {
                return .object(0)
            }
            let groups = (0..<match.numberOfRanges).map { index -> String in
                guard let found = Range(match.range(at: index), in: input) else { return "" }
                return String(input[found])
            }
            return .object(vm.allocateForeign(
                "kotlin.text.MatchResult",
                NativeMatchResult(groups, namedGroups: regex.namedGroups)
            ))
        }
        register("kotlin.text.Regex.split(Ljava/lang/CharSequence;I)Ljava/util/List;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.split without a pattern") }
            return .object(vm.listHandle(vm.regexSplit(expression, vm.text(args, 1), limit: Int(vm.int(args, 2))).map { vm.stringHandle($0) }))
        }
        register("kotlin.text.Regex.split$default(Lkotlin/text/Regex;Ljava/lang/CharSequence;IILjava/lang/Object;)Ljava/util/List;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.split without a pattern") }
            let limit = vm.int(args, 3) & 2 != 0 ? 0 : Int(vm.int(args, 2))
            return .object(vm.listHandle(vm.regexSplit(expression, vm.text(args, 1), limit: limit).map { vm.stringHandle($0) }))
        }
        register("kotlin.text.MatchResult.getGroupValues()Ljava/util/List;") { vm, args in
            guard let result = vm.payload(at: vm.handle(args, 0), as: NativeMatchResult.self) else {
                throw InterpreterError.malformed("MatchResult.getGroupValues")
            }
            return .object(vm.listHandle(result.groups.map { vm.stringHandle($0) }))
        }
        register("kotlin.text.MatchResult.getGroups()Lkotlin/text/MatchGroupCollection;") { vm, args in
            guard let result = vm.payload(at: vm.handle(args, 0), as: NativeMatchResult.self) else {
                throw InterpreterError.malformed("MatchResult.getGroups")
            }
            let groups = result.groups.enumerated().map { index, value in
                index == 0 || !value.isEmpty
                    ? vm.allocateForeign("kotlin.text.MatchGroup", NativeMatchGroup(value))
                    : 0
            }
            let collection = vm.allocateForeign("kotlin.text.MatchNamedGroupCollection", NativeList(groups))
            if let list = vm.payload(at: collection, as: NativeList.self) {
                for (name, index) in result.namedGroups where groups.indices.contains(index) {
                    list.namedGroups[name] = groups[index]
                }
            }
            return .object(collection)
        }
        register("kotlin.text.MatchGroupCollection.get(I)Lkotlin/text/MatchGroup;") { vm, args in
            let list = try vm.list(args, 0, "MatchGroupCollection.get")
            let index = Int(vm.int(args, 1))
            return .object(list.items.indices.contains(index) ? list.items[index] : 0)
        }
        for owner in ["kotlin.text.MatchGroupCollection", "kotlin.text.MatchNamedGroupCollection"] {
            register("\(owner).get(Ljava/lang/String;)Lkotlin/text/MatchGroup;") { vm, args in
                guard let list = vm.payload(at: vm.handle(args, 0), as: NativeList.self) else { return .object(0) }
                return .object(list.namedGroups[vm.text(args, 1)] ?? 0)
            }
        }
        register("kotlin.text.MatchGroupCollection.size()I") { vm, args in
            .int(Int32(try vm.list(args, 0, "MatchGroupCollection.size").items.count))
        }
        register("kotlin.text.MatchGroup.getValue()Ljava/lang/String;") { vm, args in
            guard let group = vm.payload(at: vm.handle(args, 0), as: NativeMatchGroup.self) else {
                throw InterpreterError.malformed("MatchGroup.getValue")
            }
            return .object(vm.stringHandle(group.value ?? ""))
        }
        register("kotlin.text.MatchResult.getValue()Ljava/lang/String;") { vm, args in
            guard let result = vm.payload(at: vm.handle(args, 0), as: NativeMatchResult.self) else {
                throw InterpreterError.malformed("MatchResult.getValue")
            }
            return .object(vm.stringHandle(result.groups.first ?? ""))
        }
        register("kotlin.text.MatchResult.getRange()Lkotlin/ranges/IntRange;") { vm, args in
            .object(vm.allocateForeign("kotlin.ranges.IntRange", NativeBox(0)))
        }
        register("kotlin.text.MatchResult.getDestructured()Lkotlin/text/MatchResult$Destructured;") { vm, args in
            guard let result = vm.payload(at: vm.handle(args, 0), as: NativeMatchResult.self) else {
                throw InterpreterError.malformed("MatchResult.getDestructured")
            }
            return .object(vm.allocateForeign(
                "kotlin.text.MatchResult$Destructured",
                NativeMatchDestructured(result, matchHandle: vm.handle(args, 0))
            ))
        }
        register("kotlin.text.MatchResult$Destructured.getMatch()Lkotlin/text/MatchResult;") { vm, args in
            guard let destructured = vm.payload(at: vm.handle(args, 0), as: NativeMatchDestructured.self) else {
                throw InterpreterError.malformed("MatchResult.Destructured.getMatch")
            }
            return .object(destructured.matchHandle)
        }
        for index in 1...10 {
            register("kotlin.text.MatchResult$Destructured.component\(index)()Ljava/lang/String;") { vm, args in
                guard let destructured = vm.payload(at: vm.handle(args, 0), as: NativeMatchDestructured.self) else {
                    throw InterpreterError.malformed("MatchResult.Destructured.component\(index)")
                }
                let groups = destructured.result.groups
                return .object(vm.stringHandle(index < groups.count ? groups[index] : ""))
            }
        }
    }

    private func installCollectionStandIns() {
        let listOwners = [
            "java.util.ArrayList",
            "java.util.List",
            "java.util.Collection",
            "java.util.AbstractList",
            "java.util.AbstractCollection",
            "java.util.AbstractSet",
            "java.lang.Iterable",
            "java.util.HashSet",
            "java.util.LinkedHashSet",
            "java.util.Set",
            "java.util.TreeSet",
            "java.util.SortedSet",
            "kotlin.collections.List",
            "kotlin.collections.MutableList",
            "kotlin.collections.ListBuilder",
            "kotlin.collections.SetBuilder",
            "kotlin.collections.Collection",
            "kotlin.collections.MutableCollection",
            "kotlin.collections.Set",
            "kotlin.collections.MutableSet",
            "kotlin.collections.ArrayDeque",
            "java.util.concurrent.ConcurrentHashMap$KeySetView",
            "java.util.concurrent.CopyOnWriteArrayList",
            "java.util.concurrent.CopyOnWriteArraySet",
            "org.jsoup.select.Elements",
        ]

        for owner in listOwners {
            register("\(owner).size()I") { vm, args in
                .int(Int32(try vm.list(args, 0, "size").items.count))
            }
            register("\(owner).isEmpty()Z") { vm, args in
                .int(try vm.list(args, 0, "isEmpty").items.isEmpty ? 1 : 0)
            }
            register("\(owner).get(I)Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "get")
                let index = Int(vm.int(args, 1))
                guard list.items.indices.contains(index) else {
                    throw InterpreterError.javaException("IndexOutOfBoundsException: index \(index)")
                }
                return .object(list.items[index])
            }
            register("\(owner).add(Ljava/lang/Object;)Z") { vm, args in
                let list = try vm.list(args, 0, "add")
                list.items.append(vm.handle(args, 1))
                return .int(1)
            }
            register("\(owner).contains(Ljava/lang/Object;)Z") { vm, args in
                let list = try vm.list(args, 0, "contains")
                return .int(list.items.contains(vm.handle(args, 1)) ? 1 : 0)
            }
            register("\(owner).addAll(Ljava/util/Collection;)Z") { vm, args in
                let list = try vm.list(args, 0, "addAll")
                if let source = vm.payload(at: vm.handle(args, 1), as: NativeList.self) {
                    list.items.append(contentsOf: source.items)
                }
                return .int(1)
            }
            register("\(owner).containsAll(Ljava/util/Collection;)Z") { vm, args in
                let list = try vm.list(args, 0, "containsAll")
                let source = vm.payload(at: vm.handle(args, 1), as: NativeList.self)?.items ?? []
                return .int(source.allSatisfy { list.items.contains($0) } ? 1 : 0)
            }
            register("\(owner).removeAll(Ljava/util/Collection;)Z") { vm, args in
                let list = try vm.list(args, 0, "removeAll")
                let source = vm.payload(at: vm.handle(args, 1), as: NativeList.self)?.items ?? []
                let before = list.items.count
                list.items.removeAll { source.contains($0) }
                return .int(before != list.items.count ? 1 : 0)
            }
            register("\(owner).retainAll(Ljava/util/Collection;)Z") { vm, args in
                let list = try vm.list(args, 0, "retainAll")
                let source = vm.payload(at: vm.handle(args, 1), as: NativeList.self)?.items ?? []
                let before = list.items.count
                list.items.removeAll { !source.contains($0) }
                return .int(before != list.items.count ? 1 : 0)
            }
            register("\(owner).clear()V") { vm, args in
                let list = try vm.list(args, 0, "clear")
                list.items.removeAll()
                return .void
            }
            register("\(owner).indexOf(Ljava/lang/Object;)I") { vm, args in
                let list = try vm.list(args, 0, "indexOf")
                return .int(Int32(list.items.firstIndex(of: vm.handle(args, 1)) ?? -1))
            }
            register("\(owner).iterator()Ljava/util/Iterator;") { vm, args in
                let handle = vm.handle(args, 0)
                if let list = vm.payload(at: handle, as: NativeList.self) {
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(list.items)))
                }
                if let range = vm.payload(at: handle, as: NativeRange.self) {
                    return .object(vm.allocateForeign(
                        "kotlin.ranges.IntProgressionIterator",
                        NativeRangeIterator(first: range.first, last: range.last, step: range.step)
                    ))
                }
                if let map = vm.payload(at: handle, as: NativeMap.self) {
                    let entries = map.entries.map { key, value in
                        vm.allocateForeign("java.util.Map$Entry", NativeMapEntry(key: vm.stringHandle(key), value: value))
                    }
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(entries)))
                }
                return .object(vm.allocateForeign("java.util.Iterator", NativeIterator([])))
            }
        }

        register("java.util.List.remove(I)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "remove")
            let index = Int(vm.int(args, 1))
            guard list.items.indices.contains(index) else { return .object(0) }
            return .object(list.items.remove(at: index))
        }
        register("java.util.List.remove(Ljava/lang/Object;)Z") { vm, args in
            let list = try vm.list(args, 0, "remove")
            guard let index = list.items.firstIndex(of: vm.handle(args, 1)) else { return .int(0) }
            list.items.remove(at: index)
            return .int(1)
        }
        register("java.util.Iterator.hasNext()Z") { vm, args in
            guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeIterator.self) else {
                throw InterpreterError.malformed("Iterator.hasNext")
            }
            return .int(iterator.position < iterator.items.count ? 1 : 0)
        }
        register("java.util.Iterator.next()Ljava/lang/Object;") { vm, args in
            guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeIterator.self) else {
                throw InterpreterError.malformed("Iterator.next")
            }
            guard iterator.position < iterator.items.count else {
                throw InterpreterError.javaException("NoSuchElementException")
            }
            let item = iterator.items[iterator.position]
            iterator.position += 1
            return .object(item)
        }

        // Lists
        for owner in ["java.util.ArrayList", "java.util.List", "java.util.HashSet", "java.util.LinkedHashSet", "java.util.Set", "java.util.TreeSet"] {
            register("\(owner).<init>(I)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ArrayList.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeList()
                return .void
            }
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ArrayList.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeList()
                return .void
            }
            register("\(owner).add(ILjava/lang/Object;)V") { vm, args in
                let list = try vm.list(args, 0, "add")
                let index = Int(vm.int(args, 1))
                list.items.insert(vm.handle(args, 2), at: min(max(index, 0), list.items.count))
                return .void
            }
            register("\(owner).subList(II)Ljava/util/List;") { vm, args in
                let list = try vm.list(args, 0, "subList")
                let start = min(max(Int(vm.int(args, 1)), 0), list.items.count)
                let end = min(max(Int(vm.int(args, 2)), start), list.items.count)
                return .object(vm.listHandle(Array(list.items[start..<end])))
            }
            register("\(owner).toArray()[Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "toArray")
                let array = HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: list.items)
                return .object(vm.allocate(.array(array)))
            }
            register("\(owner).toArray([Ljava/lang/Object;)[Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "toArray")
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)), array.words.count >= list.items.count {
                    for (index, item) in list.items.enumerated() {
                        array.words[index] = item
                    }
                    return .object(vm.handle(args, 1))
                }
                let array = HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: list.items)
                return .object(vm.allocate(.array(array)))
            }
        }

        // Maps
        for owner in ["java.util.Map", "java.util.HashMap", "java.util.concurrent.ConcurrentHashMap", "java.util.LinkedHashMap", "kotlin.collections.MapBuilder"] {
            register("\(owner).get(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "get")
                return .object(map.entries[vm.text(args, 1)] ?? 0)
            }
            register("\(owner).put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "put")
                let key = vm.text(args, 1)
                let previous = map.entries[key] ?? 0
                map.entries[key] = vm.handle(args, 2)
                return .object(previous)
            }
            register("\(owner).remove(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "remove")
                return .object(map.entries.removeValue(forKey: vm.text(args, 1)) ?? 0)
            }
            register("\(owner).containsKey(Ljava/lang/Object;)Z") { vm, args in
                let map = try vm.map(args, 0, "containsKey")
                return .int(map.entries[vm.text(args, 1)] != nil ? 1 : 0)
            }
            register("\(owner).isEmpty()Z") { vm, args in
                .int(try vm.map(args, 0, "isEmpty").entries.isEmpty ? 1 : 0)
            }
            register("\(owner).size()I") { vm, args in
                .int(Int32(try vm.map(args, 0, "size").entries.count))
            }
            register("\(owner).putIfAbsent(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "putIfAbsent")
                let key = vm.text(args, 1)
                if let existing = map.entries[key] { return .object(existing) }
                map.entries[key] = vm.handle(args, 2)
                return .object(0)
            }
            register("\(owner).getOrDefault(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "getOrDefault")
                return .object(map.entries[vm.text(args, 1)] ?? vm.handle(args, 2))
            }
            register("\(owner).computeIfAbsent(Ljava/lang/Object;Ljava/util/function/Function;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "computeIfAbsent")
                let key = vm.text(args, 1)
                if let existing = map.entries[key] { return .object(existing) }
                let function = vm.handle(args, 2)
                let outcome: VirtualMachine.Outcome
                do {
                    outcome = try vm.call(
                        method: "apply",
                        descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                        on: function,
                        arguments: [.object(vm.stringHandle(key))]
                    )
                } catch {
                    outcome = try vm.call(
                        method: "invoke",
                        descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                        on: function,
                        arguments: [.object(vm.stringHandle(key))]
                    )
                }
                guard case .object(let value) = outcome.value, value != 0 else { return .object(0) }
                map.entries[key] = value
                return .object(value)
            }
            register("\(owner).entrySet()Ljava/util/Set;") { vm, args in
                let map = try vm.map(args, 0, "entrySet")
                let entries = map.entries.map { key, value in
                    vm.allocateForeign("java.util.Map$Entry", NativeMapEntry(key: vm.stringHandle(key), value: value))
                }
                return .object(vm.listHandle(entries))
            }
            register("\(owner).keySet()Ljava/util/Set;") { vm, args in
                let map = try vm.map(args, 0, "keySet")
                return .object(vm.listHandle(map.entries.keys.map { vm.stringHandle($0) }))
            }
            register("\(owner).values()Ljava/util/Collection;") { vm, args in
                let map = try vm.map(args, 0, "values")
                return .object(vm.listHandle(Array(map.entries.values)))
            }
        }
        for owner in ["java.util.concurrent.ConcurrentHashMap", "java.util.HashMap", "java.util.LinkedHashMap"] {
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Map.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeMap()
                return .void
            }
            register("\(owner).<init>(I)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Map.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeMap()
                return .void
            }
            for suffix in ["IF", "IFZ"] {
                register("\(owner).<init>(\(suffix))V") { vm, args in
                    guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Map.<init>") }
                    vm.foreign[vm.handle(args, 0)] = NativeMap()
                    return .void
                }
            }
            register("\(owner).<init>(Ljava/util/Map;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Map.<init>") }
                let map = NativeMap()
                if let source = vm.payload(at: vm.handle(args, 1), as: NativeMap.self) {
                    map.entries = source.entries
                }
                vm.foreign[vm.handle(args, 0)] = map
                return .void
            }
        }

        // kotlin.collections
        register("kotlin.collections.CollectionsKt.emptyList()Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([]))
        }
        register("kotlin.collections.SetsKt.setOf([Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words, className: "java.util.LinkedHashSet"))
            }
            return .object(vm.listHandle([], className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.SetsKt.setOf(Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            .object(vm.listHandle([vm.handle(args, 0)], className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.SetsKt.emptySet()Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle([], className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.SetsKt.plus(Ljava/util/Set;Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            let set = try vm.list(args, 0, "plus")
            let item = vm.handle(args, 1)
            var items = set.items
            if !items.contains(item) { items.append(item) }
            return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.SetsKt.plus(Ljava/util/Set;Ljava/lang/Iterable;)Ljava/util/Set;") { vm, args in
            let set = try vm.list(args, 0, "plus")
            let other = try vm.list(args, 1, "plus")
            var items = set.items
            for item in other.items where !items.contains(item) { items.append(item) }
            return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.CollectionsKt.plus(Ljava/util/Collection;Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "plus")
            return .object(vm.listHandle(list.items + [vm.handle(args, 1)]))
        }
        register("kotlin.collections.CollectionsKt.listOf(Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            .object(vm.listHandle([vm.handle(args, 0)]))
        }
        register("kotlin.collections.CollectionsKt.listOf([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words))
            }
            return .object(vm.listHandle([]))
        }
        register("kotlin.collections.CollectionsKt.mutableListOf([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words))
            }
            return .object(vm.listHandle([]))
        }
        register("kotlin.collections.CollectionsKt.arrayListOf([Ljava/lang/Object;)Ljava/util/ArrayList;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words))
            }
            return .object(vm.listHandle([]))
        }
        register("kotlin.collections.CollectionsKt.listOfNotNull([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words.filter { $0 != 0 }))
            }
            return .object(vm.listHandle([]))
        }
        register("kotlin.collections.CollectionsKt.listOfNotNull(Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            let item = vm.handle(args, 0)
            return .object(vm.listHandle(item == 0 ? [] : [item]))
        }
        register("kotlin.collections.CollectionsKt.collectionSizeOrDefault(Ljava/lang/Iterable;I)I") { vm, args in
            if let list = vm.payload(at: vm.handle(args, 0), as: NativeList.self) {
                return .int(Int32(list.items.count))
            }
            return .int(Int32(vm.int(args, 1)))
        }
        register("kotlin.collections.MapsKt.mapCapacity(I)I") { vm, args in
            let size = Int(vm.int(args, 0))
            if size < 3 { return .int(Int32(Swift.max(size, 0) + 1)) }
            if Double(size) < Double(Int32.max) / 0.75 {
                return .int(Int32(Double(size) / 0.75) + 1)
            }
            return .int(Int32.max)
        }
        register("kotlin.collections.CollectionsKt.first(Ljava/lang/Iterable;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "first")
            return .object(list.items.first ?? 0)
        }
        register("kotlin.collections.CollectionsKt.indexOf(Ljava/util/List;Ljava/lang/Object;)I") { vm, args in
            let list = try vm.list(args, 0, "indexOf")
            return .int(Int32(list.items.firstIndex(of: vm.handle(args, 1)) ?? -1))
        }
        register("kotlin.collections.CollectionsKt.indexOf(Ljava/lang/Iterable;Ljava/lang/Object;)I") { vm, args in
            let list = try vm.list(args, 0, "indexOf")
            return .int(Int32(list.items.firstIndex(of: vm.handle(args, 1)) ?? -1))
        }
        register("kotlin.collections.CollectionsKt.first(Ljava/util/List;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "first")
            guard let item = list.items.first else {
                throw InterpreterError.javaException("NoSuchElementException: List is empty.")
            }
            return .object(item)
        }
        register("kotlin.collections.CollectionsKt.last(Ljava/lang/Iterable;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "last")
            return .object(list.items.last ?? 0)
        }
        register("kotlin.collections.CollectionsKt.last(Ljava/util/List;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "last")
            guard let item = list.items.last else {
                throw InterpreterError.javaException("NoSuchElementException: List is empty.")
            }
            return .object(item)
        }
        for owner in ["Ljava/util/List;", "Ljava/lang/Iterable;"] {
            register("kotlin.collections.CollectionsKt.firstOrNull(\(owner))Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "firstOrNull")
                return .object(list.items.first ?? 0)
            }
            register("kotlin.collections.CollectionsKt.lastOrNull(\(owner))Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "lastOrNull")
                return .object(list.items.last ?? 0)
            }
        }
        for owner in ["Ljava/util/List;", "Ljava/util/Collection;"] {
            register("kotlin.collections.CollectionsKt.getOrNull(\(owner)I)Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "getOrNull")
                let index = Int(vm.int(args, 1))
                return .object(list.items.indices.contains(index) ? list.items[index] : 0)
            }
            register("kotlin.collections.CollectionsKt.isNotEmpty(\(owner))Z") { vm, args in
                .int(try vm.list(args, 0, "isNotEmpty").items.isEmpty ? 0 : 1)
            }
        }
        register("kotlin.collections.CollectionsKt.plus(Ljava/util/Collection;Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let left = try vm.list(args, 0, "plus")
            let right = try vm.list(args, 1, "plus")
            return .object(vm.listHandle(left.items + right.items))
        }
        register("kotlin.collections.CollectionsKt.throwIndexOverflow()V") { _, _ in
            throw InterpreterError.javaException("IndexOverflowException")
        }
        register("kotlin.collections.ArraysKt.joinToString$default([Ljava/lang/Object;Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            var words: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                words = array.words
            }
            let separator = vm.string(at: vm.handle(args, 1)) ?? ", "
            let prefix = vm.string(at: vm.handle(args, 2)) ?? ""
            let postfix = vm.string(at: vm.handle(args, 3)) ?? ""
            let pieces = words.map { vm.stringValue(of: $0) }
            return .object(vm.stringHandle(prefix + pieces.joined(separator: separator) + postfix))
        }
        register("kotlin.collections.CollectionsKt.joinToString$default(Ljava/lang/Iterable;Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let list = try vm.list(args, 0, "joinToString")
            let separator = vm.string(at: vm.handle(args, 1)) ?? ", "
            let prefix = vm.string(at: vm.handle(args, 2)) ?? ""
            let postfix = vm.string(at: vm.handle(args, 3)) ?? ""
            let pieces = list.items.map { vm.stringValue(of: $0) }
            return .object(vm.stringHandle(prefix + pieces.joined(separator: separator) + postfix))
        }
        register("kotlin.collections.CollectionsKt.joinTo$default(Ljava/lang/Iterable;Ljava/lang/Appendable;Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)Ljava/lang/Appendable;") { vm, args in
            let list = try vm.list(args, 0, "joinTo")
            let buffer = vm.handle(args, 1)
            let separator = vm.string(at: vm.handle(args, 2)) ?? ", "
            let prefix = vm.string(at: vm.handle(args, 3)) ?? ""
            let postfix = vm.string(at: vm.handle(args, 4)) ?? ""
            let pieces = list.items.map { vm.stringValue(of: $0) }
            if let builder = vm.payload(at: buffer, as: NativeStringBuilder.self) {
                builder.text += prefix + pieces.joined(separator: separator) + postfix
            }
            return .object(buffer)
        }
        register("kotlin.collections.MapsKt.emptyMap()Ljava/util/Map;") { vm, _ in
            .object(vm.allocateForeign("java.util.HashMap", NativeMap()))
        }
        register("kotlin.collections.MapsKt.mapOf([Lkotlin/Pair;)Ljava/util/Map;") { vm, args in
            let map = NativeMap()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                for item in array.words {
                    if let pair = vm.payload(at: item, as: NativePair.self) {
                        map.entries[vm.string(at: pair.first) ?? ""] = pair.second
                    }
                }
            }
            return .object(vm.allocateForeign("java.util.HashMap", map))
        }
        register("kotlin.collections.MapsKt.mapOf(Lkotlin/Pair;)Ljava/util/Map;") { vm, args in
            let map = NativeMap()
            if let pair = vm.payload(at: vm.handle(args, 0), as: NativePair.self) {
                map.entries[vm.string(at: pair.first) ?? ""] = pair.second
            }
            return .object(vm.allocateForeign("java.util.HashMap", map))
        }
        register("kotlin.collections.CollectionsKt.getOrNull(Ljava/util/List;I)Ljava/lang/Object;") { vm, args in
            let index = Int(vm.int(args, 1))
            if let list = vm.payload(at: vm.handle(args, 0), as: NativeList.self) {
                return .object(list.items.indices.contains(index) ? list.items[index] : 0)
            }
            if let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array {
                return .object(json.elements.indices.contains(index) ? json.elements[index] : 0)
            }
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(array.words.indices.contains(index) ? array.words[index] : 0)
            }
            return .object(0)
        }
        register("kotlin.collections.CollectionsKt.getOrNull(Ljava/util/List;I)Ljava/lang/Object;") { vm, args in
            let index = Int(vm.int(args, 1))
            if let list = vm.payload(at: vm.handle(args, 0), as: NativeList.self) {
                return .object(list.items.indices.contains(index) ? list.items[index] : 0)
            }
            if let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array {
                return .object(json.elements.indices.contains(index) ? json.elements[index] : 0)
            }
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(array.words.indices.contains(index) ? array.words[index] : 0)
            }
            return .object(0)
        }
        register("kotlin.collections.CollectionsKt.getOrElse(Ljava/util/List;ILkotlin/jvm/functions/Function0;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "getOrElse")
            let index = Int(vm.int(args, 1))
            return .object(list.items.indices.contains(index) ? list.items[index] : 0)
        }
        register("kotlin.collections.CollectionsKt.distinct(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "distinct")
            var seen = Set<String>()
            var items: [UInt32] = []
            for item in list.items {
                let key = vm.string(at: item) ?? "#\(item)"
                if seen.insert(key).inserted { items.append(item) }
            }
            return .object(vm.listHandle(items))
        }
        register("kotlin.collections.CollectionsKt.filterNotNull(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "filterNotNull")
            return .object(vm.listHandle(list.items.filter { $0 != 0 }))
        }
        register("kotlin.collections.CollectionsKt.toList(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "toList")
            return .object(vm.listHandle(list.items))
        }
        register("kotlin.collections.CollectionsKt.toSet(Ljava/lang/Iterable;)Ljava/util/Set;") { vm, args in
            let list = try vm.list(args, 0, "toSet")
            return .object(vm.listHandle(list.items, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.CollectionsKt.toMutableList(Ljava/util/Collection;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "toMutableList")
            return .object(vm.listHandle(list.items))
        }
        register("kotlin.collections.CollectionsKt.toMutableSet(Ljava/util/Collection;)Ljava/util/Set;") { vm, args in
            let list = try vm.list(args, 0, "toMutableSet")
            return .object(vm.listHandle(list.items, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.CollectionsKt.flatten(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "flatten")
            var items: [UInt32] = []
            for item in list.items {
                if let inner = vm.payload(at: item, as: NativeList.self) {
                    items += inner.items
                } else if case .array(let array)? = vm.object(at: item) {
                    items += array.words
                } else if let json = vm.jsonElement(at: item), json.kind == .array {
                    items += json.elements
                }
            }
            return .object(vm.listHandle(items))
        }
        register("kotlin.collections.CollectionsKt.single(Ljava/lang/Iterable;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "single")
            guard list.items.count == 1, let item = list.items.first else {
                throw InterpreterError.javaException("IllegalArgumentException: List has more than one element.")
            }
            return .object(item)
        }
        register("kotlin.collections.CollectionsKt.removeAll(Ljava/util/List;Lkotlin/jvm/functions/Function1;)Z") { vm, args in
            let list = try vm.list(args, 0, "removeAll")
            let function = vm.handle(args, 1)
            let before = list.items.count
            list.items.removeAll { item in
                guard let outcome = try? vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                    on: function,
                    arguments: [.object(item)]
                ) else { return false }
                return vm.boolOf(vm.runtimeHandle(outcome.value))
            }
            return .int(before != list.items.count ? 1 : 0)
        }
        register("kotlin.collections.CollectionsKt.plus(Ljava/lang/Iterable;Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let left = try vm.list(args, 0, "plus")
            let right = try vm.list(args, 1, "plus")
            return .object(vm.listHandle(left.items + right.items))
        }
        register("kotlin.collections.CollectionsKt.chunked(Ljava/lang/Iterable;I)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "chunked")
            let size = max(Int(vm.int(args, 1)), 1)
            var chunks: [UInt32] = []
            var index = 0
            while index < list.items.count {
                let end = min(index + size, list.items.count)
                chunks.append(vm.listHandle(Array(list.items[index..<end])))
                index = end
            }
            return .object(vm.listHandle(chunks))
        }
        register("kotlin.text.CharsKt.checkRadix(I)I") { vm, args in
            let radix = vm.int(args, 0)
            guard (2...36).contains(radix) else {
                throw InterpreterError.javaException("IllegalArgumentException: radix \(radix) was not in valid range 2..36")
            }
            return .int(radix)
        }
        register("kotlin.text.StringsKt.append(Ljava/lang/StringBuilder;[Ljava/lang/Object;)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringsKt.append")
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for item in array.words { builder.text += vm.stringValue(of: item) }
            }
            return .object(vm.handle(args, 0))
        }
        register("java.lang.Long.parseLong(Ljava/lang/String;I)J") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text, radix: Int(vm.int(args, 1))) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .long(value)
        }
        // java.text.NumberFormat: a count printed with its thousands grouped.
        for name in ["getIntegerInstance", "getNumberInstance", "getInstance"] {
            for descriptor in ["()Ljava/text/NumberFormat;", "(Ljava/util/Locale;)Ljava/text/NumberFormat;"] {
                register("java.text.NumberFormat.\(name)\(descriptor)") { vm, _ in
                    .object(vm.allocateForeign("java.text.NumberFormat", NativeNumberFormat()))
                }
            }
        }
        register("java.text.NumberFormat.format(J)Ljava/lang/String;") { vm, args in
            let formatter = vm.payload(at: vm.handle(args, 0), as: NativeNumberFormat.self) ?? NativeNumberFormat()
            return .object(vm.stringHandle(formatter.text(Double(vm.long(args, 1)))))
        }
        register("java.text.NumberFormat.format(D)Ljava/lang/String;") { vm, args in
            let formatter = vm.payload(at: vm.handle(args, 0), as: NativeNumberFormat.self) ?? NativeNumberFormat()
            return .object(vm.stringHandle(formatter.text(vm.double(args, 1))))
        }
        register("java.text.NumberFormat.parse(Ljava/lang/String;)Ljava/lang/Number;") { vm, args in
            let text = vm.text(args, 1).replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
            if let value = Int64(text) {
                return .object(vm.allocateForeign("java.lang.Long", NativeBox(UInt32(truncatingIfNeeded: value))))
            }
            return .object(0)
        }
        register("android.os.Looper.myLooper()Landroid/os/Looper;") { vm, _ in
            .object(vm.runtimeInstance("android.os.Looper"))
        }
        register("android.os.Looper.getMainLooper()Landroid/os/Looper;") { vm, _ in
            .object(vm.runtimeInstance("android.os.Looper"))
        }
        // A handler runs what is posted to it here and now.
        for descriptor in ["()V", "(Landroid/os/Looper;)V", "(Landroid/os/Looper;Landroid/os/Handler$Callback;)V", "(Landroid/os/Handler$Callback;)V"] {
            register("android.os.Handler.<init>\(descriptor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Handler.<init>") }
                vm.foreign[vm.handle(args, 0)] = NSNull()
                return .void
            }
        }
        for descriptor in ["(Ljava/lang/Runnable;)Z", "(Ljava/lang/Runnable;J)Z"] {
            register("android.os.Handler.post\(descriptor)") { vm, args in
                let runnable = vm.handle(args, 1)
                if runnable != 0 { _ = try? vm.call(method: "run", descriptor: "()V", on: runnable) }
                return .int(1)
            }
        }
        register("android.os.Handler.postDelayed(Ljava/lang/Runnable;J)Z") { vm, args in
            let runnable = vm.handle(args, 1)
            if runnable != 0 { _ = try? vm.call(method: "run", descriptor: "()V", on: runnable) }
            return .int(1)
        }
        register("android.os.Handler.removeCallbacks(Ljava/lang/Runnable;)V") { _, _ in .void }
        register("android.os.Handler.removeCallbacksAndMessages(Ljava/lang/Object;)V") { _, _ in .void }
        register("android.os.Handler.obtainMessage()Landroid/os/Message;") { vm, _ in
            .object(vm.runtimeInstance("android.os.Message"))
        }
        // The phone's resources: a screen of 3x density, as the app's own view sees it.
        register("android.content.res.Resources.getSystem()Landroid/content/res/Resources;") { vm, _ in
            .object(vm.runtimeInstance("android.content.res.Resources"))
        }
        register("android.content.res.Resources.getDisplayMetrics()Landroid/util/DisplayMetrics;") { vm, _ in
            .object(vm.runtimeInstance("android.util.DisplayMetrics"))
        }
        register("android.graphics.Point.<init>(II)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Point.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativePoint(x: vm.int(args, 1), y: vm.int(args, 2))
            return .void
        }
        // Android views: the layout a page's challenge is shown in.
        for owner in [
            "android.view.ViewGroup$LayoutParams",
            "android.widget.FrameLayout$LayoutParams",
            "android.widget.LinearLayout$LayoutParams",
            "android.widget.AbsoluteLayout$LayoutParams",
        ] {
            for descriptor in ["(II)V", "(III)V", "(Landroid/view/ViewGroup$LayoutParams;)V"] {
                register("\(owner).<init>\(descriptor)") { vm, args in
                    guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("LayoutParams.<init>") }
                    vm.foreign[vm.handle(args, 0)] = NSNull()
                    return .void
                }
            }
        }
        for owner in [
            "android.view.View", "android.webkit.WebView", "android.widget.FrameLayout",
            "android.widget.LinearLayout", "android.widget.TextView", "android.widget.ProgressBar",
        ] {
            for descriptor in ["(Landroid/content/Context;)V", "(Landroid/content/Context;Landroid/util/AttributeSet;)V"] {
                register("\(owner).<init>\(descriptor)") { vm, args in
                    guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                    vm.foreign[vm.handle(args, 0)] = NSNull()
                    return .void
                }
            }
            register("\(owner).setLayoutParams(Landroid/view/ViewGroup$LayoutParams;)V") { _, _ in .void }
            register("\(owner).setVisibility(I)V") { _, _ in .void }
        }
        register("android.view.View.getContext()Landroid/content/Context;") { vm, _ in
            .object(vm.runtimeInstance("android.content.Context"))
        }
        // A view's measure spec: the size with the mode packed into its top bits.
        for (name, value) in [("UNSPECIFIED", Int64(0)), ("EXACTLY", Int64(1 << 30)), ("AT_MOST", Int64(bitPattern: UInt64(0x8000_0000)))] {
            libraryStaticFields["android.view.View$MeasureSpec.\(name)"] = UInt64(bitPattern: value)
        }
        register("android.view.View$MeasureSpec.makeMeasureSpec(II)I") { vm, args in
            let size = vm.int(args, 0) & 0x3FFF_FFFF
            let mode = vm.int(args, 1) & ~0x3FFF_FFFF
            return .int(size | mode)
        }
        register("android.view.View$MeasureSpec.getMode(I)I") { vm, args in
            .int(vm.int(args, 0) & ~0x3FFF_FFFF)
        }
        register("android.view.View$MeasureSpec.getSize(I)I") { vm, args in
            .int(vm.int(args, 0) & 0x3FFF_FFFF)
        }
        register("android.view.View.measure(II)V") { _, _ in .void }
        register("android.view.View.layout(IIII)V") { _, _ in .void }
        register("android.view.View.getMeasuredWidth()I") { _, _ in .int(0) }
        register("android.view.View.getMeasuredHeight()I") { _, _ in .int(0) }
        register("android.view.View.getWidth()I") { _, _ in .int(0) }
        register("android.view.View.getHeight()I") { _, _ in .int(0) }
        register("android.view.View.post(Ljava/lang/Runnable;)Z") { vm, args in
            let runnable = vm.handle(args, 1)
            if runnable != 0 { _ = try? vm.call(method: "run", descriptor: "()V", on: runnable) }
            return .int(1)
        }
        register("android.view.View.postDelayed(Ljava/lang/Runnable;J)Z") { vm, args in
            let runnable = vm.handle(args, 1)
            if runnable != 0 { _ = try? vm.call(method: "run", descriptor: "()V", on: runnable) }
            return .int(1)
        }
        register("android.view.View.setBackgroundColor(I)V") { _, _ in .void }
        register("android.view.View.getParent()Landroid/view/ViewParent;") { vm, _ in
            .object(vm.runtimeInstance("android.view.ViewGroup"))
        }
        register("android.view.View.setTag(Ljava/lang/Object;)V") { _, _ in .void }
        register("android.view.View.getTag()Ljava/lang/Object;") { _, _ in .object(0) }
        register("android.view.View.setId(I)V") { _, _ in .void }
        register("android.view.View.getId()I") { _, _ in .int(0) }
        register("android.view.View.findViewById(I)Landroid/view/View;") { _, _ in .object(0) }
        register("android.view.View.isAttachedToWindow()Z") { _, _ in .int(1) }
        for owner in ["android.view.ViewGroup", "android.widget.FrameLayout", "android.widget.LinearLayout"] {
            for descriptor in ["(Landroid/view/View;)V", "(Landroid/view/View;Landroid/view/ViewGroup$LayoutParams;)V", "(Landroid/view/View;I)V", "(Landroid/view/View;ILandroid/view/ViewGroup$LayoutParams;)V"] {
                register("\(owner).addView\(descriptor)") { _, _ in .void }
            }
            register("\(owner).removeAllViews()V") { _, _ in .void }
            register("\(owner).removeView(Landroid/view/View;)V") { _, _ in .void }
            register("\(owner).removeViewAt(I)V") { _, _ in .void }
        }
        // android.util.Log: the app's log lines, which say nothing here.
        for level in ["v", "d", "i", "w", "e", "wtf"] {
            for suffix in ["(Ljava/lang/String;Ljava/lang/String;)I", "(Ljava/lang/String;Ljava/lang/String;Ljava/lang/Throwable;)I"] {
                register("android.util.Log.\(level)\(suffix)") { _, _ in .int(0) }
            }
        }
        register("android.util.Log.getStackTraceString(Ljava/lang/Throwable;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.stringValue(of: vm.handle(args, 0))))
        }
        // android.util.Base64: extensions decode a site's pictures, tokens and scripts with it.
        register("android.util.Base64.decode(Ljava/lang/String;I)[B") { vm, args in
            var text = vm.text(args, 0).filter { !$0.isWhitespace }
            let flags = Int(vm.int(args, 1))
            if flags & 8 != 0 {
                text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            }
            let padding = (4 - text.count % 4) % 4
            if padding > 0 { text += String(repeating: "=", count: padding) }
            guard let data = Data(base64Encoded: text, options: .ignoreUnknownCharacters) else {
                throw InterpreterError.javaException("IllegalArgumentException: bad base-64")
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: data.map { UInt32($0) }))))
        }
        register("android.util.Base64.decode([BI)[B") { vm, args in
            var data = Data()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            var text = String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace }
            let flags = Int(vm.int(args, 1))
            if flags & 8 != 0 {
                text = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            }
            let padding = (4 - text.count % 4) % 4
            if padding > 0 { text += String(repeating: "=", count: padding) }
            guard let decoded = Data(base64Encoded: text, options: .ignoreUnknownCharacters) else {
                throw InterpreterError.javaException("IllegalArgumentException: bad base-64")
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: decoded.map { UInt32($0) }))))
        }
        register("android.util.Base64.encodeToString([BI)Ljava/lang/String;") { vm, args in
            var data = Data()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            let flags = Int(vm.int(args, 1))
            var text = data.base64EncodedString()
            if flags & 8 != 0 {
                text = text.replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            }
            if flags & 1 != 0 {
                while text.hasSuffix("=") { text.removeLast() }
            }
            // Android's default wraps lines at 76 characters; NO_WRAP (2) and CRLF (4) say not to.
            if flags & 6 == 0, text.count > 76 {
                var wrapped: [String] = []
                var start = text.startIndex
                while start < text.endIndex {
                    let end = text.index(start, offsetBy: 76, limitedBy: text.endIndex) ?? text.endIndex
                    wrapped.append(String(text[start..<end]))
                    start = end
                }
                text = wrapped.joined(separator: "\n")
            }
            return .object(vm.stringHandle(text))
        }
        // javax.crypto.spec.OAEPParameterSpec: the padding a digest is signed with.
        register("javax.crypto.spec.OAEPParameterSpec.<init>(Ljava/lang/String;Ljava/lang/String;Ljava/security/spec/AlgorithmParameterSpec;Ljavax/crypto/spec/PSource;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("OAEPParameterSpec.<init>") }
            vm.foreign[vm.handle(args, 0)] = NSNull()
            return .void
        }
        register("java.lang.Character.valueOf(C)Ljava/lang/Character;") { vm, args in
            .object(vm.allocateForeign("java.lang.Character", NativeBox(vm.handle(args, 0))))
        }
        register("java.lang.Character.charValue()C") { vm, args in
            .int(Int32(bitPattern: vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0))
        }
        for descriptor in ["()V", "(I)V"] {
            register("kotlin.collections.ArrayDeque.<init>\(descriptor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ArrayDeque.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeList()
                return .void
            }
        }
        register("java.util.concurrent.CopyOnWriteArrayList.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CopyOnWriteArrayList.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeList()
            return .void
        }
        register("java.util.concurrent.CopyOnWriteArrayList.<init>(Ljava/util/Collection;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CopyOnWriteArrayList.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeList(vm.elements(of: vm.handle(args, 1)) ?? [])
            return .void
        }
        register("java.util.concurrent.CopyOnWriteArraySet.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CopyOnWriteArraySet.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeList()
            return .void
        }
        register("java.util.concurrent.CopyOnWriteArraySet.<init>(Ljava/util/Collection;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CopyOnWriteArraySet.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeList(vm.elements(of: vm.handle(args, 1)) ?? [])
            return .void
        }
        for name in ["addFirst", "addLast"] {
            register("kotlin.collections.ArrayDeque.\(name)(Ljava/lang/Object;)V") { vm, args in
                let list = try vm.list(args, 0, "ArrayDeque.\(name)")
                if name == "addFirst" {
                    list.items.insert(vm.handle(args, 1), at: 0)
                } else {
                    list.items.append(vm.handle(args, 1))
                }
                return .void
            }
        }
        for name in ["removeFirst", "removeLast", "removeFirstOrNull", "removeLastOrNull"] {
            register("kotlin.collections.ArrayDeque.\(name)()Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "ArrayDeque.\(name)")
                if name.hasPrefix("removeFirst") {
                    guard !list.items.isEmpty else { return .object(0) }
                    return .object(list.items.removeFirst())
                }
                return .object(list.items.popLast() ?? 0)
            }
        }
        for name in ["first", "last"] {
            register("kotlin.collections.ArrayDeque.\(name)()Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "ArrayDeque.\(name)")
                guard let item = name == "first" ? list.items.first : list.items.last else {
                    throw InterpreterError.javaException("NoSuchElementException: ArrayDeque is empty.")
                }
                return .object(item)
            }
            register("kotlin.collections.ArrayDeque.\(name)OrNull()Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "ArrayDeque.\(name)OrNull")
                return .object((name == "first" ? list.items.first : list.items.last) ?? 0)
            }
        }
        register("kotlin.collections.MapsKt.linkedMapOf([Lkotlin/Pair;)Ljava/util/LinkedHashMap;") { vm, args in
            let map = NativeMap()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                for item in array.words {
                    if let pair = vm.payload(at: item, as: NativePair.self) {
                        map.entries[vm.string(at: pair.first) ?? ""] = pair.second
                    }
                }
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", map))
        }
        register("kotlin.collections.MapsKt.linkedMapOf()Ljava/util/LinkedHashMap;") { vm, _ in
            .object(vm.allocateForeign("java.util.LinkedHashMap", NativeMap()))
        }
        // kotlin.Triple and the digest an extension signs a request with.
        register("kotlin.Triple.<init>(Ljava/lang/Object;Ljava/lang/Object;Ljava/lang/Object;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Triple.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeTriple(vm.handle(args, 1), vm.handle(args, 2), vm.handle(args, 3))
            return .void
        }
        for (name, property) in [("First", "first"), ("Second", "second"), ("Third", "third")] {
            register("kotlin.Triple.get\(name)()Ljava/lang/Object;") { vm, args in
                guard let triple = vm.payload(at: vm.handle(args, 0), as: NativeTriple.self) else { return .object(0) }
                switch property {
                case "first": return .object(triple.first)
                case "second": return .object(triple.second)
                default: return .object(triple.third)
                }
            }
        }
        register("kotlin.Triple.component1()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTriple.self)?.first ?? 0)
        }
        register("kotlin.Triple.component2()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTriple.self)?.second ?? 0)
        }
        register("kotlin.Triple.component3()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTriple.self)?.third ?? 0)
        }
        register("kotlin.Triple.equals(Ljava/lang/Object;)Z") { vm, args in
            guard let left = vm.payload(at: vm.handle(args, 0), as: NativeTriple.self),
                  let right = vm.payload(at: vm.handle(args, 1), as: NativeTriple.self) else {
                return .int(0)
            }
            let same = vm.sameInstance(left.first, right.first)
                && vm.sameInstance(left.second, right.second)
                && vm.sameInstance(left.third, right.third)
            return .int(same ? 1 : 0)
        }
        register("kotlin.Triple.hashCode()I") { vm, args in
            guard let triple = vm.payload(at: vm.handle(args, 0), as: NativeTriple.self) else {
                throw InterpreterError.malformed("Triple.hashCode")
            }
            let first = 31 &* vm.valueHash(triple.first) &+ vm.valueHash(triple.second)
            return .int(31 &* first &+ vm.valueHash(triple.third))
        }
        register("java.security.MessageDigest.getInstance(Ljava/lang/String;)Ljava/security/MessageDigest;") { vm, args in
            .object(vm.allocateForeign("java.security.MessageDigest", NativeDigest(vm.text(args, 0))))
        }
        register("java.security.MessageDigest.update([B)V") { vm, args in
            guard let digest = vm.payload(at: vm.handle(args, 0), as: NativeDigest.self) else { return .void }
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                digest.data.append(contentsOf: array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            return .void
        }
        register("java.security.MessageDigest.update([BII)V") { vm, args in
            guard let digest = vm.payload(at: vm.handle(args, 0), as: NativeDigest.self) else { return .void }
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                let offset = max(Int(vm.int(args, 2)), 0)
                let count = max(Int(vm.int(args, 3)), 0)
                let slice = array.words.dropFirst(offset).prefix(count)
                digest.data.append(contentsOf: slice.map { UInt8(truncatingIfNeeded: $0) })
            }
            return .void
        }
        register("java.security.MessageDigest.reset()V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDigest.self)?.data = Data()
            return .void
        }
        for descriptor in ["()[B", "([B)[B"] {
            register("java.security.MessageDigest.digest\(descriptor)") { vm, args in
                guard let digest = vm.payload(at: vm.handle(args, 0), as: NativeDigest.self) else { return .object(0) }
                if descriptor.hasPrefix("([B"), case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    digest.data.append(contentsOf: array.words.map { UInt8(truncatingIfNeeded: $0) })
                }
                let bytes = digest.value
                digest.data = Data()
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: bytes.map { UInt32($0) }))))
            }
        }
        register("kotlin.collections.ArraysKt.getOrNull([Ljava/lang/Object;I)Ljava/lang/Object;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .object(0) }
            let index = Int(vm.int(args, 1))
            return .object(array.words.indices.contains(index) ? array.words[index] : 0)
        }
        register("kotlin.collections.MapsKt.toSortedMap(Ljava/util/Map;)Ljava/util/SortedMap;") { vm, args in
            let map = try vm.map(args, 0, "toSortedMap")
            let copy = NativeMap()
            copy.entries = map.entries
            return .object(vm.allocateForeign("java.util.TreeMap", copy))
        }
        register("kotlin.collections.MapsKt.toSortedMap(Ljava/util/Map;Ljava/util/Comparator;)Ljava/util/SortedMap;") { vm, args in
            let map = try vm.map(args, 0, "toSortedMap")
            let copy = NativeMap()
            copy.entries = map.entries
            return .object(vm.allocateForeign("java.util.TreeMap", copy))
        }
        register("kotlin.collections.MapsKt.toMutableMap(Ljava/util/Map;)Ljava/util/Map;") { vm, args in
            let map = try vm.map(args, 0, "toMutableMap")
            let copy = NativeMap()
            copy.entries = map.entries
            return .object(vm.allocateForeign("java.util.LinkedHashMap", copy))
        }
        register("kotlin.collections.CollectionsKt.createListBuilder(I)Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([], className: "kotlin.collections.ListBuilder"))
        }
        register("kotlin.collections.CollectionsKt.createListBuilder()Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([], className: "kotlin.collections.ListBuilder"))
        }
        register("kotlin.collections.CollectionsKt.build(Ljava/util/List;)Ljava/util/List;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.collections.CollectionsKt.buildList(Ljava/util/List;)Ljava/util/List;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.collections.CollectionsKt.createSetBuilder(I)Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([], className: "kotlin.collections.SetBuilder"))
        }
        register("kotlin.collections.CollectionsKt.createSetBuilder()Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([], className: "kotlin.collections.SetBuilder"))
        }
        register("kotlin.collections.CollectionsKt.buildSet(Ljava/util/List;)Ljava/util/Set;") { vm, args in
            .object(vm.handle(args, 0))
        }
        // The set builder the compiler makes for `buildSet { }`, under the name the JVM gives
        // it: a set whose items are added through the collection helpers.
        register("kotlin.collections.SetsKt.createSetBuilder()Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle([], className: "kotlin.collections.SetBuilder"))
        }
        register("kotlin.collections.SetsKt.createSetBuilder(I)Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle([], className: "kotlin.collections.SetBuilder"))
        }
        register("kotlin.collections.SetsKt.build(Ljava/util/Set;)Ljava/util/Set;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.collections.CollectionsKt.createMapBuilder(I)Ljava/util/Map;") { vm, _ in
            .object(vm.allocateForeign("kotlin.collections.MapBuilder", NativeMap()))
        }
        register("kotlin.collections.CollectionsKt.createMapBuilder()Ljava/util/Map;") { vm, _ in
            .object(vm.allocateForeign("kotlin.collections.MapBuilder", NativeMap()))
        }
        register("kotlin.collections.CollectionsKt.buildMap(Ljava/util/Map;)Ljava/util/Map;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.collections.CollectionsKt.addAll(Ljava/util/Collection;Ljava/lang/Iterable;)Z") { vm, args in
            let target = try vm.list(args, 0, "addAll")
            let source = try vm.list(args, 1, "addAll")
            var added = false
            for item in source.items where !target.items.contains(item) {
                target.items.append(item)
                added = true
            }
            return .int(added ? 1 : 0)
        }
        register("kotlin.collections.CollectionsKt.addAll(Ljava/util/Collection;[Ljava/lang/Object;)Z") { vm, args in
            let target = try vm.list(args, 0, "addAll")
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for item in array.words where !target.items.contains(item) {
                    target.items.append(item)
                }
            }
            return .int(1)
        }
        register("java.lang.Character.isDigit(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(scalar.value >= 48 && scalar.value <= 57 ? 1 : 0)
        }
        register("java.lang.Character.isDigit(I)Z") { vm, args in
            return .int(CharacterSet.decimalDigits.contains(Unicode.Scalar(vm.handle(args, 0)) ?? " ") ? 1 : 0)
        }
        register("java.lang.Character.isLetter(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.letters.contains(scalar) ? 1 : 0)
        }
        register("java.lang.Character.isLetterOrDigit(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.alphanumerics.contains(scalar) ? 1 : 0)
        }
        register("java.lang.Character.isWhitespace(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.whitespacesAndNewlines.contains(scalar) ? 1 : 0)
        }
        register("java.lang.Character.isLowerCase(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let text = String(scalar)
            return .int(!text.isEmpty && text == text.lowercased() && text != text.uppercased() ? 1 : 0)
        }
        register("java.lang.Character.isUpperCase(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let text = String(scalar)
            return .int(!text.isEmpty && text == text.uppercased() && text != text.lowercased() ? 1 : 0)
        }
        register("java.lang.Character.isHighSurrogate(C)Z") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            return .int(value >= 0xD800 && value <= 0xDBFF ? 1 : 0)
        }
        register("java.lang.Character.isLowSurrogate(C)Z") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            return .int(value >= 0xDC00 && value <= 0xDFFF ? 1 : 0)
        }
        register("java.lang.Character.isSpaceChar(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.whitespacesAndNewlines.contains(scalar) ? 1 : 0)
        }
        register("java.lang.Character.toLowerCase(C)C") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let lowered = String(scalar).lowercased().unicodeScalars.first ?? scalar
            return .int(Int32(lowered.value))
        }
        register("java.lang.Character.toUpperCase(C)C") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let raised = String(scalar).uppercased().unicodeScalars.first ?? scalar
            return .int(Int32(raised.value))
        }
        register("java.lang.Character.toString(C)Ljava/lang/String;") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .object(vm.stringHandle(String(scalar)))
        }
        register("kotlin.collections.MapsKt.plus(Ljava/util/Map;Ljava/util/Map;)Ljava/util/Map;") { vm, args in
            let left = try vm.map(args, 0, "plus")
            let right = try vm.map(args, 2, "plus")
            let merged = NativeMap()
            merged.entries = left.entries.merging(right.entries) { _, new in new }
            return .object(vm.allocateForeign("java.util.HashMap", merged))
        }
        register("kotlin.collections.MapsKt.getValue(Ljava/util/Map;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            let map = try vm.map(args, 0, "getValue")
            if let value = map.entries[vm.text(args, 1)] { return .object(value) }
            throw InterpreterError.javaException("NoSuchElementException: Key \(vm.text(args, 1)) is missing in the map.")
        }
        register("kotlin.collections.MapsKt.containsKey(Ljava/util/Map;Ljava/lang/Object;)Z") { vm, args in
            let map = try vm.map(args, 0, "containsKey")
            return .int(map.entries[vm.text(args, 1)] != nil ? 1 : 0)
        }
        // The rate limit's queue and lock
        register("java.util.ArrayDeque.<init>(I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ArrayDeque.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeList()
            return .void
        }
        register("java.util.ArrayDeque.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ArrayDeque.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeList()
            return .void
        }
        register("java.util.ArrayDeque.addLast(Ljava/lang/Object;)V") { vm, args in
            let list = try vm.list(args, 0, "ArrayDeque.addLast")
            list.items.append(vm.handle(args, 1))
            return .void
        }
        register("java.util.ArrayDeque.addFirst(Ljava/lang/Object;)V") { vm, args in
            let list = try vm.list(args, 0, "ArrayDeque.addFirst")
            list.items.insert(vm.handle(args, 1), at: 0)
            return .void
        }
        register("java.util.ArrayDeque.removeFirst()Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "ArrayDeque.removeFirst")
            guard !list.items.isEmpty else {
                throw InterpreterError.javaException("NoSuchElementException")
            }
            return .object(list.items.removeFirst())
        }
        register("java.util.ArrayDeque.peekFirst()Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "ArrayDeque.peekFirst")
            return .object(list.items.first ?? 0)
        }
        register("java.util.ArrayDeque.size()I") { vm, args in
            .int(Int32(try vm.list(args, 0, "ArrayDeque.size").items.count))
        }
        register("java.util.ArrayDeque.isEmpty()Z") { vm, args in
            .int(try vm.list(args, 0, "ArrayDeque.isEmpty").items.isEmpty ? 1 : 0)
        }

        register("java.util.concurrent.locks.ReentrantLock.<init>(Z)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ReentrantLock.<init>") }
            vm.foreign[vm.handle(args, 0)] = NSNull()
            return .void
        }
        register("java.util.concurrent.locks.ReentrantLock.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ReentrantLock.<init>") }
            vm.foreign[vm.handle(args, 0)] = NSNull()
            return .void
        }
        register("java.util.concurrent.locks.ReentrantLock.lock()V") { _, _ in .void }
        register("java.util.concurrent.locks.ReentrantLock.lockInterruptibly()V") { _, _ in .void }
        register("java.util.concurrent.locks.ReentrantLock.unlock()V") { _, _ in .void }
        register("java.util.concurrent.locks.ReentrantLock.newCondition()Ljava/util/concurrent/locks/Condition;") { vm, args in
            .object(vm.allocateForeign("java.util.concurrent.locks.Condition", NSNull()))
        }
        register("java.util.concurrent.locks.Condition.awaitNanos(J)J") { _, _ in .long(0) }
        register("java.util.concurrent.locks.Condition.await()V") { _, _ in .void }
        register("java.util.concurrent.locks.Condition.signal()V") { _, _ in .void }
        register("java.util.concurrent.locks.Condition.signalAll()V") { _, _ in .void }

        // A read-write lock: one call runs at a time here, so its read and write sides both
        // hand out a lock that simply lets the caller in.
        for constructor in [
            "java.util.concurrent.locks.ReentrantReadWriteLock.<init>()V",
            "java.util.concurrent.locks.ReentrantReadWriteLock.<init>(Z)V",
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else {
                    throw InterpreterError.nullReference("ReentrantReadWriteLock.<init>")
                }
                vm.foreign[vm.handle(args, 0)] = NSNull()
                return .void
            }
        }
        for lockType in [
            "Ljava/util/concurrent/locks/Lock;",
            "Ljava/util/concurrent/locks/ReentrantReadWriteLock$ReadLock;",
            "Ljava/util/concurrent/locks/ReentrantReadWriteLock$WriteLock;",
        ] {
            register("java.util.concurrent.locks.ReentrantReadWriteLock.readLock()\(lockType)") { vm, _ in
                .object(vm.allocateForeign(
                    "java.util.concurrent.locks.ReentrantReadWriteLock$ReadLock",
                    NSNull()
                ))
            }
            register("java.util.concurrent.locks.ReentrantReadWriteLock.writeLock()\(lockType)") { vm, _ in
                .object(vm.allocateForeign(
                    "java.util.concurrent.locks.ReentrantReadWriteLock$WriteLock",
                    NSNull()
                ))
            }
        }
        for side in ["ReadLock", "WriteLock"] {
            let owner = "java.util.concurrent.locks.ReentrantReadWriteLock$\(side)"
            register("\(owner).lock()V") { _, _ in .void }
            register("\(owner).unlock()V") { _, _ in .void }
            register("\(owner).lockInterruptibly()V") { _, _ in .void }
            register("\(owner).tryLock()Z") { _, _ in .int(1) }
            register("\(owner).tryLock(JLjava/util/concurrent/TimeUnit;)Z") { _, _ in .int(1) }
            register("\(owner).newCondition()Ljava/util/concurrent/locks/Condition;") { vm, _ in
                .object(vm.allocateForeign("java.util.concurrent.locks.Condition", NSNull()))
            }
        }

        // kotlin.comparisons
        register("kotlin.comparisons.ComparisonsKt.compareValues(Ljava/lang/Comparable;Ljava/lang/Comparable;)I") { vm, args in
            .int(vm.compareValues(vm.handle(args, 0), vm.handle(args, 1)))
        }
        register("kotlin.comparisons.ComparisonsKt.maxOf(Ljava/lang/Comparable;Ljava/lang/Comparable;)Ljava/lang/Comparable;") { vm, args in
            let left = vm.handle(args, 0)
            let right = vm.handle(args, 1)
            return .object(vm.compareValues(left, right) >= 0 ? left : right)
        }
        register("kotlin.comparisons.ComparisonsKt.maxOf(Ljava/lang/Comparable;Ljava/lang/Comparable;Ljava/lang/Comparable;)Ljava/lang/Comparable;") { vm, args in
            var best = vm.handle(args, 0)
            for index in 1..<3 {
                let candidate = vm.handle(args, index)
                if vm.compareValues(candidate, best) > 0 { best = candidate }
            }
            return .object(best)
        }
        register("kotlin.comparisons.ComparisonsKt.minOf(Ljava/lang/Comparable;Ljava/lang/Comparable;)Ljava/lang/Comparable;") { vm, args in
            let left = vm.handle(args, 0)
            let right = vm.handle(args, 1)
            return .object(vm.compareValues(left, right) <= 0 ? left : right)
        }
        register("kotlin.comparisons.ComparisonsKt.minOf(Ljava/lang/Comparable;Ljava/lang/Comparable;Ljava/lang/Comparable;)Ljava/lang/Comparable;") { vm, args in
            var best = vm.handle(args, 0)
            for index in 1..<3 {
                let candidate = vm.handle(args, index)
                if vm.compareValues(candidate, best) < 0 { best = candidate }
            }
            return .object(best)
        }

        // android.webkit.CookieManager: the same jar the HTTP client and the
        // browser view share, so a cookie set or solved anywhere is seen everywhere.
        register("android.webkit.CookieManager.getInstance()Landroid/webkit/CookieManager;") { vm, _ in
            .object(vm.allocateForeign("android.webkit.CookieManager", NSNull()))
        }
        register("android.webkit.CookieManager.setCookie(Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            let address = vm.text(args, 1)
            let header = vm.text(args, 2)
            guard let url = URL(string: address) else { return .void }
            if let cookie = WebCookieStore.parse(setCookie: header, for: url) {
                WebCookieStore.shared.store(cookie)
            }
            return .void
        }
        register("android.webkit.CookieManager.getCookie(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let url = URL(string: vm.text(args, 1)),
                  let header = WebCookieStore.shared.header(for: url)
            else { return .object(0) }
            return .object(vm.stringHandle(header))
        }
        register("android.webkit.CookieManager.removeAllCookies(Landroid/webkit/ValueCallback;)V") { vm, args in
            WebCookieStore.shared.clear()
            let callback = vm.handle(args, 1)
            if callback != 0 {
                _ = try? vm.call(
                    method: "onReceiveValue",
                    descriptor: "(Ljava/lang/Object;)V",
                    on: callback,
                    arguments: [.int(1)]
                )
            }
            return .void
        }
        register("android.webkit.CookieManager.flush()V") { _, _ in .void }
        register("android.webkit.CookieManager.setAcceptCookie(Z)V") { _, _ in .void }
        register("android.webkit.CookieManager.setAcceptThirdPartyCookies(Landroid/webkit/WebView;Z)V") { _, _ in .void }

        // Android's application context and the injector an extension reaches it through
        register("uy.kohesive.injekt.InjektKt.getInjekt()Luy/kohesive/injekt/api/InjektScope;") { vm, _ in
            .object(vm.allocateForeign("uy.kohesive.injekt.api.InjektScope", NSNull()))
        }
        register("uy.kohesive.injekt.api.FullTypeReference.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("FullTypeReference.<init>") }
            // What the reference asks for shows in the name of the class that
            // made it: the shared Json parser, or the app's own context.
            let className: String
            if case .instance(let instance)? = vm.object(at: vm.handle(args, 0)) {
                className = instance.className
            } else {
                className = ""
            }
            vm.foreign[vm.handle(args, 0)] = NativeInjektReference(className)
            return .void
        }
        register("uy.kohesive.injekt.api.FullTypeReference.getType()Ljava/lang/reflect/Type;") { vm, args in
            let name = vm.payload(at: vm.handle(args, 0), as: NativeInjektReference.self)?.name ?? ""
            return .object(vm.allocateForeign("java.lang.reflect.Type", NativeInjektReference(name)))
        }
        for owner in ["uy.kohesive.injekt.api.InjektScope", "uy.kohesive.injekt.api.InjektFactory"] {
            register("\(owner).getInstance(Ljava/lang/reflect/Type;)Ljava/lang/Object;") { vm, args in
                let name = vm.payload(at: vm.handle(args, 1), as: NativeInjektReference.self)?.name.lowercased() ?? ""
                if name.contains("json") {
                    return .object(vm.allocateForeign("kotlinx.serialization.json.Json", NativeJsonBuilder()))
                }
                return .object(vm.allocateForeign("android.app.Application", NativePreferences()))
            }
        }
        register("android.content.Context.getSharedPreferences(Ljava/lang/String;I)Landroid/content/SharedPreferences;") { vm, args in
            if let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self) {
                return .object(vm.allocateForeign("android.content.SharedPreferences", preferences))
            }
            return .object(vm.allocateForeign("android.content.SharedPreferences", NativePreferences()))
        }
        register("android.content.SharedPreferences.getBoolean(Ljava/lang/String;Z)Z") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            return .int(preferences?.booleans[vm.text(args, 1)] ?? (vm.int(args, 2) != 0) ? 1 : 0)
        }
        register("android.content.SharedPreferences.getString(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            if let value = preferences?.strings[vm.text(args, 1)] { return .object(vm.stringHandle(value)) }
            return .object(vm.handle(args, 2))
        }
        register("android.content.SharedPreferences.getInt(Ljava/lang/String;I)I") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            return .int(preferences?.integers[vm.text(args, 1)] ?? vm.int(args, 2))
        }
        register("android.content.SharedPreferences.getLong(Ljava/lang/String;J)J") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            return .long(preferences?.longs[vm.text(args, 1)] ?? vm.long(args, 2))
        }
        register("android.content.SharedPreferences.getStringSet(Ljava/lang/String;Ljava/util/Set;)Ljava/util/Set;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            if let value = preferences?.stringSets[vm.text(args, 1)] {
                return .object(vm.listHandle(value.map { vm.stringHandle($0) }, className: "java.util.LinkedHashSet"))
            }
            return .object(vm.handle(args, 2))
        }
        register("android.content.SharedPreferences.contains(Ljava/lang/String;)Z") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            let key = vm.text(args, 1)
            let found = preferences?.strings[key] != nil || preferences?.booleans[key] != nil
                || preferences?.integers[key] != nil || preferences?.longs[key] != nil
                || preferences?.stringSets[key] != nil
            return .int(found ? 1 : 0)
        }
        register("android.content.SharedPreferences$Editor.putStringSet(Ljava/lang/String;Ljava/util/Set;)Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            preferences?.stringSets[vm.text(args, 1)] = (vm.elements(of: vm.handle(args, 2)) ?? []).compactMap { vm.string(at: $0) }
            return .object(vm.handle(args, 0))
        }
        register("android.content.SharedPreferences$Editor.putLong(Ljava/lang/String;J)Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            preferences?.longs[vm.text(args, 1)] = vm.long(args, 2)
            return .object(vm.handle(args, 0))
        }
        register("android.content.SharedPreferences$Editor.clear()Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            preferences?.strings = [:]
            preferences?.booleans = [:]
            preferences?.integers = [:]
            preferences?.longs = [:]
            preferences?.stringSets = [:]
            return .object(vm.handle(args, 0))
        }
        register("android.util.LruCache.<init>(I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("LruCache.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMap()
            return .void
        }
        for (name, descriptor) in [
            ("get", "(Ljava/lang/Object;)Ljava/lang/Object;"),
            ("put", "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;"),
            ("remove", "(Ljava/lang/Object;)Ljava/lang/Object;"),
        ] {
            register("android.util.LruCache.\(name)\(descriptor)") { vm, args in
                let cache = try vm.map(args, 0, "LruCache.\(name)")
                let key = vm.text(args, 1)
                if name == "put" {
                    let previous = cache.entries[key] ?? 0
                    cache.entries[key] = vm.handle(args, 2)
                    return .object(previous)
                }
                if name == "remove" {
                    return .object(cache.entries.removeValue(forKey: key) ?? 0)
                }
                return .object(cache.entries[key] ?? 0)
            }
        }
        register("android.util.LruCache.size()I") { vm, args in
            .int(Int32(try vm.map(args, 0, "LruCache.size").entries.count))
        }
        register("android.util.LruCache.clear()V") { vm, args in
            try vm.map(args, 0, "LruCache.clear").entries.removeAll()
            return .void
        }
        register("android.util.LruCache.evictAll()V") { vm, args in
            try vm.map(args, 0, "LruCache.evictAll").entries.removeAll()
            return .void
        }
        register("android.util.LruCache.snapshot()Ljava/util/Map;") { vm, args in
            let map = try vm.map(args, 0, "LruCache.snapshot")
            let copy = NativeMap()
            copy.entries = map.entries
            return .object(vm.allocateForeign("java.util.LinkedHashMap", copy))
        }
        register("android.content.SharedPreferences.edit()Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self) ?? NativePreferences()
            return .object(vm.allocateForeign("android.content.SharedPreferences$Editor", preferences))
        }
        register("android.content.SharedPreferences$Editor.putBoolean(Ljava/lang/String;Z)Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            preferences?.booleans[vm.text(args, 1)] = vm.int(args, 2) != 0
            return .object(vm.handle(args, 0))
        }
        register("android.content.SharedPreferences$Editor.putString(Ljava/lang/String;Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            preferences?.strings[vm.text(args, 1)] = vm.string(at: vm.handle(args, 2))
            return .object(vm.handle(args, 0))
        }
        register("android.content.SharedPreferences$Editor.putInt(Ljava/lang/String;I)Landroid/content/SharedPreferences$Editor;") { vm, args in
            let preferences = vm.payload(at: vm.handle(args, 0), as: NativePreferences.self)
            preferences?.integers[vm.text(args, 1)] = vm.int(args, 2)
            return .object(vm.handle(args, 0))
        }
        register("android.content.SharedPreferences$Editor.apply()V") { _, _ in .void }
        register("android.content.SharedPreferences$Editor.commit()Z") { _, _ in .int(1) }
        register("android.content.SharedPreferences$Editor.remove(Ljava/lang/String;)Landroid/content/SharedPreferences$Editor;") { vm, args in
            .object(vm.handle(args, 0))
        }

        // java.net.URI
        register("java.net.URI.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("URI.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeURI(vm.text(args, 1))
            return .void
        }
        register("java.net.URI.getPath()Ljava/lang/String;") { vm, args in
            guard let uri = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            return .object(vm.stringHandle(uri.path))
        }
        register("java.net.URI.getQuery()Ljava/lang/String;") { vm, args in
            guard let uri = vm.payload(at: vm.handle(args, 0), as: NativeURI.self),
                  let query = uri.query
            else { return .object(0) }
            return .object(vm.stringHandle(query))
        }
        register("java.net.URI.getFragment()Ljava/lang/String;") { vm, args in
            guard let uri = vm.payload(at: vm.handle(args, 0), as: NativeURI.self),
                  let fragment = uri.fragment
            else { return .object(0) }
            return .object(vm.stringHandle(fragment))
        }
        register("java.net.URI.toString()Ljava/lang/String;") { vm, args in
            guard let uri = vm.payload(at: vm.handle(args, 0), as: NativeURI.self) else { return .object(0) }
            return .object(vm.stringHandle(uri.text))
        }

        // Boxing, as suspend functions box their state
        register("kotlin.coroutines.jvm.internal.Boxing.boxBoolean(Z)Ljava/lang/Boolean;") { vm, args in
            .object(vm.allocateForeign("java.lang.Boolean", NativeBox(vm.int(args, 0) != 0 ? 1 : 0)))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxInt(I)Ljava/lang/Integer;") { vm, args in
            .object(vm.allocateForeign("java.lang.Integer", NativeBox(UInt32(bitPattern: vm.int(args, 0)))))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxLong(J)Ljava/lang/Long;") { vm, args in
            .object(vm.allocateForeign("java.lang.Long", NativeBox(UInt32(truncatingIfNeeded: vm.long(args, 0)))))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxFloat(F)Ljava/lang/Float;") { vm, args in
            .object(vm.allocateForeign("java.lang.Float", NativeBox(vm.handle(args, 0))))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxChar(C)Ljava/lang/Character;") { vm, args in
            .object(vm.allocateForeign("java.lang.Character", NativeBox(vm.handle(args, 0))))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxByte(B)Ljava/lang/Byte;") { vm, args in
            .object(vm.allocateForeign("java.lang.Byte", NativeBox(vm.handle(args, 0))))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxShort(S)Ljava/lang/Short;") { vm, args in
            .object(vm.allocateForeign("java.lang.Short", NativeBox(vm.handle(args, 0))))
        }

        // kotlin.time
        register("android.os.SystemClock.elapsedRealtime()J") { _, _ in            .long(Int64(ProcessInfo.processInfo.systemUptime * 1000))
        }
        register("android.os.SystemClock.uptimeMillis()J") { _, _ in
            .long(Int64(ProcessInfo.processInfo.systemUptime * 1000))
        }
        register("kotlin.text.CharsKt.isWhitespace(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.whitespacesAndNewlines.contains(scalar) ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isDigit(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(scalar.value >= 48 && scalar.value <= 57 ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isLetter(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.letters.contains(scalar) ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isLetterOrDigit(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(CharacterSet.alphanumerics.contains(scalar) ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isUpperCase(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let text = String(scalar)
            return .int(!text.isEmpty && text == text.uppercased() && text != text.lowercased() ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isLowerCase(C)Z") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let text = String(scalar)
            return .int(!text.isEmpty && text == text.lowercased() && text != text.uppercased() ? 1 : 0)
        }
        register("kotlin.text.CharsKt.digitToInt(C)I") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .int(Int32(String(scalar)) ?? 0)
        }
        register("kotlin.text.CharsKt.uppercaseChar(C)C") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let raised = String(scalar).uppercased().unicodeScalars.first ?? scalar
            return .int(Int32(raised.value))
        }
        register("kotlin.text.CharsKt.lowercaseChar(C)C") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            let lowered = String(scalar).lowercased().unicodeScalars.first ?? scalar
            return .int(Int32(lowered.value))
        }
        register("kotlin.text.CharsKt.titlecase(C)Ljava/lang/String;") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .object(vm.stringHandle(String(scalar).uppercased()))
        }
        register("kotlin.text.CharsKt.titlecase(CLjava/util/Locale;)Ljava/lang/String;") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .object(vm.stringHandle(String(scalar).uppercased()))
        }
        register("kotlin.text.CharsKt.uppercase(CLjava/util/Locale;)Ljava/lang/String;") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .object(vm.stringHandle(String(scalar).uppercased()))
        }
        register("kotlin.text.CharsKt.lowercase(CLjava/util/Locale;)Ljava/lang/String;") { vm, args in
            let scalar = Unicode.Scalar(vm.handle(args, 0)) ?? " "
            return .object(vm.stringHandle(String(scalar).lowercased()))
        }
        register("kotlin.collections.CollectionsKt.sorted(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "sorted")
            let sorted = list.items.sorted { vm.compareValues($0, $1) < 0 }
            return .object(vm.listHandle(sorted))
        }
        register("kotlin.collections.CollectionsKt.sortedDescending(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "sortedDescending")
            let sorted = list.items.sorted { vm.compareValues($0, $1) > 0 }
            return .object(vm.listHandle(sorted))
        }
        register("kotlin.collections.CollectionsKt.sortedWith(Ljava/lang/Iterable;Ljava/util/Comparator;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "sortedWith")
            let comparator = vm.handle(args, 1)
            let sorted = try vm.sorted(list.items) { left, right in
                try vm.compareWith(comparator, left, right)
            }
            return .object(vm.listHandle(sorted))
        }
        register("kotlin.collections.CollectionsKt.reversed(Ljava/lang/Iterable;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "reversed")
            return .object(vm.listHandle(Array(list.items.reversed())))
        }
        register("kotlin.collections.CollectionsKt.asReversed(Ljava/util/List;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "asReversed")
            return .object(vm.listHandle(Array(list.items.reversed())))
        }
        // Sequences: the lazy lists chains of operations walk item by item.
        register("kotlin.collections.CollectionsKt.asSequence(Ljava/lang/Iterable;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "asSequence")
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.map(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function1;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.map")
            let function = vm.handle(args, 1)
            var mapped: [UInt32] = []
            for item in items {
                let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(item)])
                mapped.append(vm.runtimeHandle(outcome.value))
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(mapped)))
        }
        register("kotlin.sequences.SequencesKt.mapNotNull(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function1;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.mapNotNull")
            let function = vm.handle(args, 1)
            var mapped: [UInt32] = []
            for item in items {
                let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(item)])
                let handle = vm.runtimeHandle(outcome.value)
                if handle != 0 { mapped.append(handle) }
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(mapped)))
        }
        register("kotlin.sequences.SequencesKt.mapIndexed(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function2;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.mapIndexed")
            let function = vm.handle(args, 1)
            var mapped: [UInt32] = []
            for (index, item) in items.enumerated() {
                let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(vm.boxedInt(Int32(index))), .object(item)])
                mapped.append(vm.runtimeHandle(outcome.value))
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(mapped)))
        }
        register("kotlin.sequences.SequencesKt.filterIndexed(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function2;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.filterIndexed")
            let function = vm.handle(args, 1)
            var kept: [UInt32] = []
            for (index, item) in items.enumerated() {
                let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(vm.boxedInt(Int32(index))), .object(item)])
                if vm.boolOf(vm.runtimeHandle(outcome.value)) { kept.append(item) }
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(kept)))
        }
        register("kotlin.sequences.SequencesKt.forEachIndexed(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function2;)V") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.forEachIndexed")
            let function = vm.handle(args, 1)
            for (index, item) in items.enumerated() {
                _ = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(vm.boxedInt(Int32(index))), .object(item)])
            }
            return .void
        }
        register("kotlin.sequences.SequencesKt.filter(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function1;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.filter")
            let function = vm.handle(args, 1)
            var kept: [UInt32] = []
            for item in items {
                let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(item)])
                if vm.boolOf(vm.runtimeHandle(outcome.value)) { kept.append(item) }
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(kept)))
        }
        register("kotlin.sequences.SequencesKt.filterNot(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function1;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.filterNot")
            let function = vm.handle(args, 1)
            var kept: [UInt32] = []
            for item in items {
                let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(item)])
                if !vm.boolOf(vm.runtimeHandle(outcome.value)) { kept.append(item) }
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(kept)))
        }
        register("kotlin.sequences.SequencesKt.take(Lkotlin/sequences/Sequence;I)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.take")
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(Array(items.prefix(count)))))
        }
        register("kotlin.sequences.SequencesKt.drop(Lkotlin/sequences/Sequence;I)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.drop")
            let count = Swift.max(Int(vm.int(args, 1)), 0)
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(Array(items.dropFirst(count)))))
        }
        register("kotlin.sequences.SequencesKt.distinct(Lkotlin/sequences/Sequence;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.distinct")
            var seen = Set<String>()
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items.filter { seen.insert(vm.string(at: $0) ?? "#\($0)").inserted })))
        }
        register("kotlin.sequences.SequencesKt.toList(Lkotlin/sequences/Sequence;)Ljava/util/List;") { vm, args in
            .object(vm.listHandle(try vm.sequenceItems(args, 0, "Sequence.toList")))
        }
        register("kotlin.sequences.SequencesKt.toSet(Lkotlin/sequences/Sequence;)Ljava/util/Set;") { vm, args in
            .object(vm.listHandle(try vm.sequenceItems(args, 0, "Sequence.toSet"), className: "java.util.LinkedHashSet"))
        }
        register("kotlin.sequences.SequencesKt.sequenceOf([Ljava/lang/Object;)Lkotlin/sequences/Sequence;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                items = array.words
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.sequenceOf(Ljava/lang/Object;)Lkotlin/sequences/Sequence;") { vm, args in
            .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence([vm.handle(args, 0)])))
        }
        register("kotlin.sequences.Sequence.iterator()Ljava/util/Iterator;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.iterator")
            return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(items)))
        }
        register("kotlin.sequences.SequencesKt.elementAt(Lkotlin/sequences/Sequence;I)Ljava/lang/Object;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.elementAt")
            let index = Int(vm.int(args, 1))
            guard items.indices.contains(index) else {
                throw InterpreterError.javaException("IndexOutOfBoundsException: Sequence index \(index)")
            }
            return .object(items[index])
        }
        register("kotlin.sequences.SequencesKt.sortedWith(Lkotlin/sequences/Sequence;Ljava/util/Comparator;)Lkotlin/sequences/Sequence;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.sortedWith")
            let comparator = vm.handle(args, 1)
            let sorted = try items.sorted { left, right in
                let outcome = try vm.call(
                    method: "compare",
                    descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)I",
                    on: comparator,
                    arguments: [.object(left), .object(right)]
                )
                if case .int(let value) = outcome.value { return value < 0 }
                return false
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(sorted)))
        }
        register("kotlin.collections.CollectionsKt.withIndex(Ljava/lang/Iterable;)Ljava/lang/Iterable;") { vm, args in
            let list = try vm.list(args, 0, "withIndex")
            let indexed = list.items.enumerated().map { index, item in
                vm.allocateForeign("kotlin.collections.IndexedValue", NativeIndexedValue(Int32(index), item))
            }
            return .object(vm.listHandle(indexed))
        }
        register("kotlin.collections.IndexedValue.getIndex()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeIndexedValue.self)?.index ?? 0)
        }
        register("kotlin.collections.IndexedValue.getValue()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeIndexedValue.self)?.value ?? 0)
        }
        register("kotlin.collections.IndexedValue.component1()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeIndexedValue.self)?.index ?? 0)
        }
        register("kotlin.collections.IndexedValue.component2()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeIndexedValue.self)?.value ?? 0)
        }
        register("kotlin.sequences.SequencesKt.first(Lkotlin/sequences/Sequence;)Ljava/lang/Object;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.first")
            guard let first = items.first else {
                throw InterpreterError.javaException("NoSuchElementException: Sequence is empty.")
            }
            return .object(first)
        }
        register("kotlin.sequences.SequencesKt.firstOrNull(Lkotlin/sequences/Sequence;)Ljava/lang/Object;") { vm, args in
            .object(try vm.sequenceItems(args, 0, "Sequence.firstOrNull").first ?? 0)
        }
        register("kotlin.sequences.SequencesKt.last(Lkotlin/sequences/Sequence;)Ljava/lang/Object;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.last")
            guard let last = items.last else {
                throw InterpreterError.javaException("NoSuchElementException: Sequence is empty.")
            }
            return .object(last)
        }
        register("kotlin.sequences.SequencesKt.count(Lkotlin/sequences/Sequence;)I") { vm, args in
            .int(Int32(try vm.sequenceItems(args, 0, "Sequence.count").count))
        }
        register("kotlin.sequences.SequencesKt.any(Lkotlin/sequences/Sequence;)Z") { vm, args in
            .int(try vm.sequenceItems(args, 0, "Sequence.any").isEmpty ? 0 : 1)
        }
        register("kotlin.sequences.SequencesKt.forEach(Lkotlin/sequences/Sequence;Lkotlin/jvm/functions/Function1;)V") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.forEach")
            let function = vm.handle(args, 1)
            for item in items {
                _ = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: function, arguments: [.object(item)])
            }
            return .void
        }
        register("kotlin.sequences.SequencesKt.joinToString$default(Lkotlin/sequences/Sequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILkotlin/jvm/functions/Function1;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let items = try vm.sequenceItems(args, 0, "Sequence.joinToString")
            let separator = vm.string(at: vm.handle(args, 1)) ?? ", "
            let text = items.map { vm.string(at: $0) ?? vm.textOf($0) }.joined(separator: separator)
            return .object(vm.stringHandle(text))
        }
        register("kotlin.text.StringsKt.toFloatOrNull(Ljava/lang/String;)Ljava/lang/Float;") { vm, args in
            guard let value = Float(vm.text(args, 0).trimmingCharacters(in: .whitespaces)) else { return .object(0) }
            return .object(vm.boxedFloat(value))
        }
        register("kotlin.text.StringsKt.toDoubleOrNull(Ljava/lang/String;)Ljava/lang/Double;") { vm, args in
            guard let value = Double(vm.text(args, 0).trimmingCharacters(in: .whitespaces)) else { return .object(0) }
            return .object(vm.boxedDouble(value))
        }
        register("kotlin.text.StringsKt.toLongOrNull(Ljava/lang/String;)Ljava/lang/Long;") { vm, args in
            guard let value = Int64(vm.text(args, 0).trimmingCharacters(in: .whitespaces)) else { return .object(0) }
            return .object(vm.boxedLong(value))
        }
        register("kotlin.collections.CollectionsKt.reversed(Ljava/util/List;)Ljava/util/List;") { vm, args in
            let list = try vm.list(args, 0, "reversed")
            return .object(vm.listHandle(Array(list.items.reversed())))
        }
        register("kotlin.collections.CollectionsKt.joinToString(Ljava/lang/Iterable;Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            let list = try vm.list(args, 0, "joinToString")
            return .object(vm.stringHandle(list.items.map { vm.textOf($0) }.joined(separator: vm.text(args, 1))))
        }
        register("kotlin.comparisons.ComparatorsKt.naturalOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign("kotlin.comparisons.NaturalOrderComparator", NSNull()))
        }
        register("kotlin.comparisons.ComparatorsKt.reverseOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign("kotlin.comparisons.ReverseOrderComparator", NSNull()))
        }
        register("kotlin.comparisons.ComparatorsKt.compareBy(Lkotlin/jvm/functions/Function1;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign("kotlin.comparisons.ComparatorBy", NativeSelectorComparator(selector: vm.handle(args, 0), descending: false)))
        }
        register("kotlin.comparisons.ComparatorsKt.compareByDescending(Lkotlin/jvm/functions/Function1;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign("kotlin.comparisons.ComparatorBy", NativeSelectorComparator(selector: vm.handle(args, 0), descending: true)))
        }
        for owner in ["kotlin.comparisons.NaturalOrderComparator", "kotlin.comparisons.ReverseOrderComparator", "kotlin.comparisons.ComparatorBy"] {
            register("\(owner).compare(Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
                let comparatorHandle = vm.handle(args, 0)
                if let selector = vm.payload(at: comparatorHandle, as: NativeSelectorComparator.self) {
                    let left = try vm.selectComparable(selector.selector, vm.handle(args, 1))
                    let right = try vm.selectComparable(selector.selector, vm.handle(args, 2))
                    let result = vm.compareValues(left, right)
                    return .int(selector.descending ? -result : result)
                }
                if case .instance(let instance)? = vm.object(at: comparatorHandle),
                   instance.className == "kotlin.comparisons.ReverseOrderComparator" {
                    return .int(-vm.compareValues(vm.handle(args, 2), vm.handle(args, 1)))
                }
                return .int(vm.compareValues(vm.handle(args, 1), vm.handle(args, 2)))
            }
        }
        register("kotlin.time.Duration.getInWholeNanoseconds-impl(J)J") { vm, args in .long(vm.long(args, 0)) }
        register("kotlin.time.Duration.getInWholeMilliseconds-impl(J)J") { vm, args in .long(vm.long(args, 0) / 1_000_000) }
        register("kotlin.time.Duration.equals-impl0(JJ)Z") { vm, args in
            .int(vm.long(args, 0) == vm.long(args, 2) ? 1 : 0)
        }
        register("kotlin.time.Duration.compareTo-LRDsOJo(JJ)I") { vm, args in
            let lhs = vm.long(args, 0)
            let rhs = vm.long(args, 2)
            return .int(lhs == rhs ? 0 : (lhs < rhs ? -1 : 1))
        }
        register("kotlin.time.Instant$Companion.parseOrNull(Ljava/lang/CharSequence;)Lkotlin/time/Instant;") { vm, args in
            let text = vm.text(args, 1)
            guard let date = ISO8601DateFormatter().date(from: text) else { return .object(0) }
            let millis = Int64(date.timeIntervalSince1970 * 1000)
            return .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(millis)))
        }
        register("kotlin.time.Instant$Companion.parse(Ljava/lang/CharSequence;)Lkotlin/time/Instant;") { vm, args in
            let text = vm.text(args, 1)
            guard let date = ISO8601DateFormatter().date(from: text) else {
                throw InterpreterError.javaException("DateTimeParseException: Text '\(text)' could not be parsed.")
            }
            let millis = Int64(date.timeIntervalSince1970 * 1000)
            return .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(millis)))
        }
        register("kotlin.time.Instant$Companion.getDISTANT_PAST()Lkotlin/time/Instant;") { vm, _ in
            // The first instant Kotlin knows: January 1st of year 1.
            .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(-62_135_596_800_000)))
        }
        register("kotlin.time.Instant$Companion.getDISTANT_FUTURE()Lkotlin/time/Instant;") { vm, _ in
            .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(9_223_372_036_854_775)))
        }
        register("kotlin.time.Instant.toEpochMilliseconds()J") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self) else { return .long(0) }
            return .long(value.nanoseconds)
        }
        register("kotlin.time.Instant.getEpochSeconds()J") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self) else { return .long(0) }
            return .long(value.nanoseconds / 1000)
        }
        register("kotlin.time.Clock$System.now()Lkotlin/time/Instant;") { vm, _ in
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            return .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(millis)))
        }
        register("kotlin.time.Instant$Companion.now()Lkotlin/time/Instant;") { vm, _ in
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            return .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(millis)))
        }
        register("kotlin.time.Instant$Companion.fromEpochMilliseconds(J)Lkotlin/time/Instant;") { vm, args in
            .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(vm.long(args, 0))))
        }
        register("kotlin.time.Instant$Companion.fromEpochSeconds(J)Lkotlin/time/Instant;") { vm, args in
            .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(vm.long(args, 0) * 1000)))
        }
        register("kotlin.time.Instant.minus-LRDsOJo(J)Lkotlin/time/Instant;") { vm, args in
            let millis = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self)?.nanoseconds ?? 0
            return .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(millis - vm.long(args, 1) / 1_000_000)))
        }
        register("kotlin.time.Instant.plus-LRDsOJo(J)Lkotlin/time/Instant;") { vm, args in
            let millis = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self)?.nanoseconds ?? 0
            return .object(vm.allocateForeign("kotlin.time.Instant", NativeDuration(millis + vm.long(args, 1) / 1_000_000)))
        }
        register("kotlin.time.Instant.compareTo(Lkotlin/time/Instant;)I") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self)?.nanoseconds ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeDuration.self)?.nanoseconds ?? 0
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("kotlin.time.Instant.toString()Ljava/lang/String;") { vm, args in
            let millis = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self)?.nanoseconds ?? 0
            let date = Date(timeIntervalSince1970: Double(millis) / 1000)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = millis % 1000 == 0 ? [.withInternetDateTime] : [.withInternetDateTime, .withFractionalSeconds]
            return .object(vm.stringHandle(formatter.string(from: date)))
        }

        // java.util.Collections: the empty, single-item and lock-free views extensions use.
        register("java.util.Collections.emptyList()Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([]))
        }
        register("java.util.Collections.emptySet()Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle([], className: "java.util.HashSet"))
        }
        register("java.util.Collections.emptyMap()Ljava/util/Map;") { vm, _ in
            .object(vm.allocateForeign("java.util.HashMap", NativeMap()))
        }
        register("java.util.Collections.singletonList(Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            .object(vm.listHandle([vm.handle(args, 0)]))
        }
        register("java.util.Collections.singleton(Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            .object(vm.listHandle([vm.handle(args, 0)], className: "java.util.HashSet"))
        }
        register("java.util.Collections.singletonMap(Ljava/lang/Object;Ljava/lang/Object;)Ljava/util/Map;") { vm, args in
            let map = NativeMap()
            map.entries[vm.text(args, 0)] = vm.handle(args, 1)
            return .object(vm.allocateForeign("java.util.HashMap", map))
        }
        register("java.util.Collections.newSetFromMap(Ljava/util/Map;)Ljava/util/Set;") { vm, args in
            let map = vm.payload(at: vm.handle(args, 0), as: NativeMap.self)
            let keys = map?.entries.keys.map { vm.stringHandle($0) } ?? []
            return .object(vm.listHandle(keys, className: "java.util.HashSet"))
        }
        for name in ["unmodifiableList", "unmodifiableSet", "unmodifiableCollection"] {
            let type = name == "unmodifiableList" ? "Ljava/util/List;" : name == "unmodifiableSet" ? "Ljava/util/Set;" : "Ljava/util/Collection;"
            register("java.util.Collections.\(name)(\(type))\(type)") { vm, args in
                .object(vm.handle(args, 0))
            }
        }
        register("java.util.Collections.unmodifiableMap(Ljava/util/Map;)Ljava/util/Map;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("java.util.Collections.nCopies(ILjava/lang/Object;)Ljava/util/List;") { vm, args in
            let count = max(Int(vm.int(args, 0)), 0)
            let item = vm.handle(args, 1)
            return .object(vm.listHandle(Array(repeating: item, count: count)))
        }
        register("java.util.Collections.frequency(Ljava/util/Collection;Ljava/lang/Object;)I") { vm, args in
            let items = try vm.list(args, 0, "Collections.frequency").items
            let value = vm.handle(args, 1)
            return .int(Int32(items.filter { $0 == value }.count))
        }
        register("java.util.Collections.reverse(Ljava/util/List;)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.reverse")
            list.items.reverse()
            return .void
        }
        register("java.util.Collections.swap(Ljava/util/List;II)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.swap")
            let first = Int(vm.int(args, 1))
            let second = Int(vm.int(args, 2))
            if list.items.indices.contains(first), list.items.indices.contains(second) {
                list.items.swapAt(first, second)
            }
            return .void
        }
        register("java.util.Arrays.asList([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                throw InterpreterError.nullReference("Arrays.asList")
            }
            return .object(vm.listHandle(array.words))
        }
    }

    private func installCoroutineStandIns() {
        register("kotlinx.coroutines.CancellableContinuationImpl.<init>(Lkotlin/coroutines/Continuation;I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("CancellableContinuationImpl.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NativeContinuation(vm.handle(args, 1))
            return .void
        }
        register("kotlinx.coroutines.CancellableContinuationImpl.initCancellability()V") { _, _ in
            .void
        }
        register("kotlinx.coroutines.CancellableContinuationImpl.invokeOnCancellation(Lkotlin/jvm/functions/Function1;)V") { _, _ in
            .void
        }
        register("kotlinx.coroutines.CancellableContinuationImpl.isCancelled()Z") { vm, args in
            .int(try vm.continuation(args, 0, "isCancelled").cancelled ? 1 : 0)
        }
        register("kotlinx.coroutines.CancellableContinuationImpl.resume(Ljava/lang/Object;Lkotlin/jvm/functions/Function3;)V") { vm, args in
            try vm.continuation(args, 0, "resume").result = vm.handle(args, 1)
            return .void
        }
        register("kotlinx.coroutines.CancellableContinuationImpl.resumeWith(Ljava/lang/Object;)V") { vm, args in
            let continuation = try vm.continuation(args, 0, "resumeWith")
            let value = vm.handle(args, 1)
            if let failure = vm.payload(at: value, as: NativeFailure.self) {
                continuation.failure = failure.throwable
            } else {
                continuation.result = value
            }
            return .void
        }
        register("kotlinx.coroutines.CancellableContinuationImpl.getResult()Ljava/lang/Object;") { vm, args in
            let continuation = try vm.continuation(args, 0, "getResult")
            if let failure = continuation.failure {
                continuation.failure = nil
                throw InterpreterError.javaException(vm.message(of: failure) ?? "an exception")
            }
            if let result = continuation.result {
                continuation.result = nil
                return .object(result)
            }
            if vm.suspendedHandle == 0 {
                vm.suspendedHandle = vm.runtimeInstance("kotlin.coroutines.intrinsics.CoroutineSingletons")
            }
            return .object(vm.suspendedHandle)
        }

        register("kotlin.coroutines.intrinsics.IntrinsicsKt.intercepted(Lkotlin/coroutines/Continuation;)Lkotlin/coroutines/Continuation;") { vm, args in
            .object(vm.handle(args, 0))
        }
        // coroutineScope { … }: with the network here running synchronously, the
        // block's body has finished by the time it returns, so its value is the
        // result.
        register("kotlinx.coroutines.CoroutineScopeKt.CoroutineScope(Lkotlin/coroutines/CoroutineContext;)Lkotlinx/coroutines/CoroutineScope;") { vm, _ in
            .object(vm.runtimeInstance("kotlinx.coroutines.CoroutineScope"))
        }
        // launch { … }: the block runs here and now, and the job it would have
        // returned is already done.
        register("kotlinx.coroutines.BuildersKt.launch$default(Lkotlinx/coroutines/CoroutineScope;Lkotlin/coroutines/CoroutineContext;Lkotlinx/coroutines/CoroutineStart;Lkotlin/jvm/functions/Function2;ILjava/lang/Object;)Lkotlinx/coroutines/Job;") { vm, args in
            let scope = vm.handle(args, 0)
            let block = vm.handle(args, 3)
            if block != 0 {
                _ = try? vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                    on: block,
                    arguments: [.object(scope), .object(vm.runtimeInstance("kotlin.coroutines.Continuation"))]
                )
            }
            return .object(vm.runtimeInstance("kotlinx.coroutines.Job"))
        }
        register("kotlinx.coroutines.CoroutineScopeKt.coroutineScope(Lkotlin/jvm/functions/Function2;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let block = vm.handle(args, 0)
            let continuation = vm.handle(args, 1)
            let scope = vm.runtimeInstance("kotlinx.coroutines.CoroutineScope")

            let outcome = try vm.call(
                method: "invoke",
                descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                on: block,
                arguments: [.object(scope), .object(continuation)]
            )

            if case .object(let value) = outcome.value, vm.suspendedHandle != 0, value == vm.suspendedHandle,
               let resumed = vm.payload(at: continuation, as: NativeContinuation.self),
               let result = resumed.result {
                resumed.result = nil
                return .object(result)
            }

            return outcome.value
        }
        register("kotlinx.coroutines.SupervisorKt.supervisorScope(Lkotlin/jvm/functions/Function2;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let block = vm.handle(args, 0)
            let continuation = vm.handle(args, 1)
            let outcome = try vm.call(
                method: "invoke",
                descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                on: block,
                arguments: [.object(vm.runtimeInstance("kotlinx.coroutines.CoroutineScope")), .object(continuation)]
            )
            if case .object(let value) = outcome.value, vm.suspendedHandle != 0, value == vm.suspendedHandle,
               let resumed = vm.payload(at: continuation, as: NativeContinuation.self),
               let result = resumed.result {
                resumed.result = nil
                return .object(result)
            }
            return outcome.value
        }
        // withContext(Dispatchers.IO) { … }: the block runs here and now, the way
        // coroutineScope's does, so its result is what it answered.
        for (name, descriptor, blockIndex, continuationIndex) in [
            ("withContext$default", "(Lkotlin/coroutines/CoroutineContext;Lkotlin/jvm/functions/Function2;Lkotlin/coroutines/Continuation;ILjava/lang/Object;)Ljava/lang/Object;", 1, 2),
            ("withContext", "(Lkotlin/coroutines/CoroutineContext;Lkotlin/jvm/functions/Function2;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;", 1, 2),
        ] {
            register("kotlinx.coroutines.BuildersKt.\(name)\(descriptor)") { vm, args in
                let block = vm.handle(args, blockIndex)
                let continuation = vm.handle(args, continuationIndex)
                let outcome = try vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                    on: block,
                    arguments: [.object(vm.runtimeInstance("kotlinx.coroutines.CoroutineScope")), .object(continuation)]
                )
                if case .object(let value) = outcome.value, vm.suspendedHandle != 0, value == vm.suspendedHandle,
                   let resumed = vm.payload(at: continuation, as: NativeContinuation.self),
                   let result = resumed.result {
                    resumed.result = nil
                    return .object(result)
                }
                return outcome.value
            }
        }
        // withTimeout { … }: the network runs here and now, so the block finishes before
        // any timeout would fire and its value is the answer.
        for name in ["withTimeout-KLykuaI", "withTimeout", "withTimeoutOrNull-KLykuaI", "withTimeoutOrNull"] {
            register("kotlinx.coroutines.TimeoutKt.\(name)(JLkotlin/jvm/functions/Function2;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
                let block = vm.handle(args, 2)
                let continuation = vm.handle(args, 3)
                let outcome = try vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                    on: block,
                    arguments: [.object(vm.runtimeInstance("kotlinx.coroutines.CoroutineScope")), .object(continuation)]
                )
                if case .object(let value) = outcome.value, vm.suspendedHandle != 0, value == vm.suspendedHandle,
                   let resumed = vm.payload(at: continuation, as: NativeContinuation.self),
                   let result = resumed.result {
                    resumed.result = nil
                    return .object(result)
                }
                return outcome.value
            }
        }
        for name in ["Main", "IO", "Default", "Unconfined"] {
            register("kotlinx.coroutines.Dispatchers.get\(name)()Lkotlinx/coroutines/CoroutineDispatcher;") { vm, _ in
                .object(vm.runtimeInstance("kotlinx.coroutines.CoroutineDispatcher"))
            }
        }
        register("kotlinx.coroutines.Dispatchers.getMain()Lkotlinx/coroutines/MainCoroutineDispatcher;") { vm, _ in
            .object(vm.runtimeInstance("kotlinx.coroutines.MainCoroutineDispatcher"))
        }
        register("java.util.concurrent.ConcurrentHashMap.newKeySet()Ljava/util/concurrent/ConcurrentHashMap$KeySetView;") { vm, _ in
            .object(vm.listHandle([], className: "java.util.concurrent.ConcurrentHashMap$KeySetView"))
        }
        register("kotlinx.coroutines.AwaitKt.awaitAll(Ljava/util/Collection;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let list = try vm.list(args, 0, "awaitAll")
            var results: [UInt32] = []
            for item in list.items {
                guard let deferred = vm.payload(at: item, as: NativeDeferred.self) else {
                    results.append(item)
                    continue
                }
                if let failure = deferred.failure {
                    throw InterpreterError.javaException(failure)
                }
                results.append(deferred.result)
            }
            return .object(vm.listHandle(results))
        }
        // async { … }: run the block now and hand back a deferred that is already done.
        register("kotlinx.coroutines.BuildersKt.async$default(Lkotlinx/coroutines/CoroutineScope;Lkotlin/coroutines/CoroutineContext;Lkotlinx/coroutines/CoroutineStart;Lkotlin/jvm/functions/Function2;ILjava/lang/Object;)Lkotlinx/coroutines/Deferred;") { vm, args in
            let block = vm.handle(args, 3)
            let outcome = try vm.call(
                method: "invoke",
                descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                on: block,
                arguments: [.object(vm.runtimeInstance("kotlinx.coroutines.CoroutineScope")), .object(0)]
            )

            let deferred = vm.allocateForeign("kotlinx.coroutines.Deferred", NativeDeferred())
            if let payload = vm.payload(at: deferred, as: NativeDeferred.self),
               case .object(let value) = outcome.value {
                payload.result = value
            }
            return .object(deferred)
        }
        register("kotlinx.coroutines.Deferred.await(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            guard let deferred = vm.payload(at: vm.handle(args, 0), as: NativeDeferred.self) else {
                throw InterpreterError.malformed("Deferred.await on a value that is not a deferred")
            }
            if let failure = deferred.failure {
                throw InterpreterError.javaException(failure)
            }
            return .object(deferred.result)
        }
        // A CompletableDeferred is a Deferred that is filled in later: here the
        // work runs synchronously, so it is complete when it is handed back.
        register("kotlinx.coroutines.CompletableDeferredKt.CompletableDeferred$default(Lkotlinx/coroutines/Job;ILjava/lang/Object;)Lkotlinx/coroutines/CompletableDeferred;") { vm, args in
            .object(vm.allocateForeign("kotlinx.coroutines.CompletableDeferred", NativeDeferred()))
        }
        register("kotlinx.coroutines.CompletableDeferredKt.CompletableDeferred(Ljava/lang/Object;)Lkotlinx/coroutines/CompletableDeferred;") { vm, args in
            let deferred = vm.allocateForeign("kotlinx.coroutines.CompletableDeferred", NativeDeferred())
            vm.payload(at: deferred, as: NativeDeferred.self)?.result = vm.handle(args, 0)
            return .object(deferred)
        }
        register("kotlinx.coroutines.CompletableDeferred.complete(Ljava/lang/Object;)Z") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDeferred.self)?.result = vm.handle(args, 1)
            return .int(1)
        }
        register("kotlinx.coroutines.CompletableDeferred.completeExceptionally(Ljava/lang/Throwable;)Z") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDeferred.self)?.failure = vm.stringValue(of: vm.handle(args, 1))
            return .int(1)
        }
        register("kotlinx.coroutines.CompletableDeferred.await(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            guard let deferred = vm.payload(at: vm.handle(args, 0), as: NativeDeferred.self) else {
                throw InterpreterError.malformed("CompletableDeferred.await on a value that is not a deferred")
            }
            if let failure = deferred.failure {
                throw InterpreterError.javaException(failure)
            }
            return .object(deferred.result)
        }
        register("kotlinx.coroutines.CompletableDeferred.isCompleted()Z") { _, _ in .int(1) }
        register("kotlinx.coroutines.CompletableDeferred.getCompleted()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeDeferred.self)?.result ?? 0)
        }
        register("kotlinx.coroutines.CompletableDeferred.cancel(Ljava/util/concurrent/CancellationException;)Z") { _, _ in .int(1) }
        // runBlocking { … }: the block runs here and now, and its value is the result.
        register("kotlinx.coroutines.Job.cancel()V") { _, _ in .void }
        register("kotlinx.coroutines.Job.cancel(Ljava/util/concurrent/CancellationException;)V") { _, _ in .void }
        register("kotlinx.coroutines.Job.cancel$default(Lkotlinx/coroutines/Job;Ljava/util/concurrent/CancellationException;ILjava/lang/Object;)V") { _, _ in .void }
        register("kotlinx.coroutines.Job.join(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, _ in
            .object(vm.allocateForeign("kotlin.Unit", NSNull()))
        }
        register("kotlinx.coroutines.Job.isActive()Z") { _, _ in .int(1) }
        register("kotlinx.coroutines.Job.isCompleted()Z") { _, _ in .int(1) }
        register("kotlinx.coroutines.Job.start()Z") { _, _ in .int(0) }
        register("kotlinx.coroutines.Job.cancelAndJoin(Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, _ in
            .object(vm.allocateForeign("kotlin.Unit", NSNull()))
        }
        for (name, descriptor) in [
            ("runBlocking$default", "(Lkotlin/coroutines/CoroutineContext;Lkotlin/jvm/functions/Function2;ILjava/lang/Object;)Ljava/lang/Object;"),
            ("runBlockingK$default", "(Lkotlin/coroutines/CoroutineContext;Lkotlin/jvm/functions/Function2;ILjava/lang/Object;)Ljava/lang/Object;"),
            ("runBlocking", "(Lkotlin/coroutines/CoroutineContext;Lkotlin/jvm/functions/Function2;)Ljava/lang/Object;"),
        ] {
            register("kotlinx.coroutines.BuildersKt.\(name)\(descriptor)") { vm, args in
                let block = vm.handle(args, 1)
                let outcome = try vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;",
                    on: block,
                    arguments: [.object(vm.runtimeInstance("kotlinx.coroutines.CoroutineScope")), .object(0)]
                )
                return outcome.value
            }
        }
        register("kotlinx.coroutines.Deferred.getCompleted()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeDeferred.self)?.result ?? 0)
        }
        register("kotlinx.coroutines.Deferred.isCompleted()Z") { _, _ in .int(1) }
        register("kotlinx.coroutines.Deferred.cancel(Ljava/util/concurrent/CancellationException;)Z") { _, _ in .int(1) }
        register("kotlin.coroutines.jvm.internal.DebugProbesKt.probeCoroutineSuspended(Lkotlin/coroutines/Continuation;)V") { _, _ in
            .void
        }
        register("kotlin.coroutines.jvm.internal.SpillingKt.nullOutSpilledVariable(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.coroutines.jvm.internal.SuspendLambda.<init>(ILkotlin/coroutines/Continuation;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("SuspendLambda.<init>")
            }
            return .void
        }
        register("kotlin.coroutines.jvm.internal.ContinuationImpl.getContext()Lkotlin/coroutines/CoroutineContext;") { _, _ in
            .object(0)
        }
        register("kotlinx.coroutines.sync.MutexKt.Mutex$default(ZILjava/lang/Object;)Lkotlinx/coroutines/sync/Mutex;") { vm, _ in
            .object(vm.runtimeInstance("kotlinx.coroutines.sync.Mutex"))
        }
        register("kotlinx.coroutines.sync.Mutex.lock(Ljava/lang/Object;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, _ in
            .object(vm.allocateForeign("kotlin.Unit", NSNull()))
        }
        register("kotlinx.coroutines.sync.Mutex.unlock(Ljava/lang/Object;)V") { _, _ in .void }
        register("kotlinx.coroutines.sync.Mutex.isLocked()Z") { _, _ in .int(0) }
        register("kotlin.Unit.INSTANCE()Lkotlin/Unit;") { vm, _ in
            .object(vm.allocateForeign("kotlin.Unit", NSNull()))
        }
        for name in ["BooleanRef", "ObjectRef", "IntRef", "LongRef", "FloatRef"] {
            let className = "kotlin.jvm.internal.Ref$\(name)"
            register("\(className).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(name).<init>") }
                return .void
            }
            register("\(className).toString()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.describe(.object(vm.handle(args, 0)))))
            }
        }
    }

    private func installMiscKotlinStandIns() {
        // Reflection lookups. Newer extensions ask what methods and constructors the
        // app's classes have (SMangaUpdate's lazy constructors, a chapter's thumbnail),
        // using what is there and skipping what is not: a missing method is the
        // NoSuchMethodException Java throws, which their own try/catch takes.
        register("java.lang.Class.getMethod(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;") { vm, args in
            guard args.count >= 3, case .classObject(let descriptor)? = vm.object(at: vm.handle(args, 0)) else {
                throw InterpreterError.nullReference("Class.getMethod")
            }
            let name = vm.text(args, 1)
            let parameters = try vm.parameterDescriptor(args, 2, "Class.getMethod")
            guard let full = vm.methodDescriptor(ofType: descriptor, name: name, parameters: parameters) else {
                throw InterpreterError.javaException("NoSuchMethodException: \(DexFile.className(from: descriptor)).\(name)\(parameters)")
            }
            let method = NativeReflectMethod(
                owner: DexFile.className(from: descriptor),
                name: name,
                parameters: parameters,
                descriptor: full
            )
            return .object(vm.allocateForeign("java.lang.reflect.Method", method))
        }
        register("java.lang.Class.getDeclaredMethod(Ljava/lang/String;[Ljava/lang/Class;)Ljava/lang/reflect/Method;") { vm, args in
            guard args.count >= 3, case .classObject(let descriptor)? = vm.object(at: vm.handle(args, 0)) else {
                throw InterpreterError.nullReference("Class.getDeclaredMethod")
            }
            let name = vm.text(args, 1)
            let parameters = try vm.parameterDescriptor(args, 2, "Class.getDeclaredMethod")
            guard let full = vm.methodDescriptor(ofType: descriptor, name: name, parameters: parameters) else {
                throw InterpreterError.javaException("NoSuchMethodException: \(DexFile.className(from: descriptor)).\(name)\(parameters)")
            }
            let method = NativeReflectMethod(
                owner: DexFile.className(from: descriptor),
                name: name,
                parameters: parameters,
                descriptor: full
            )
            return .object(vm.allocateForeign("java.lang.reflect.Method", method))
        }
        // Calling the method a reflection lookup found: the arguments come boxed
        // in an Object[] and go back to the types its descriptor names.
        register("java.lang.reflect.Method.invoke(Ljava/lang/Object;[Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            guard let method = vm.payload(at: vm.handle(args, 0), as: NativeReflectMethod.self) else {
                throw InterpreterError.malformed("Method.invoke on a value that is not a method")
            }
            let receiver = vm.handle(args, 1)
            var boxed: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 2)) {
                boxed = array.words
            }
            var values: [RuntimeValue] = []
            if receiver != 0 { values.append(.object(receiver)) }
            let scalars = Array(method.parameters.unicodeScalars)
            var cursor = 1
            var argument = 0
            while cursor < scalars.count - 1, argument < boxed.count {
                let scalar = scalars[cursor]
                cursor += 1
                switch scalar {
                case "L", "[":
                    while cursor < scalars.count - 1, scalars[cursor] != ";" { cursor += 1 }
                    if cursor < scalars.count - 1 { cursor += 1 }
                    values.append(.object(boxed[argument]))
                case "I", "B", "S", "C":
                    values.append(.int(vm.intOf(boxed[argument])))
                case "Z":
                    values.append(.int(vm.boolOf(boxed[argument]) ? 1 : 0))
                case "J":
                    values.append(.long(vm.longOf(boxed[argument])))
                case "D":
                    values.append(.double(vm.doubleOf(boxed[argument])))
                case "F":
                    values.append(.float(vm.floatBox(boxed[argument]) ?? 0))
                default:
                    values.append(.object(boxed[argument]))
                }
                argument += 1
            }
            let outcome: VirtualMachine.Outcome
            if receiver != 0 {
                outcome = try vm.call(
                    method: method.name,
                    descriptor: method.descriptor,
                    on: receiver,
                    arguments: Array(values.dropFirst())
                )
            } else {
                outcome = try vm.run(
                    className: method.owner,
                    methodName: method.name,
                    descriptor: method.descriptor,
                    arguments: values
                )
            }
            return outcome.value
        }
        register("java.lang.Class.getConstructor([Ljava/lang/Class;)Ljava/lang/reflect/Constructor;") { vm, args in
            guard args.count >= 2, case .classObject(let descriptor)? = vm.object(at: vm.handle(args, 0)) else {
                throw InterpreterError.nullReference("Class.getConstructor")
            }
            let parameters = try vm.parameterDescriptor(args, 1, "Class.getConstructor")
            guard vm.hasConstructor(ofType: descriptor, parameters: parameters) else {
                throw InterpreterError.javaException("NoSuchMethodException: \(DexFile.className(from: descriptor)).<init>\(parameters)V")
            }
            return .object(vm.runtimeInstance("java.lang.reflect.Constructor"))
        }
        register("java.lang.reflect.Method.getName()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeReflectMethod.self)?.name ?? ""))
        }
        register("java.lang.reflect.Method.setAccessible(Z)V") { _, _ in .void }

        // Arrays.copyOf: a new array of the length asked, the old items at its start.
        for type in ["[Ljava/lang/Object;", "[Ljava/lang/String;", "[Ljava/lang/Class;", "[I", "[J", "[B", "[C", "[S", "[Z", "[F", "[D"] {
            register("java.util.Arrays.copyOf(\(type)I)\(type)") { vm, args in
                guard case .array(let old)? = vm.object(at: vm.handle(args, 0)) else {
                    throw InterpreterError.nullReference("Arrays.copyOf")
                }
                let length = max(Int(vm.int(args, 1)), 0)
                let per = old.wordsPerElement
                var words = Array(old.words.prefix(length * per))
                words += [UInt32](repeating: 0, count: length * per - words.count)
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: old.typeDescriptor, words: words))))
            }
        }
        // kotlin.collections.ArraysKt: the copies and slices the generated sources make.
        for type in ["[Ljava/lang/Object;", "[Ljava/lang/String;", "[Ljava/lang/Class;", "[I", "[J", "[B", "[C", "[S", "[Z", "[F", "[D"] {
            register("kotlin.collections.ArraysKt.copyOf(\(type)I)\(type)") { vm, args in
                guard case .array(let old)? = vm.object(at: vm.handle(args, 0)) else {
                    throw InterpreterError.nullReference("ArraysKt.copyOf")
                }
                let length = max(Int(vm.int(args, 1)), 0)
                let per = old.wordsPerElement
                var words = Array(old.words.prefix(length * per))
                words += [UInt32](repeating: 0, count: length * per - words.count)
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: old.typeDescriptor, words: words))))
            }
            register("kotlin.collections.ArraysKt.copyOfRange(\(type)II)\(type)") { vm, args in
                guard case .array(let old)? = vm.object(at: vm.handle(args, 0)) else {
                    throw InterpreterError.nullReference("ArraysKt.copyOfRange")
                }
                let count = old.count
                let from = min(max(Int(vm.int(args, 1)), 0), count)
                let to = min(max(Int(vm.int(args, 2)), from), count)
                let per = old.wordsPerElement
                let words = Array(old.words[(from * per)..<(to * per)])
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: old.typeDescriptor, words: words))))
            }
        }

        // kotlin.ranges: the bounds newer sources clamp values with.
        register("kotlin.ranges.RangesKt.coerceAtLeast(II)I") { vm, args in .int(max(vm.int(args, 0), vm.int(args, 1))) }
        register("kotlin.ranges.RangesKt.coerceAtMost(II)I") { vm, args in .int(min(vm.int(args, 0), vm.int(args, 1))) }
        register("kotlin.ranges.RangesKt.coerceAtLeast(JJ)J") { vm, args in .long(max(vm.long(args, 0), vm.long(args, 1))) }
        register("kotlin.ranges.RangesKt.coerceAtMost(JJ)J") { vm, args in .long(min(vm.long(args, 0), vm.long(args, 1))) }
        register("kotlin.ranges.RangesKt.coerceIn(III)I") { vm, args in
            let value = vm.int(args, 0), low = vm.int(args, 1), high = vm.int(args, 2)
            return .int(min(max(value, low), high))
        }

        // kotlin.collections: the list, array and map helpers the generated sources use.
        register("kotlin.collections.CollectionsKt.getLastIndex(Ljava/util/List;)I") { vm, args in
            .int(Int32(try vm.list(args, 0, "CollectionsKt.getLastIndex").items.count - 1))
        }
        register("kotlin.collections.CollectionsKt.take(Ljava/lang/Iterable;I)Ljava/util/List;") { vm, args in
            let items = try vm.list(args, 0, "CollectionsKt.take").items
            return .object(vm.listHandle(Array(items.prefix(max(Int(vm.int(args, 1)), 0)))))
        }
        register("kotlin.collections.CollectionsKt.drop(Ljava/lang/Iterable;I)Ljava/util/List;") { vm, args in
            let items = try vm.list(args, 0, "CollectionsKt.drop").items
            return .object(vm.listHandle(Array(items.dropFirst(max(Int(vm.int(args, 1)), 0)))))
        }
        register("kotlin.collections.CollectionsKt.dropLast(Ljava/util/List;I)Ljava/util/List;") { vm, args in
            let items = try vm.list(args, 0, "CollectionsKt.dropLast").items
            return .object(vm.listHandle(Array(items.dropLast(max(Int(vm.int(args, 1)), 0)))))
        }
        register("kotlin.collections.CollectionsKt.takeLast(Ljava/util/List;I)Ljava/util/List;") { vm, args in
            let items = try vm.list(args, 0, "CollectionsKt.takeLast").items
            return .object(vm.listHandle(Array(items.suffix(max(Int(vm.int(args, 1)), 0)))))
        }
        register("kotlin.collections.ArraysKt.asList([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                throw InterpreterError.nullReference("ArraysKt.asList")
            }
            return .object(vm.listHandle(array.words))
        }
        register("kotlin.collections.ArraysKt.contains([Ljava/lang/Object;Ljava/lang/Object;)Z") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(0) }
            return .int(array.words.contains(vm.handle(args, 1)) ? 1 : 0)
        }
        register("kotlin.collections.ArraysKt.joinToString$default([Ljava/lang/Object;Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                return .object(vm.stringHandle(""))
            }
            let separator = vm.handle(args, 1) != 0 ? vm.text(args, 1) : ", "
            let prefix = vm.handle(args, 2) != 0 ? vm.text(args, 2) : ""
            let postfix = vm.handle(args, 3) != 0 ? vm.text(args, 3) : ""
            let truncated = vm.handle(args, 5) != 0 ? vm.text(args, 5) : "..."
            let limit = vm.int(args, 4) > 0 ? Int(vm.int(args, 4)) : array.words.count
            let transform = vm.handle(args, 6)
            var texts: [String] = []
            for (index, word) in array.words.enumerated() where index < limit {
                if transform != 0 {
                    let outcome = try vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: transform, arguments: [.object(word)])
                    if case .object(let handle) = outcome.value { texts.append(vm.stringValue(of: handle)) }
                } else {
                    texts.append(vm.stringValue(of: word))
                }
            }
            var text = prefix + texts.joined(separator: separator)
            if limit < array.words.count { text += separator + truncated }
            text += postfix
            return .object(vm.stringHandle(text))
        }
        register("kotlin.collections.MapsKt.toMap(Ljava/lang/Iterable;)Ljava/util/Map;") { vm, args in
            let items = try vm.list(args, 0, "MapsKt.toMap").items
            let map = NativeMap()
            for item in items {
                if let pair = vm.payload(at: item, as: NativePair.self) {
                    map.entries[vm.stringValue(of: pair.first)] = pair.second
                }
            }
            return .object(vm.allocateForeign("java.util.HashMap", map))
        }
        register("kotlin.collections.MapsKt.toMap(Ljava/util/Map;)Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.toMap")
            let map = NativeMap()
            map.entries = source.entries
            return .object(vm.allocateForeign("java.util.LinkedHashMap", map))
        }

        // java.util.Map: the reads and writes extensions make on a map they built.
        for owner in ["java.util.Map", "java.util.HashMap", "java.util.LinkedHashMap", "java.util.TreeMap", "java.util.EnumMap", "java.util.concurrent.ConcurrentHashMap"] {
            register("\(owner).get(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).get")
                return .object(map.entries[vm.text(args, 1)] ?? 0)
            }
            register("\(owner).getOrDefault(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).getOrDefault")
                return .object(map.entries[vm.text(args, 1)] ?? vm.handle(args, 2))
            }
            register("\(owner).containsKey(Ljava/lang/Object;)Z") { vm, args in
                let map = try vm.map(args, 0, "\(owner).containsKey")
                return .int(map.entries[vm.text(args, 1)] != nil ? 1 : 0)
            }
            register("\(owner).put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).put")
                let key = vm.text(args, 1)
                let previous = map.entries[key] ?? 0
                map.entries[key] = vm.handle(args, 2)
                return .object(previous)
            }
            register("\(owner).remove(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).remove")
                return .object(map.entries.removeValue(forKey: vm.text(args, 1)) ?? 0)
            }
            register("\(owner).size()I") { vm, args in
                .int(Int32(try vm.map(args, 0, "\(owner).size").entries.count))
            }
            register("\(owner).isEmpty()Z") { vm, args in
                .int(try vm.map(args, 0, "\(owner).isEmpty").entries.isEmpty ? 1 : 0)
            }
            register("\(owner).keySet()Ljava/util/Set;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).keySet")
                return .object(vm.listHandle(map.entries.keys.map { vm.stringHandle($0) }))
            }
            register("\(owner).values()Ljava/util/Collection;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).values")
                return .object(vm.listHandle(Array(map.entries.values)))
            }
        }
        for owner in ["java.util.ArrayList", "java.util.List", "java.util.LinkedList"] {
            register("\(owner).set(ILjava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "set")
                let index = Int(vm.int(args, 1))
                guard list.items.indices.contains(index) else {
                    throw InterpreterError.javaException("IndexOutOfBoundsException: Index \(index) out of bounds for length \(list.items.count)")
                }
                let previous = list.items[index]
                list.items[index] = vm.handle(args, 2)
                return .object(previous)
            }
        }

        // kotlin.text: the helpers the generated sources use.
        register("kotlin.text.StringsKt.append(Ljava/lang/StringBuilder;[Ljava/lang/String;)Ljava/lang/StringBuilder;") { vm, args in
            let builder = try vm.builder(args, 0, "StringsKt.append")
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for word in array.words { builder.text += vm.string(at: word) ?? "" }
            }
            return .object(vm.handle(args, 0))
        }
        register("kotlin.text.StringsKt.toIntOrNull(Ljava/lang/String;I)Ljava/lang/Integer;") { vm, args in
            guard let value = Int32(vm.text(args, 0), radix: Int(vm.int(args, 1))) else { return .object(0) }
            return .object(vm.boxedInt(value))
        }
        register("kotlin.text.StringsKt.lines(Ljava/lang/CharSequence;)Ljava/util/List;") { vm, args in
            var lines: [String] = []
            vm.text(args, 0).enumerateLines { line, _ in lines.append(line) }
            if lines.isEmpty { lines = [""] }
            return .object(vm.listHandle(lines.map { vm.stringHandle($0) }))
        }
        register("kotlin.text.Regex$Companion.escape(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 1)
            return .object(vm.stringHandle("\\Q" + text.replacingOccurrences(of: "\\E", with: "\\E\\\\E\\Q") + "\\E"))
        }
        register("kotlin.text.Regex.replaceFirst(Ljava/lang/CharSequence;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.replaceFirst without a pattern") }
            let input = vm.text(args, 1)
            let template = vm.text(args, 2)
            let range = NSRange(input.startIndex..., in: input)
            guard let match = expression.firstMatch(in: input, range: range),
                  let found = Range(match.range, in: input)
            else { return .object(vm.stringHandle(input)) }
            let replacement = expression.replacementString(for: match, in: input, offset: 0, template: template)
            return .object(vm.stringHandle(String(input[..<found.lowerBound]) + replacement + String(input[found.upperBound...])))
        }
        register("kotlin.text.Regex.findAll$default(Lkotlin/text/Regex;Ljava/lang/CharSequence;IILjava/lang/Object;)Lkotlin/sequences/Sequence;") { vm, args in
            guard let regex = vm.payload(at: vm.handle(args, 0), as: NativeRegex.self),
                  let expression = regex.regex
            else { throw InterpreterError.malformed("Regex.findAll without a pattern") }
            let input = vm.text(args, 1)
            let start = min(max(Int(vm.int(args, 2)), 0), input.count)
            let index = input.index(input.startIndex, offsetBy: start)
            let range = NSRange(index..., in: input)
            let matches = expression.matches(in: input, range: range).map { match -> UInt32 in
                let groups = (0..<match.numberOfRanges).map { group -> String in
                    guard let found = Range(match.range(at: group), in: input) else { return "" }
                    return String(input[found])
                }
                return vm.allocateForeign(
                    "kotlin.text.MatchResult",
                    NativeMatchResult(groups, namedGroups: regex.namedGroups)
                )
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(matches)))
        }
        register("java.lang.String.toUpperCase(Ljava/util/Locale;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).uppercased()))
        }

        // java.lang.Math and the time helpers around it.
        register("java.lang.Math.abs(D)D") { vm, args in .double(abs(vm.double(args, 0))) }
        register("java.lang.Math.abs(F)F") { vm, args in .float(abs(Float(bitPattern: vm.handle(args, 0)))) }
        register("java.lang.Math.abs(I)I") { vm, args in .int(abs(vm.int(args, 0))) }
        register("java.lang.Math.abs(J)J") { vm, args in .long(abs(vm.long(args, 0))) }
        register("java.lang.Math.min(II)I") { vm, args in .int(min(vm.int(args, 0), vm.int(args, 1))) }
        register("java.lang.Math.max(II)I") { vm, args in .int(max(vm.int(args, 0), vm.int(args, 1))) }
        register("java.lang.Math.min(DD)D") { vm, args in .double(min(vm.double(args, 0), vm.double(args, 2))) }
        register("java.lang.Math.max(DD)D") { vm, args in .double(max(vm.double(args, 0), vm.double(args, 2))) }
        register("java.lang.Math.min(FF)F") { vm, args in .float(min(Float(bitPattern: vm.handle(args, 0)), Float(bitPattern: vm.handle(args, 1)))) }
        register("java.lang.Math.max(FF)F") { vm, args in .float(max(Float(bitPattern: vm.handle(args, 0)), Float(bitPattern: vm.handle(args, 1)))) }
        register("java.lang.Math.min(JJ)J") { vm, args in .long(min(vm.long(args, 0), vm.long(args, 2))) }
        register("java.lang.Math.max(JJ)J") { vm, args in .long(max(vm.long(args, 0), vm.long(args, 2))) }
        register("java.lang.Math.ceil(D)D") { vm, args in .double(Foundation.ceil(vm.double(args, 0))) }
        register("java.lang.Math.floor(D)D") { vm, args in .double(Foundation.floor(vm.double(args, 0))) }
        register("java.lang.Math.rint(D)D") { vm, args in .double(Foundation.rint(vm.double(args, 0))) }
        register("java.lang.Math.round(D)J") { vm, args in .long(Int64(vm.double(args, 0).rounded())) }
        register("java.lang.Math.round(F)I") { vm, args in .int(Int32(Float(bitPattern: vm.handle(args, 0)).rounded())) }
        register("java.lang.Math.sqrt(D)D") { vm, args in .double(Foundation.sqrt(vm.double(args, 0))) }
        register("java.lang.Math.pow(DD)D") { vm, args in .double(Foundation.pow(vm.double(args, 0), vm.double(args, 2))) }
        register("java.lang.Math.log(D)D") { vm, args in .double(Foundation.log(vm.double(args, 0))) }
        register("java.lang.Math.log10(D)D") { vm, args in .double(Foundation.log10(vm.double(args, 0))) }
        register("java.lang.Math.exp(D)D") { vm, args in .double(Foundation.exp(vm.double(args, 0))) }
        register("java.lang.Math.sin(D)D") { vm, args in .double(Foundation.sin(vm.double(args, 0))) }
        register("java.lang.Math.cos(D)D") { vm, args in .double(Foundation.cos(vm.double(args, 0))) }
        register("java.lang.Math.tan(D)D") { vm, args in .double(Foundation.tan(vm.double(args, 0))) }
        register("java.lang.Math.atan2(DD)D") { vm, args in .double(Foundation.atan2(vm.double(args, 0), vm.double(args, 2))) }
        register("java.lang.Math.hypot(DD)D") { vm, args in .double(Foundation.hypot(vm.double(args, 0), vm.double(args, 2))) }
        register("java.lang.Math.toRadians(D)D") { vm, args in .double(vm.double(args, 0) * .pi / 180) }
        register("java.lang.Math.toDegrees(D)D") { vm, args in .double(vm.double(args, 0) * 180 / .pi) }
        register("java.lang.Math.signum(D)D") { vm, args in
            let value = vm.double(args, 0)
            return .double(value == 0 ? 0 : (value > 0 ? 1 : -1))
        }
        register("java.lang.Math.floorDiv(II)I") { vm, args in
            let left = Int(vm.int(args, 0)), right = Int(vm.int(args, 1))
            guard right != 0 else { throw InterpreterError.javaException("ArithmeticException: / by zero") }
            return .int(Int32(left / right))
        }
        for name in ["ceil", "floor", "round", "sqrt", "log", "log10", "abs"] {
            register("kotlin.math.MathKt.\(name)(D)D") { vm, args in
                let value = vm.double(args, 0)
                let result: Double
                switch name {
                case "ceil": result = Foundation.ceil(value)
                case "floor": result = Foundation.floor(value)
                case "round": result = Foundation.rint(value)
                case "sqrt": result = Foundation.sqrt(value)
                case "log": result = Foundation.log(value)
                case "log10": result = Foundation.log10(value)
                default: result = abs(value)
                }
                return .double(result)
            }
        }
        register("kotlin.math.MathKt.pow(DD)D") { vm, args in .double(Foundation.pow(vm.double(args, 0), vm.double(args, 2))) }
        register("kotlin.math.MathKt.roundToInt(D)I") { vm, args in .int(Int32(vm.double(args, 0).rounded())) }
        register("kotlin.math.MathKt.roundToLong(D)J") { vm, args in .long(Int64(vm.double(args, 0).rounded())) }
        register("java.time.format.DateTimeFormatterBuilder.parseDefaulting(Ljava/time/temporal/TemporalField;J)Ljava/time/format/DateTimeFormatterBuilder;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.time.TimeSource$Monotonic.markNow-z9LOYto()J") { _, _ in
            .long(Int64(DispatchTime.now().uptimeNanoseconds))
        }
        // A time mark is a reading of the monotonic clock, in nanoseconds, and
        // a duration added to it is another reading further on.
        register("kotlin.time.TimeSource$Monotonic$ValueTimeMark.plus-LRDsOJo(JJ)J") { vm, args in
            .long(vm.long(args, 0) &+ vm.long(args, 2))
        }
        register("kotlin.time.TimeSource$Monotonic$ValueTimeMark.minus-LRDsOJo(JJ)J") { vm, args in
            .long(vm.long(args, 0) &- vm.long(args, 2))
        }
        register("kotlin.time.TimeSource$Monotonic$ValueTimeMark.elapsedNow-UwyO8pc(J)J") { vm, args in
            .long(Int64(DispatchTime.now().uptimeNanoseconds) &- vm.long(args, 0))
        }
        // A value time mark boxed as an object, for the code that keeps one in a field: the
        // reading travels inside the box.
        register("kotlin.time.TimeSource$Monotonic$ValueTimeMark.box-impl(J)Lkotlin/time/TimeSource$Monotonic$ValueTimeMark;") { vm, args in
            .object(vm.allocateForeign(
                "kotlin.time.TimeSource$Monotonic$ValueTimeMark",
                NativeBox(UInt32(truncatingIfNeeded: vm.long(args, 0)))
            ))
        }
        register("kotlin.time.TimeSource$Monotonic$ValueTimeMark.unbox-impl(Lkotlin/time/TimeSource$Monotonic$ValueTimeMark;)J") { vm, args in
            .long(Int64(vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0))
        }

        // android.net.Uri: the encoding an extension asks for its queries.
        register("android.net.Uri.encode(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(NativeHttpUrl.encode(vm.text(args, 0))))
        }

        // The app's own version, as extensions that say who they are ask for it.
        register("eu.kanade.tachiyomi.AppInfo.getVersionName()Ljava/lang/String;") { vm, _ in
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.20.0"
            return .object(vm.stringHandle(version))
        }

        // Pairs
        register("kotlin.Pair.<init>(Ljava/lang/Object;Ljava/lang/Object;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Pair.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativePair(vm.handle(args, 1), vm.handle(args, 2))
            return .void
        }
        register("kotlin.Pair.equals(Ljava/lang/Object;)Z") { vm, args in
            guard let left = vm.payload(at: vm.handle(args, 0), as: NativePair.self),
                  let right = vm.payload(at: vm.handle(args, 1), as: NativePair.self) else {
                return .int(0)
            }
            return .int(vm.sameInstance(left.first, right.first) && vm.sameInstance(left.second, right.second) ? 1 : 0)
        }
        register("kotlin.Pair.hashCode()I") { vm, args in
            guard let pair = vm.payload(at: vm.handle(args, 0), as: NativePair.self) else {
                throw InterpreterError.malformed("Pair.hashCode")
            }
            return .int(31 &* vm.valueHash(pair.first) &+ vm.valueHash(pair.second))
        }
        for method in ["getFirst", "component1"] {
            register("kotlin.Pair.\(method)()Ljava/lang/Object;") { vm, args in
                guard let pair = vm.payload(at: vm.handle(args, 0), as: NativePair.self) else {
                    throw InterpreterError.malformed("Pair.\(method)")
                }
                return .object(pair.first)
            }
        }
        for method in ["getSecond", "component2"] {
            register("kotlin.Pair.\(method)()Ljava/lang/Object;") { vm, args in
                guard let pair = vm.payload(at: vm.handle(args, 0), as: NativePair.self) else {
                    throw InterpreterError.malformed("Pair.\(method)")
                }
                return .object(pair.second)
            }
        }
        register("kotlin.TuplesKt.to(Ljava/lang/Object;Ljava/lang/Object;)Lkotlin/Pair;") { vm, args in
            .object(vm.allocateForeign("kotlin.Pair", NativePair(vm.handle(args, 0), vm.handle(args, 1))))
        }

        // Lazy
        register("kotlin.LazyKt.lazy(Lkotlin/jvm/functions/Function0;)Lkotlin/Lazy;") { vm, args in
            .object(vm.allocateForeign("kotlin.Lazy", NativeLazy(vm.handle(args, 0))))
        }
        register("kotlin.LazyKt.lazy(Lkotlin/LazyThreadSafetyMode;Lkotlin/jvm/functions/Function0;)Lkotlin/Lazy;") { vm, args in
            .object(vm.allocateForeign("kotlin.Lazy", NativeLazy(vm.handle(args, 1))))
        }
        register("kotlin.LazyKt.lazyOf(Ljava/lang/Object;)Lkotlin/Lazy;") { vm, args in
            let handle = vm.allocateForeign("kotlin.Lazy", NativeLazy(0))
            vm.payload(at: handle, as: NativeLazy.self)?.value = vm.handle(args, 0)
            return .object(handle)
        }
        register("kotlin.Lazy.getValue()Ljava/lang/Object;") { vm, args in
            guard let lazy = vm.payload(at: vm.handle(args, 0), as: NativeLazy.self) else {
                throw InterpreterError.malformed("Lazy.getValue")
            }
            if let value = lazy.value { return .object(value) }
            let outcome = try vm.call(
                method: "invoke",
                descriptor: "()Ljava/lang/Object;",
                on: lazy.initializer
            )
            guard case .object(let handle) = outcome.value else {
                throw InterpreterError.malformed("Lazy initializer returned \(outcome.text)")
            }
            lazy.value = handle
            return .object(handle)
        }

        // Result
        register("kotlin.ResultKt.createFailure(Ljava/lang/Throwable;)Ljava/lang/Object;") { vm, args in
            .object(vm.allocateForeign("kotlin.Result$Failure", NativeFailure(vm.handle(args, 0))))
        }
        register("kotlin.ResultKt.throwOnFailure(Ljava/lang/Object;)V") { vm, args in
            let value = vm.handle(args, 0)
            if let failure = vm.payload(at: value, as: NativeFailure.self) {
                throw InterpreterError.javaException(vm.message(of: failure.throwable) ?? "an exception")
            }
            return .void
        }
        register("kotlin.Result.constructor-impl(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.Result.isSuccess-impl(Ljava/lang/Object;)Z") { vm, args in
            let value = vm.handle(args, 0)
            return .int(vm.payload(at: value, as: NativeFailure.self) == nil ? 1 : 0)
        }
        register("kotlin.Result.isFailure-impl(Ljava/lang/Object;)Z") { vm, args in
            let value = vm.handle(args, 0)
            return .int(vm.payload(at: value, as: NativeFailure.self) != nil ? 1 : 0)
        }
        register("kotlin.Result.getOrNull-impl(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.Result.exceptionOrNull-impl(Ljava/lang/Object;)Ljava/lang/Throwable;") { vm, args in
            let value = vm.handle(args, 0)
            if let failure = vm.payload(at: value, as: NativeFailure.self) {
                return .object(failure.throwable)
            }
            return .object(0)
        }

        // Enums
        register("java.lang.Enum.<init>(Ljava/lang/String;I)V") { vm, args in
            let handle = vm.handle(args, 0)
            guard handle != 0 else { throw InterpreterError.nullReference("Enum.<init>") }
            vm.foreign[handle] = NativeEnum(vm.text(args, 1), vm.int(args, 2))
            return .void
        }
        register("java.lang.Enum.name()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeEnum.self) else {
                throw InterpreterError.malformed("Enum.name")
            }
            return .object(vm.stringHandle(value.name))
        }
        register("java.lang.Enum.ordinal()I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeEnum.self) else {
                throw InterpreterError.malformed("Enum.ordinal")
            }
            return .int(value.ordinal)
        }
        register("java.lang.Enum.toString()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeEnum.self) else {
                return .object(vm.stringHandle(vm.describe(.object(vm.handle(args, 0)))))
            }
            return .object(vm.stringHandle(value.name))
        }
        register("java.lang.Enum.equals(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.handle(args, 0) == vm.handle(args, 1) ? 1 : 0)
        }
        register("java.lang.Enum.hashCode()I") { vm, args in
            .int(Int32(bitPattern: vm.handle(args, 0)))
        }
        register("java.lang.Enum.valueOf(Ljava/lang/Class;Ljava/lang/String;)Ljava/lang/Enum;") { vm, args in
            .object(vm.allocateForeign("java.lang.Enum", NativeEnum(vm.text(args, 2), 0)))
        }
        register("kotlin.enums.EnumEntriesKt.enumEntries([Ljava/lang/Enum;)Lkotlin/enums/EnumEntries;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words))
            }
            return .object(vm.listHandle([]))
        }

        // Boxes
        register("java.lang.Integer.valueOf(I)Ljava/lang/Integer;") { vm, args in
            .object(vm.allocateForeign("java.lang.Integer", NativeBox(UInt32(bitPattern: vm.int(args, 0)))))
        }
        register("java.lang.Integer.intValue()I") { vm, args in
            guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else {
                throw InterpreterError.malformed("Integer.intValue")
            }
            return .int(Int32(bitPattern: box.bits))
        }
        register("java.lang.Number.intValue()I") { vm, args in
            guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else {
                throw InterpreterError.malformed("Number.intValue")
            }
            return .int(Int32(bitPattern: box.bits))
        }
        register("java.lang.Boolean.valueOf(Z)Ljava/lang/Boolean;") { vm, args in
            .object(vm.allocateForeign("java.lang.Boolean", NativeBox(vm.int(args, 0) != 0 ? 1 : 0)))
        }
        register("java.lang.Boolean.booleanValue()Z") { vm, args in
            if let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) {
                return .int(box.bits != 0 ? 1 : 0)
            }
            if let enumerator = vm.payload(at: vm.handle(args, 0), as: NativeEnum.self) {
                return .int(enumerator.name.uppercased() == "TRUE" ? 1 : 0)
            }
            throw InterpreterError.malformed("Boolean.booleanValue")
        }

        // Numbers: reading them from text, ordering them, and printing them
        register("java.lang.ref.SoftReference.<init>(Ljava/lang/Object;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SoftReference.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBox(vm.handle(args, 1))
            return .void
        }
        for owner in ["java.util.concurrent.atomic.AtomicInteger", "java.util.concurrent.atomic.AtomicBoolean"] {
            for descriptor in ["()V", "(I)V", "(Z)V"] {
                register("\(owner).<init>\(descriptor)") { vm, args in
                    guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                    vm.foreign[vm.handle(args, 0)] = NativeBox(UInt32(bitPattern: vm.int(args, 1)))
                    return .void
                }
            }
            register("\(owner).get()I") { vm, args in
                .int(Int32(bitPattern: vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0))
            }
            register("\(owner).set(I)V") { vm, args in
                vm.foreign[vm.handle(args, 0)] = NativeBox(UInt32(bitPattern: vm.int(args, 1)))
                return .void
            }
            register("\(owner).getAndSet(I)I") { vm, args in
                let previous = vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0
                vm.foreign[vm.handle(args, 0)] = NativeBox(UInt32(bitPattern: vm.int(args, 1)))
                return .int(Int32(bitPattern: previous))
            }
            register("\(owner).incrementAndGet()I") { vm, args in
                let next = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) &+ 1
                vm.foreign[vm.handle(args, 0)] = NativeBox(next)
                return .int(Int32(bitPattern: next))
            }
            register("\(owner).decrementAndGet()I") { vm, args in
                let next = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) &- 1
                vm.foreign[vm.handle(args, 0)] = NativeBox(next)
                return .int(Int32(bitPattern: next))
            }
            register("\(owner).addAndGet(I)I") { vm, args in
                let next = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) &+ UInt32(bitPattern: vm.int(args, 1))
                vm.foreign[vm.handle(args, 0)] = NativeBox(next)
                return .int(Int32(bitPattern: next))
            }
            register("\(owner).getAndIncrement()I") { vm, args in
                let previous = vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0
                vm.foreign[vm.handle(args, 0)] = NativeBox(previous &+ 1)
                return .int(Int32(bitPattern: previous))
            }
            register("\(owner).compareAndSet(II)Z") { vm, args in
                let current = vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0
                if current == UInt32(bitPattern: vm.int(args, 1)) {
                    vm.foreign[vm.handle(args, 0)] = NativeBox(UInt32(bitPattern: vm.int(args, 2)))
                    return .int(1)
                }
                return .int(0)
            }
        }
        for owner in ["java.lang.ref.SoftReference", "java.lang.ref.WeakReference", "java.lang.ref.Reference"] {
            register("\(owner).get()Ljava/lang/Object;") { vm, args in
                guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else { return .object(0) }
                return .object(box.bits)
            }
        }
        register("java.util.concurrent.atomic.AtomicReference.<init>(Ljava/lang/Object;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AtomicReference.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBox(vm.handle(args, 1))
            return .void
        }
        register("java.util.concurrent.atomic.AtomicReference.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AtomicReference.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBox(0)
            return .void
        }
        register("java.util.concurrent.atomic.AtomicReference.get()Ljava/lang/Object;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0)
        }
        register("java.util.concurrent.atomic.AtomicReference.set(Ljava/lang/Object;)V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeBox(vm.handle(args, 1))
            return .void
        }
        register("java.util.concurrent.atomic.AtomicReference.compareAndSet(Ljava/lang/Object;Ljava/lang/Object;)Z") { vm, args in
            let current = vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0
            if current == vm.handle(args, 1) {
                vm.foreign[vm.handle(args, 0)] = NativeBox(vm.handle(args, 2))
                return .int(1)
            }
            return .int(0)
        }
        for descriptor in ["(I)V", "(IZ)V"] {
            register("java.util.concurrent.Semaphore.<init>\(descriptor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Semaphore.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeBox(UInt32(bitPattern: vm.int(args, 1)))
                return .void
            }
        }
        register("java.util.concurrent.Semaphore.acquire()V") { vm, args in
            let permits = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) &- 1
            vm.foreign[vm.handle(args, 0)] = NativeBox(permits)
            return .void
        }
        register("java.util.concurrent.Semaphore.release()V") { vm, args in
            let permits = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) &+ 1
            vm.foreign[vm.handle(args, 0)] = NativeBox(permits)
            return .void
        }
        register("java.util.concurrent.Semaphore.tryAcquire()Z") { vm, args in
            let permits = vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0
            if permits > 0 {
                vm.foreign[vm.handle(args, 0)] = NativeBox(permits &- 1)
                return .int(1)
            }
            return .int(0)
        }
        register("java.math.BigDecimal.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigDecimal.<init>") }
            let text = vm.text(args, 1)
            guard Decimal(string: text) != nil else {
                throw InterpreterError.javaException("NumberFormatException: Character \(text) is not a decimal number.")
            }
            vm.foreign[vm.handle(args, 0)] = NativeDecimal(text)
            return .void
        }
        register("java.math.BigDecimal.compareTo(Ljava/math/BigDecimal;)I") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeDecimal.self)?.value ?? 0
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.math.BigDecimal.toDouble()D") { vm, args in
            let decimal = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)
            return .double(decimal.map { NSDecimalNumber(decimal: $0.value).doubleValue } ?? 0)
        }
        register("java.math.BigDecimal.doubleValue()D") { vm, args in
            let decimal = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)
            return .double(decimal.map { NSDecimalNumber(decimal: $0.value).doubleValue } ?? 0)
        }
        register("java.math.BigDecimal.intValue()I") { vm, args in
            let decimal = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)
            return .int(Int32(clamping: decimal.map { NSDecimalNumber(decimal: $0.value).intValue } ?? 0))
        }
        register("java.math.BigDecimal.longValue()J") { vm, args in
            let decimal = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)
            return .long(decimal.map { NSDecimalNumber(decimal: $0.value).int64Value } ?? 0)
        }
        register("java.math.BigDecimal.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.text ?? "0"))
        }
        register("java.math.BigDecimal.toPlainString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.text ?? "0"))
        }
        register("java.math.BigDecimal.add(Ljava/math/BigDecimal;)Ljava/math/BigDecimal;") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeDecimal.self)?.value ?? 0
            return .object(vm.allocateForeign("java.math.BigDecimal", NativeDecimal(left + right)))
        }
        register("java.math.BigDecimal.subtract(Ljava/math/BigDecimal;)Ljava/math/BigDecimal;") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeDecimal.self)?.value ?? 0
            return .object(vm.allocateForeign("java.math.BigDecimal", NativeDecimal(left - right)))
        }
        register("java.math.BigDecimal.multiply(Ljava/math/BigDecimal;)Ljava/math/BigDecimal;") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeDecimal.self)?.value ?? 0
            return .object(vm.allocateForeign("java.math.BigDecimal", NativeDecimal(left * right)))
        }
        register("java.math.BigDecimal.divide(Ljava/math/BigDecimal;)Ljava/math/BigDecimal;") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeDecimal.self)?.value ?? 0
            guard right != 0 else { throw InterpreterError.javaException("ArithmeticException: Division by zero") }
            return .object(vm.allocateForeign("java.math.BigDecimal", NativeDecimal(left / right)))
        }
        for (name, descriptor, scaleIndex, modeIndex) in [
            ("setScale", "(ILjava/math/RoundingMode;)Ljava/math/BigDecimal;", 1, 2),
            ("setScale", "(I)Ljava/math/BigDecimal;", 1, -1),
        ] {
            register("java.math.BigDecimal.\(name)\(descriptor)") { vm, args in
                let value = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
                let scale = Int16(truncatingIfNeeded: vm.int(args, scaleIndex))
                let rounding = modeIndex >= 0
                    ? vm.payload(at: vm.handle(args, modeIndex), as: NativeEnum.self)?.name ?? "HALF_UP"
                    : "HALF_UP"
                let mode: NSDecimalNumber.RoundingMode
                switch rounding {
                case "DOWN": mode = .down
                case "UP": mode = .up
                case "FLOOR": mode = .down
                case "CEILING": mode = .up
                default: mode = .plain
                }
                let handler = NSDecimalNumberHandler(
                    roundingMode: mode,
                    scale: scale,
                    raiseOnExactness: false,
                    raiseOnOverflow: false,
                    raiseOnUnderflow: false,
                    raiseOnDivideByZero: false
                )
                let rounded = NSDecimalNumber(decimal: value).rounding(accordingToBehavior: handler)
                return .object(vm.allocateForeign("java.math.BigDecimal", NativeDecimal(rounded.decimalValue)))
            }
        }
        register("java.math.BigDecimal.signum()I") { vm, args in
            let value = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.value ?? 0
            return .int(value == 0 ? 0 : (value > 0 ? 1 : -1))
        }
        register("java.math.BigDecimal.stripTrailingZeros()Ljava/math/BigDecimal;") { vm, args in
            let text = vm.payload(at: vm.handle(args, 0), as: NativeDecimal.self)?.text ?? "0"
            var pieces = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            if pieces.count == 2 {
                var fraction = pieces[1]
                while fraction.hasSuffix("0") { fraction.removeLast() }
                pieces[1] = fraction
                if fraction.isEmpty { pieces.removeLast() }
            }
            let trimmed = pieces.joined(separator: ".")
            return .object(vm.allocateForeign("java.math.BigDecimal", NativeDecimal(trimmed.isEmpty ? "0" : trimmed)))
        }
        register("java.lang.Integer.parseInt(Ljava/lang/String;)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int32(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .int(value)
        }
        register("java.lang.Integer.parseInt(Ljava/lang/String;I)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            return .int(Int32(text, radix: Int(vm.int(args, 1))) ?? 0)
        }
        register("java.lang.Integer.compare(II)I") { vm, args in
            let left = vm.int(args, 0)
            let right = vm.int(args, 1)
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Integer.toString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.int(args, 0))))
        }
        register("java.lang.Integer.toHexString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt32(bitPattern: vm.int(args, 0)), radix: 16)))
        }
        register("java.lang.Long.parseLong(Ljava/lang/String;)J") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .long(value)
        }
        register("java.lang.Long.compare(JJ)I") { vm, args in
            let left = vm.long(args, 0)
            let right = vm.long(args, 2)
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Long.toString(J)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.long(args, 0))))
        }
        register("java.lang.Float.parseFloat(Ljava/lang/String;)F") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Float(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .float(value)
        }
        register("java.lang.Float.compare(FF)I") { vm, args in
            let left = Float(bitPattern: vm.handle(args, 0))
            let right = Float(bitPattern: vm.handle(args, 1))
            if left.isNaN || right.isNaN { return .int(left.isNaN ? (right.isNaN ? 0 : 1) : -1) }
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Float.isNaN(F)Z") { vm, args in
            .int(Float(bitPattern: vm.handle(args, 0)).isNaN ? 1 : 0)
        }
        register("java.lang.Float.isInfinite(F)Z") { vm, args in
            .int(Float(bitPattern: vm.handle(args, 0)).isInfinite ? 1 : 0)
        }
        register("java.lang.Float.toString(F)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(Float(bitPattern: vm.handle(args, 0)))))
        }
        register("java.lang.Double.parseDouble(Ljava/lang/String;)D") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Double(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .double(value)
        }
        register("java.lang.Double.compare(DD)I") { vm, args in
            let left = vm.double(args, 0)
            let right = vm.double(args, 2)
            if left.isNaN || right.isNaN { return .int(left.isNaN ? (right.isNaN ? 0 : 1) : -1) }
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Double.isNaN(D)Z") { vm, args in
            .int(vm.double(args, 0).isNaN ? 1 : 0)
        }
        register("java.lang.Double.isInfinite(D)Z") { vm, args in
            .int(vm.double(args, 0).isInfinite ? 1 : 0)
        }
        register("java.lang.Double.toString(D)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.double(args, 0))))
        }
        register("java.lang.Float.valueOf(F)Ljava/lang/Float;") { vm, args in
            .object(vm.allocateForeign("java.lang.Float", NativeBox(vm.handle(args, 0))))
        }
        register("java.lang.Float.floatValue()F") { vm, args in
            guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else { return .float(0) }
            return .float(Float(bitPattern: box.bits))
        }

        // java.lang.Object
        register("java.lang.Throwable.getMessage()Ljava/lang/String;") { vm, args in
            guard let thrown = vm.payload(at: vm.handle(args, 0), as: NativeThrowable.self),
                  let message = thrown.message
            else { return .object(0) }
            return .object(vm.stringHandle(message))
        }
        register("java.lang.Throwable.toString()Ljava/lang/String;") { vm, args in
            let message = vm.payload(at: vm.handle(args, 0), as: NativeThrowable.self)?.message ?? ""
            return .object(vm.stringHandle(message))
        }
        register("java.lang.Object.toString()Ljava/lang/String;") { vm, args in
            let handle = vm.handle(args, 0)
            if let text = vm.string(at: handle) { return .object(vm.stringHandle(text)) }
            return .object(vm.stringHandle(vm.describe(.object(handle))))
        }
        register("java.lang.Object.equals(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.handle(args, 0) == vm.handle(args, 1) ? 1 : 0)
        }
        register("java.lang.Object.hashCode()I") { vm, args in
            .int(Int32(bitPattern: vm.handle(args, 0)))
        }
        register("java.util.Objects.toString(Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.stringValue(of: vm.handle(args, 0))))
        }
        register("java.util.Objects.toString(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else {
                if let fallback = vm.string(at: vm.handle(args, 1)) { return .object(vm.stringHandle(fallback)) }
                return .object(vm.stringHandle("null"))
            }
            return .object(vm.stringHandle(vm.stringValue(of: value)))
        }
        register("java.util.Objects.requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else { throw InterpreterError.nullReference("Objects.requireNonNull") }
            return .object(value)
        }
        register("java.util.Objects.requireNonNull(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else { throw InterpreterError.javaException(vm.stringValue(of: vm.handle(args, 1))) }
            return .object(value)
        }
        register("java.lang.Object.clone()Ljava/lang/Object;") { vm, args in
            let handle = vm.handle(args, 0)
            guard let object = vm.object(at: handle) else { return .object(0) }
            switch object {
            case .instance(let instance):
                let copy = HeapInstance(className: instance.className)
                copy.fields = instance.fields
                return .object(vm.allocate(.instance(copy)))
            default:
                return .object(handle)
            }
        }
        register("java.lang.Class.getSimpleName()Ljava/lang/String;") { vm, args in
            let handle = vm.handle(args, 0)
            if case .classObject(let descriptor)? = vm.object(at: handle) {
                let name = DexFile.className(from: descriptor)
                return .object(vm.stringHandle(name.split(separator: ".").last.map(String.init) ?? name))
            }
            return .object(vm.stringHandle(""))
        }
        register("java.lang.Class.getName()Ljava/lang/String;") { vm, args in
            let handle = vm.handle(args, 0)
            if case .classObject(let descriptor)? = vm.object(at: handle) {
                return .object(vm.stringHandle(DexFile.className(from: descriptor)))
            }
            return .object(vm.stringHandle(""))
        }
        register("java.lang.Class.getClassLoader()Ljava/lang/ClassLoader;") { vm, _ in
            .object(vm.allocateForeign("java.lang.ClassLoader", NSNull()))
        }
        register("java.lang.Class.forName(Ljava/lang/String;)Ljava/lang/Class;") { vm, args in
            .object(vm.classHandle(vm.text(args, 0)))
        }

        // Throwables
        register("java.lang.Throwable.getMessage()Ljava/lang/String;") { vm, args in
            guard let throwable = vm.payload(at: vm.handle(args, 0), as: NativeThrowable.self),
                  let message = throwable.message
            else { return .object(0) }
            return .object(vm.stringHandle(message))
        }
        register("java.lang.Throwable.toString()Ljava/lang/String;") { vm, args in
            let message = vm.payload(at: vm.handle(args, 0), as: NativeThrowable.self)?.message ?? ""
            return .object(vm.stringHandle(message))
        }
        register("java.lang.Throwable.setStackTrace([Ljava/lang/StackTraceElement;)V") { _, _ in
            .void
        }
        register("java.lang.Throwable.getStackTrace()[Ljava/lang/StackTraceElement;") { vm, _ in
            .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/StackTraceElement;", words: []))))
        }
        register("java.lang.Throwable.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Throwable.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThrowable(nil)
            return .void
        }
        register("java.lang.Throwable.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Throwable.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.string(at: vm.handle(args, 1)))
            return .void
        }
        register("java.lang.Throwable.<init>(Ljava/lang/Throwable;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Throwable.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThrowable(nil)
            return .void
        }
        for owner in [
            "java.lang.Exception", "java.lang.IllegalStateException", "java.lang.IllegalArgumentException",
            "java.io.IOException", "kotlin.NoWhenBranchMatchedException", "java.lang.RuntimeException",
            "java.lang.UnsupportedOperationException", "java.lang.ClassCastException",
            "java.lang.NullPointerException", "java.lang.ArithmeticException",
            "java.lang.IndexOutOfBoundsException", "java.lang.ArrayIndexOutOfBoundsException",
            "java.lang.NumberFormatException", "java.lang.NoSuchElementException",
            "okhttp3.ProtocolException", "java.net.SocketTimeoutException", "java.net.UnknownHostException",
            "javax.net.ssl.SSLException", "kotlin.NotImplementedError", "java.lang.Error",
        ] {
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(nil)
                return .void
            }
            register("\(owner).<init>(Ljava/lang/String;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.string(at: vm.handle(args, 1)))
                return .void
            }
            register("\(owner).<init>(Ljava/lang/Throwable;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(nil)
                return .void
            }
            register("\(owner).<init>(Ljava/lang/String;Ljava/lang/Throwable;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.string(at: vm.handle(args, 1)))
                return .void
            }
        }
        register("java.lang.Throwable.printStackTrace()V") { _, _ in .void }
        register("java.lang.Throwable.printStackTrace(Ljava/io/PrintStream;)V") { _, _ in .void }
        register("java.io.IOException.<init>(Ljava/lang/String;Ljava/lang/Throwable;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("IOException.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.string(at: vm.handle(args, 1)))
            return .void
        }
        register("eu.kanade.tachiyomi.network.HttpException.<init>(I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("HttpException.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThrowable("HTTP \(vm.int(args, 1))")
            return .void
        }
        register("eu.kanade.tachiyomi.network.HttpException.<init>(ILjava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("HttpException.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.string(at: vm.handle(args, 2)) ?? "HTTP \(vm.int(args, 1))")
            return .void
        }
        register("kotlin.io.CloseableKt.closeFinally(Ljava/io/Closeable;Ljava/lang/Throwable;)V") { _, _ in
            .void
        }
        register("java.io.InputStream.close()V") { _, _ in
            .void
        }

        // kotlin.time.Duration
        register("kotlin.time.Duration$Companion.getZERO-UwyO8pc()J") { _, _ in .long(0) }
        register("kotlin.time.Duration.minus-LRDsOJo(JJ)J") { vm, args in .long(vm.long(args, 0) - vm.long(args, 2)) }
        register("kotlin.time.Duration.plus-LRDsOJo(JJ)J") { vm, args in .long(vm.long(args, 0) + vm.long(args, 2)) }
        register("kotlin.time.Duration.box-impl(J)Lkotlin/time/Duration;") { vm, args in
            .object(vm.allocateForeign("kotlin.time.Duration", NativeDuration(vm.long(args, 0))))
        }
        register("kotlin.time.Duration.unbox-impl()J") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self) else { return .long(0) }
            return .long(value.nanoseconds)
        }
        register("kotlin.time.DurationKt.toDuration(JLkotlin/time/DurationUnit;)J") { vm, args in
            .long(vm.long(args, 0))
        }
        register("kotlin.time.DurationKt.toDuration(ILkotlin/time/DurationUnit;)J") { vm, args in
            .long(Int64(vm.int(args, 0)))
        }

        // java.util.Locale
        register("kotlin.uuid.Uuid$Companion.random()Lkotlin/uuid/Uuid;") { vm, _ in
            .object(vm.allocateForeign("kotlin.uuid.Uuid", UUID().uuidString.lowercased()))
        }
        register("kotlin.uuid.Uuid.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: String.self) ?? ""))
        }
        register("kotlin.uuid.Uuid.toHexString-qt1fo60(Lkotlin/uuid/Uuid$HexFormat;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle((vm.payload(at: vm.handle(args, 0), as: String.self) ?? "").replacingOccurrences(of: "-", with: "")))
        }
        register("java.time.Year.now()Ljava/time/Year;") { vm, _ in
            let year = Int32(Calendar.current.component(.year, from: Date()))
            return .object(vm.allocateForeign("java.time.Year", NativeBox(UInt32(bitPattern: year))))
        }
        register("java.time.Year.getValue()I") { vm, args in
            guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else { return .int(0) }
            return .int(Int32(bitPattern: box.bits))
        }
        register("java.time.Year.toString()Ljava/lang/String;") { vm, args in
            guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else { return .object(vm.stringHandle("")) }
            return .object(vm.stringHandle(String(Int32(bitPattern: box.bits))))
        }
        register("java.util.Locale.forLanguageTag(Ljava/lang/String;)Ljava/util/Locale;") { vm, args in
            .object(vm.allocateForeign("java.util.Locale", NativeLocale(vm.text(args, 0))))
        }
        register("java.util.Locale.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Locale.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeLocale(vm.text(args, 1))
            return .void
        }
        register("java.util.Locale.getLanguage()Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(locale.language))
        }
        register("java.util.Locale.getCountry()Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(locale.country))
        }
        register("java.util.Locale.toLanguageTag()Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(locale.tag))
        }
        register("java.util.Locale.getISO3Language()Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(locale.language))
        }
        register("java.util.Locale.getDefault()Ljava/util/Locale;") { vm, _ in
            .object(vm.allocateForeign("java.util.Locale", NativeLocale("en")))
        }
        register("java.util.Locale.getDisplayLanguage(Ljava/util/Locale;)Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            let language = Locale(identifier: locale.tag).localizedString(forLanguageCode: locale.language) ?? locale.language
            return .object(vm.stringHandle(language.prefix(1).uppercased() + language.dropFirst()))
        }
        register("java.util.Locale.getDisplayName(Ljava/util/Locale;)Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(LocaleNames.displayName(of: locale)))
        }
        register("java.util.Locale.getDisplayName()Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self) else {
                return .object(vm.stringHandle(""))
            }
            return .object(vm.stringHandle(LocaleNames.displayName(of: locale)))
        }
        register("java.util.Locale.getDisplayCountry(Ljava/util/Locale;)Ljava/lang/String;") { vm, args in
            guard let locale = vm.payload(at: vm.handle(args, 0), as: NativeLocale.self),
                  !locale.country.isEmpty
            else { return .object(vm.stringHandle("")) }
            let region = Locale(identifier: locale.tag).localizedString(forRegionCode: locale.country) ?? locale.country
            return .object(vm.stringHandle(region))
        }
        register("java.util.Locale$Companion.getDefault()Ljava/util/Locale;") { vm, _ in
            .object(vm.allocateForeign("java.util.Locale", NativeLocale("en")))
        }
        register("java.util.Locale$Builder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Locale.Builder") }
            vm.foreign[vm.handle(args, 0)] = NativeLocaleBuilder()
            return .void
        }
        for field in ["Language", "Region", "Script", "Variant"] {
            register("java.util.Locale$Builder.set\(field)(Ljava/lang/String;)Ljava/util/Locale$Builder;") { vm, args in
                guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeLocaleBuilder.self) else {
                    throw InterpreterError.malformed("Locale.Builder.set\(field)")
                }
                let text = vm.text(args, 1)
                if field == "Language" { builder.language = text }
                if field == "Region" { builder.region = text }
                return .object(vm.handle(args, 0))
            }
        }
        register("java.util.Locale$Builder.setLanguageTag(Ljava/lang/String;)Ljava/util/Locale$Builder;") { vm, args in
            guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeLocaleBuilder.self) else {
                throw InterpreterError.malformed("Locale.Builder.setLanguageTag")
            }
            builder.tag = vm.text(args, 1)
            return .object(vm.handle(args, 0))
        }
        register("java.util.Locale$Builder.setLocale(Ljava/util/Locale;)Ljava/util/Locale$Builder;") { vm, args in
            guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeLocaleBuilder.self) else {
                throw InterpreterError.malformed("Locale.Builder.setLocale")
            }
            builder.tag = vm.payload(at: vm.handle(args, 1), as: NativeLocale.self)?.tag ?? ""
            return .object(vm.handle(args, 0))
        }
        register("java.util.Locale$Builder.build()Ljava/util/Locale;") { vm, args in
            guard let builder = vm.payload(at: vm.handle(args, 0), as: NativeLocaleBuilder.self) else {
                throw InterpreterError.malformed("Locale.Builder.build")
            }
            return .object(vm.allocateForeign("java.util.Locale", NativeLocale(builder.localeTag)))
        }
        // The phone's locales, as Android hands them over: one, English.
        register("android.os.LocaleList.getDefault()Landroid/os/LocaleList;") { vm, _ in
            let locale = vm.allocateForeign("java.util.Locale", NativeLocale("en"))
            return .object(vm.allocateForeign("android.os.LocaleList", NativeList([locale])))
        }
        register("android.os.LocaleList.<init>([Ljava/util/Locale;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("LocaleList.<init>") }
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                items = array.words
            }
            vm.foreign[vm.handle(args, 0)] = NativeList(items)
            return .void
        }
        register("android.os.LocaleList.get(I)Ljava/util/Locale;") { vm, args in
            let list = try vm.list(args, 0, "LocaleList.get")
            let index = Int(vm.int(args, 1))
            return .object(list.items.indices.contains(index) ? list.items[index] : 0)
        }
        register("android.os.LocaleList.size()I") { vm, args in
            .int(Int32(try vm.list(args, 0, "LocaleList.size").items.count))
        }
        register("android.os.LocaleList.isEmpty()Z") { vm, args in
            .int(try vm.list(args, 0, "LocaleList.isEmpty").items.isEmpty ? 1 : 0)
        }
        register("android.os.LocaleList.getFirstMatch([Ljava/lang/String;)Ljava/util/Locale;") { vm, args in
            .object(vm.allocateForeign("java.util.Locale", NativeLocale("en")))
        }

        // kotlinx.serialization
        register("kotlinx.serialization.json.JsonObject.<init>(Ljava/util/Map;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("JsonObject.<init>")
            }
            let json = NativeJson(kind: .object)
            if let map = vm.payload(at: vm.handle(args, 1), as: NativeMap.self) {
                json.members = map.entries.map { entry in (key: entry.key, value: entry.value) }
            }
            vm.foreign[vm.handle(args, 0)] = json
            return .void
        }
        register("kotlinx.serialization.json.JsonObject.get(Ljava/lang/String;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            guard let json = vm.payload(at: vm.handle(args, 0), as: NativeJson.self), json.kind == .object else {
                return .object(0)
            }
            return .object(json.member(vm.text(args, 1)) ?? 0)
        }
        register("kotlinx.serialization.json.JsonArray.<init>(Ljava/util/List;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("JsonArray.<init>")
            }
            let json = NativeJson(kind: .array)
            if let list = vm.payload(at: vm.handle(args, 1), as: NativeList.self) {
                json.elements = list.items
            }
            vm.foreign[vm.handle(args, 0)] = json
            return .void
        }
        register("java.net.URLEncoder.encode(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_*")
            let encoded = (text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text)
                .replacingOccurrences(of: "%20", with: "+")
            return .object(vm.stringHandle(encoded))
        }
    }

    // MARK: - Helpers

    func map(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeMap {
        if let map = payload(at: handle(arguments, index), as: NativeMap.self) { return map }
        // A JsonObject is a map as well: it answers the reads from its members.
        if let json = jsonElement(at: handle(arguments, index)), json.kind == .object {
            let map = NativeMap()
            for member in json.members { map.entries[member.key] = member.value }
            return map
        }
        throw InterpreterError.malformed("\(name) on a value that is not a map")
    }

    func sequenceItems(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> [UInt32] {
        let handle = handle(arguments, index)
        if let sequence = payload(at: handle, as: NativeSequence.self) { return sequence.items }
        if let list = payload(at: handle, as: NativeList.self) { return list.items }
        if let json = jsonElement(at: handle), json.kind == .array { return json.elements }
        if case .array(let array)? = object(at: handle) { return array.words }
        return []
    }

    func continuation(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeContinuation {
        guard let continuation = payload(at: handle(arguments, index), as: NativeContinuation.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a continuation")
        }
        return continuation
    }

    func message(of handle: UInt32) -> String? {
        payload(at: handle, as: NativeThrowable.self)?.message
    }

    /// The hash of a value Kotlin compares by content and keeps in sets and maps.
    func valueHash(_ handle: UInt32) -> Int32 {
        if handle == 0 { return 0 }
        if let text = string(at: handle) {
            var hash: Int32 = 0
            for unit in text.utf16 {
                hash = 31 &* hash &+ Int32(bitPattern: UInt32(unit))
            }
            return hash
        }
        if let box = payload(at: handle, as: NativeBox.self) {
            return Int32(bitPattern: UInt32(truncatingIfNeeded: box.bits))
        }
        if let pair = payload(at: handle, as: NativePair.self) {
            return 31 &* valueHash(pair.first) &+ valueHash(pair.second)
        }
        if let triple = payload(at: handle, as: NativeTriple.self) {
            let first = 31 &* valueHash(triple.first) &+ valueHash(triple.second)
            return 31 &* first &+ valueHash(triple.third)
        }
        if let duration = payload(at: handle, as: NativeDuration.self) {
            return Int32(truncatingIfNeeded: duration.nanoseconds)
        }
        return Int32(bitPattern: handle)
    }

    /// Orders two of the values Kotlin compares: a number, a duration, a string.
    func compareValues(_ lhs: UInt32, _ rhs: UInt32) -> Int32 {
        if let left = payload(at: lhs, as: NativeDuration.self),
           let right = payload(at: rhs, as: NativeDuration.self) {
            return left.nanoseconds == right.nanoseconds ? 0 : (left.nanoseconds < right.nanoseconds ? -1 : 1)
        }
        if let left = payload(at: lhs, as: NativeBox.self),
           let right = payload(at: rhs, as: NativeBox.self) {
            let a = Int32(bitPattern: left.bits)
            let b = Int32(bitPattern: right.bits)
            return a == b ? 0 : (a < b ? -1 : 1)
        }
        if let left = string(at: lhs), let right = string(at: rhs) {
            if left == right { return 0 }
            return left < right ? -1 : 1
        }
        return 0
    }
}
