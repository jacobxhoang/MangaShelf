//
//  StandInsJavaCore.swift
//  Tachidoku
//
//  The java.lang and java.util calls extensions reach for most beyond the
//  first stand-ins: the rest of String, CharSequence and the builders, the
//  boxed number types, Math, System, Objects, Arrays and Collections.
//

import Foundation

/// A java.nio.charset.Charset: the canonical name is all the runtime needs.
final class NativeCharset {
    let name: String

    init(_ name: String) {
        self.name = name
    }
}

extension VirtualMachine {
    // MARK: - Shared reading

    /// The text any CharSequence carries: a string, a StringBuilder or a
    /// StringBuffer, or another object's own string form.
    func broadSequenceText(_ handle: UInt32) -> String {
        if let text = string(at: handle) { return text }
        if let builder = payload(at: handle, as: NativeStringBuilder.self) { return builder.text }
        if handle == 0 { return "" }
        return stringValue(of: handle)
    }

    func broadSequenceText(_ arguments: [UInt32], _ index: Int) -> String {
        broadSequenceText(handle(arguments, index))
    }

    /// The UTF-16 units of any CharSequence, the way Java indexes text.
    func broadUTF16(_ handle: UInt32) -> [UInt16] {
        if let units = utf16(at: handle) { return units }
        return Array(broadSequenceText(handle).utf16)
    }

    func broadSlice(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
        let lower = min(max(start, 0), units.count)
        let upper = min(max(end, lower), units.count)
        return String(decoding: units[lower..<upper], as: UTF16.self)
    }

    func broadSlice(_ text: String, _ start: Int, _ end: Int) -> String {
        broadSlice(Array(text.utf16), start, end)
    }

    func javaStringArray(_ values: [String]) -> UInt32 {
        let words = values.map { stringHandle($0) }
        return allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/String;", words: words)))
    }

    func javaCharArray(_ handle: UInt32, from start: Int? = nil, to end: Int? = nil) -> String {
        guard case .array(let array)? = object(at: handle) else { return "" }
        let lower = min(max(start ?? 0, 0), array.words.count)
        let upper = min(max(end ?? array.words.count, lower), array.words.count)
        let units = array.words[lower..<upper].map { UInt16(truncatingIfNeeded: $0) }
        return String(decoding: units, as: UTF16.self)
    }

    func broadFloatValue(_ handle: UInt32) -> Float {
        if let box = payload(at: handle, as: NativeDoubleBox.self) { return Float(box.value) }
        if let box = payload(at: handle, as: NativeBox.self),
           case .instance(let instance)? = object(at: handle),
           instance.className == "java.lang.Float" {
            return Float(bitPattern: box.bits)
        }
        return Float(doubleOf(handle))
    }

    // MARK: - String semantics

    func javaCompare(_ lhs: String, _ rhs: String) -> Int32 {
        let left = Array(lhs.utf16)
        let right = Array(rhs.utf16)
        let shared = min(left.count, right.count)
        var index = 0
        while index < shared {
            if left[index] != right[index] { return Int32(left[index]) - Int32(right[index]) }
            index += 1
        }
        return Int32(left.count - right.count)
    }

    func javaIndexOf(_ text: String, _ needle: String, from start: Int) -> Int32 {
        let haystack = text as NSString
        let search = needle as NSString
        let length = haystack.length
        let position = min(max(start, 0), length)
        if search.length == 0 { return Int32(min(position, length)) }
        let found = haystack.range(
            of: needle,
            options: [],
            range: NSRange(location: position, length: length - position)
        )
        return found.location == NSNotFound ? -1 : Int32(found.location)
    }

    func javaLastIndexOf(_ text: String, _ needle: String, from start: Int) -> Int32 {
        if start < 0 { return -1 }
        let haystack = text as NSString
        let search = needle as NSString
        let length = haystack.length
        if search.length == 0 { return Int32(min(start, length)) }
        let limit = start >= length ? length : min(length, start + search.length)
        let found = haystack.range(
            of: needle,
            options: [.backwards],
            range: NSRange(location: 0, length: limit)
        )
        return found.location == NSNotFound ? -1 : Int32(found.location)
    }

    func javaIndexOfUnit(_ units: [UInt16], _ wanted: Int, from start: Int) -> Int {
        guard start >= 0, start < units.count else { return -1 }
        var index = start
        while index < units.count {
            if Int(units[index]) == wanted { return index }
            index += 1
        }
        return -1
    }

    func javaLastIndexOfUnit(_ units: [UInt16], _ wanted: Int, from start: Int) -> Int {
        guard !units.isEmpty, start >= 0 else { return -1 }
        var index = min(start, units.count - 1)
        while index >= 0 {
            if Int(units[index]) == wanted { return index }
            index -= 1
        }
        return -1
    }

    func javaCodePointAt(_ units: [UInt16], _ index: Int) -> Int32 {
        guard index >= 0, index < units.count else { return 0 }
        let first = units[index]
        if first >= 0xD800, first <= 0xDBFF, index + 1 < units.count {
            let second = units[index + 1]
            if second >= 0xDC00, second <= 0xDFFF {
                return Int32(0x10000 + ((UInt32(first) - 0xD800) << 10) + (UInt32(second) - 0xDC00))
            }
        }
        return Int32(first)
    }

    func javaCharCount(_ units: [UInt16], _ index: Int) -> Int32 {
        guard index >= 0, index < units.count else { return 0 }
        let first = units[index]
        if first >= 0xD800, first <= 0xDBFF, index + 1 < units.count {
            let second = units[index + 1]
            if second >= 0xDC00, second <= 0xDFFF { return 2 }
        }
        return 1
    }

    // MARK: - Regular expressions

    func javaRegexOptions(_ flags: Int32) -> NSRegularExpression.Options {
        var options: NSRegularExpression.Options = []
        let value = UInt32(bitPattern: flags)
        if value & 0x0002 != 0 { options.insert(.caseInsensitive) }
        if value & 0x0004 != 0 { options.insert(.allowCommentsAndWhitespace) }
        if value & 0x0008 != 0 { options.insert(.anchorsMatchLines) }
        if value & 0x0020 != 0 { options.insert(.dotMatchesLineSeparators) }
        if value & 0x0040 != 0 { options.insert(.caseInsensitive) }
        return options
    }

    func javaRegex(_ pattern: String, flags: Int32 = 0) -> NSRegularExpression? {
        if flags & 0x10 != 0 {
            return try? NSRegularExpression(pattern: NSRegularExpression.escapedPattern(for: pattern))
        }
        return try? NSRegularExpression(pattern: pattern, options: javaRegexOptions(flags))
    }

    func javaRegexReplace(_ pattern: String, _ input: String, _ replacement: String, firstOnly: Bool) -> String {
        guard let regex = javaRegex(pattern) else { return input }
        let source = input as NSString
        let full = NSRange(location: 0, length: source.length)
        let matches = regex.matches(in: input, options: [], range: full)
        var result = ""
        var cursor = 0
        var replaced = 0
        for match in matches {
            if firstOnly, replaced > 0 { break }
            let range = match.range
            if range.location < cursor { continue }
            result += source.substring(with: NSRange(location: cursor, length: range.location - cursor))
            result += regex.replacementString(for: match, in: input, offset: 0, template: replacement)
            cursor = range.location + range.length
            replaced += 1
        }
        result += source.substring(from: cursor)
        return result
    }

    func javaRegexSplit(_ pattern: String, _ input: String, limit: Int) -> [String] {
        guard let regex = javaRegex(pattern) else { return [input] }
        let source = input as NSString
        let full = NSRange(location: 0, length: source.length)
        let matches = regex.matches(in: input, options: [], range: full)
        var pieces: [String] = []
        var cursor = 0
        for match in matches {
            if limit > 0, pieces.count + 1 >= limit { break }
            let range = match.range
            if range.location < cursor { continue }
            pieces.append(source.substring(with: NSRange(location: cursor, length: range.location - cursor)))
            cursor = max(cursor, range.location + range.length)
        }
        pieces.append(source.substring(from: cursor))
        if limit == 0 {
            while pieces.count > 1, pieces.last == "" { pieces.removeLast() }
        }
        return pieces
    }

    func javaRegexMatches(_ pattern: String, _ input: String) -> Bool {
        guard let regex = javaRegex(pattern) else { return false }
        let source = input as NSString
        let full = NSRange(location: 0, length: source.length)
        guard let match = regex.firstMatch(in: input, options: [], range: full) else { return false }
        return match.range.location == 0 && match.range.length == full.length
    }

    // MARK: - Charset text conversion

    func broadCharsetName(_ handle: UInt32) -> String {
        if let charset = payload(at: handle, as: NativeCharset.self) { return charset.name }
        if let text = string(at: handle) { return text }
        return "UTF-8"
    }

    func broadNormalizedCharset(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
            .replacingOccurrences(of: "_", with: "-")
        switch trimmed {
        case "UTF8", "UTF-8": return "UTF-8"
        case "LATIN1", "LATIN-1", "ISO8859-1", "ISO-8859-1", "ISO88591": return "ISO-8859-1"
        case "ASCII", "US-ASCII", "USASCII": return "US-ASCII"
        case "UTF16", "UTF-16": return "UTF-16"
        case "UTF16BE", "UTF-16BE": return "UTF-16BE"
        case "UTF16LE", "UTF-16LE": return "UTF-16LE"
        default: return trimmed
        }
    }

    func broadDecode(_ data: Data, charset: String) -> String {
        switch broadNormalizedCharset(charset) {
        case "ISO-8859-1": return String(data: data, encoding: .isoLatin1) ?? ""
        case "US-ASCII": return String(data: data, encoding: .ascii) ?? ""
        case "UTF-16": return String(data: data, encoding: .utf16) ?? ""
        case "UTF-16BE": return String(data: data, encoding: .utf16BigEndian) ?? ""
        case "UTF-16LE": return String(data: data, encoding: .utf16LittleEndian) ?? ""
        default: return String(decoding: data, as: UTF8.self)
        }
    }

    func broadEncode(_ text: String, charset: String) -> Data {
        switch broadNormalizedCharset(charset) {
        case "ISO-8859-1": return text.data(using: .isoLatin1) ?? Data(text.utf8)
        case "US-ASCII": return text.data(using: .ascii) ?? Data(text.utf8)
        case "UTF-16": return text.data(using: .utf16) ?? Data(text.utf8)
        case "UTF-16BE": return text.data(using: .utf16BigEndian) ?? Data(text.utf8)
        case "UTF-16LE": return text.data(using: .utf16LittleEndian) ?? Data(text.utf8)
        default: return Data(text.utf8)
        }
    }

    // MARK: - Installer

    func installJavaCoreStandIns() {
        Self.librarySupertypes["java.lang.String"] = [
            "java.lang.CharSequence", "java.lang.Comparable", "java.io.Serializable",
        ]
        Self.librarySupertypes["java.lang.StringBuilder"] = [
            "java.lang.CharSequence", "java.lang.Appendable", "java.io.Serializable",
        ]
        Self.librarySupertypes["java.lang.StringBuffer"] = [
            "java.lang.CharSequence", "java.lang.Appendable", "java.io.Serializable",
        ]
        Self.librarySupertypes["java.lang.Character"] = ["java.lang.Comparable", "java.io.Serializable"]
        Self.librarySupertypes["java.lang.Byte"] = ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"]
        Self.librarySupertypes["java.lang.Short"] = ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"]
        Self.librarySupertypes["java.nio.charset.Charset"] = ["java.lang.Comparable"]
        Self.librarySupertypes["java.nio.charset.StandardCharsets"] = []
        for name in [
            "android.text.SpannableStringBuilder", "android.text.SpannableString",
            "android.text.SpannedString", "android.text.Spannable",
        ] {
            Self.librarySupertypes[name] = ["java.lang.CharSequence"]
        }
        installJavaStringStandIns()
        installJavaBuilderStandIns()
        installJavaNumberStandIns()
        installJavaMathStandIns()
        installJavaSystemStandIns()
        installJavaObjectsStandIns()
    }

    // MARK: - String

