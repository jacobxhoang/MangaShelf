//
//  StandIns.swift
//  MangaShelf
//
//  What the interpreter answers when an extension calls a library: the Kotlin
//  standard library as compiled code uses it, java.lang and java.util types,
//  and the coroutine machinery a suspend function is compiled into. Each one
//  is deliberately small: it does what the extension's code needs of it and
//  reports anything else by name.
//

import Foundation

// MARK: - Payloads

final class NativeList {
    var items: [UInt32]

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

    init(_ pattern: String) {
        self.pattern = pattern
        regex = try? NSRegularExpression(pattern: pattern, options: [])
    }
}

final class NativeMatchResult {
    let groups: [String]

    init(_ groups: [String]) {
        self.groups = groups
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

final class NativePreferences {
    var booleans: [String: Bool] = [:]
    var strings: [String: String] = [:]
    var integers: [String: Int32] = [:]
    var longs: [String: Int64] = [:]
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

    func list(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeList {
        let listHandle = handle(arguments, index)
        if let list = payload(at: listHandle, as: NativeList.self) { return list }
        // A JsonArray is a list too: its elements answer the reads.
        if let json = jsonElement(at: listHandle), json.kind == .array {
            return NativeList(json.elements)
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
            var hash: Int32 = 0
            for unit in vm.text(args, 0).utf16 {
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
            let characters = Array(vm.text(args, 0))
            let start = min(max(Int(vm.int(args, 1)), 0), characters.count)
            return .object(vm.stringHandle(String(characters[start...])))
        }
        register("java.lang.String.substring(II)Ljava/lang/String;") { vm, args in
            let characters = Array(vm.text(args, 0))
            let start = min(max(Int(vm.int(args, 1)), 0), characters.count)
            let end = min(max(Int(vm.int(args, 2)), start), characters.count)
            return .object(vm.stringHandle(String(characters[start..<end])))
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
            let units = Array(vm.text(args, 0).utf16)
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
            .object(vm.stringHandle(vm.text(args, 1)))
        }
        register("java.lang.String.format(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0)))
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
                    if suffix.hasPrefix("$default"), vm.int(args, 3) & 4 != 0 {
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
            if vm.int(args, 3) & 4 != 0 { missing = text }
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
            vm.foreign[vm.handle(args, 0)] = NativeRegex(vm.text(args, 1))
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
                let matchResult = vm.allocateForeign("kotlin.text.MatchResult", NativeMatchResult(groups))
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
            return .object(vm.allocateForeign("kotlin.text.MatchResult", NativeMatchResult(groups)))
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
            return .object(vm.allocateForeign("kotlin.text.MatchResult", NativeMatchResult(groups)))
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
        }

        // kotlin.collections
        register("kotlin.collections.CollectionsKt.emptyList()Ljava/util/List;") { vm, _ in
            .object(vm.listHandle([]))
        }
        register("kotlin.collections.SetsKt.setOf([Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .object(vm.listHandle(array.words))
            }
            return .object(vm.listHandle([]))
        }
        register("kotlin.collections.SetsKt.setOf(Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            .object(vm.listHandle([vm.handle(args, 0)]))
        }
        register("kotlin.collections.SetsKt.emptySet()Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle([]))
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
        register("kotlin.time.Instant.toEpochMilliseconds()J") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeDuration.self) else { return .long(0) }
            return .long(value.nanoseconds)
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
            guard vm.hasMethod(ofType: descriptor, name: name, parameters: parameters) else {
                throw InterpreterError.javaException("NoSuchMethodException: \(DexFile.className(from: descriptor)).\(name)\(parameters)")
            }
            return .object(vm.runtimeInstance("java.lang.reflect.Method"))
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
        register("java.lang.reflect.Method.getName()Ljava/lang/String;") { _, _ in
            .object(0)
        }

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
                return vm.allocateForeign("kotlin.text.MatchResult", NativeMatchResult(groups))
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
        register("java.lang.Math.min(DD)D") { vm, args in .double(min(vm.double(args, 0), vm.double(args, 1))) }
        register("java.lang.Math.max(DD)D") { vm, args in .double(max(vm.double(args, 0), vm.double(args, 1))) }
        register("java.time.format.DateTimeFormatterBuilder.parseDefaulting(Ljava/time/temporal/TemporalField;J)Ljava/time/format/DateTimeFormatterBuilder;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.time.TimeSource$Monotonic.markNow-z9LOYto()J") { _, _ in
            .long(Int64(DispatchTime.now().uptimeNanoseconds))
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
        for owner in ["java.lang.Exception", "java.lang.IllegalStateException", "java.lang.IllegalArgumentException", "java.io.IOException", "kotlin.NoWhenBranchMatchedException", "java.lang.RuntimeException"] {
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
        }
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
        register("java.util.Locale$Companion.getDefault()Ljava/util/Locale;") { vm, _ in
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