    private func installJavaStringStandIns() {
        // Constructors
        register("java.lang.String.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
            vm.replace(vm.handle(args, 0), with: .string(""))
            return .void
        }
        register("java.lang.String.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
            vm.replace(vm.handle(args, 0), with: .string(vm.text(args, 1)))
            return .void
        }
        register("java.lang.String.<init>([C)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
            vm.replace(vm.handle(args, 0), with: .string(vm.javaCharArray(vm.handle(args, 1))))
            return .void
        }
        register("java.lang.String.<init>([CII)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
            let text = vm.javaCharArray(
                vm.handle(args, 1),
                from: Int(vm.int(args, 2)),
                to: Int(vm.int(args, 2)) + Int(vm.int(args, 3))
            )
            vm.replace(vm.handle(args, 0), with: .string(text))
            return .void
        }
        for constructor in [
            "java.lang.String.<init>([BLjava/lang/String;)V",
            "java.lang.String.<init>([BLjava/nio/charset/Charset;)V",
            "java.lang.String.<init>([BLjava/nio/charset/Charset;II)V",
            "java.lang.String.<init>([BLjava/lang/String;II)V",
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
                let charset = constructor.contains("Charset")
                    ? vm.broadCharsetName(vm.handle(args, 2))
                    : vm.text(args, 2)
                var data = Data()
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    let bytes = array.words.map { UInt8(truncatingIfNeeded: $0) }
                    if constructor.hasSuffix("II)V") {
                        let offset = Int(vm.int(args, 3))
                        let count = Int(vm.int(args, 4))
                        let start = min(max(offset, 0), bytes.count)
                        let end = min(start + max(count, 0), bytes.count)
                        data = Data(bytes[start..<end])
                    } else {
                        data = Data(bytes)
                    }
                }
                vm.replace(vm.handle(args, 0), with: .string(vm.broadDecode(data, charset: charset)))
                return .void
            }
        }
        for (constructor, isCharset) in [
            ("java.lang.String.<init>([BIILjava/lang/String;)V", false),
            ("java.lang.String.<init>([BIILjava/nio/charset/Charset;)V", true),
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
                var data = Data()
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    let bytes = array.words.map { UInt8(truncatingIfNeeded: $0) }
                    let offset = Int(vm.int(args, 2))
                    let count = Int(vm.int(args, 3))
                    let start = min(max(offset, 0), bytes.count)
                    let end = min(start + max(count, 0), bytes.count)
                    data = Data(bytes[start..<end])
                }
                let charset = isCharset
                    ? vm.broadCharsetName(vm.handle(args, 4))
                    : vm.text(args, 4)
                vm.replace(vm.handle(args, 0), with: .string(vm.broadDecode(data, charset: charset)))
                return .void
            }
        }
        for descriptor in ["()[B", "(Ljava/nio/charset/Charset;)[B", "(Ljava/lang/String;)[B"] {
            register("java.lang.String.getBytes\(descriptor)") { vm, args in
                let charset = descriptor == "()[B"
                    ? "UTF-8"
                    : descriptor.contains("Charset") ? vm.broadCharsetName(vm.handle(args, 1)) : vm.text(args, 1)
                return .object(vm.byteArray(vm.broadEncode(vm.text(args, 0), charset: charset)))
            }
        }

        // Subsequence and char access
        register("java.lang.String.subSequence(II)Ljava/lang/CharSequence;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let start = Int(vm.int(args, 1))
            let end = Int(vm.int(args, 2))
            return .object(vm.stringHandle(vm.broadSlice(units, start, end)))
        }
        register("java.lang.String.subSequence(II)Ljava/lang/String;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let start = Int(vm.int(args, 1))
            let end = Int(vm.int(args, 2))
            return .object(vm.stringHandle(vm.broadSlice(units, start, end)))
        }
        register("java.lang.CharSequence.subSequence(II)Ljava/lang/CharSequence;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            return .object(vm.stringHandle(vm.broadSlice(units, Int(vm.int(args, 1)), Int(vm.int(args, 2)))))
        }
        register("java.lang.CharSequence.subSequence(II)Ljava/lang/String;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            return .object(vm.stringHandle(vm.broadSlice(units, Int(vm.int(args, 1)), Int(vm.int(args, 2)))))
        }
        for owner in ["java.lang.CharSequence", "java.lang.StringBuilder", "java.lang.StringBuffer"] {
            register("\(owner).charAt(I)C") { vm, args in
                let units = vm.broadUTF16(vm.handle(args, 0))
                let index = Int(vm.int(args, 1))
                guard index >= 0, index < units.count else { return .int(0) }
                return .int(Int32(units[index]))
            }
            register("\(owner).length()I") { vm, args in
                .int(Int32(vm.broadUTF16(vm.handle(args, 0)).count))
            }
            register("\(owner).isEmpty()Z") { vm, args in
                .int(vm.broadUTF16(vm.handle(args, 0)).isEmpty ? 1 : 0)
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.broadSequenceText(vm.handle(args, 0))))
            }
        }
        register("java.lang.CharSequence.get(I)C") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let index = Int(vm.int(args, 1))
            guard index >= 0, index < units.count else { return .int(0) }
            return .int(Int32(units[index]))
        }

        // Comparison and equality
        for descriptor in ["(Ljava/lang/String;)I", "(Ljava/lang/Object;)I"] {
            register("java.lang.String.compareTo\(descriptor)") { vm, args in
                .int(vm.javaCompare(vm.broadSequenceText(vm.handle(args, 0)), vm.broadSequenceText(vm.handle(args, 1))))
            }
        }
        register("java.lang.String.compareToIgnoreCase(Ljava/lang/String;)I") { vm, args in
            let left = vm.text(args, 0).lowercased()
            let right = vm.text(args, 1).lowercased()
            return .int(vm.javaCompare(left, right))
        }
        register("java.lang.String.equalsIgnoreCase(Ljava/lang/String;)Z") { vm, args in
            let right = vm.handle(args, 1) == 0 ? nil : vm.text(args, 1)
            guard let right else { return .int(0) }
            return .int(vm.text(args, 0).lowercased() == right.lowercased() ? 1 : 0)
        }
        register("java.lang.String.contentEquals(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.text(args, 0) == vm.broadSequenceText(vm.handle(args, 1)) ? 1 : 0)
        }
        register("java.lang.String.contentEquals(Ljava/lang/StringBuffer;)Z") { vm, args in
            .int(vm.text(args, 0) == vm.broadSequenceText(vm.handle(args, 1)) ? 1 : 0)
        }

        // Searching
        register("java.lang.String.indexOf(I)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let index = vm.javaIndexOfUnit(units, Int(vm.int(args, 1)), from: 0)
            return .int(Int32(index))
        }
        register("java.lang.String.indexOf(II)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let index = vm.javaIndexOfUnit(units, Int(vm.int(args, 1)), from: Int(vm.int(args, 2)))
            return .int(Int32(index))
        }
        register("java.lang.String.indexOf(Ljava/lang/String;I)I") { vm, args in
            .int(vm.javaIndexOf(vm.text(args, 0), vm.text(args, 1), from: Int(vm.int(args, 2))))
        }
        register("java.lang.String.indexOf(Ljava/lang/String;)I") { vm, args in
            .int(vm.javaIndexOf(vm.text(args, 0), vm.text(args, 1), from: 0))
        }
        register("java.lang.String.lastIndexOf(I)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let index = vm.javaLastIndexOfUnit(units, Int(vm.int(args, 1)), from: units.count - 1)
            return .int(Int32(index))
        }
        register("java.lang.String.lastIndexOf(II)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let index = vm.javaLastIndexOfUnit(units, Int(vm.int(args, 1)), from: Int(vm.int(args, 2)))
            return .int(Int32(index))
        }
        register("java.lang.String.lastIndexOf(Ljava/lang/String;)I") { vm, args in
            .int(vm.javaLastIndexOf(vm.text(args, 0), vm.text(args, 1), from: Int(Int32.max)))
        }
        register("java.lang.String.lastIndexOf(Ljava/lang/String;I)I") { vm, args in
            .int(vm.javaLastIndexOf(vm.text(args, 0), vm.text(args, 1), from: Int(vm.int(args, 2))))
        }
        register("java.lang.String.startsWith(Ljava/lang/String;I)Z") { vm, args in
            let text = vm.text(args, 0)
            let prefix = vm.text(args, 1)
            let offset = Int(vm.int(args, 2))
            guard offset >= 0 else { return .int(0) }
            let units = Array(text.utf16)
            let wanted = Array(prefix.utf16)
            guard offset + wanted.count <= units.count else { return .int(0) }
            return .int(Array(units[offset..<(offset + wanted.count)]) == wanted ? 1 : 0)
        }
        register("java.lang.String.endsWith(Ljava/lang/String;)Z") { vm, args in
            .int(vm.text(args, 0).hasSuffix(vm.text(args, 1)) ? 1 : 0)
        }
        register("java.lang.String.contains(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.text(args, 0).contains(vm.broadSequenceText(vm.handle(args, 1))) ? 1 : 0)
        }
        register("java.lang.String.regionMatches(ILjava/lang/String;II)Z") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let other = Array(vm.text(args, 2).utf16)
            let toffset = Int(vm.int(args, 1))
            let ooffset = Int(vm.int(args, 3))
            let count = Int(vm.int(args, 4))
            guard toffset >= 0, ooffset >= 0, count >= 0,
                  toffset + count <= units.count, ooffset + count <= other.count else { return .int(0) }
            return .int(Array(units[toffset..<(toffset + count)]) == Array(other[ooffset..<(ooffset + count)]) ? 1 : 0)
        }
        register("java.lang.String.regionMatches(ZILjava/lang/String;II)Z") { vm, args in
            let ignore = vm.int(args, 1) != 0
            let units = vm.broadUTF16(vm.handle(args, 0))
            let other = Array(vm.text(args, 3).utf16)
            let toffset = Int(vm.int(args, 2))
            let ooffset = Int(vm.int(args, 4))
            let count = Int(vm.int(args, 5))
            guard toffset >= 0, ooffset >= 0, count >= 0,
                  toffset + count <= units.count, ooffset + count <= other.count else { return .int(0) }
            let left = vm.broadSlice(units, toffset, toffset + count)
            let right = vm.broadSlice(other, ooffset, ooffset + count)
            return .int((ignore ? left.lowercased() == right.lowercased() : left == right) ? 1 : 0)
        }

        // Replacing, splitting and matching
        register("java.lang.String.replace(CC)Ljava/lang/String;") { vm, args in
            let old = UInt16(truncatingIfNeeded: vm.handle(args, 1))
            let new = UInt16(truncatingIfNeeded: vm.handle(args, 2))
            let units = vm.broadUTF16(vm.handle(args, 0)).map { $0 == old ? new : $0 }
            return .object(vm.stringHandle(String(decoding: units, as: UTF16.self)))
        }
        register("java.lang.String.replaceAll(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaRegexReplace(vm.text(args, 1), vm.text(args, 0), vm.text(args, 2), firstOnly: false)))
        }
        register("java.lang.String.replaceFirst(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaRegexReplace(vm.text(args, 1), vm.text(args, 0), vm.text(args, 2), firstOnly: true)))
        }
        register("java.lang.String.matches(Ljava/lang/String;)Z") { vm, args in
            .int(vm.javaRegexMatches(vm.text(args, 1), vm.text(args, 0)) ? 1 : 0)
        }
        register("java.lang.String.split(Ljava/lang/String;)[Ljava/lang/String;") { vm, args in
            let pieces = vm.javaRegexSplit(vm.text(args, 1), vm.text(args, 0), limit: 0)
            return .object(vm.javaStringArray(pieces))
        }
        register("java.lang.String.split(Ljava/lang/String;I)[Ljava/lang/String;") { vm, args in
            let pieces = vm.javaRegexSplit(vm.text(args, 1), vm.text(args, 0), limit: Int(vm.int(args, 2)))
            return .object(vm.javaStringArray(pieces))
        }

        // Code points, chars and case
        register("java.lang.String.codePointAt(I)I") { vm, args in
            .int(vm.javaCodePointAt(vm.broadUTF16(vm.handle(args, 0)), Int(vm.int(args, 1))))
        }
        register("java.lang.String.codePointBefore(I)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let index = Int(vm.int(args, 1))
            guard index >= 1, index <= units.count else { return .int(0) }
            let previous = units[index - 1]
            if previous >= 0xDC00, previous <= 0xDFFF, index >= 2 {
                let lead = units[index - 2]
                if lead >= 0xD800, lead <= 0xDBFF {
                    return .int(Int32(0x10000 + ((UInt32(lead) - 0xD800) << 10) + (UInt32(previous) - 0xDC00)))
                }
            }
            return .int(Int32(previous))
        }
        register("java.lang.String.codePointCount(II)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let start = min(max(Int(vm.int(args, 1)), 0), units.count)
            let end = min(max(Int(vm.int(args, 2)), start), units.count)
            var count = 0
            var index = start
            while index < end {
                index += Int(vm.javaCharCount(units, index))
                count += 1
            }
            return .int(Int32(count))
        }
        register("java.lang.String.offsetByCodePoints(II)I") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            var index = min(max(Int(vm.int(args, 1)), 0), units.count)
            var remaining = Int(vm.int(args, 2))
            if remaining >= 0 {
                while remaining > 0, index < units.count {
                    index += Int(vm.javaCharCount(units, index))
                    remaining -= 1
                }
            } else {
                while remaining < 0, index > 0 {
                    index -= 1
                    if index > 0, units[index] >= 0xDC00, units[index] <= 0xDFFF,
                       units[index - 1] >= 0xD800, units[index - 1] <= 0xDBFF {
                        index -= 1
                    }
                    remaining += 1
                }
            }
            return .int(Int32(index))
        }
        register("java.lang.String.getChars(II[CI)V") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let start = min(max(Int(vm.int(args, 1)), 0), units.count)
            let end = min(max(Int(vm.int(args, 2)), start), units.count)
            guard case .array(let array)? = vm.object(at: vm.handle(args, 3)) else { return .void }
            let offset = Int(vm.int(args, 4))
            for (position, unit) in units[start..<end].enumerated() {
                let target = offset + position
                if target >= 0, target < array.words.count {
                    array.words[target] = UInt32(unit)
                }
            }
            return .void
        }
        register("java.lang.String.toCharArray()[C") { vm, args in
            let words = vm.broadUTF16(vm.handle(args, 0)).map { UInt32($0) }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[C", words: words))))
        }
        register("java.lang.String.intern()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0)))
        }
        register("java.lang.String.strip()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        register("java.lang.String.stripLeading()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(Self.trimLeading(vm.text(args, 0))))
        }
        register("java.lang.String.stripTrailing()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(Self.trimTrailing(vm.text(args, 0))))
        }
        register("java.lang.String.isBlank()Z") { vm, args in
            .int(vm.text(args, 0).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 1 : 0)
        }
        register("java.lang.String.repeat(I)Ljava/lang/String;") { vm, args in
            let count = Int(vm.int(args, 1))
            guard count >= 0 else {
                throw InterpreterError.javaException("IllegalArgumentException: count is negative: \(count)")
            }
            return .object(vm.stringHandle(String(repeating: vm.text(args, 0), count: count)))
        }
        register("java.lang.String.join(Ljava/lang/CharSequence;[Ljava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            let delimiter = vm.broadSequenceText(vm.handle(args, 0))
            var parts: [String] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for item in array.words {
                    parts.append(item == 0 ? "null" : vm.broadSequenceText(item))
                }
            }
            return .object(vm.stringHandle(parts.joined(separator: delimiter)))
        }
        register("java.lang.String.join(Ljava/lang/CharSequence;Ljava/lang/Iterable;)Ljava/lang/String;") { vm, args in
            let delimiter = vm.broadSequenceText(vm.handle(args, 0))
            let items: [UInt32]
            if let list = vm.payload(at: vm.handle(args, 1), as: NativeList.self) {
                items = list.items
            } else if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                items = array.words
            } else {
                items = []
            }
            let parts = items.map { $0 == 0 ? "null" : vm.broadSequenceText($0) }
            return .object(vm.stringHandle(parts.joined(separator: delimiter)))
        }
        for descriptor in ["([C)Ljava/lang/String;", "([CII)Ljava/lang/String;"] {
            register("java.lang.String.valueOf\(descriptor)") { vm, args in
                let text = descriptor.hasPrefix("([C)")
                    ? vm.javaCharArray(vm.handle(args, 0))
                    : vm.javaCharArray(
                        vm.handle(args, 0),
                        from: Int(vm.int(args, 1)),
                        to: Int(vm.int(args, 1)) + Int(vm.int(args, 2))
                    )
                return .object(vm.stringHandle(text))
            }
        }
        for name in ["copyValueOf", "valueOf"] {
            for descriptor in ["([C)Ljava/lang/String;", "([CII)Ljava/lang/String;"] {
                register("java.lang.String.\(name)\(descriptor)") { vm, args in
                    let text = descriptor.hasPrefix("([C)")
                        ? vm.javaCharArray(vm.handle(args, 0))
                        : vm.javaCharArray(
                            vm.handle(args, 0),
                            from: Int(vm.int(args, 1)),
                            to: Int(vm.int(args, 1)) + Int(vm.int(args, 2))
                        )
                    return .object(vm.stringHandle(text))
                }
            }
        }
        register("java.lang.String.formatted([Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            let items: [UInt32]
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                items = array.words
            } else {
                items = []
            }
            return .object(vm.stringHandle(vm.formatted(vm.text(args, 0), items: items)))
        }
        register("java.lang.String.translateEscapes()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(Self.translateEscapes(vm.text(args, 0))))
        }
        register("java.lang.String.indent(I)Ljava/lang/String;") { vm, args in
            let amount = Int(vm.int(args, 1))
            let text = vm.text(args, 0)
            let lines = text.components(separatedBy: "\n")
            let indented = lines.map { line -> String in
                if line.isEmpty { return line }
                if amount >= 0 { return String(repeating: " ", count: amount) + line }
                let drop = min(-amount, line.prefix(while: { $0 == " " }).count)
                return String(line.dropFirst(drop))
            }.joined(separator: "\n")
            return .object(vm.stringHandle(indented))
        }
    }

    private static func trimLeading(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        while let first = scalars.first, CharacterSet.whitespacesAndNewlines.contains(first) {
            scalars.removeFirst()
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func trimTrailing(_ text: String) -> String {
        var scalars = Array(text.unicodeScalars)
        while let last = scalars.last, CharacterSet.whitespacesAndNewlines.contains(last) {
            scalars.removeLast()
        }
        return String(String.UnicodeScalarView(scalars))
    }

    private static func translateEscapes(_ text: String) -> String {
        var result = ""
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            guard character == "\\", index + 1 < characters.count else {
                result.append(character)
                index += 1
                continue
            }
            let next = characters[index + 1]
            switch next {
            case "n": result.append("\n"); index += 2
            case "r": result.append("\r"); index += 2
            case "t": result.append("\t"); index += 2
            case "b": result.append("\u{08}"); index += 2
            case "f": result.append("\u{0C}"); index += 2
            case "s": result.append(" "); index += 2
            case "\\": result.append("\\"); index += 2
            case "'": result.append("'"); index += 2
            case "\"": result.append("\""); index += 2
            case "u":
                var cursor = index + 2
                var digits = ""
                while cursor < characters.count, digits.count < 4, characters[cursor].isHexDigit {
                    digits.append(characters[cursor])
                    cursor += 1
                }
                if digits.count == 4, let value = UInt32(digits, radix: 16), let scalar = Unicode.Scalar(value) {
                    result.append(Character(scalar))
                    index = cursor
                } else {
                    result.append(character)
                    index += 1
                }
            default:
                result.append(next)
                index += 2
            }
        }
        return result
    }

    // MARK: - StringBuilder and StringBuffer

    private func installJavaBuilderStandIns() {
        for (owner, returnType) in [
            ("java.lang.StringBuilder", "Ljava/lang/StringBuilder;"),
            ("java.lang.StringBuffer", "Ljava/lang/StringBuffer;"),
        ] {
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeStringBuilder()
                return .void
            }
            register("\(owner).<init>(I)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeStringBuilder()
                return .void
            }
            register("\(owner).<init>(Ljava/lang/String;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeStringBuilder(vm.text(args, 1))
                return .void
            }
            register("\(owner).<init>(Ljava/lang/CharSequence;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeStringBuilder(vm.broadSequenceText(vm.handle(args, 1)))
                return .void
            }

            // Appends
            register("\(owner).append(Ljava/lang/String;)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                builder.text += vm.handle(args, 1) == 0 ? "null" : vm.text(args, 1)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append(Ljava/lang/Object;)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                builder.text += vm.stringValue(of: vm.handle(args, 1))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append(Ljava/lang/CharSequence;)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                builder.text += vm.handle(args, 1) == 0 ? "null" : vm.broadSequenceText(vm.handle(args, 1))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append(Ljava/lang/CharSequence;II)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                if vm.handle(args, 1) == 0 {
                    builder.text += "null"
                } else {
                    let units = vm.broadUTF16(vm.handle(args, 1))
                    builder.text += vm.broadSlice(units, Int(vm.int(args, 2)), Int(vm.int(args, 3)))
                }
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append(Ljava/lang/String;II)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                if vm.handle(args, 1) == 0 {
                    builder.text += "null"
                } else {
                    let units = vm.broadUTF16(vm.handle(args, 1))
                    builder.text += vm.broadSlice(units, Int(vm.int(args, 2)), Int(vm.int(args, 3)))
                }
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append(Ljava/lang/StringBuffer;)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                builder.text += vm.broadSequenceText(vm.handle(args, 1))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append([C)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                builder.text += vm.javaCharArray(vm.handle(args, 1))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).append([CII)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).append")
                builder.text += vm.javaCharArray(
                    vm.handle(args, 1),
                    from: Int(vm.int(args, 2)),
                    to: Int(vm.int(args, 2)) + Int(vm.int(args, 3))
                )
                return .object(vm.handle(args, 0))
            }
            for scalar in ["C", "I", "J", "F", "D", "Z"] {
                register("\(owner).append(\(scalar))\(returnType)") { vm, args in
                    let builder = try vm.builder(args, 0, "\(owner).append")
                    switch scalar {
                    case "C": builder.text += Unicode.Scalar(UInt32(vm.handle(args, 1))).map(String.init) ?? ""
                    case "I": builder.text += String(vm.int(args, 1))
                    case "J": builder.text += String(vm.long(args, 1))
                    case "F": builder.text += String(vm.float(args, 1))
                    case "D": builder.text += String(vm.double(args, 1))
                    default: builder.text += vm.int(args, 1) != 0 ? "true" : "false"
                    }
                    return .object(vm.handle(args, 0))
                }
            }
            register("\(owner).appendCodePoint(I)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).appendCodePoint")
                if let scalar = Unicode.Scalar(UInt32(bitPattern: vm.int(args, 1))) {
                    builder.text.unicodeScalars.append(scalar)
                }
                return .object(vm.handle(args, 0))
            }

            // Indexing and searching
            register("\(owner).codePointAt(I)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).codePointAt")
                return .int(vm.javaCodePointAt(Array(builder.text.utf16), Int(vm.int(args, 1))))
            }
            register("\(owner).codePointBefore(I)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).codePointBefore")
                let units = Array(builder.text.utf16)
                let index = Int(vm.int(args, 1))
                guard index >= 1, index <= units.count else { return .int(0) }
                let previous = units[index - 1]
                if previous >= 0xDC00, previous <= 0xDFFF, index >= 2,
                   units[index - 2] >= 0xD800, units[index - 2] <= 0xDBFF {
                    let lead = units[index - 2]
                    return .int(Int32(0x10000 + ((UInt32(lead) - 0xD800) << 10) + (UInt32(previous) - 0xDC00)))
                }
                return .int(Int32(previous))
            }
            register("\(owner).codePointCount(II)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).codePointCount")
                let units = Array(builder.text.utf16)
                let start = min(max(Int(vm.int(args, 1)), 0), units.count)
                let end = min(max(Int(vm.int(args, 2)), start), units.count)
                var count = 0
                var index = start
                while index < end {
                    index += Int(vm.javaCharCount(units, index))
                    count += 1
                }
                return .int(Int32(count))
            }
            register("\(owner).offsetByCodePoints(II)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).offsetByCodePoints")
                let units = Array(builder.text.utf16)
                var index = min(max(Int(vm.int(args, 1)), 0), units.count)
                var remaining = Int(vm.int(args, 2))
                if remaining >= 0 {
                    while remaining > 0, index < units.count {
                        index += Int(vm.javaCharCount(units, index))
                        remaining -= 1
                    }
                } else {
                    while remaining < 0, index > 0 {
                        index -= 1
                        if index > 0, units[index] >= 0xDC00, units[index] <= 0xDFFF,
                           units[index - 1] >= 0xD800, units[index - 1] <= 0xDBFF {
                            index -= 1
                        }
                        remaining += 1
                    }
                }
                return .int(Int32(index))
            }
            register("\(owner).getChars(II[CI)V") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).getChars")
                let units = Array(builder.text.utf16)
                let start = min(max(Int(vm.int(args, 1)), 0), units.count)
                let end = min(max(Int(vm.int(args, 2)), start), units.count)
                guard case .array(let array)? = vm.object(at: vm.handle(args, 3)) else { return .void }
                let offset = Int(vm.int(args, 4))
                for (position, unit) in units[start..<end].enumerated() {
                    let target = offset + position
                    if target >= 0, target < array.words.count {
                        array.words[target] = UInt32(unit)
                    }
                }
                return .void
            }
            register("\(owner).indexOf(I)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).indexOf")
                return .int(Int32(vm.javaIndexOfUnit(Array(builder.text.utf16), Int(vm.int(args, 1)), from: 0)))
            }
            register("\(owner).indexOf(II)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).indexOf")
                return .int(Int32(vm.javaIndexOfUnit(
                    Array(builder.text.utf16),
                    Int(vm.int(args, 1)),
                    from: Int(vm.int(args, 2))
                )))
            }
            register("\(owner).indexOf(Ljava/lang/String;I)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).indexOf")
                return .int(vm.javaIndexOf(builder.text, vm.text(args, 1), from: Int(vm.int(args, 2))))
            }
            register("\(owner).lastIndexOf(I)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).lastIndexOf")
                let units = Array(builder.text.utf16)
                return .int(Int32(vm.javaLastIndexOfUnit(units, Int(vm.int(args, 1)), from: units.count - 1)))
            }
            register("\(owner).lastIndexOf(II)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).lastIndexOf")
                return .int(Int32(vm.javaLastIndexOfUnit(
                    Array(builder.text.utf16),
                    Int(vm.int(args, 1)),
                    from: Int(vm.int(args, 2))
                )))
            }
            register("\(owner).lastIndexOf(Ljava/lang/String;I)I") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).lastIndexOf")
                return .int(vm.javaLastIndexOf(builder.text, vm.text(args, 1), from: Int(vm.int(args, 2))))
            }

            // Subsequence and inserts
            register("\(owner).subSequence(II)Ljava/lang/CharSequence;") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).subSequence")
                let units = Array(builder.text.utf16)
                return .object(vm.stringHandle(vm.broadSlice(units, Int(vm.int(args, 1)), Int(vm.int(args, 2)))))
            }
            register("\(owner).insert(I[C)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).insert")
                var units = Array(builder.text.utf16)
                let index = min(max(Int(vm.int(args, 1)), 0), units.count)
                units.insert(contentsOf: Array(vm.javaCharArray(vm.handle(args, 2)).utf16), at: index)
                builder.text = String(decoding: units, as: UTF16.self)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).insert(I[CII)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).insert")
                var units = Array(builder.text.utf16)
                let index = min(max(Int(vm.int(args, 1)), 0), units.count)
                let inserted = Array(vm.javaCharArray(
                    vm.handle(args, 2),
                    from: Int(vm.int(args, 3)),
                    to: Int(vm.int(args, 3)) + Int(vm.int(args, 4))
                ).utf16)
                units.insert(contentsOf: inserted, at: index)
                builder.text = String(decoding: units, as: UTF16.self)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).insert(ILjava/lang/CharSequence;)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).insert")
                var units = Array(builder.text.utf16)
                let index = min(max(Int(vm.int(args, 1)), 0), units.count)
                let text = vm.handle(args, 2) == 0 ? "null" : vm.broadSequenceText(vm.handle(args, 2))
                units.insert(contentsOf: Array(text.utf16), at: index)
                builder.text = String(decoding: units, as: UTF16.self)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).insert(ILjava/lang/CharSequence;II)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).insert")
                var units = Array(builder.text.utf16)
                let index = min(max(Int(vm.int(args, 1)), 0), units.count)
                let text = vm.handle(args, 2) == 0
                    ? "null"
                    : vm.broadSlice(vm.broadUTF16(vm.handle(args, 2)), Int(vm.int(args, 3)), Int(vm.int(args, 4)))
                units.insert(contentsOf: Array(text.utf16), at: index)
                builder.text = String(decoding: units, as: UTF16.self)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).replace(IILjava/lang/String;)\(returnType)") { vm, args in
                let builder = try vm.builder(args, 0, "\(owner).replace")
                var units = Array(builder.text.utf16)
                let start = min(max(Int(vm.int(args, 1)), 0), units.count)
                let end = min(max(Int(vm.int(args, 2)), start), units.count)
                units.replaceSubrange(start..<end, with: Array(vm.text(args, 3).utf16))
                builder.text = String(decoding: units, as: UTF16.self)
                return .object(vm.handle(args, 0))
            }
        }
        // Appendable's own view of a builder, for code typed as Appendable.
        register("java.lang.Appendable.append(Ljava/lang/CharSequence;)Ljava/lang/Appendable;") { vm, args in
            let builder = try vm.builder(args, 0, "Appendable.append")
            builder.text += vm.handle(args, 1) == 0 ? "null" : vm.broadSequenceText(vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.lang.Appendable.append(Ljava/lang/CharSequence;II)Ljava/lang/Appendable;") { vm, args in
            let builder = try vm.builder(args, 0, "Appendable.append")
            if vm.handle(args, 1) == 0 {
                builder.text += "null"
            } else {
                let units = vm.broadUTF16(vm.handle(args, 1))
                builder.text += vm.broadSlice(units, Int(vm.int(args, 2)), Int(vm.int(args, 3)))
            }
            return .object(vm.handle(args, 0))
        }
        register("java.lang.Appendable.append(C)Ljava/lang/Appendable;") { vm, args in
            let builder = try vm.builder(args, 0, "Appendable.append")
            if let scalar = Unicode.Scalar(vm.handle(args, 1)) {
                builder.text.unicodeScalars.append(scalar)
            }
            return .object(vm.handle(args, 0))
        }
    }

    // MARK: - Boxed numbers

    private func installJavaNumberStandIns() {
        let intMax = UInt64(UInt32(bitPattern: Int32.max))
        let intMin = UInt64(UInt32(bitPattern: Int32.min))
        libraryStaticFields["java.lang.Integer.MAX_VALUE"] = intMax
        libraryStaticFields["java.lang.Integer.MIN_VALUE"] = intMin
        libraryStaticFields["java.lang.Integer.SIZE"] = 32
        libraryStaticFields["java.lang.Integer.BYTES"] = 4
        libraryStaticFields["java.lang.Long.MAX_VALUE"] = UInt64(bitPattern: Int64.max)
        libraryStaticFields["java.lang.Long.MIN_VALUE"] = UInt64(bitPattern: Int64.min)
        libraryStaticFields["java.lang.Long.SIZE"] = 64
        libraryStaticFields["java.lang.Long.BYTES"] = 8
        libraryStaticFields["java.lang.Short.MAX_VALUE"] = UInt64(UInt16(Int16.max))
        libraryStaticFields["java.lang.Short.MIN_VALUE"] = UInt64(UInt16(bitPattern: Int16.min))
        libraryStaticFields["java.lang.Byte.MAX_VALUE"] = 127
        libraryStaticFields["java.lang.Byte.MIN_VALUE"] = UInt64(bitPattern: Int64(Int8.min))
        libraryStaticFields["java.lang.Character.MAX_VALUE"] = 0xFFFF
        libraryStaticFields["java.lang.Character.MIN_VALUE"] = 0
        libraryStaticFields["java.lang.Double.MAX_VALUE"] = Double.greatestFiniteMagnitude.bitPattern
        libraryStaticFields["java.lang.Double.MIN_VALUE"] = Double.leastNonzeroMagnitude.bitPattern
        libraryStaticFields["java.lang.Double.POSITIVE_INFINITY"] = Double.infinity.bitPattern
        libraryStaticFields["java.lang.Double.NEGATIVE_INFINITY"] = (-Double.infinity).bitPattern
        libraryStaticFields["java.lang.Double.NaN"] = Double.nan.bitPattern
        libraryStaticFields["java.lang.Float.MAX_VALUE"] = UInt64(Float.greatestFiniteMagnitude.bitPattern)
        libraryStaticFields["java.lang.Float.MIN_VALUE"] = UInt64(Float.leastNonzeroMagnitude.bitPattern)
        libraryStaticFields["java.lang.Float.POSITIVE_INFINITY"] = UInt64(Float.infinity.bitPattern)
        libraryStaticFields["java.lang.Float.NEGATIVE_INFINITY"] = UInt64((-Float.infinity).bitPattern)
        libraryStaticFields["java.lang.Float.NaN"] = UInt64(Float.nan.bitPattern)
        let trueHandle = allocateForeign("java.lang.Boolean", NativeBox(1))
        let falseHandle = allocateForeign("java.lang.Boolean", NativeBox(0))
        libraryStaticFields["java.lang.Boolean.TRUE"] = UInt64(trueHandle)
        libraryStaticFields["java.lang.Boolean.FALSE"] = UInt64(falseHandle)

        installIntegerStandIns()
        installLongStandIns()
        installShortByteStandIns()
        installDoubleFloatStandIns()
        installBooleanCharacterStandIns()
    }

    private func installIntegerStandIns() {
        register("java.lang.Integer.valueOf(Ljava/lang/String;)Ljava/lang/Integer;") { vm, args in
            guard let value = Int32(vm.text(args, 0).trimmingCharacters(in: .whitespaces)) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(vm.text(args, 0))\"")
            }
            return .object(vm.boxedInt(value))
        }
        register("java.lang.Integer.valueOf(Ljava/lang/String;I)Ljava/lang/Integer;") { vm, args in
            let radix = Int(vm.int(args, 1))
            guard let value = Int32(vm.text(args, 0).trimmingCharacters(in: .whitespaces), radix: radix) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(vm.text(args, 0))\"")
            }
            return .object(vm.boxedInt(value))
        }
        register("java.lang.Integer.parseInt(Ljava/lang/String;I)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            let radix = Int(vm.int(args, 1))
            guard let value = Int32(text, radix: radix) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .int(value)
        }
        register("java.lang.Integer.parseUnsignedInt(Ljava/lang/String;)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = UInt32(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .int(Int32(bitPattern: value))
        }
        register("java.lang.Integer.parseUnsignedInt(Ljava/lang/String;I)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = UInt32(text, radix: Int(vm.int(args, 1))) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .int(Int32(bitPattern: value))
        }
        register("java.lang.Integer.decode(Ljava/lang/String;)Ljava/lang/Integer;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            let value = Self.decodeInteger(text, bits: 32).map { Int32(truncatingIfNeeded: $0) }
            guard let value else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .object(vm.boxedInt(value))
        }
        register("java.lang.Integer.toString(II)Ljava/lang/String;") { vm, args in
            let radix = Int(vm.int(args, 1))
            guard radix >= 2, radix <= 36 else { return .object(vm.stringHandle(String(vm.int(args, 0)))) }
            return .object(vm.stringHandle(String(vm.int(args, 0), radix: radix)))
        }
        register("java.lang.Integer.toUnsignedString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt32(bitPattern: vm.int(args, 0)))))
        }
        register("java.lang.Integer.toUnsignedString(II)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt32(bitPattern: vm.int(args, 0)), radix: Int(vm.int(args, 1)))))
        }
        register("java.lang.Integer.toBinaryString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt32(bitPattern: vm.int(args, 0)), radix: 2)))
        }
        register("java.lang.Integer.toOctalString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt32(bitPattern: vm.int(args, 0)), radix: 8)))
        }
        register("java.lang.Integer.toHexString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt32(bitPattern: vm.int(args, 0)), radix: 16)))
        }
        let unary: [(String, (Int32) -> Int32)] = [
            ("bitCount", { Int32($0.nonzeroBitCount) }),
            ("numberOfLeadingZeros", { Int32($0.leadingZeroBitCount) }),
            ("numberOfTrailingZeros", { Int32($0.trailingZeroBitCount) }),
            ("highestOneBit", { value in
                let bits = UInt32(bitPattern: value)
                guard bits != 0 else { return 0 }
                var shifted = bits
                shifted |= shifted >> 1
                shifted |= shifted >> 2
                shifted |= shifted >> 4
                shifted |= shifted >> 8
                shifted |= shifted >> 16
                return Int32(bitPattern: shifted - (shifted >> 1))
            }),
            ("lowestOneBit", { value in
                let bits = UInt32(bitPattern: value)
                return Int32(bitPattern: bits & (0 &- bits))
            }),
            ("signum", { value in value == 0 ? 0 : (value < 0 ? -1 : 1) }),
        ]
        for (name, transform) in unary {
            register("java.lang.Integer.\(name)(I)I") { vm, args in
                .int(transform(vm.int(args, 0)))
            }
        }
        register("java.lang.Integer.reverse(I)I") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            var result: UInt32 = 0
            var input = value
            for _ in 0..<32 {
                result = (result << 1) | (input & 1)
                input >>= 1
            }
            return .int(Int32(bitPattern: result))
        }
        register("java.lang.Integer.reverseBytes(I)I") { vm, args in
            .int(Int32(bitPattern: UInt32(bitPattern: vm.int(args, 0)).byteSwapped))
        }
        register("java.lang.Integer.rotateLeft(II)I") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            let shift = UInt32(bitPattern: vm.int(args, 1)) & 31
            return .int(Int32(bitPattern: (value << shift) | (value >> ((32 - shift) & 31))))
        }
        register("java.lang.Integer.rotateRight(II)I") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            let shift = UInt32(bitPattern: vm.int(args, 1)) & 31
            return .int(Int32(bitPattern: (value >> shift) | (value << ((32 - shift) & 31))))
        }
        register("java.lang.Integer.max(II)I") { vm, args in .int(max(vm.int(args, 0), vm.int(args, 1))) }
        register("java.lang.Integer.min(II)I") { vm, args in .int(min(vm.int(args, 0), vm.int(args, 1))) }
        register("java.lang.Integer.sum(II)I") { vm, args in .int(vm.int(args, 0) &+ vm.int(args, 1)) }
        register("java.lang.Integer.compareUnsigned(II)I") { vm, args in
            let left = UInt32(bitPattern: vm.int(args, 0))
            let right = UInt32(bitPattern: vm.int(args, 1))
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Integer.hashCode(I)I") { vm, args in .int(vm.int(args, 0)) }
        register("java.lang.Integer.toUnsignedLong(I)J") { vm, args in .long(Int64(UInt32(bitPattern: vm.int(args, 0)))) }
        register("java.lang.Integer.intValue()I") { vm, args in .int(vm.intOf(vm.handle(args, 0))) }
        for (name, descriptor, body) in [
            ("longValue", "()J", "long"),
            ("doubleValue", "()D", "double"),
            ("floatValue", "()F", "float"),
            ("byteValue", "()B", "byte"),
            ("shortValue", "()S", "short"),
        ] {
            register("java.lang.Integer.\(name)\(descriptor)") { vm, args in
                let value = vm.intOf(vm.handle(args, 0))
                switch body {
                case "long": return .long(Int64(value))
                case "double": return .double(Double(value))
                case "float": return .float(Float(value))
                case "byte": return .int(Int32(Int8(truncatingIfNeeded: value)))
                default: return .int(Int32(Int16(truncatingIfNeeded: value)))
                }
            }
        }
        register("java.lang.Integer.equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(1) }
            guard vm.boxClassName(left) == vm.boxClassName(right), vm.boxClassName(left) == "java.lang.Integer" else {
                return .int(0)
            }
            return .int(vm.intOf(left) == vm.intOf(right) ? 1 : 0)
        }
        register("java.lang.Integer.hashCode()I") { vm, args in .int(vm.intOf(vm.handle(args, 0))) }
        register("java.lang.Integer.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.intOf(vm.handle(args, 0)))))
        }
        register("java.lang.Integer.compareTo(Ljava/lang/Integer;)I") { vm, args in
            let left = vm.intOf(vm.handle(args, 0)), right = vm.intOf(vm.handle(args, 1))
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
    }

    private func installLongStandIns() {
        register("java.lang.Long.valueOf(Ljava/lang/String;)Ljava/lang/Long;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .object(vm.boxedLong(value))
        }
        register("java.lang.Long.valueOf(Ljava/lang/String;I)Ljava/lang/Long;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text, radix: Int(vm.int(args, 1))) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .object(vm.boxedLong(value))
        }
        register("java.lang.Long.parseLong(Ljava/lang/String;I)J") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text, radix: Int(vm.int(args, 1))) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .long(value)
        }
        register("java.lang.Long.decode(Ljava/lang/String;)Ljava/lang/Long;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Self.decodeInteger(text, bits: 64) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .object(vm.boxedLong(Int64(bitPattern: value)))
        }
        register("java.lang.Long.toString(JI)Ljava/lang/String;") { vm, args in
            let radix = Int(vm.int(args, 2))
            guard radix >= 2, radix <= 36 else { return .object(vm.stringHandle(String(vm.long(args, 0)))) }
            return .object(vm.stringHandle(String(vm.long(args, 0), radix: radix)))
        }
        register("java.lang.Long.toUnsignedString(J)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt64(bitPattern: vm.long(args, 0)))))
        }
        register("java.lang.Long.toUnsignedString(JI)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(UInt64(bitPattern: vm.long(args, 0)), radix: Int(vm.int(args, 2)))))
        }
        for (name, radix) in [("toHexString", 16), ("toOctalString", 8), ("toBinaryString", 2)] {
            register("java.lang.Long.\(name)(J)Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(String(UInt64(bitPattern: vm.long(args, 0)), radix: radix)))
            }
        }
        let unary: [(String, (Int64) -> Int64)] = [
            ("bitCount", { Int64($0.nonzeroBitCount) }),
            ("numberOfLeadingZeros", { Int64($0.leadingZeroBitCount) }),
            ("numberOfTrailingZeros", { Int64($0.trailingZeroBitCount) }),
            ("signum", { $0 == 0 ? 0 : ($0 < 0 ? -1 : 1) }),
        ]
        for (name, transform) in unary {
            register("java.lang.Long.\(name)(J)I") { vm, args in
                .int(Int32(transform(vm.long(args, 0))))
            }
        }
        register("java.lang.Long.highestOneBit(J)J") { vm, args in
            let value = UInt64(bitPattern: vm.long(args, 0))
            guard value != 0 else { return .long(0) }
            var shifted = value
            shifted |= shifted >> 1
            shifted |= shifted >> 2
            shifted |= shifted >> 4
            shifted |= shifted >> 8
            shifted |= shifted >> 16
            shifted |= shifted >> 32
            return .long(Int64(bitPattern: shifted - (shifted >> 1)))
        }
        register("java.lang.Long.lowestOneBit(J)J") { vm, args in
            let value = UInt64(bitPattern: vm.long(args, 0))
            return .long(Int64(bitPattern: value & (0 &- value)))
        }
        register("java.lang.Long.reverse(J)J") { vm, args in
            let value = UInt64(bitPattern: vm.long(args, 0))
            var result: UInt64 = 0
            var input = value
            for _ in 0..<64 {
                result = (result << 1) | (input & 1)
                input >>= 1
            }
            return .long(Int64(bitPattern: result))
        }
        register("java.lang.Long.reverseBytes(J)J") { vm, args in
            .long(Int64(bitPattern: UInt64(bitPattern: vm.long(args, 0)).byteSwapped))
        }
        register("java.lang.Long.rotateLeft(JI)J") { vm, args in
            let value = UInt64(bitPattern: vm.long(args, 0))
            let shift = UInt64(UInt32(bitPattern: vm.int(args, 2)) & 63)
            return .long(Int64(bitPattern: (value << shift) | (value >> ((64 - shift) & 63))))
        }
        register("java.lang.Long.rotateRight(JI)J") { vm, args in
            let value = UInt64(bitPattern: vm.long(args, 0))
            let shift = UInt64(UInt32(bitPattern: vm.int(args, 2)) & 63)
            return .long(Int64(bitPattern: (value >> shift) | (value << ((64 - shift) & 63))))
        }
        register("java.lang.Long.max(JJ)J") { vm, args in .long(max(vm.long(args, 0), vm.long(args, 2))) }
        register("java.lang.Long.min(JJ)J") { vm, args in .long(min(vm.long(args, 0), vm.long(args, 2))) }
        register("java.lang.Long.sum(JJ)J") { vm, args in .long(vm.long(args, 0) &+ vm.long(args, 2)) }
        register("java.lang.Long.compareUnsigned(JJ)I") { vm, args in
            let left = UInt64(bitPattern: vm.long(args, 0))
            let right = UInt64(bitPattern: vm.long(args, 2))
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Long.hashCode(J)I") { vm, args in
            let bits = UInt64(bitPattern: vm.long(args, 0))
            return .int(Int32(truncatingIfNeeded: bits ^ (bits >> 32)))
        }
        for (name, descriptor) in [
            ("intValue", "()I"), ("shortValue", "()S"), ("byteValue", "()B"),
            ("floatValue", "()F"), ("doubleValue", "()D"),
        ] {
            register("java.lang.Long.\(name)\(descriptor)") { vm, args in
                let value = vm.longOf(vm.handle(args, 0))
                switch name {
                case "intValue": return .int(Int32(truncatingIfNeeded: value))
                case "shortValue": return .int(Int32(Int16(truncatingIfNeeded: value)))
                case "byteValue": return .int(Int32(Int8(truncatingIfNeeded: value)))
                case "floatValue": return .float(Float(value))
                default: return .double(Double(value))
                }
            }
        }
        register("java.lang.Long.longValue()J") { vm, args in .long(vm.longOf(vm.handle(args, 0))) }
        register("java.lang.Long.equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(1) }
            guard vm.boxClassName(left) == "java.lang.Long", vm.boxClassName(right) == "java.lang.Long" else {
                return .int(0)
            }
            return .int(vm.longOf(left) == vm.longOf(right) ? 1 : 0)
        }
        register("java.lang.Long.hashCode()I") { vm, args in
            let bits = UInt64(bitPattern: vm.longOf(vm.handle(args, 0)))
            return .int(Int32(truncatingIfNeeded: bits ^ (bits >> 32)))
        }
        register("java.lang.Long.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.longOf(vm.handle(args, 0)))))
        }
        register("java.lang.Long.compareTo(Ljava/lang/Long;)I") { vm, args in
            let left = vm.longOf(vm.handle(args, 0)), right = vm.longOf(vm.handle(args, 1))
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
    }

    private func installShortByteStandIns() {
        for (owner, bits, minValue, maxValue) in [
            ("java.lang.Short", 16, Int64(Int16.min), Int64(Int16.max)),
            ("java.lang.Byte", 8, Int64(Int8.min), Int64(Int8.max)),
        ] {
            let simple = owner == "java.lang.Short" ? "Short" : "Byte"
            let primitive = bits == 16 ? "S" : "B"
            register("\(owner).valueOf(I)Ljava/lang/\(simple);") { vm, args in
                let value = Self.clampSigned(vm.int(args, 0), bits: bits)
                return .object(vm.allocateForeign(owner, NativeBox(UInt32(bitPattern: value))))
            }
            register("\(owner).valueOf(\(primitive))Ljava/lang/\(simple);") { vm, args in
                let value = Self.clampSigned(vm.int(args, 0), bits: bits)
                return .object(vm.allocateForeign(owner, NativeBox(UInt32(bitPattern: value))))
            }
            register("\(owner).valueOf(Ljava/lang/String;)Ljava/lang/\(simple);") { vm, args in
                let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
                guard let value = Int64(text), value >= minValue, value <= maxValue else {
                    throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
                }
                return .object(vm.allocateForeign(owner, NativeBox(UInt32(bitPattern: Int32(value)))))
            }
            register("\(owner).valueOf(Ljava/lang/String;I)Ljava/lang/\(simple);") { vm, args in
                let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
                guard let value = Int64(text, radix: Int(vm.int(args, 1))), value >= minValue, value <= maxValue else {
                    throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
                }
                return .object(vm.allocateForeign(owner, NativeBox(UInt32(bitPattern: Int32(value)))))
            }
            register("\(owner).parse\(simple)(Ljava/lang/String;)\(primitive)") { vm, args in
                let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
                guard let value = Int64(text), value >= minValue, value <= maxValue else {
                    throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
                }
                return .int(Int32(value))
            }
            register("\(owner).parse\(simple)(Ljava/lang/String;I)\(primitive)") { vm, args in
                let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
                guard let value = Int64(text, radix: Int(vm.int(args, 1))), value >= minValue, value <= maxValue else {
                    throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
                }
                return .int(Int32(value))
            }
            register("\(owner).toString(\(primitive))Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(String(Self.clampSigned(vm.int(args, 0), bits: bits))))
            }
            register("\(owner).compare(\(primitive)\(primitive))I") { vm, args in
                let left = Self.clampSigned(vm.int(args, 0), bits: bits)
                let right = Self.clampSigned(vm.int(args, 1), bits: bits)
                return .int(left == right ? 0 : (left < right ? -1 : 1))
            }
            register("\(owner).hashCode(\(primitive))I") { vm, args in
                .int(Self.clampSigned(vm.int(args, 0), bits: bits))
            }
            register("\(owner).equals(Ljava/lang/Object;)Z") { vm, args in
                let left = vm.handle(args, 0), right = vm.handle(args, 1)
                if left == right { return .int(1) }
                guard vm.boxClassName(left) == owner, vm.boxClassName(right) == owner else { return .int(0) }
                return .int(vm.intOf(left) == vm.intOf(right) ? 1 : 0)
            }
            register("\(owner).hashCode()I") { vm, args in .int(vm.intOf(vm.handle(args, 0))) }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(String(vm.intOf(vm.handle(args, 0)))))
            }
            register("\(owner).intValue()I") { vm, args in .int(vm.intOf(vm.handle(args, 0))) }
            register("\(owner).longValue()J") { vm, args in .long(Int64(vm.intOf(vm.handle(args, 0)))) }
            register("\(owner).doubleValue()D") { vm, args in .double(Double(vm.intOf(vm.handle(args, 0)))) }
            register("\(owner).floatValue()F") { vm, args in .float(Float(vm.intOf(vm.handle(args, 0)))) }
            register("\(owner).byteValue()B") { vm, args in
                .int(Int32(Int8(truncatingIfNeeded: vm.intOf(vm.handle(args, 0)))))
            }
            register("\(owner).shortValue()S") { vm, args in
                .int(Int32(Int16(truncatingIfNeeded: vm.intOf(vm.handle(args, 0)))))
            }
        }
    }

    private func installDoubleFloatStandIns() {
        register("java.lang.Double.valueOf(Ljava/lang/String;)Ljava/lang/Double;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Double(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .object(vm.boxedDouble(value))
        }
        register("java.lang.Float.valueOf(Ljava/lang/String;)Ljava/lang/Float;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Float(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .object(vm.allocateForeign("java.lang.Float", NativeBox(value.bitPattern)))
        }
        register("java.lang.Double.isFinite(D)Z") { vm, args in
            .int(vm.double(args, 0).isFinite ? 1 : 0)
        }
        register("java.lang.Float.isFinite(F)Z") { vm, args in
            .int(vm.float(args, 0).isFinite ? 1 : 0)
        }
        for (owner, descriptor) in [("java.lang.Double", "DD"), ("java.lang.Float", "FF")] {
            register("\(owner).min(\(descriptor))\(descriptor.prefix(1))") { vm, args in
                if owner == "java.lang.Double" { return .double(min(vm.double(args, 0), vm.double(args, 2))) }
                return .float(min(vm.float(args, 0), vm.float(args, 1)))
            }
            register("\(owner).max(\(descriptor))\(descriptor.prefix(1))") { vm, args in
                if owner == "java.lang.Double" { return .double(max(vm.double(args, 0), vm.double(args, 2))) }
                return .float(max(vm.float(args, 0), vm.float(args, 1)))
            }
            register("\(owner).sum(\(descriptor))\(descriptor.prefix(1))") { vm, args in
                if owner == "java.lang.Double" { return .double(vm.double(args, 0) + vm.double(args, 2)) }
                return .float(vm.float(args, 0) + vm.float(args, 1))
            }
            register("\(owner).isNaN(\(descriptor.prefix(1)))Z") { vm, args in
                if owner == "java.lang.Double" { return .int(vm.double(args, 0).isNaN ? 1 : 0) }
                return .int(vm.float(args, 0).isNaN ? 1 : 0)
            }
            register("\(owner).isInfinite(\(descriptor.prefix(1)))Z") { vm, args in
                if owner == "java.lang.Double" { return .int(vm.double(args, 0).isInfinite ? 1 : 0) }
                return .int(vm.float(args, 0).isInfinite ? 1 : 0)
            }
            register("\(owner).toString(\(descriptor.prefix(1)))Ljava/lang/String;") { vm, args in
                if owner == "java.lang.Double" {
                    return .object(vm.stringHandle(String(vm.double(args, 0))))
                }
                return .object(vm.stringHandle(String(vm.float(args, 0))))
            }
            register("\(owner).compare(\(descriptor))I") { vm, args in
                let left: Double = owner == "java.lang.Double" ? vm.double(args, 0) : Double(vm.float(args, 0))
                let right: Double = owner == "java.lang.Double" ? vm.double(args, 2) : Double(vm.float(args, 1))
                if left.isNaN || right.isNaN {
                    return .int(left.isNaN ? (right.isNaN ? 0 : 1) : -1)
                }
                return .int(left == right ? 0 : (left < right ? -1 : 1))
            }
        }
        register("java.lang.Double.doubleToLongBits(D)J") { vm, args in
            let value = vm.double(args, 0)
            return .long(Int64(bitPattern: value.isNaN ? Double.nan.bitPattern : value.bitPattern))
        }
        register("java.lang.Double.doubleToRawLongBits(D)J") { vm, args in
            .long(Int64(bitPattern: vm.double(args, 0).bitPattern))
        }
        register("java.lang.Double.longBitsToDouble(J)D") { vm, args in
            .double(Double(bitPattern: UInt64(bitPattern: vm.long(args, 0))))
        }
        register("java.lang.Float.floatToIntBits(F)I") { vm, args in
            let value = vm.float(args, 0)
            return .int(Int32(bitPattern: value.isNaN ? Float.nan.bitPattern : value.bitPattern))
        }
        register("java.lang.Float.floatToRawIntBits(F)I") { vm, args in
            .int(Int32(bitPattern: vm.float(args, 0).bitPattern))
        }
        register("java.lang.Float.intBitsToFloat(I)F") { vm, args in
            .float(Float(bitPattern: UInt32(bitPattern: vm.int(args, 0))))
        }
        for owner in ["java.lang.Double", "java.lang.Float"] {
            register("\(owner).isNaN()Z") { vm, args in
                if owner == "java.lang.Double" { return .int(vm.doubleOf(vm.handle(args, 0)).isNaN ? 1 : 0) }
                return .int(vm.broadFloatValue(vm.handle(args, 0)).isNaN ? 1 : 0)
            }
            register("\(owner).isInfinite()Z") { vm, args in
                if owner == "java.lang.Double" { return .int(vm.doubleOf(vm.handle(args, 0)).isInfinite ? 1 : 0) }
                return .int(vm.broadFloatValue(vm.handle(args, 0)).isInfinite ? 1 : 0)
            }
            register("\(owner).equals(Ljava/lang/Object;)Z") { vm, args in
                let left = vm.handle(args, 0), right = vm.handle(args, 1)
                if left == right { return .int(1) }
                guard vm.boxClassName(left) == owner, vm.boxClassName(right) == owner else { return .int(0) }
                if owner == "java.lang.Double" {
                    return .int(vm.doubleOf(left) == vm.doubleOf(right) ? 1 : 0)
                }
                return .int(vm.broadFloatValue(left) == vm.broadFloatValue(right) ? 1 : 0)
            }
            register("\(owner).hashCode()I") { vm, args in
                let handle = vm.handle(args, 0)
                if owner == "java.lang.Double" {
                    let bits = vm.doubleOf(handle).bitPattern
                    return .int(Int32(truncatingIfNeeded: bits ^ (bits >> 32)))
                }
                return .int(Int32(bitPattern: vm.broadFloatValue(handle).bitPattern))
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                if owner == "java.lang.Double" {
                    return .object(vm.stringHandle(String(vm.doubleOf(vm.handle(args, 0)))))
                }
                return .object(vm.stringHandle(String(vm.broadFloatValue(vm.handle(args, 0)))))
            }
            register("\(owner).doubleValue()D") { vm, args in
                if owner == "java.lang.Double" {
                    return .double(vm.doubleOf(vm.handle(args, 0)))
                }
                return .double(Double(vm.broadFloatValue(vm.handle(args, 0))))
            }
            register("\(owner).floatValue()F") { vm, args in
                if owner == "java.lang.Double" {
                    return .float(Float(vm.doubleOf(vm.handle(args, 0))))
                }
                return .float(vm.broadFloatValue(vm.handle(args, 0)))
            }
            register("\(owner).intValue()I") { vm, args in
                if owner == "java.lang.Double" {
                    return .int(vm.intOf(vm.handle(args, 0)))
                }
                return .int(Int32(vm.broadFloatValue(vm.handle(args, 0))))
            }
            register("\(owner).longValue()J") { vm, args in
                if owner == "java.lang.Double" {
                    return .long(vm.longOf(vm.handle(args, 0)))
                }
                return .long(Int64(vm.broadFloatValue(vm.handle(args, 0))))
            }
            register("\(owner).byteValue()B") { vm, args in
                let value: Double = owner == "java.lang.Double"
                    ? vm.doubleOf(vm.handle(args, 0))
                    : Double(vm.broadFloatValue(vm.handle(args, 0)))
                return .int(Int32(Int8(truncatingIfNeeded: Int64(value))))
            }
            register("\(owner).shortValue()S") { vm, args in
                let value: Double = owner == "java.lang.Double"
                    ? vm.doubleOf(vm.handle(args, 0))
                    : Double(vm.broadFloatValue(vm.handle(args, 0)))
                return .int(Int32(Int16(truncatingIfNeeded: Int64(value))))
            }
            let simple = owner == "java.lang.Double" ? "Double" : "Float"
            register("\(owner).compareTo(Ljava/lang/\(simple);)I") { vm, args in
                if owner == "java.lang.Double" {
                    let left = vm.doubleOf(vm.handle(args, 0)), right = vm.doubleOf(vm.handle(args, 1))
                    if left.isNaN || right.isNaN { return .int(left.isNaN ? (right.isNaN ? 0 : 1) : -1) }
                    return .int(left == right ? 0 : (left < right ? -1 : 1))
                }
                let left = vm.broadFloatValue(vm.handle(args, 0)), right = vm.broadFloatValue(vm.handle(args, 1))
                if left.isNaN || right.isNaN { return .int(left.isNaN ? (right.isNaN ? 0 : 1) : -1) }
                return .int(left == right ? 0 : (left < right ? -1 : 1))
            }
        }
    }

    private func installBooleanCharacterStandIns() {
        register("java.lang.Boolean.parseBoolean(Ljava/lang/String;)Z") { vm, args in
            let text = vm.handle(args, 0) == 0 ? "false" : vm.stringValue(of: vm.handle(args, 0))
            return .int(text.lowercased() == "true" ? 1 : 0)
        }
        register("java.lang.Boolean.valueOf(Ljava/lang/String;)Ljava/lang/Boolean;") { vm, args in
            let text = vm.handle(args, 0) == 0 ? "false" : vm.stringValue(of: vm.handle(args, 0))
            return .object(text.lowercased() == "true" ? vm.allocateForeign("java.lang.Boolean", NativeBox(1))
                : vm.allocateForeign("java.lang.Boolean", NativeBox(0)))
        }
        register("java.lang.Boolean.toString(Z)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.int(args, 0) != 0 ? "true" : "false"))
        }
        register("java.lang.Boolean.hashCode(Z)I") { vm, args in .int(vm.int(args, 0) != 0 ? 1231 : 1237) }
        register("java.lang.Boolean.compare(ZZ)I") { vm, args in
            let left = vm.int(args, 0) != 0, right = vm.int(args, 1) != 0
            return .int(left == right ? 0 : (left ? 1 : -1))
        }
        register("java.lang.Boolean.booleanValue()Z") { vm, args in
            .int(vm.boolOf(vm.handle(args, 0)) ? 1 : 0)
        }
        register("java.lang.Boolean.equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(1) }
            guard vm.boxClassName(left) == "java.lang.Boolean", vm.boxClassName(right) == "java.lang.Boolean" else {
                return .int(0)
            }
            return .int(vm.boolOf(left) == vm.boolOf(right) ? 1 : 0)
        }
        register("java.lang.Boolean.hashCode()I") { vm, args in .int(vm.boolOf(vm.handle(args, 0)) ? 1231 : 1237) }
        register("java.lang.Boolean.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.boolOf(vm.handle(args, 0)) ? "true" : "false"))
        }
        register("java.lang.Boolean.compareTo(Ljava/lang/Boolean;)I") { vm, args in
            let left = vm.boolOf(vm.handle(args, 0)), right = vm.boolOf(vm.handle(args, 1))
            return .int(left == right ? 0 : (left ? 1 : -1))
        }

        let charPredicates: [(String, (Character) -> Bool)] = [
            ("isLetter", { $0.isLetter }),
            ("isLetterOrDigit", { $0.isLetter || $0.isNumber }),
            ("isDigit", { $0.isNumber }),
            ("isWhitespace", { $0.isWhitespace }),
            ("isSpaceChar", { $0 == " " || $0 == "\u{00A0}" }),
            ("isUpperCase", { $0.isUppercase }),
            ("isLowerCase", { $0.isLowercase }),
            ("isTitleCase", { $0.isUppercase }),
            ("isPunctuation", { $0.isPunctuation }),
            ("isAlphabetic", { $0.isLetter }),
            ("isJavaIdentifierStart", { $0 == "_" || $0 == "$" || $0.isLetter }),
            ("isJavaIdentifierPart", { $0 == "_" || $0 == "$" || $0.isLetter || $0.isNumber }),
            ("isSurrogate", { $0.unicodeScalars.contains { $0.value >= 0xD800 && $0.value <= 0xDFFF } }),
            ("isHighSurrogate", { character in
                guard let scalar = character.unicodeScalars.first else { return false }
                return scalar.value >= 0xD800 && scalar.value <= 0xDBFF
            }),
            ("isLowSurrogate", { character in
                guard let scalar = character.unicodeScalars.first else { return false }
                return scalar.value >= 0xDC00 && scalar.value <= 0xDFFF
            }),
            ("isDefined", { _ in true }),
            ("isISOControl", { character in
                guard let scalar = character.unicodeScalars.first else { return false }
                return scalar.value <= 0x1F || (scalar.value >= 0x7F && scalar.value <= 0x9F)
            }),
        ]
        for (name, predicate) in charPredicates {
            register("java.lang.Character.\(name)(C)Z") { vm, args in
                if name == "isHighSurrogate" {
                    let unit = vm.handle(args, 0) & 0xFFFF
                    return .int(unit >= 0xD800 && unit <= 0xDBFF ? 1 : 0)
                }
                if name == "isLowSurrogate" {
                    let unit = vm.handle(args, 0) & 0xFFFF
                    return .int(unit >= 0xDC00 && unit <= 0xDFFF ? 1 : 0)
                }
                if name == "isSurrogate" {
                    let unit = vm.handle(args, 0) & 0xFFFF
                    return .int(unit >= 0xD800 && unit <= 0xDFFF ? 1 : 0)
                }
                let character = Character(UnicodeScalar(UInt32(vm.handle(args, 0))) ?? " ")
                return .int(predicate(character) ? 1 : 0)
            }
            register("java.lang.Character.\(name)(I)Z") { vm, args in
                let value = UInt32(bitPattern: vm.int(args, 0))
                guard let scalar = Unicode.Scalar(value) else { return .int(0) }
                return .int(predicate(Character(scalar)) ? 1 : 0)
            }
        }
        register("java.lang.Character.digit(CI)I") { vm, args in
            let character = Character(UnicodeScalar(UInt32(vm.handle(args, 0))) ?? "0")
            let radix = Int(vm.int(args, 1))
            guard let value = character.wholeNumberValue, value < radix else { return .int(-1) }
            return .int(Int32(value))
        }
        register("java.lang.Character.digit(II)I") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            guard let scalar = Unicode.Scalar(value) else { return .int(-1) }
            let radix = Int(vm.int(args, 1))
            guard let digit = Character(scalar).wholeNumberValue, digit < radix else { return .int(-1) }
            return .int(Int32(digit))
        }
        register("java.lang.Character.forDigit(II)C") { vm, args in
            let digit = Int(vm.int(args, 0))
            let radix = Int(vm.int(args, 1))
            guard radix >= 2, radix <= 36, digit >= 0, digit < radix else { return .int(0) }
            let text = String(digit, radix: radix)
            return .int(text.unicodeScalars.first.map { Int32($0.value) } ?? 0)
        }
        register("java.lang.Character.getNumericValue(C)I") { vm, args in
            let character = Character(UnicodeScalar(UInt32(vm.handle(args, 0))) ?? "0")
            return .int(Int32(character.wholeNumberValue ?? -1))
        }
        register("java.lang.Character.getNumericValue(I)I") { vm, args in
            let value = UInt32(bitPattern: vm.int(args, 0))
            guard let scalar = Unicode.Scalar(value) else { return .int(-1) }
            return .int(Int32(Character(scalar).wholeNumberValue ?? -1))
        }
        register("java.lang.Character.compare(CC)I") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.lang.Character.hashCode(C)I") { vm, args in .int(Int32(vm.handle(args, 0))) }
        register("java.lang.Character.toString(C)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(Unicode.Scalar(UInt32(vm.handle(args, 0))).map(String.init) ?? ""))
        }
        register("java.lang.Character.valueOf(C)Ljava/lang/Character;") { vm, args in
            .object(vm.allocateForeign("java.lang.Character", NativeBox(UInt32(vm.handle(args, 0)))))
        }
        register("java.lang.Character.charValue()C") { vm, args in
            .int(Int32(bitPattern: vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0))
        }
        register("java.lang.Character.equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(1) }
            guard vm.boxClassName(left) == "java.lang.Character", vm.boxClassName(right) == "java.lang.Character" else {
                return .int(0)
            }
            return .int(vm.intOf(left) == vm.intOf(right) ? 1 : 0)
        }
        register("java.lang.Character.hashCode()I") { vm, args in .int(vm.intOf(vm.handle(args, 0))) }
        register("java.lang.Character.toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(Unicode.Scalar(UInt32(bitPattern: vm.intOf(vm.handle(args, 0)))).map(String.init) ?? ""))
        }
        register("java.lang.Character.compareTo(Ljava/lang/Character;)I") { vm, args in
            let left = vm.intOf(vm.handle(args, 0)), right = vm.intOf(vm.handle(args, 1))
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
    }

    private static func clampSigned(_ value: Int32, bits: Int) -> Int32 {
        if bits == 8 { return Int32(Int8(truncatingIfNeeded: value)) }
        return Int32(Int16(truncatingIfNeeded: value))
    }

    private static func decodeInteger(_ text: String, bits: Int) -> UInt64? {
        var body = text
        var negative = false
        if body.hasPrefix("-") {
            negative = true
            body.removeFirst()
        } else if body.hasPrefix("+") {
            body.removeFirst()
        }
        let radix: Int
        if body.hasPrefix("0x") || body.hasPrefix("0X") {
            radix = 16
            body.removeFirst(2)
        } else if body.hasPrefix("#") {
            radix = 16
            body.removeFirst()
        } else if body.hasPrefix("0") && body.count > 1 {
            radix = 8
            body.removeFirst()
        } else {
            radix = 10
        }
        guard let magnitude = UInt64(body, radix: radix) else { return nil }
        if negative {
            if bits == 32 {
                return UInt64(UInt32(bitPattern: Int32(truncatingIfNeeded: -Int64(magnitude))))
            }
            return UInt64(bitPattern: -Int64(bitPattern: magnitude))
        }
        if bits == 32, magnitude > UInt64(UInt32.max) { return nil }
        return magnitude
    }

    // MARK: - Math and System

    private func installJavaMathStandIns() {
        libraryStaticFields["java.lang.Math.PI"] = Double.pi.bitPattern
        libraryStaticFields["java.lang.Math.E"] = Foundation.exp(1.0).bitPattern
        register("java.lang.Math.cbrt(D)D") { vm, args in .double(Foundation.cbrt(vm.double(args, 0))) }
        register("java.lang.Math.sinh(D)D") { vm, args in .double(Foundation.sinh(vm.double(args, 0))) }
        register("java.lang.Math.cosh(D)D") { vm, args in .double(Foundation.cosh(vm.double(args, 0))) }
        register("java.lang.Math.tanh(D)D") { vm, args in .double(Foundation.tanh(vm.double(args, 0))) }
        register("java.lang.Math.asin(D)D") { vm, args in .double(Foundation.asin(vm.double(args, 0))) }
        register("java.lang.Math.acos(D)D") { vm, args in .double(Foundation.acos(vm.double(args, 0))) }
        register("java.lang.Math.atan(D)D") { vm, args in .double(Foundation.atan(vm.double(args, 0))) }
        register("java.lang.Math.log1p(D)D") { vm, args in .double(Foundation.log1p(vm.double(args, 0))) }
        register("java.lang.Math.expm1(D)D") { vm, args in .double(Foundation.expm1(vm.double(args, 0))) }
        register("java.lang.Math.IEEEremainder(DD)D") { vm, args in
            .double(Foundation.remainder(vm.double(args, 0), vm.double(args, 2)))
        }
        register("java.lang.Math.signum(D)D") { vm, args in
            let value = vm.double(args, 0)
            return .double(value == 0 ? 0 : (value < 0 ? -1 : 1))
        }
        register("java.lang.Math.signum(F)F") { vm, args in
            let value = vm.float(args, 0)
            return .float(value == 0 ? 0 : (value < 0 ? -1 : 1))
        }
        register("java.lang.Math.copySign(DD)D") { vm, args in
            let magnitude = abs(vm.double(args, 0))
            let sign = vm.double(args, 2).sign
            return .double(sign == .minus ? -magnitude : magnitude)
        }
        register("java.lang.Math.copySign(FF)F") { vm, args in
            let magnitude = abs(vm.float(args, 0))
            let sign = vm.float(args, 1).sign
            return .float(sign == .minus ? -magnitude : magnitude)
        }
        register("java.lang.Math.nextAfter(DD)D") { vm, args in
            .double(Foundation.nextafter(vm.double(args, 0), vm.double(args, 2)))
        }
        register("java.lang.Math.nextUp(D)D") { vm, args in
            .double(Foundation.nextafter(vm.double(args, 0), Double.infinity))
        }
        register("java.lang.Math.nextDown(D)D") { vm, args in
            .double(Foundation.nextafter(vm.double(args, 0), -Double.infinity))
        }
        register("java.lang.Math.ulp(D)D") { vm, args in .double(abs(vm.double(args, 0)).ulp) }
        register("java.lang.Math.getExponent(D)I") { vm, args in
            let bits = vm.double(args, 0).bitPattern
            return .int(Int32((bits >> 52) & 0x7FF) - 1023)
        }
        register("java.lang.Math.random()D") { _, _ in .double(Double.random(in: 0..<1)) }
        register("java.lang.Math.floorDiv(II)I") { vm, args in
            let left = vm.int(args, 0), right = vm.int(args, 1)
            guard right != 0 else { throw InterpreterError.javaException("ArithmeticException: / by zero") }
            let quotient = left / right
            let remainder = left % right
            return .int((remainder != 0 && ((left ^ right) < 0)) ? quotient - 1 : quotient)
        }
        register("java.lang.Math.floorMod(II)I") { vm, args in
            let left = vm.int(args, 0), right = vm.int(args, 1)
            guard right != 0 else { throw InterpreterError.javaException("ArithmeticException: / by zero") }
            let remainder = left % right
            return .int((remainder != 0 && ((remainder ^ right) < 0)) ? remainder + right : remainder)
        }
        register("java.lang.Math.floorDiv(JJ)J") { vm, args in
            let left = vm.long(args, 0), right = vm.long(args, 2)
            guard right != 0 else { throw InterpreterError.javaException("ArithmeticException: / by zero") }
            let quotient = left / right
            let remainder = left % right
            return .long((remainder != 0 && ((left ^ right) < 0)) ? quotient - 1 : quotient)
        }
        register("java.lang.Math.floorMod(JJ)J") { vm, args in
            let left = vm.long(args, 0), right = vm.long(args, 2)
            guard right != 0 else { throw InterpreterError.javaException("ArithmeticException: / by zero") }
            let remainder = left % right
            return .long((remainder != 0 && ((remainder ^ right) < 0)) ? remainder + right : remainder)
        }
        for (name, operation) in [
            ("addExact", { (left: Int32, right: Int32) -> Int32 in left &+ right }),
            ("subtractExact", { (left: Int32, right: Int32) -> Int32 in left &- right }),
            ("multiplyExact", { (left: Int32, right: Int32) -> Int32 in left &* right }),
        ] {
            register("java.lang.Math.\(name)(II)I") { vm, args in
                .int(operation(vm.int(args, 0), vm.int(args, 1)))
            }
        }
        for (name, operation) in [
            ("addExact", { (left: Int64, right: Int64) -> Int64 in left &+ right }),
            ("subtractExact", { (left: Int64, right: Int64) -> Int64 in left &- right }),
            ("multiplyExact", { (left: Int64, right: Int64) -> Int64 in left &* right }),
        ] {
            register("java.lang.Math.\(name)(JJ)J") { vm, args in
                .long(operation(vm.long(args, 0), vm.long(args, 2)))
            }
        }
        register("java.lang.Math.incrementExact(I)I") { vm, args in .int(vm.int(args, 0) &+ 1) }
        register("java.lang.Math.decrementExact(I)I") { vm, args in .int(vm.int(args, 0) &- 1) }
        register("java.lang.Math.negateExact(I)I") { vm, args in .int(0 &- vm.int(args, 0)) }
        register("java.lang.Math.incrementExact(J)J") { vm, args in .long(vm.long(args, 0) &+ 1) }
        register("java.lang.Math.decrementExact(J)J") { vm, args in .long(vm.long(args, 0) &- 1) }
        register("java.lang.Math.negateExact(J)J") { vm, args in .long(0 &- vm.long(args, 0)) }
        register("java.lang.Math.toIntExact(J)I") { vm, args in .int(Int32(truncatingIfNeeded: vm.long(args, 0))) }

        // StrictMath mirrors Math's elementary functions.
        for (name, descriptor, ret) in [
            ("abs", "D", "D"), ("abs", "I", "I"), ("abs", "J", "J"), ("abs", "F", "F"),
            ("min", "II", "I"), ("max", "II", "I"), ("min", "JJ", "J"), ("max", "JJ", "J"),
            ("min", "DD", "D"), ("max", "DD", "D"), ("min", "FF", "F"), ("max", "FF", "F"),
            ("sqrt", "D", "D"), ("pow", "DD", "D"), ("ceil", "D", "D"), ("floor", "D", "D"),
            ("rint", "D", "D"), ("round", "D", "J"), ("round", "F", "I"),
            ("log", "D", "D"), ("log10", "D", "D"), ("exp", "D", "D"),
            ("sin", "D", "D"), ("cos", "D", "D"), ("tan", "D", "D"),
            ("asin", "D", "D"), ("acos", "D", "D"), ("atan", "D", "D"), ("atan2", "DD", "D"),
            ("hypot", "DD", "D"), ("cbrt", "D", "D"), ("sinh", "D", "D"),
            ("cosh", "D", "D"), ("tanh", "D", "D"), ("signum", "D", "D"), ("signum", "F", "F"),
        ] {
            let mathKey = "java.lang.Math.\(name)(\(descriptor))\(ret)"
            let strictKey = "java.lang.StrictMath.\(name)(\(descriptor))\(ret)"
            registerAlias(strictKey, mathKey)
        }
        libraryStaticFields["java.lang.StrictMath.PI"] = Double.pi.bitPattern
        libraryStaticFields["java.lang.StrictMath.E"] = Foundation.exp(1.0).bitPattern
    }

    private func installJavaSystemStandIns() {
        func systemProperty(_ name: String) -> String? {
            switch name {
            case "os.name": return "Linux"
            case "os.arch": return "aarch64"
            case "file.separator": return "/"
            case "path.separator": return ":"
            case "line.separator": return "\n"
            case "file.encoding", "native.encoding": return "UTF-8"
            case "java.version", "java.specification.version": return "21"
            case "java.class.version": return "65.0"
            case "java.io.tmpdir", "user.dir": return NSTemporaryDirectory()
            case "user.home": return NSHomeDirectory()
            case "http.agent": return browserUserAgent
            default: return nil
            }
        }
        register("java.lang.System.exit(I)V") { _, _ in .void }
        register("java.lang.System.loadLibrary(Ljava/lang/String;)V") { _, _ in .void }
        register("java.lang.System.load(Ljava/lang/String;)V") { _, _ in .void }
        register("java.lang.System.setIn(Ljava/io/InputStream;)V") { _, _ in .void }
        register("java.lang.System.setOut(Ljava/io/PrintStream;)V") { _, _ in .void }
        register("java.lang.System.setErr(Ljava/io/PrintStream;)V") { _, _ in .void }
        register("java.lang.Runtime.getRuntime()Ljava/lang/Runtime;") { vm, _ in
            .object(vm.runtimeInstance("java.lang.Runtime"))
        }
        register("java.lang.Runtime.availableProcessors()I") { _, _ in
            .int(Int32(ProcessInfo.processInfo.processorCount))
        }
        register("java.lang.Runtime.maxMemory()J") { _, _ in .long(256 * 1024 * 1024) }
        register("java.lang.Runtime.totalMemory()J") { _, _ in .long(64 * 1024 * 1024) }
        register("java.lang.Runtime.freeMemory()J") { _, _ in .long(32 * 1024 * 1024) }
        register("java.lang.Runtime.gc()V") { _, _ in .void }
        register("java.lang.System.gc()V") { _, _ in .void }
        register("java.lang.System.runFinalization()V") { _, _ in .void }
        register("java.lang.System.availableProcessors()I") { _, _ in .int(Int32(ProcessInfo.processInfo.processorCount)) }
        register("java.lang.System.getenv()Ljava/util/Map;") { vm, _ in
            let map = NativeMap()
            for (key, value) in ProcessInfo.processInfo.environment {
                map.entries[key] = vm.stringHandle(value)
            }
            return .object(vm.allocateForeign("java.util.HashMap", map))
        }
        register("java.lang.System.getProperties()Ljava/util/Properties;") { vm, _ in
            let map = NativeMap()
            for key in [
                "line.separator", "file.separator", "path.separator", "os.name", "os.arch",
                "file.encoding", "native.encoding", "java.version", "java.specification.version",
                "java.class.version", "java.io.tmpdir", "user.dir", "user.home", "http.agent",
            ] {
                if let value = systemProperty(key) {
                    map.entries[key] = vm.stringHandle(value)
                }
            }
            return .object(vm.allocateForeign("java.util.Properties", map))
        }
        register("java.lang.System.setProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 1)))
        }
        register("java.lang.System.clearProperty(Ljava/lang/String;)Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(""))
        }
        register("java.lang.System.getProperty(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let value = systemProperty(vm.text(args, 0)) else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("java.lang.System.getProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            if let value = systemProperty(vm.text(args, 0)) { return .object(vm.stringHandle(value)) }
            return .object(vm.handle(args, 1))
        }
        register("java.lang.System.getenv(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let value = ProcessInfo.processInfo.environment[vm.text(args, 0)] else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("java.lang.Thread.sleep(JI)V") { vm, args in
            let millis = vm.long(args, 0)
            let nanos = vm.int(args, 1)
            let seconds = min(max(Double(millis) / 1000 + Double(nanos) / 1_000_000_000, 0), 5)
            if seconds > 0.001 { Thread.sleep(forTimeInterval: seconds) }
            return .void
        }
        register("java.lang.Thread.getId()J") { _, _ in .long(1) }
        register("java.lang.Thread.interrupted()Z") { _, _ in .int(0) }
        register("java.lang.Thread.isInterrupted()Z") { _, _ in .int(0) }
        register("java.lang.Thread.isAlive()Z") { _, _ in .int(0) }
        register("java.lang.Thread.setName(Ljava/lang/String;)V") { _, _ in .void }
        register("java.lang.Thread.setPriority(I)V") { _, _ in .void }
        register("java.lang.Thread.getPriority()I") { _, _ in .int(5) }
        register("java.lang.Thread.start()V") { _, _ in .void }
        register("java.lang.Thread.run()V") { _, _ in .void }
        register("java.lang.Thread.join()V") { _, _ in .void }
        register("java.lang.Thread.join(J)V") { _, _ in .void }
        register("java.lang.Thread.yield()V") { _, _ in .void }
        register("java.lang.Runnable.run()V") { _, _ in .void }
    }

    private func installJavaObjectsStandIns() {
        register("java.util.Objects.equals(Ljava/lang/Object;Ljava/lang/Object;)Z") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(1) }
            if left == 0 || right == 0 { return .int(0) }
            if let a = vm.string(at: left), let b = vm.string(at: right) { return .int(a == b ? 1 : 0) }
            if vm.boxClassName(left) == vm.boxClassName(right), let className = vm.boxClassName(left) {
                switch className {
                case "java.lang.Integer", "java.lang.Short", "java.lang.Byte", "java.lang.Character":
                    return .int(vm.intOf(left) == vm.intOf(right) ? 1 : 0)
                case "java.lang.Long":
                    return .int(vm.longOf(left) == vm.longOf(right) ? 1 : 0)
                case "java.lang.Double", "java.lang.Float":
                    return .int(vm.doubleOf(left) == vm.doubleOf(right) ? 1 : 0)
                case "java.lang.Boolean":
                    return .int(vm.boolOf(left) == vm.boolOf(right) ? 1 : 0)
                default: break
                }
            }
            return .int(left == right ? 1 : 0)
        }
        register("java.util.Objects.deepEquals(Ljava/lang/Object;Ljava/lang/Object;)Z") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(1) }
            if let a = vm.string(at: left), let b = vm.string(at: right) { return .int(a == b ? 1 : 0) }
            return .int(0)
        }
        register("java.util.Objects.hashCode(Ljava/lang/Object;)I") { vm, args in
            let value = vm.handle(args, 0)
            return .int(value == 0 ? 0 : vm.valueHash(value))
        }
        register("java.util.Objects.hash([Ljava/lang/Object;)I") { vm, args in
            var hash: Int32 = 1
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                for item in array.words {
                    hash = 31 &* hash &+ (item == 0 ? 0 : vm.valueHash(item))
                }
            }
            return .int(hash)
        }
        register("java.util.Objects.isNull(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.handle(args, 0) == 0 ? 1 : 0)
        }
        register("java.util.Objects.nonNull(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.handle(args, 0) != 0 ? 1 : 0)
        }
        register("java.util.Objects.requireNonNull(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else { throw InterpreterError.nullReference("Objects.requireNonNull") }
            return .object(value)
        }
        register("java.util.Objects.requireNonNull(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else {
                throw InterpreterError.javaException("NullPointerException: \(vm.stringValue(of: vm.handle(args, 1)))")
            }
            return .object(value)
        }
        register("java.util.Objects.requireNonNull(Ljava/lang/Object;Ljava/util/function/Supplier;)Ljava/lang/Object;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else { throw InterpreterError.nullReference("Objects.requireNonNull") }
            return .object(value)
        }
        register("java.util.Objects.requireNonNullElse(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            let value = vm.handle(args, 0)
            return .object(value != 0 ? value : vm.handle(args, 1))
        }
        register("java.util.Objects.compare(Ljava/lang/Object;Ljava/lang/Object;Ljava/util/Comparator;)I") { vm, args in
            let left = vm.handle(args, 0), right = vm.handle(args, 1)
            if left == right { return .int(0) }
            if let a = vm.string(at: left), let b = vm.string(at: right) {
                return .int(vm.javaCompare(a, b))
            }
            let comparator = vm.handle(args, 2)
            if comparator != 0,
               let outcome = try? vm.call(
                   method: "compare",
                   descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)I",
                   on: comparator,
                   arguments: [.object(left), .object(right)]
               ), case .int(let result) = outcome.value {
                return .int(result)
            }
            return .int(vm.compareValues(left, right))
        }
    }

    func boxClassName(_ handle: UInt32) -> String? {
        guard case .instance(let instance)? = object(at: handle) else { return nil }
        return instance.className
    }
}
