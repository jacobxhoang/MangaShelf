//
//  StandInsJavaCollections.swift
//  Tachidoku
//
//  The rest of java.util and the Kotlin standard library helpers extensions
//  call: arrays, collections, Optional, UUID, Random, StringTokenizer, byte
//  streams, and the Kotlin collection, text and math functions around them.
//

import Foundation
import CryptoKit

/// A java.util.Optional: either a value or nothing.
final class NativeOptional {
    let value: UInt32
    let present: Bool

    init(value: UInt32, present: Bool) {
        self.value = value
        self.present = present
    }
}

/// A java.util.Comparator the runtime made for reverseOrder, or a Kotlin
/// comparator boxed around another one.
final class NativeComparatorBox {
    let reverse: Bool
    let base: UInt32

    init(reverse: Bool, base: UInt32 = 0) {
        self.reverse = reverse
        self.base = base
    }
}

/// A java.util.Random's state.
final class NativeRandom {
    var state: UInt64

    init(seed: Int64) {
        state = UInt64(bitPattern: seed) &+ 0x9E37_79B9_7F4A_7C15
    }

    func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

/// A java.util.StringTokenizer.
final class NativeStringTokenizer {
    let text: [Character]
    var delimiters: Set<Character>
    var returnDelimiters: Bool
    var position = 0

    init(_ text: String, delimiters: String?, returnDelimiters: Bool) {
        self.text = Array(text)
        if let delimiters {
            self.delimiters = Set(delimiters)
        } else {
            self.delimiters = Set(" \t\n\r\u{0C}")
        }
        self.returnDelimiters = returnDelimiters
    }

    func nextToken() -> String? {
        if !returnDelimiters {
            while position < text.count, delimiters.contains(text[position]) { position += 1 }
        }
        guard position < text.count else { return nil }
        if returnDelimiters, delimiters.contains(text[position]) {
            let delimiter = String(text[position])
            position += 1
            return delimiter
        }
        var token = ""
        while position < text.count, !delimiters.contains(text[position]) {
            token.append(text[position])
            position += 1
        }
        return token
    }
}

/// A java.io.ByteArrayOutputStream.
final class NativeByteArrayOutputStream {
    var data = Data()
}

extension VirtualMachine {
    // MARK: - Array helpers

    func javaArrayItemStrings(_ array: HeapArray, deep: Bool) -> [String] {
        let per = array.wordsPerElement
        var items: [String] = []
        items.reserveCapacity(array.count)
        for index in 0..<array.count {
            let position = index * per
            switch array.typeDescriptor {
            case "[Z":
                items.append(array.words[position] & 1 != 0 ? "true" : "false")
            case "[B":
                items.append(String(Int8(truncatingIfNeeded: array.words[position])))
            case "[C":
                let unit = UInt16(truncatingIfNeeded: array.words[position])
                items.append(String(decoding: [unit], as: UTF16.self))
            case "[S":
                items.append(String(Int16(truncatingIfNeeded: array.words[position])))
            case "[I":
                items.append(String(Int32(bitPattern: array.words[position])))
            case "[J":
                let low = array.words[position]
                let high = array.words[position + 1]
                items.append(String(Int64(bitPattern: UInt64(low) | UInt64(high) << 32)))
            case "[F":
                items.append(String(Float(bitPattern: array.words[position])))
            case "[D":
                let low = array.words[position]
                let high = array.words[position + 1]
                items.append(String(Double(bitPattern: UInt64(low) | UInt64(high) << 32)))
            default:
                let word = array.words[position]
                if word == 0 {
                    items.append("null")
                } else if deep, case .array = object(at: word) {
                    items.append(javaArrayText(word, deep: true))
                } else {
                    items.append(stringValue(of: word))
                }
            }
        }
        return items
    }

    func javaArrayText(_ handle: UInt32, deep: Bool = false) -> String {
        guard case .array(let array)? = object(at: handle) else { return "null" }
        return "[" + javaArrayItemStrings(array, deep: deep).joined(separator: ", ") + "]"
    }

    func javaArrayHash(_ handle: UInt32) -> Int32 {
        guard case .array(let array)? = object(at: handle) else { return 0 }
        let per = array.wordsPerElement
        var hash: Int32 = 1
        for index in 0..<array.count {
            let position = index * per
            let item: Int32
            switch array.typeDescriptor {
            case "[Z": item = array.words[position] & 1 != 0 ? 1231 : 1237
            case "[B": item = Int32(Int8(truncatingIfNeeded: array.words[position]))
            case "[C": item = Int32(UInt16(truncatingIfNeeded: array.words[position]))
            case "[S": item = Int32(Int16(truncatingIfNeeded: array.words[position]))
            case "[I": item = Int32(bitPattern: array.words[position])
            case "[J":
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                item = Int32(truncatingIfNeeded: bits ^ (bits >> 32))
            case "[F": item = Int32(bitPattern: array.words[position])
            case "[D":
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                item = Int32(truncatingIfNeeded: bits ^ (bits >> 32))
            default:
                item = valueHash(array.words[position])
            }
            hash = 31 &* hash &+ item
        }
        return hash
    }

    func javaArrayEquals(_ left: UInt32, _ right: UInt32, deep: Bool = false) -> Bool {
        if left == right { return true }
        guard case .array(let a)? = object(at: left), case .array(let b)? = object(at: right) else {
            return false
        }
        guard a.count == b.count else { return false }
        if a.typeDescriptor.hasPrefix("[L") || a.typeDescriptor.hasPrefix("[[") {
            for index in 0..<a.count {
                let x = a.words[index]
                let y = b.words[index]
                if x == y { continue }
                if deep, case .array = object(at: x), case .array = object(at: y) {
                    if !javaArrayEquals(x, y, deep: true) { return false }
                } else if !javaObjectsEqual(x, y) {
                    return false
                }
            }
            return true
        }
        let per = a.wordsPerElement
        for index in 0..<(a.count * per) where a.words[index] != b.words[index] {
            return false
        }
        return true
    }

    func javaObjectsEqual(_ left: UInt32, _ right: UInt32) -> Bool {
        if left == right { return true }
        if left == 0 || right == 0 { return false }
        if let a = string(at: left), let b = string(at: right) { return a == b }
        guard let className = boxClassName(left), className == boxClassName(right) else { return false }
        switch className {
        case "java.lang.Integer", "java.lang.Short", "java.lang.Byte", "java.lang.Character":
            return intOf(left) == intOf(right)
        case "java.lang.Long":
            return longOf(left) == longOf(right)
        case "java.lang.Double", "java.lang.Float":
            return doubleOf(left) == doubleOf(right)
        case "java.lang.Boolean":
            return boolOf(left) == boolOf(right)
        default:
            return false
        }
    }

    func javaDefaultCompare(_ left: UInt32, _ right: UInt32) -> Int32 {
        if left == right { return 0 }
        if let a = string(at: left), let b = string(at: right) { return javaCompare(a, b) }
        if boxClassName(left) != nil, boxClassName(right) != nil {
            let a = doubleOf(left), b = doubleOf(right)
            return a == b ? 0 : (a < b ? -1 : 1)
        }
        return compareValues(left, right)
    }

    func javaCompareHandles(_ left: UInt32, _ right: UInt32, comparator: UInt32 = 0) -> Int32 {
        if comparator != 0 {
            if let box = payload(at: comparator, as: NativeComparatorBox.self) {
                let base: Int32
                if box.base != 0 {
                    base = javaCompareHandles(left, right, comparator: box.base)
                } else {
                    base = javaDefaultCompare(left, right)
                }
                return box.reverse ? -base : base
            }
            if let outcome = try? call(
                method: "compare",
                descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)I",
                on: comparator,
                arguments: [.object(left), .object(right)]
            ), case .int(let result) = outcome.value {
                return result
            }
            if let outcome = try? callLambda(comparator, [.object(left), .object(right)]),
               case .int(let result) = outcome {
                return result
            }
        }
        return javaDefaultCompare(left, right)
    }

    func javaSortArray(_ handle: UInt32, from: Int? = nil, to: Int? = nil) {
        guard case .array(let array)? = object(at: handle) else { return }
        let per = array.wordsPerElement
        let start = min(max(from ?? 0, 0), array.count)
        let end = min(max(to ?? array.count, start), array.count)
        guard start < end else { return }
        switch array.typeDescriptor {
        case "[B":
            var values = (start..<end).map { Int8(truncatingIfNeeded: array.words[$0]) }
            values.sort()
            for (offset, value) in values.enumerated() {
                array.words[start + offset] = UInt32(UInt8(bitPattern: value))
            }
        case "[C":
            var values = (start..<end).map { UInt16(truncatingIfNeeded: array.words[$0]) }
            values.sort()
            for (offset, value) in values.enumerated() {
                array.words[start + offset] = UInt32(value)
            }
        case "[S":
            var values = (start..<end).map { Int16(truncatingIfNeeded: array.words[$0]) }
            values.sort()
            for (offset, value) in values.enumerated() {
                array.words[start + offset] = UInt32(UInt16(bitPattern: value))
            }
        case "[I":
            var values = (start..<end).map { Int32(bitPattern: array.words[$0]) }
            values.sort()
            for (offset, value) in values.enumerated() {
                array.words[start + offset] = UInt32(bitPattern: value)
            }
        case "[J":
            var values = (start..<end).map { index -> Int64 in
                let position = index * per
                return Int64(bitPattern: UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32)
            }
            values.sort()
            for (offset, value) in values.enumerated() {
                let position = (start + offset) * per
                let bits = UInt64(bitPattern: value)
                array.words[position] = UInt32(bits & 0xFFFF_FFFF)
                array.words[position + 1] = UInt32(bits >> 32)
            }
        case "[F":
            var values = (start..<end).map { Float(bitPattern: array.words[$0]) }
            values.sort()
            for (offset, value) in values.enumerated() {
                array.words[start + offset] = value.bitPattern
            }
        case "[D":
            var values = (start..<end).map { index -> Double in
                let position = index * per
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                return Double(bitPattern: bits)
            }
            values.sort()
            for (offset, value) in values.enumerated() {
                let position = (start + offset) * per
                let bits = value.bitPattern
                array.words[position] = UInt32(bits & 0xFFFF_FFFF)
                array.words[position + 1] = UInt32(bits >> 32)
            }
        default:
            break
        }
    }

    func javaSortObjectArray(_ handle: UInt32, comparator: UInt32 = 0, from: Int? = nil, to: Int? = nil) {
        guard case .array(let array)? = object(at: handle) else { return }
        let start = min(max(from ?? 0, 0), array.count)
        let end = min(max(to ?? array.count, start), array.count)
        guard start < end else { return }
        let values = Array(array.words[start..<end])
        let sorted = values.sorted { javaCompareHandles($0, $1, comparator: comparator) < 0 }
        for (offset, value) in sorted.enumerated() {
            array.words[start + offset] = value
        }
    }

    func javaFillArray(_ handle: UInt32, from: Int, to: Int, low: UInt32, high: UInt32 = 0) {
        guard case .array(let array)? = object(at: handle) else { return }
        let per = array.wordsPerElement
        let start = min(max(from, 0), array.count)
        let end = min(max(to, start), array.count)
        for index in start..<end {
            if per == 2 {
                array.words[index * per] = low
                array.words[index * per + 1] = high
            } else {
                array.words[index] = low
            }
        }
    }

    func javaFindIndex(_ handle: UInt32, _ target: UInt32) -> Int32 {
        guard case .array(let array)? = object(at: handle) else { return -1 }
        let per = array.wordsPerElement
        for index in 0..<array.count {
            let position = index * per
            if array.typeDescriptor == "[J" || array.typeDescriptor == "[D" {
                let low = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                let targetLow = UInt64(target) | UInt64(handle >> 0)
                _ = targetLow
                if low == UInt64(bitPattern: Int64(Int32(bitPattern: target))) { return Int32(index) }
            } else if array.typeDescriptor == "[Ljava/lang/Object;" || array.typeDescriptor.hasPrefix("[L") {
                if javaObjectsEqual(array.words[position], target) { return Int32(index) }
            } else if array.words[position] == target {
                return Int32(index)
            }
        }
        return -1
    }

    func javaBinarySearch(_ handle: UInt32, target: Int32) -> Int32 {
        guard case .array(let array)? = object(at: handle) else { return -1 }
        let per = array.wordsPerElement
        var low = 0
        var high = array.count - 1
        while low <= high {
            let middle = (low + high) >> 1
            let position = middle * per
            let value: Int32
            if array.typeDescriptor == "[J" {
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                let long = Int64(bitPattern: bits)
                if long == Int64(target) { return Int32(middle) }
                if long < Int64(target) { low = middle + 1 } else { high = middle - 1 }
                continue
            } else {
                value = Int32(bitPattern: array.words[position])
            }
            if value == target { return Int32(middle) }
            if value < target { low = middle + 1 } else { high = middle - 1 }
        }
        return Int32(-(low + 1))
    }

    func broadItems(_ arguments: [UInt32], _ index: Int) -> [UInt32] {
        if let list = try? list(arguments, index, "collection") { return list.items }
        if let items = try? sequenceItems(arguments, index, "sequence") { return items }
        return []
    }

    func broadMapValue(_ lambda: UInt32, _ value: UInt32) -> UInt32 {
        guard lambda != 0, let outcome = try? callLambda(lambda, [.object(value)]) else { return 0 }
        return runtimeHandle(outcome)
    }

    func broadPredicate(_ lambda: UInt32, _ value: UInt32) -> Bool {
        guard lambda != 0, let outcome = try? callLambda(lambda, [.object(value)]) else { return false }
        return boolOf(runtimeHandle(outcome))
    }

    // MARK: - Installer

    func installJavaCollectionsStandIns() {
        installJavaArraysStandIns()
        installJavaCollectionsUtilities()
        installJavaOptionalStandIns()
        installJavaUUIDStandIns()
        installJavaRandomStandIns()
        installJavaStringTokenizerStandIns()
        installJavaByteStreamStandIns()
        installKotlinBroadStandIns()
    }

    // MARK: - java.util.Arrays

    private func installJavaArraysStandIns() {
        let types = [
            "[Ljava/lang/Object;", "[Ljava/lang/String;", "[Ljava/lang/Class;",
            "[I", "[J", "[B", "[C", "[S", "[Z", "[F", "[D",
        ]
        for type in types {
            register("java.util.Arrays.toString(\(type))Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.javaArrayText(vm.handle(args, 0))))
            }
            register("java.util.Arrays.hashCode(\(type))I") { vm, args in
                .int(vm.javaArrayHash(vm.handle(args, 0)))
            }
            register("java.util.Arrays.equals(\(type)\(type))Z") { vm, args in
                .int(vm.javaArrayEquals(vm.handle(args, 0), vm.handle(args, 1)) ? 1 : 0)
            }
            register("java.util.Arrays.copyOfRange(\(type)II)\(type)") { vm, args in
                guard case .array(let old)? = vm.object(at: vm.handle(args, 0)) else {
                    throw InterpreterError.nullReference("Arrays.copyOfRange")
                }
                let count = old.count
                let from = min(max(Int(vm.int(args, 1)), 0), count)
                let to = min(max(Int(vm.int(args, 2)), from), count)
                let per = old.wordsPerElement
                let words = Array(old.words[(from * per)..<(to * per)])
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: old.typeDescriptor, words: words))))
            }
        }
        register("java.util.Arrays.deepToString([Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.javaArrayText(vm.handle(args, 0), deep: true)))
        }
        register("java.util.Arrays.deepEquals([Ljava/lang/Object;[Ljava/lang/Object;)Z") { vm, args in
            .int(vm.javaArrayEquals(vm.handle(args, 0), vm.handle(args, 1), deep: true) ? 1 : 0)
        }
        register("java.util.Arrays.deepHashCode([Ljava/lang/Object;)I") { vm, args in
            .int(vm.javaArrayHash(vm.handle(args, 0)))
        }

        // fill
        let single: [(String, String)] = [
            ("[I", "I"), ("[B", "B"), ("[C", "C"), ("[S", "S"), ("[Z", "Z"), ("[F", "F"),
        ]
        for (type, primitive) in single {
            register("java.util.Arrays.fill(\(type)\(primitive))V") { vm, args in
                vm.javaFillArray(vm.handle(args, 0), from: 0, to: Int.max, low: vm.handle(args, 1))
                return .void
            }
            register("java.util.Arrays.fill(\(type)II\(primitive))V") { vm, args in
                vm.javaFillArray(
                    vm.handle(args, 0),
                    from: Int(vm.int(args, 1)),
                    to: Int(vm.int(args, 2)),
                    low: vm.handle(args, 3)
                )
                return .void
            }
        }
        register("java.util.Arrays.fill([JJ)V") { vm, args in
            let value = vm.long(args, 1)
            let bits = UInt64(bitPattern: value)
            vm.javaFillArray(
                vm.handle(args, 0),
                from: 0,
                to: Int.max,
                low: UInt32(bits & 0xFFFF_FFFF),
                high: UInt32(bits >> 32)
            )
            return .void
        }
        register("java.util.Arrays.fill([JIIJ)V") { vm, args in
            let value = vm.long(args, 3)
            let bits = UInt64(bitPattern: value)
            vm.javaFillArray(
                vm.handle(args, 0),
                from: Int(vm.int(args, 1)),
                to: Int(vm.int(args, 2)),
                low: UInt32(bits & 0xFFFF_FFFF),
                high: UInt32(bits >> 32)
            )
            return .void
        }
        register("java.util.Arrays.fill([DD)V") { vm, args in
            let bits = vm.double(args, 1).bitPattern
            vm.javaFillArray(
                vm.handle(args, 0),
                from: 0,
                to: Int.max,
                low: UInt32(bits & 0xFFFF_FFFF),
                high: UInt32(bits >> 32)
            )
            return .void
        }
        register("java.util.Arrays.fill([DIID)V") { vm, args in
            let bits = vm.double(args, 3).bitPattern
            vm.javaFillArray(
                vm.handle(args, 0),
                from: Int(vm.int(args, 1)),
                to: Int(vm.int(args, 2)),
                low: UInt32(bits & 0xFFFF_FFFF),
                high: UInt32(bits >> 32)
            )
            return .void
        }
        register("java.util.Arrays.fill([Ljava/lang/Object;Ljava/lang/Object;)V") { vm, args in
            vm.javaFillArray(vm.handle(args, 0), from: 0, to: Int.max, low: vm.handle(args, 1))
            return .void
        }
        register("java.util.Arrays.fill([Ljava/lang/Object;IILjava/lang/Object;)V") { vm, args in
            vm.javaFillArray(
                vm.handle(args, 0),
                from: Int(vm.int(args, 1)),
                to: Int(vm.int(args, 2)),
                low: vm.handle(args, 3)
            )
            return .void
        }

        // sort
        for type in ["[I", "[J", "[B", "[C", "[S", "[F", "[D"] {
            register("java.util.Arrays.sort(\(type))V") { vm, args in
                vm.javaSortArray(vm.handle(args, 0))
                return .void
            }
            register("java.util.Arrays.sort(\(type)II)V") { vm, args in
                vm.javaSortArray(
                    vm.handle(args, 0),
                    from: Int(vm.int(args, 1)),
                    to: Int(vm.int(args, 2))
                )
                return .void
            }
        }
        register("java.util.Arrays.sort([Ljava/lang/Object;)V") { vm, args in
            vm.javaSortObjectArray(vm.handle(args, 0))
            return .void
        }
        register("java.util.Arrays.sort([Ljava/lang/Object;II)V") { vm, args in
            vm.javaSortObjectArray(
                vm.handle(args, 0),
                from: Int(vm.int(args, 1)),
                to: Int(vm.int(args, 2))
            )
            return .void
        }
        register("java.util.Arrays.sort([Ljava/lang/Object;Ljava/util/Comparator;)V") { vm, args in
            vm.javaSortObjectArray(vm.handle(args, 0), comparator: vm.handle(args, 1))
            return .void
        }
        register("java.util.Arrays.sort([Ljava/lang/Object;IILjava/util/Comparator;)V") { vm, args in
            vm.javaSortObjectArray(
                vm.handle(args, 0),
                comparator: vm.handle(args, 3),
                from: Int(vm.int(args, 1)),
                to: Int(vm.int(args, 2))
            )
            return .void
        }

        // binarySearch
        register("java.util.Arrays.binarySearch([II)I") { vm, args in
            .int(vm.javaBinarySearch(vm.handle(args, 0), target: vm.int(args, 1)))
        }
        register("java.util.Arrays.binarySearch([JJ)I") { vm, args in
            let target = vm.long(args, 1)
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(-1) }
            var low = 0
            var high = array.count - 1
            while low <= high {
                let middle = (low + high) >> 1
                let position = middle * 2
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                let value = Int64(bitPattern: bits)
                if value == target { return .int(Int32(middle)) }
                if value < target { low = middle + 1 } else { high = middle - 1 }
            }
            return .int(Int32(-(low + 1)))
        }
        register("java.util.Arrays.binarySearch([Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(-1) }
            let target = vm.handle(args, 1)
            var low = 0
            var high = array.count - 1
            while low <= high {
                let middle = (low + high) >> 1
                let order = vm.javaCompareHandles(array.words[middle], target)
                if order == 0 { return .int(Int32(middle)) }
                if order < 0 { low = middle + 1 } else { high = middle - 1 }
            }
            return .int(Int32(-(low + 1)))
        }
        register("java.util.Arrays.binarySearch([Ljava/lang/Object;Ljava/lang/Object;Ljava/util/Comparator;)I") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(-1) }
            let target = vm.handle(args, 1)
            let comparator = vm.handle(args, 2)
            var low = 0
            var high = array.count - 1
            while low <= high {
                let middle = (low + high) >> 1
                let order = vm.javaCompareHandles(array.words[middle], target, comparator: comparator)
                if order == 0 { return .int(Int32(middle)) }
                if order < 0 { low = middle + 1 } else { high = middle - 1 }
            }
            return .int(Int32(-(low + 1)))
        }
    }

    // MARK: - java.util.Collections and List.of

    private func installJavaCollectionsUtilities() {
        register("java.util.Collections.sort(Ljava/util/List;)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.sort")
            list.items.sort { vm.javaCompareHandles($0, $1) < 0 }
            return .void
        }
        register("java.util.Collections.sort(Ljava/util/List;Ljava/util/Comparator;)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.sort")
            let comparator = vm.handle(args, 1)
            list.items.sort { vm.javaCompareHandles($0, $1, comparator: comparator) < 0 }
            return .void
        }
        register("java.util.Collections.shuffle(Ljava/util/List;)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.shuffle")
            list.items.shuffle()
            return .void
        }
        register("java.util.Collections.shuffle(Ljava/util/List;Ljava/util/Random;)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.shuffle")
            list.items.shuffle()
            return .void
        }
        for method in ["min", "max"] {
            let wantMaximum = method == "max"
            register("java.util.Collections.\(method)(Ljava/util/Collection;)Ljava/lang/Object;") { vm, args in
                let items = try vm.list(args, 0, "Collections.\(method)").items
                guard var best = items.first else {
                    throw InterpreterError.javaException("NoSuchElementException: Collection is empty")
                }
                for item in items.dropFirst() {
                    let order = vm.javaDefaultCompare(item, best)
                    if (wantMaximum && order > 0) || (!wantMaximum && order < 0) { best = item }
                }
                return .object(best)
            }
            register("java.util.Collections.\(method)(Ljava/util/Collection;Ljava/util/Comparator;)Ljava/lang/Object;") { vm, args in
                let items = try vm.list(args, 0, "Collections.\(method)").items
                let comparator = vm.handle(args, 1)
                guard var best = items.first else {
                    throw InterpreterError.javaException("NoSuchElementException: Collection is empty")
                }
                for item in items.dropFirst() {
                    let order = vm.javaCompareHandles(item, best, comparator: comparator)
                    if (wantMaximum && order > 0) || (!wantMaximum && order < 0) { best = item }
                }
                return .object(best)
            }
        }
        register("java.util.Collections.binarySearch(Ljava/util/List;Ljava/lang/Object;)I") { vm, args in
            let items = try vm.list(args, 0, "Collections.binarySearch").items
            let target = vm.handle(args, 1)
            var low = 0
            var high = items.count - 1
            while low <= high {
                let middle = (low + high) >> 1
                let order = vm.javaDefaultCompare(items[middle], target)
                if order == 0 { return .int(Int32(middle)) }
                if order < 0 { low = middle + 1 } else { high = middle - 1 }
            }
            return .int(Int32(-(low + 1)))
        }
        register("java.util.Collections.binarySearch(Ljava/util/List;Ljava/lang/Object;Ljava/util/Comparator;)I") { vm, args in
            let items = try vm.list(args, 0, "Collections.binarySearch").items
            let target = vm.handle(args, 1)
            let comparator = vm.handle(args, 2)
            var low = 0
            var high = items.count - 1
            while low <= high {
                let middle = (low + high) >> 1
                let order = vm.javaCompareHandles(items[middle], target, comparator: comparator)
                if order == 0 { return .int(Int32(middle)) }
                if order < 0 { low = middle + 1 } else { high = middle - 1 }
            }
            return .int(Int32(-(low + 1)))
        }
        register("java.util.Collections.rotate(Ljava/util/List;I)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.rotate")
            guard !list.items.isEmpty else { return .void }
            let distance = Int(vm.int(args, 1))
            let shift = ((distance % list.items.count) + list.items.count) % list.items.count
            guard shift != 0 else { return .void }
            let suffix = list.items.suffix(shift)
            let prefix = list.items.dropLast(shift)
            list.items = Array(suffix) + Array(prefix)
            return .void
        }
        register("java.util.Collections.addAll(Ljava/util/Collection;[Ljava/lang/Object;)Z") { vm, args in
            let list = try vm.list(args, 0, "Collections.addAll")
            var added = false
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                list.items.append(contentsOf: array.words)
                added = !array.words.isEmpty
            }
            return .int(added ? 1 : 0)
        }
        register("java.util.Collections.copy(Ljava/util/List;Ljava/util/List;)V") { vm, args in
            let source = try vm.list(args, 0, "Collections.copy")
            let target = try vm.list(args, 1, "Collections.copy")
            guard target.items.count >= source.items.count else {
                throw InterpreterError.javaException("IndexOutOfBoundsException: Source does not fit in dest")
            }
            for (index, item) in source.items.enumerated() { target.items[index] = item }
            return .void
        }
        register("java.util.Collections.fill(Ljava/util/List;Ljava/lang/Object;)V") { vm, args in
            let list = try vm.list(args, 0, "Collections.fill")
            list.items = Array(repeating: vm.handle(args, 1), count: list.items.count)
            return .void
        }
        register("java.util.Collections.disjoint(Ljava/util/Collection;Ljava/util/Collection;)Z") { vm, args in
            let left = try vm.list(args, 0, "Collections.disjoint").items
            let right = try vm.list(args, 1, "Collections.disjoint").items
            let overlap = left.contains { item in right.contains { vm.javaObjectsEqual(item, $0) } }
            return .int(overlap ? 0 : 1)
        }
        register("java.util.Collections.reverseOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign("java.util.Collections$ReverseComparator", NativeComparatorBox(reverse: true)))
        }
        register("java.util.Collections.reverseOrder(Ljava/util/Comparator;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.Collections$ReverseComparator2",
                NativeComparatorBox(reverse: true, base: vm.handle(args, 0))
            ))
        }
        for owner in ["java.util.Collections$ReverseComparator", "java.util.Collections$ReverseComparator2"] {
            register("\(owner).compare(Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
                .int(vm.javaCompareHandles(vm.handle(args, 1), vm.handle(args, 2), comparator: vm.handle(args, 0)))
            }
        }
        for (method, descriptor, ownerType) in [
            ("unmodifiableList", "(Ljava/util/List;)Ljava/util/List;", "java.util.List"),
            ("unmodifiableSet", "(Ljava/util/Set;)Ljava/util/Set;", "java.util.Set"),
            ("unmodifiableCollection", "(Ljava/util/Collection;)Ljava/util/Collection;", "java.util.Collection"),
            ("synchronizedList", "(Ljava/util/List;)Ljava/util/List;", "java.util.List"),
            ("synchronizedSet", "(Ljava/util/Set;)Ljava/util/Set;", "java.util.Set"),
            ("synchronizedCollection", "(Ljava/util/Collection;)Ljava/util/Collection;", "java.util.Collection"),
            ("checkedList", "(Ljava/util/List;Ljava/lang/Class;)Ljava/util/List;", "java.util.List"),
            ("emptyListIterator", "()Ljava/util/ListIterator;", "java.util.ListIterator"),
            ("emptyIterator", "()Ljava/util/Iterator;", "java.util.Iterator"),
        ] {
            register("java.util.Collections.\(method)\(descriptor)") { vm, args in
                if method.hasPrefix("empty") {
                    return .object(vm.allocateForeign(ownerType, NativeIterator([])))
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("java.util.Collections.singletonIterator(Ljava/lang/Object;)Ljava/util/Iterator;") { vm, args in
            .object(vm.allocateForeign("java.util.Iterator", NativeIterator([vm.handle(args, 0)])))
        }

        // List.of, Set.of, Map.of
        for arity in 0...10 {
            let params = String(repeating: "Ljava/lang/Object;", count: arity)
            register("java.util.List.of(\(params))Ljava/util/List;") { vm, args in
                .object(vm.listHandle((0..<arity).map { vm.handle(args, $0) }))
            }
            register("java.util.Set.of(\(params))Ljava/util/Set;") { vm, args in
                var items: [UInt32] = []
                for index in 0..<arity {
                    let value = vm.handle(args, index)
                    if !items.contains(value) { items.append(value) }
                }
                return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
            }
        }
        register("java.util.List.of([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { items = array.words }
            return .object(vm.listHandle(items))
        }
        register("java.util.Set.of([Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                for item in array.words where !items.contains(item) { items.append(item) }
            }
            return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
        }
        register("java.util.List.copyOf(Ljava/util/Collection;)Ljava/util/List;") { vm, args in
            .object(vm.listHandle(try vm.list(args, 0, "List.copyOf").items))
        }
        register("java.util.Set.copyOf(Ljava/util/Collection;)Ljava/util/Set;") { vm, args in
            var items: [UInt32] = []
            for item in try vm.list(args, 0, "Set.copyOf").items where !items.contains(item) {
                items.append(item)
            }
            return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
        }
        register("java.util.Map.of()Ljava/util/Map;") { vm, _ in
            .object(vm.allocateForeign("java.util.LinkedHashMap", NativeMap()))
        }
        for pairs in 1...10 {
            let params = String(repeating: "Ljava/lang/Object;Ljava/lang/Object;", count: pairs)
            register("java.util.Map.of(\(params))Ljava/util/Map;") { vm, args in
                let map = NativeMap()
                for index in 0..<pairs {
                    map.entries[vm.mapKey(vm.handle(args, index * 2))] = vm.handle(args, index * 2 + 1)
                }
                return .object(vm.allocateForeign("java.util.LinkedHashMap", map))
            }
        }
        register("java.util.Map.entry(Ljava/lang/Object;Ljava/lang/Object;)Ljava/util/Map$Entry;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.Map$Entry",
                NativeMapEntry(key: vm.handle(args, 0), value: vm.handle(args, 1))
            ))
        }
        register("java.util.Map.ofEntries([Ljava/util/Map$Entry;)Ljava/util/Map;") { vm, args in
            let map = NativeMap()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                for item in array.words {
                    if let entry = vm.payload(at: item, as: NativeMapEntry.self) {
                        map.entries[vm.mapKey(entry.key)] = entry.value
                    }
                }
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", map))
        }
        register("java.util.Map.copyOf(Ljava/util/Map;)Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "Map.copyOf")
            let map = NativeMap()
            map.entries = source.entries
            return .object(vm.allocateForeign("java.util.HashMap", map))
        }
    }

    // MARK: - Optional

    private func installJavaOptionalStandIns() {
        let optional = "java.util.Optional"
        func optionalValue(_ vm: VirtualMachine, _ handle: UInt32) -> NativeOptional? {
            vm.payload(at: handle, as: NativeOptional.self)
        }
        register("\(optional).empty()Ljava/util/Optional;") { vm, _ in
            .object(vm.allocateForeign(optional, NativeOptional(value: 0, present: false)))
        }
        register("\(optional).of(Ljava/lang/Object;)Ljava/util/Optional;") { vm, args in
            let value = vm.handle(args, 0)
            guard value != 0 else { throw InterpreterError.javaException("NullPointerException: value cannot be null") }
            return .object(vm.allocateForeign(optional, NativeOptional(value: value, present: true)))
        }
        register("\(optional).ofNullable(Ljava/lang/Object;)Ljava/util/Optional;") { vm, args in
            let value = vm.handle(args, 0)
            return .object(vm.allocateForeign(optional, NativeOptional(value: value, present: value != 0)))
        }
        register("\(optional).get()Ljava/lang/Object;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                throw InterpreterError.javaException("NoSuchElementException: No value present")
            }
            return .object(value.value)
        }
        register("\(optional).orElse(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                return .object(vm.handle(args, 1))
            }
            return .object(value.value)
        }
        register("\(optional).orElseGet(Ljava/util/function/Supplier;)Ljava/lang/Object;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                let supplier = vm.handle(args, 1)
                if let outcome = try? vm.callLambda(supplier, []),
                   case .object(let result) = outcome {
                    return .object(result)
                }
                return .object(0)
            }
            return .object(value.value)
        }
        register("\(optional).orElseThrow()Ljava/lang/Object;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                throw InterpreterError.javaException("NoSuchElementException: No value present")
            }
            return .object(value.value)
        }
        for descriptor in ["(Ljava/util/function/Supplier;)Ljava/lang/Object;", "()Ljava/lang/Object;"] {
            register("\(optional).orElseThrow\(descriptor)") { vm, args in
                guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                    throw InterpreterError.javaException("NoSuchElementException: No value present")
                }
                return .object(value.value)
            }
        }
        register("\(optional).isPresent()Z") { vm, args in
            .int(optionalValue(vm, vm.handle(args, 0))?.present == true ? 1 : 0)
        }
        register("\(optional).isEmpty()Z") { vm, args in
            .int(optionalValue(vm, vm.handle(args, 0))?.present == true ? 0 : 1)
        }
        register("\(optional).ifPresent(Ljava/util/function/Consumer;)V") { vm, args in
            if let value = optionalValue(vm, vm.handle(args, 0)), value.present {
                _ = try? vm.callLambda(vm.handle(args, 1), [.object(value.value)])
            }
            return .void
        }
        register("\(optional).map(Ljava/util/function/Function;)Ljava/util/Optional;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                return .object(vm.allocateForeign(optional, NativeOptional(value: 0, present: false)))
            }
            let mapped = try? vm.callLambda(vm.handle(args, 1), [.object(value.value)])
            let handle: UInt32
            if case .object(let result)? = mapped { handle = result } else { handle = 0 }
            return .object(vm.allocateForeign(optional, NativeOptional(value: handle, present: handle != 0)))
        }
        register("\(optional).flatMap(Ljava/util/function/Function;)Ljava/util/Optional;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                return .object(vm.allocateForeign(optional, NativeOptional(value: 0, present: false)))
            }
            if let outcome = try? vm.callLambda(vm.handle(args, 1), [.object(value.value)]),
               case .object(let result) = outcome {
                return .object(result)
            }
            return .object(vm.allocateForeign(optional, NativeOptional(value: 0, present: false)))
        }
        register("\(optional).filter(Ljava/util/function/Predicate;)Ljava/util/Optional;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                return .object(vm.allocateForeign(optional, NativeOptional(value: 0, present: false)))
            }
            let matched: Bool
            if let outcome = try? vm.callLambda(vm.handle(args, 1), [.object(value.value)]) {
                matched = vm.boolOf(vm.runtimeHandle(outcome))
            } else { matched = false }
            return .object(vm.allocateForeign(
                optional,
                NativeOptional(value: matched ? value.value : 0, present: matched)
            ))
        }
        register("\(optional).or(Ljava/util/function/Supplier;)Ljava/util/Optional;") { vm, args in
            if let value = optionalValue(vm, vm.handle(args, 0)), value.present {
                return .object(vm.handle(args, 0))
            }
            if let outcome = try? vm.callLambda(vm.handle(args, 1), []),
               case .object(let result) = outcome {
                return .object(result)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(optional).equals(Ljava/lang/Object;)Z") { vm, args in
            guard let left = optionalValue(vm, vm.handle(args, 0)),
                  let right = optionalValue(vm, vm.handle(args, 1)) else { return .int(0) }
            if !left.present || !right.present { return .int(left.present == right.present ? 1 : 0) }
            return .int(vm.javaObjectsEqual(left.value, right.value) ? 1 : 0)
        }
        register("\(optional).hashCode()I") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else { return .int(0) }
            return .int(vm.valueHash(value.value))
        }
        register("\(optional).toString()Ljava/lang/String;") { vm, args in
            guard let value = optionalValue(vm, vm.handle(args, 0)), value.present else {
                return .object(vm.stringHandle("Optional.empty"))
            }
            return .object(vm.stringHandle("Optional[\(vm.stringValue(of: value.value))]"))
        }
        for (method, returnType) in [("get", "Ljava/lang/Object;"), ("isPresent", "Z")] {
            register("java.util.OptionalInt.\(method)()\(returnType)") { vm, args in
                guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else {
                    if method == "isPresent" { return .int(0) }
                    throw InterpreterError.javaException("NoSuchElementException: No value present")
                }
                if method == "isPresent" { return .int(1) }
                return .object(vm.boxedInt(Int32(bitPattern: box.bits)))
            }
        }
        register("java.util.OptionalInt.empty()Ljava/util/OptionalInt;") { vm, _ in
            .object(vm.allocateForeign("java.util.OptionalInt", NSNull()))
        }
        register("java.util.OptionalInt.of(I)Ljava/util/OptionalInt;") { vm, args in
            .object(vm.allocateForeign("java.util.OptionalInt", NativeBox(UInt32(bitPattern: vm.int(args, 0)))))
        }
    }

    // MARK: - UUID

    private func installJavaUUIDStandIns() {
        let uuid = "java.util.UUID"
        register("\(uuid).randomUUID()\(uuid);") { vm, _ in
            .object(vm.allocateForeign(uuid, UUID().uuidString.lowercased()))
        }
        register("\(uuid).nameUUIDFromBytes([B)\(uuid);") { vm, args in
            let data = vm.byteArrayData(vm.handle(args, 0))
            var bytes = Array(Insecure.MD5.hash(data: data))
            bytes[6] = (bytes[6] & 0x0F) | 0x30
            bytes[8] = (bytes[8] & 0x3F) | 0x80
            let hex = bytes.map { String(format: "%02x", Int($0)) }.joined()
            let text = "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20))"
            return .object(vm.allocateForeign(uuid, text))
        }
        register("\(uuid).fromString(Ljava/lang/String;)\(uuid);") { vm, args in
            let text = vm.text(args, 0)
            guard text.count == 36 else {
                throw InterpreterError.javaException("IllegalArgumentException: Invalid UUID string: \(text)")
            }
            return .object(vm.allocateForeign(uuid, text.lowercased()))
        }
        register("\(uuid).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: String.self) ?? ""))
        }
        func bytes(_ vm: VirtualMachine, _ handle: UInt32) -> [UInt8] {
            let text = (vm.payload(at: handle, as: String.self) ?? "").replacingOccurrences(of: "-", with: "")
            var result: [UInt8] = []
            var index = text.startIndex
            while index < text.endIndex, let next = text.index(index, offsetBy: 2, limitedBy: text.endIndex) {
                if let byte = UInt8(text[index..<next], radix: 16) { result.append(byte) }
                index = next
            }
            return result
        }
        register("\(uuid).getMostSignificantBits()J") { vm, args in
            let data = bytes(vm, vm.handle(args, 0))
            var value: UInt64 = 0
            for byte in data.prefix(8) { value = (value << 8) | UInt64(byte) }
            return .long(Int64(bitPattern: value))
        }
        register("\(uuid).getLeastSignificantBits()J") { vm, args in
            let data = bytes(vm, vm.handle(args, 0))
            var value: UInt64 = 0
            for byte in data.dropFirst(8).prefix(8) { value = (value << 8) | UInt64(byte) }
            return .long(Int64(bitPattern: value))
        }
        register("\(uuid).version()I") { vm, args in
            let data = bytes(vm, vm.handle(args, 0))
            guard data.count > 6 else { return .int(-1) }
            return .int(Int32((data[6] >> 4) & 0x0F))
        }
        register("\(uuid).variant()I") { vm, args in
            let data = bytes(vm, vm.handle(args, 0))
            guard data.count > 8 else { return .int(-1) }
            return .int(Int32((data[8] >> 5) & 0x07))
        }
        register("\(uuid).equals(Ljava/lang/Object;)Z") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: String.self)
            let right = vm.payload(at: vm.handle(args, 1), as: String.self)
            return .int(left != nil && left == right ? 1 : 0)
        }
        register("\(uuid).hashCode()I") { vm, args in
            let text = vm.payload(at: vm.handle(args, 0), as: String.self) ?? ""
            return .int(vm.valueHash(vm.stringHandle(text)))
        }
        register("\(uuid).compareTo(\(uuid);)I") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: String.self) ?? ""
            let right = vm.payload(at: vm.handle(args, 1), as: String.self) ?? ""
            return .int(vm.javaCompare(left, right))
        }
    }

    func byteArrayData(_ handle: UInt32) -> Data {
        guard case .array(let array)? = object(at: handle) else { return Data() }
        return Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
    }

    // MARK: - Random

    private func installJavaRandomStandIns() {
        for owner in ["java.util.Random", "java.util.concurrent.ThreadLocalRandom"] {
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: Int64(Date().timeIntervalSince1970 * 1000))
                return .void
            }
            register("\(owner).<init>(J)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: vm.long(args, 1))
                return .void
            }
            register("\(owner).setSeed(J)V") { vm, args in
                vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: vm.long(args, 1))
                return .void
            }
            register("\(owner).nextInt()I") { vm, args in
                let random = vm.random(at: vm.handle(args, 0))
                return .int(Int32(truncatingIfNeeded: random.next()))
            }
            register("\(owner).nextInt(I)I") { vm, args in
                let bound = Int(vm.int(args, 1))
                guard bound > 0 else {
                    throw InterpreterError.javaException("IllegalArgumentException: bound must be positive")
                }
                let random = vm.random(at: vm.handle(args, 0))
                return .int(Int32(random.next() % UInt64(bound)))
            }
            register("\(owner).nextLong()J") { vm, args in
                .long(Int64(bitPattern: vm.random(at: vm.handle(args, 0)).next()))
            }
            register("\(owner).nextDouble()D") { vm, args in
                let random = vm.random(at: vm.handle(args, 0))
                return .double(Double(random.next() >> 11) * (1.0 / 9_007_199_254_740_992.0))
            }
            register("\(owner).nextFloat()F") { vm, args in
                let random = vm.random(at: vm.handle(args, 0))
                return .float(Float(random.next() >> 40) * (1.0 / 16_777_216.0))
            }
            register("\(owner).nextBoolean()Z") { vm, args in
                .int(vm.random(at: vm.handle(args, 0)).next() & 1 != 0 ? 1 : 0)
            }
            register("\(owner).nextBytes([B)V") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .void }
                let random = vm.random(at: vm.handle(args, 0))
                for index in 0..<array.words.count {
                    array.words[index] = UInt32(random.next() & 0xFF)
                }
                return .void
            }
            register("\(owner).nextGaussian()D") { vm, args in
                let random = vm.random(at: vm.handle(args, 0))
                let first = max(Double(random.next() >> 11) / 9_007_199_254_740_992.0, 1e-12)
                let second = Double(random.next() >> 11) / 9_007_199_254_740_992.0
                return .double(Foundation.sqrt(-2.0 * Foundation.log(first)) * Foundation.cos(2.0 * Double.pi * second))
            }
        }
        register("java.util.concurrent.ThreadLocalRandom.current()Ljava/util/concurrent/ThreadLocalRandom;") { vm, _ in
            .object(vm.allocateForeign(
                "java.util.concurrent.ThreadLocalRandom",
                NativeRandom(seed: Int64(Date().timeIntervalSince1970 * 1000))
            ))
        }
    }

    func random(at handle: UInt32) -> NativeRandom {
        if let random = payload(at: handle, as: NativeRandom.self) { return random }
        let created = NativeRandom(seed: Int64(Date().timeIntervalSince1970 * 1000))
        foreign[handle] = created
        return created
    }

    // MARK: - StringTokenizer

    private func installJavaStringTokenizerStandIns() {
        let tokenizer = "java.util.StringTokenizer"
        register("\(tokenizer).<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("StringTokenizer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeStringTokenizer(vm.text(args, 1), delimiters: nil, returnDelimiters: false)
            return .void
        }
        register("\(tokenizer).<init>(Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("StringTokenizer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeStringTokenizer(
                vm.text(args, 1),
                delimiters: vm.text(args, 2),
                returnDelimiters: false
            )
            return .void
        }
        register("\(tokenizer).<init>(Ljava/lang/String;Ljava/lang/String;Z)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("StringTokenizer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeStringTokenizer(
                vm.text(args, 1),
                delimiters: vm.text(args, 2),
                returnDelimiters: vm.int(args, 3) != 0
            )
            return .void
        }
        register("\(tokenizer).hasMoreTokens()Z") { vm, args in
            guard let tokenizer = vm.payload(at: vm.handle(args, 0), as: NativeStringTokenizer.self) else {
                return .int(0)
            }
            let saved = tokenizer.position
            let token = tokenizer.nextToken()
            tokenizer.position = saved
            return .int(token == nil ? 0 : 1)
        }
        register("\(tokenizer).nextToken()Ljava/lang/String;") { vm, args in
            guard let tokenizer = vm.payload(at: vm.handle(args, 0), as: NativeStringTokenizer.self),
                  let token = tokenizer.nextToken() else {
                throw InterpreterError.javaException("NoSuchElementException")
            }
            return .object(vm.stringHandle(token))
        }
        register("\(tokenizer).nextToken(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let tokenizer = vm.payload(at: vm.handle(args, 0), as: NativeStringTokenizer.self) else {
                throw InterpreterError.javaException("NoSuchElementException")
            }
            tokenizer.delimiters = Set(vm.text(args, 1))
            guard let token = tokenizer.nextToken() else {
                throw InterpreterError.javaException("NoSuchElementException")
            }
            return .object(vm.stringHandle(token))
        }
        register("\(tokenizer).countTokens()I") { vm, args in
            guard let tokenizer = vm.payload(at: vm.handle(args, 0), as: NativeStringTokenizer.self) else {
                return .int(0)
            }
            let saved = tokenizer.position
            var count = 0
            while tokenizer.nextToken() != nil { count += 1 }
            tokenizer.position = saved
            return .int(Int32(count))
        }
        register("\(tokenizer).hasMoreElements()Z") { vm, args in
            guard let tokenizer = vm.payload(at: vm.handle(args, 0), as: NativeStringTokenizer.self) else {
                return .int(0)
            }
            let saved = tokenizer.position
            let token = tokenizer.nextToken()
            tokenizer.position = saved
            return .int(token == nil ? 0 : 1)
        }
        register("\(tokenizer).nextElement()Ljava/lang/Object;") { vm, args in
            guard let tokenizer = vm.payload(at: vm.handle(args, 0), as: NativeStringTokenizer.self),
                  let token = tokenizer.nextToken() else {
                throw InterpreterError.javaException("NoSuchElementException")
            }
            return .object(vm.stringHandle(token))
        }
    }

    // MARK: - ByteArrayOutputStream

    private func installJavaByteStreamStandIns() {
        let output = "java.io.ByteArrayOutputStream"
        libraryStaticFields["\(output).SIZE"] = 32
        register("\(output).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ByteArrayOutputStream.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeByteArrayOutputStream()
            return .void
        }
        register("\(output).<init>(I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ByteArrayOutputStream.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeByteArrayOutputStream()
            return .void
        }
        register("\(output).write(I)V") { vm, args in
            guard let stream = vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self) else {
                return .void
            }
            stream.data.append(UInt8(truncatingIfNeeded: vm.int(args, 1)))
            return .void
        }
        register("\(output).write([B)V") { vm, args in
            guard let stream = vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self) else {
                return .void
            }
            stream.data.append(vm.byteArrayData(vm.handle(args, 1)))
            return .void
        }
        register("\(output).write([BII)V") { vm, args in
            guard let stream = vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self),
                  case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .void }
            let bytes = array.words.map { UInt8(truncatingIfNeeded: $0) }
            let offset = min(max(Int(vm.int(args, 2)), 0), bytes.count)
            let count = min(max(Int(vm.int(args, 3)), 0), bytes.count - offset)
            stream.data.append(contentsOf: bytes[offset..<(offset + count)])
            return .void
        }
        register("\(output).toByteArray()[B") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self)?.data ?? Data()
            return .object(vm.byteArray(data))
        }
        register("\(output).size()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self)?.data.count ?? 0))
        }
        register("\(output).reset()V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self)?.data = Data()
            return .void
        }
        register("\(output).close()V") { _, _ in .void }
        register("\(output).flush()V") { _, _ in .void }
        for descriptor in ["()Ljava/lang/String;", "(Ljava/lang/String;)Ljava/lang/String;"] {
            register("\(output).toString\(descriptor)") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeByteArrayOutputStream.self)?.data ?? Data()
                let charset = descriptor == "()Ljava/lang/String;" ? "UTF-8" : vm.text(args, 1)
                return .object(vm.stringHandle(vm.broadDecode(data, charset: charset)))
            }
        }
    }

    // MARK: - Kotlin broad helpers

    private func installKotlinBroadStandIns() {
        installKotlinCollectionBroadStandIns()
        installKotlinArrayBroadStandIns()
        installKotlinMapBroadStandIns()
        installKotlinSetBroadStandIns()
        installKotlinTextBroadStandIns()
        installKotlinMathBroadStandIns()
    }

    private func installKotlinCollectionBroadStandIns() {
        let iterable = "Ljava/lang/Iterable;"
        let list = "Ljava/util/List;"
        let collection = "Ljava/util/Collection;"
        let function1 = "Lkotlin/jvm/functions/Function1;"
        let function2 = "Lkotlin/jvm/functions/Function2;"

        for method in ["maxOrNull", "minOrNull"] {
            let wantMaximum = method == "maxOrNull"
            register("kotlin.collections.CollectionsKt.\(method)(\(iterable))Ljava/lang/Object;") { vm, args in
                let items = vm.broadItems(args, 0)
                guard var best = items.first else { return .object(0) }
                for item in items.dropFirst() {
                    let order = vm.javaDefaultCompare(item, best)
                    if (wantMaximum && order > 0) || (!wantMaximum && order < 0) { best = item }
                }
                return .object(best)
            }
            register("kotlin.collections.CollectionsKt.\(method)(\(iterable)\(function1))Ljava/lang/Object;") { vm, args in
                let items = vm.broadItems(args, 0)
                let selector = vm.handle(args, 1)
                guard let first = items.first else { return .object(0) }
                var best = first
                var bestKey = vm.broadMapValue(selector, first)
                for item in items.dropFirst() {
                    let key = vm.broadMapValue(selector, item)
                    let order = vm.javaDefaultCompare(key, bestKey)
                    if (wantMaximum && order > 0) || (!wantMaximum && order < 0) {
                        best = item
                        bestKey = key
                    }
                }
                return .object(best)
            }
        }
        for (method, returnType) in [("maxByOrNull", "Ljava/lang/Object;"), ("minByOrNull", "Ljava/lang/Object;")] {
            let wantMaximum = method == "maxByOrNull"
            register("kotlin.collections.CollectionsKt.\(method)(\(iterable)\(function1))\(returnType)") { vm, args in
                let items = vm.broadItems(args, 0)
                let selector = vm.handle(args, 1)
                guard let first = items.first else { return .object(0) }
                var best = first
                var bestKey = vm.broadMapValue(selector, first)
                for item in items.dropFirst() {
                    let key = vm.broadMapValue(selector, item)
                    let order = vm.javaDefaultCompare(key, bestKey)
                    if (wantMaximum && order > 0) || (!wantMaximum && order < 0) {
                        best = item
                        bestKey = key
                    }
                }
                return .object(best)
            }
        }
        register("kotlin.collections.CollectionsKt.max(Ljava/lang/Iterable;)Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            guard let best = items.max(by: { vm.javaDefaultCompare($0, $1) < 0 }) else {
                throw InterpreterError.javaException("NoSuchElementException: Collection is empty.")
            }
            return .object(best)
        }
        register("kotlin.collections.CollectionsKt.min(Ljava/lang/Iterable;)Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            guard let best = items.min(by: { vm.javaDefaultCompare($0, $1) < 0 }) else {
                throw InterpreterError.javaException("NoSuchElementException: Collection is empty.")
            }
            return .object(best)
        }
        register("kotlin.collections.CollectionsKt.sum(\(iterable))I") { vm, args in
            var total: Int32 = 0
            for item in vm.broadItems(args, 0) { total = total &+ vm.intOf(item) }
            return .int(total)
        }
        register("kotlin.collections.CollectionsKt.sum(\(iterable))D") { vm, args in
            var total = 0.0
            for item in vm.broadItems(args, 0) { total += vm.doubleOf(item) }
            return .double(total)
        }
        register("kotlin.collections.CollectionsKt.sumOfDouble(\(iterable)\(function1))D") { vm, args in
            var total = 0.0
            for item in vm.broadItems(args, 0) {
                total += vm.doubleOf(vm.broadMapValue(vm.handle(args, 1), item))
            }
            return .double(total)
        }
        register("kotlin.collections.CollectionsKt.average(\(iterable))D") { vm, args in
            let items = vm.broadItems(args, 0)
            guard !items.isEmpty else { return .double(Double.nan) }
            let total = items.reduce(0.0) { $0 + vm.doubleOf($1) }
            return .double(total / Double(items.count))
        }
        register("kotlin.collections.CollectionsKt.distinctBy(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            let selector = vm.handle(args, 1)
            var seen: [UInt32] = []
            var result: [UInt32] = []
            for item in items {
                let key = vm.broadMapValue(selector, item)
                if !seen.contains(where: { vm.javaObjectsEqual($0, key) }) {
                    seen.append(key)
                    result.append(item)
                }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.sortedWith(\(iterable)Ljava/util/Comparator;)Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            let comparator = vm.handle(args, 1)
            return .object(vm.listHandle(items.sorted { vm.javaCompareHandles($0, $1, comparator: comparator) < 0 }))
        }
        register("kotlin.collections.CollectionsKt.sortedDescending(\(iterable))Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            return .object(vm.listHandle(items.sorted { vm.javaDefaultCompare($0, $1) > 0 }))
        }
        register("kotlin.collections.CollectionsKt.elementAt(\(iterable)I)Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            let index = Int(vm.int(args, 1))
            guard items.indices.contains(index) else {
                throw InterpreterError.javaException("IndexOutOfBoundsException: index \(index)")
            }
            return .object(items[index])
        }
        register("kotlin.collections.CollectionsKt.elementAtOrNull(\(iterable)I)Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            let index = Int(vm.int(args, 1))
            return .object(items.indices.contains(index) ? items[index] : 0)
        }
        register("kotlin.collections.CollectionsKt.elementAtOrElse(\(iterable)I\(function1))Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            let index = Int(vm.int(args, 1))
            if items.indices.contains(index) { return .object(items[index]) }
            if let outcome = try? vm.callLambda(vm.handle(args, 2), [.int(vm.int(args, 1))]),
               case .object(let result) = outcome {
                return .object(result)
            }
            return .object(0)
        }
        register("kotlin.collections.CollectionsKt.lastIndexOf(\(iterable)Ljava/lang/Object;)I") { vm, args in
            let items = vm.broadItems(args, 0)
            let target = vm.handle(args, 1)
            for (index, item) in items.enumerated().reversed() where vm.javaObjectsEqual(item, target) {
                return .int(Int32(index))
            }
            return .int(-1)
        }
        register("kotlin.collections.CollectionsKt.lastIndexOf(\(list)Ljava/lang/Object;)I") { vm, args in
            let items = vm.broadItems(args, 0)
            let target = vm.handle(args, 1)
            for (index, item) in items.enumerated().reversed() where vm.javaObjectsEqual(item, target) {
                return .int(Int32(index))
            }
            return .int(-1)
        }
        register("kotlin.collections.CollectionsKt.plusElement(\(iterable)Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            var items = vm.broadItems(args, 0)
            items.append(vm.handle(args, 1))
            return .object(vm.listHandle(items))
        }
        register("kotlin.collections.CollectionsKt.minus(\(iterable)Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            let target = vm.handle(args, 1)
            return .object(vm.listHandle(vm.broadItems(args, 0).filter { !vm.javaObjectsEqual($0, target) }))
        }
        register("kotlin.collections.CollectionsKt.minusElement(\(iterable)Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            let target = vm.handle(args, 1)
            return .object(vm.listHandle(vm.broadItems(args, 0).filter { !vm.javaObjectsEqual($0, target) }))
        }
        register("kotlin.collections.CollectionsKt.minus(\(iterable)\(iterable))Ljava/util/List;") { vm, args in
            let remove = vm.broadItems(args, 1)
            return .object(vm.listHandle(vm.broadItems(args, 0).filter { item in
                !remove.contains { vm.javaObjectsEqual($0, item) }
            }))
        }
        register("kotlin.collections.CollectionsKt.minus(\(iterable)\(collection))Ljava/util/List;") { vm, args in
            let remove = vm.broadItems(args, 1)
            return .object(vm.listHandle(vm.broadItems(args, 0).filter { item in
                !remove.contains { vm.javaObjectsEqual($0, item) }
            }))
        }
        register("kotlin.collections.CollectionsKt.intersect(\(iterable)\(iterable))Ljava/util/Set;") { vm, args in
            let right = vm.broadItems(args, 1)
            var result: [UInt32] = []
            for item in vm.broadItems(args, 0) where right.contains(where: { vm.javaObjectsEqual($0, item) }) {
                if !result.contains(where: { vm.javaObjectsEqual($0, item) }) { result.append(item) }
            }
            return .object(vm.listHandle(result, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.CollectionsKt.union(\(iterable)\(iterable))Ljava/util/Set;") { vm, args in
            var result: [UInt32] = []
            for item in vm.broadItems(args, 0) + vm.broadItems(args, 1) where
                !result.contains(where: { vm.javaObjectsEqual($0, item) }) {
                result.append(item)
            }
            return .object(vm.listHandle(result, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.CollectionsKt.subtract(\(iterable)\(iterable))Ljava/util/Set;") { vm, args in
            let remove = vm.broadItems(args, 1)
            var result: [UInt32] = []
            for item in vm.broadItems(args, 0) where
                !remove.contains(where: { vm.javaObjectsEqual($0, item) }) &&
                !result.contains(where: { vm.javaObjectsEqual($0, item) }) {
                result.append(item)
            }
            return .object(vm.listHandle(result, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.CollectionsKt.windowed(\(iterable)I)Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            let size = Int(vm.int(args, 1))
            guard size > 0, size <= items.count else { return .object(vm.listHandle([])) }
            return .object(vm.listHandle((0...(items.count - size)).map { Array(items[$0..<($0 + size)]) }.map { vm.listHandle($0) }))
        }
        register("kotlin.collections.CollectionsKt.zipWithNext(\(iterable))Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            var result: [UInt32] = []
            if items.count >= 2 {
                for index in 0..<(items.count - 1) {
                    result.append(vm.allocateForeign("kotlin.Pair", NativePair(items[index], items[index + 1])))
                }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.zipWithNext(\(iterable)\(function2))Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            let transform = vm.handle(args, 1)
            var result: [UInt32] = []
            if items.count >= 2 {
                for index in 0..<(items.count - 1) {
                    if let outcome = try? vm.callLambda(transform, [.object(items[index]), .object(items[index + 1])]) {
                        result.append(vm.runtimeHandle(outcome))
                    }
                }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.reduceOrNull(\(iterable)\(function2))Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            guard var accumulator = items.first else { return .object(0) }
            let operation = vm.handle(args, 1)
            for item in items.dropFirst() {
                if let outcome = try? vm.callLambda(operation, [.object(accumulator), .object(item)]) {
                    accumulator = vm.runtimeHandle(outcome)
                }
            }
            return .object(accumulator)
        }
        register("kotlin.collections.CollectionsKt.shuffled(\(iterable))Ljava/util/List;") { vm, args in
            .object(vm.listHandle(vm.broadItems(args, 0).shuffled()))
        }
        register("kotlin.collections.CollectionsKt.random(\(iterable))Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            guard !items.isEmpty else { throw InterpreterError.javaException("NoSuchElementException: Collection is empty.") }
            return .object(items[Int.random(in: 0..<items.count)])
        }
        register("kotlin.collections.CollectionsKt.randomOrNull(\(iterable))Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            guard !items.isEmpty else { return .object(0) }
            return .object(items[Int.random(in: 0..<items.count)])
        }
        register("kotlin.collections.CollectionsKt.dropLast(\(iterable)I)Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            let count = max(Int(vm.int(args, 1)), 0)
            return .object(vm.listHandle(count >= items.count ? [] : Array(items.dropLast(count))))
        }
        register("kotlin.collections.CollectionsKt.takeLast(\(iterable)I)Ljava/util/List;") { vm, args in
            let items = vm.broadItems(args, 0)
            let count = max(Int(vm.int(args, 1)), 0)
            return .object(vm.listHandle(count >= items.count ? items : Array(items.suffix(count))))
        }
        register("kotlin.collections.CollectionsKt.mapIndexedNotNull(\(iterable)\(function2))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for (index, item) in vm.broadItems(args, 0).enumerated() {
                if let outcome = try? vm.callLambda(vm.handle(args, 1), [.int(Int32(index)), .object(item)]) {
                    let value = vm.runtimeHandle(outcome)
                    if value != 0 { result.append(value) }
                }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.groupBy(\(iterable)\(function1)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            var groups: [String: NativeList] = [:]
            for item in vm.broadItems(args, 0) {
                let keyHandle = vm.broadMapValue(vm.handle(args, 1), item)
                let key = vm.stringValue(of: keyHandle)
                let value = vm.broadMapValue(vm.handle(args, 2), item)
                let group = groups[key] ?? NativeList()
                group.items.append(value)
                groups[key] = group
                result.entries[key] = vm.allocateForeign("java.util.ArrayList", group)
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.CollectionsKt.associateBy(\(iterable)\(function1)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            for item in vm.broadItems(args, 0) {
                let key = vm.stringValue(of: vm.broadMapValue(vm.handle(args, 1), item))
                let value = vm.broadMapValue(vm.handle(args, 2), item)
                result.entries[key] = value
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.CollectionsKt.joinToString(\(iterable)Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;)Ljava/lang/String;") { vm, args in
            let items = vm.broadItems(args, 0)
            let separator = vm.handle(args, 1) != 0 ? vm.text(args, 1) : ", "
            let prefix = vm.handle(args, 2) != 0 ? vm.text(args, 2) : ""
            let postfix = vm.handle(args, 3) != 0 ? vm.text(args, 3) : ""
            let limit = vm.int(args, 4) > 0 ? Int(vm.int(args, 4)) : items.count
            let truncated = vm.handle(args, 5) != 0 ? vm.text(args, 5) : "..."
            let limited = Array(items.prefix(limit))
            var text = prefix + limited.map { $0 == 0 ? "null" : vm.stringValue(of: $0) }.joined(separator: separator)
            if limit < items.count { text += separator + truncated }
            text += postfix
            return .object(vm.stringHandle(text))
        }
    }

    private func installKotlinArrayBroadStandIns() {
        let types = [
            "[Ljava/lang/Object;", "[Ljava/lang/String;", "[I", "[J", "[B", "[C", "[S", "[Z", "[F", "[D",
        ]
        for type in types {
            register("kotlin.collections.ArraysKt.contentToString(\(type))Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.javaArrayText(vm.handle(args, 0))))
            }
            register("kotlin.collections.ArraysKt.contentHashCode(\(type))I") { vm, args in
                .int(vm.javaArrayHash(vm.handle(args, 0)))
            }
            register("kotlin.collections.ArraysKt.contentEquals(\(type)\(type))Z") { vm, args in
                .int(vm.javaArrayEquals(vm.handle(args, 0), vm.handle(args, 1)) ? 1 : 0)
            }
            register("kotlin.collections.ArraysKt.isEmpty(\(type))Z") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(1) }
                return .int(array.count == 0 ? 1 : 0)
            }
            register("kotlin.collections.ArraysKt.isNotEmpty(\(type))Z") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(0) }
                return .int(array.count == 0 ? 0 : 1)
            }
        }
        // Primitive getOrNull and contains
        for (type, primitive, boxed) in [
            ("[I", "I", "Ljava/lang/Integer;"), ("[J", "J", "Ljava/lang/Long;"),
            ("[D", "D", "Ljava/lang/Double;"), ("[F", "F", "Ljava/lang/Float;"),
            ("[C", "C", "Ljava/lang/Character;"), ("[B", "B", "Ljava/lang/Byte;"),
            ("[S", "S", "Ljava/lang/Short;"), ("[Z", "Z", "Ljava/lang/Boolean;"),
        ] {
            register("kotlin.collections.ArraysKt.getOrNull(\(type)I)\(boxed)") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .object(0) }
                let index = Int(vm.int(args, 1))
                guard index >= 0, index < array.count else { return .object(0) }
                let position = index * array.wordsPerElement
                switch type {
                case "[I": return .object(vm.boxedInt(Int32(bitPattern: array.words[position])))
                case "[J":
                    let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                    return .object(vm.boxedLong(Int64(bitPattern: bits)))
                case "[D":
                    let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                    return .object(vm.boxedDouble(Double(bitPattern: bits)))
                case "[F": return .object(vm.boxedFloat(Float(bitPattern: array.words[position])))
                case "[C": return .object(vm.allocateForeign("java.lang.Character", NativeBox(array.words[position])))
                case "[B":
                    let value = Int32(Int8(truncatingIfNeeded: array.words[position]))
                    return .object(vm.allocateForeign("java.lang.Byte", NativeBox(UInt32(bitPattern: value))))
                case "[S":
                    let value = Int32(Int16(truncatingIfNeeded: array.words[position]))
                    return .object(vm.allocateForeign("java.lang.Short", NativeBox(UInt32(bitPattern: value))))
                default: return .object(vm.boxedBoolean(array.words[position] & 1 != 0))
                }
            }
            register("kotlin.collections.ArraysKt.contains(\(type)\(primitive))Z") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(0) }
                let per = array.wordsPerElement
                if per == 2 {
                    let bits = UInt64(vm.handle(args, 1)) | UInt64(vm.handle(args, 2)) << 32
                    for index in 0..<array.count {
                        let position = index * per
                        let item = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                        if item == bits { return .int(1) }
                    }
                    return .int(0)
                }
                for index in 0..<array.count where array.words[index] == vm.handle(args, 1) {
                    return .int(1)
                }
                return .int(0)
            }
            register("kotlin.collections.ArraysKt.indexOf(\(type)\(primitive))I") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(-1) }
                let per = array.wordsPerElement
                if per == 2 {
                    let bits = UInt64(vm.handle(args, 1)) | UInt64(vm.handle(args, 2)) << 32
                    for index in 0..<array.count {
                        let position = index * per
                        let item = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                        if item == bits { return .int(Int32(index)) }
                    }
                    return .int(-1)
                }
                for index in 0..<array.count where array.words[index] == vm.handle(args, 1) {
                    return .int(Int32(index))
                }
                return .int(-1)
            }
            register("kotlin.collections.ArraysKt.toList(\(type))Ljava/util/List;") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                    return .object(vm.listHandle([]))
                }
                let per = array.wordsPerElement
                var items: [UInt32] = []
                for index in 0..<array.count {
                    let position = index * per
                    switch type {
                    case "[I": items.append(vm.boxedInt(Int32(bitPattern: array.words[position])))
                    case "[J":
                        let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                        items.append(vm.boxedLong(Int64(bitPattern: bits)))
                    case "[D":
                        let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                        items.append(vm.boxedDouble(Double(bitPattern: bits)))
                    case "[F": items.append(vm.boxedFloat(Float(bitPattern: array.words[position])))
                    case "[C": items.append(vm.allocateForeign("java.lang.Character", NativeBox(array.words[position])))
                    case "[B": items.append(vm.allocateForeign("java.lang.Byte", NativeBox(array.words[position])))
                    case "[S": items.append(vm.allocateForeign("java.lang.Short", NativeBox(array.words[position])))
                    default: items.append(vm.boxedBoolean(array.words[position] & 1 != 0))
                    }
                }
                return .object(vm.listHandle(items))
            }
            register("kotlin.collections.ArraysKt.sorted(\(type))Ljava/util/List;") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                    return .object(vm.listHandle([]))
                }
                let copy = HeapArray(typeDescriptor: array.typeDescriptor, words: array.words)
                let handle = vm.allocate(.array(copy))
                vm.javaSortArray(handle)
                var items: [UInt32] = []
                let per = copy.wordsPerElement
                for index in 0..<copy.count {
                    let position = index * per
                    switch type {
                    case "[I": items.append(vm.boxedInt(Int32(bitPattern: copy.words[position])))
                    case "[J":
                        let bits = UInt64(copy.words[position]) | UInt64(copy.words[position + 1]) << 32
                        items.append(vm.boxedLong(Int64(bitPattern: bits)))
                    case "[D":
                        let bits = UInt64(copy.words[position]) | UInt64(copy.words[position + 1]) << 32
                        items.append(vm.boxedDouble(Double(bitPattern: bits)))
                    case "[F": items.append(vm.boxedFloat(Float(bitPattern: copy.words[position])))
                    case "[C": items.append(vm.allocateForeign("java.lang.Character", NativeBox(copy.words[position])))
                    case "[B": items.append(vm.allocateForeign("java.lang.Byte", NativeBox(copy.words[position])))
                    case "[S": items.append(vm.allocateForeign("java.lang.Short", NativeBox(copy.words[position])))
                    default: items.append(vm.boxedBoolean(copy.words[position] & 1 != 0))
                    }
                }
                return .object(vm.listHandle(items))
            }
        }
        register("kotlin.collections.ArraysKt.sorted([Ljava/lang/Object;)Ljava/util/List;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                return .object(vm.listHandle([]))
            }
            let sorted = array.words.sorted { vm.javaDefaultCompare($0, $1) < 0 }
            return .object(vm.listHandle(sorted))
        }
        register("kotlin.collections.ArraysKt.sorted([Ljava/lang/String;)Ljava/util/List;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                return .object(vm.listHandle([]))
            }
            let sorted = array.words.sorted { vm.javaDefaultCompare($0, $1) < 0 }
            return .object(vm.listHandle(sorted))
        }
        register("kotlin.collections.ArraysKt.sortedArray([Ljava/lang/Object;)[Ljava/lang/Object;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .object(0) }
            let sorted = array.words.sorted { vm.javaDefaultCompare($0, $1) < 0 }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: array.typeDescriptor, words: sorted))))
        }
        for type in ["[I", "[J", "[B", "[C", "[S", "[F", "[D"] {
            register("kotlin.collections.ArraysKt.sortedArray(\(type))\(type)") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .object(0) }
                let copy = HeapArray(typeDescriptor: array.typeDescriptor, words: array.words)
                let handle = vm.allocate(.array(copy))
                vm.javaSortArray(handle)
                return .object(handle)
            }
            register("kotlin.collections.ArraysKt.joinToString$default(\(type)Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;ILjava/lang/CharSequence;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                    return .object(vm.stringHandle(""))
                }
                let items = vm.javaArrayItemStrings(array, deep: false)
                let separator = vm.handle(args, 1) != 0 ? vm.text(args, 1) : ", "
                let prefix = vm.handle(args, 2) != 0 ? vm.text(args, 2) : ""
                let postfix = vm.handle(args, 3) != 0 ? vm.text(args, 3) : ""
                let limit = vm.int(args, 4) > 0 ? Int(vm.int(args, 4)) : items.count
                let truncated = vm.handle(args, 5) != 0 ? vm.text(args, 5) : "..."
                var text = prefix + items.prefix(limit).joined(separator: separator)
                if limit < items.count { text += separator + truncated }
                text += postfix
                return .object(vm.stringHandle(text))
            }
        }
        register("kotlin.collections.ArraysKt.minOrNull([Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)), !array.words.isEmpty else {
                return .object(0)
            }
            return .object(array.words.min { vm.javaDefaultCompare($0, $1) < 0 } ?? 0)
        }
        register("kotlin.collections.ArraysKt.maxOrNull([Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)), !array.words.isEmpty else {
                return .object(0)
            }
            return .object(array.words.max { vm.javaDefaultCompare($0, $1) < 0 } ?? 0)
        }
        register("kotlin.collections.ArraysKt.plus([Ljava/lang/Object;Ljava/lang/Object;)[Ljava/lang/Object;") { vm, args in
            var words: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { words = array.words }
            words.append(vm.handle(args, 1))
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: words))))
        }
        register("kotlin.collections.ArraysKt.plus([Ljava/lang/Object;[Ljava/lang/Object;)[Ljava/lang/Object;") { vm, args in
            var words: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { words = array.words }
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) { words += array.words }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: words))))
        }
    }

    private func javaArrayItemsSorted(_ array: HeapArray) -> [String] {
        let copy = HeapArray(typeDescriptor: array.typeDescriptor, words: array.words)
        let handle = allocate(.array(copy))
        javaSortArray(handle)
        return javaArrayItemStrings(copy, deep: false)
    }

    private func installKotlinMapBroadStandIns() {
        let map = "Ljava/util/Map;"
        let function1 = "Lkotlin/jvm/functions/Function1;"
        register("kotlin.collections.MapsKt.mapValues(\(map)\(function1))Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.mapValues")
            let transform = vm.handle(args, 1)
            let result = NativeMap()
            for (key, value) in source.entries {
                result.entries[key] = vm.broadMapValue(transform, value)
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.MapsKt.mapKeys(\(map)\(function1))Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.mapKeys")
            let transform = vm.handle(args, 1)
            let result = NativeMap()
            for (key, value) in source.entries {
                let keyHandle = source.keyHandles[key] ?? vm.stringHandle(key)
                let newKey = vm.stringValue(of: vm.broadMapValue(transform, keyHandle))
                result.entries[newKey] = value
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.MapsKt.filterKeys(\(map)\(function1))Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.filterKeys")
            let predicate = vm.handle(args, 1)
            let result = NativeMap()
            for (key, value) in source.entries {
                let keyHandle = source.keyHandles[key] ?? vm.stringHandle(key)
                if vm.broadPredicate(predicate, keyHandle) { result.entries[key] = value }
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.MapsKt.filterValues(\(map)\(function1))Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.filterValues")
            let predicate = vm.handle(args, 1)
            let result = NativeMap()
            for (key, value) in source.entries where vm.broadPredicate(predicate, value) {
                result.entries[key] = value
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.MapsKt.getOrElse(\(map)Ljava/lang/Object;Lkotlin/jvm/functions/Function0;)Ljava/lang/Object;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.getOrElse")
            let key = vm.mapKey(vm.handle(args, 1))
            if let value = source.entries[key] { return .object(value) }
            if let outcome = try? vm.callLambda(vm.handle(args, 2), []),
               case .object(let result) = outcome {
                return .object(result)
            }
            return .object(0)
        }
        register("kotlin.collections.MapsKt.getOrImplicitDefault(\(map)Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.getOrImplicitDefault")
            let key = vm.mapKey(vm.handle(args, 1))
            return .object(source.entries[key] ?? 0)
        }
        register("kotlin.collections.MapsKt.minus(\(map)Ljava/lang/Object;)Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.minus")
            let result = NativeMap()
            result.entries = source.entries
            let key = vm.mapKey(vm.handle(args, 1))
            result.entries[key] = nil
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.MapsKt.minus(\(map)Ljava/lang/Iterable;)Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.minus")
            let result = NativeMap()
            result.entries = source.entries
            for item in vm.broadItems(args, 1) { result.entries[vm.mapKey(item)] = nil }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
    }

    private func installKotlinSetBroadStandIns() {
        let set = "Ljava/util/Set;"
        let iterable = "Ljava/lang/Iterable;"
        register("kotlin.collections.SetsKt.minus(\(set)Ljava/lang/Object;)Ljava/util/Set;") { vm, args in
            let items = try vm.list(args, 0, "SetsKt.minus").items
            let target = vm.handle(args, 1)
            return .object(vm.listHandle(
                items.filter { !vm.javaObjectsEqual($0, target) },
                className: "java.util.LinkedHashSet"
            ))
        }
        register("kotlin.collections.SetsKt.minus(\(set)\(iterable))Ljava/util/Set;") { vm, args in
            let items = try vm.list(args, 0, "SetsKt.minus").items
            let remove = vm.broadItems(args, 1)
            return .object(vm.listHandle(
                items.filter { item in !remove.contains { vm.javaObjectsEqual($0, item) } },
                className: "java.util.LinkedHashSet"
            ))
        }
        register("kotlin.collections.SetsKt.intersect(\(set)\(iterable))Ljava/util/Set;") { vm, args in
            let items = try vm.list(args, 0, "SetsKt.intersect").items
            let other = vm.broadItems(args, 1)
            return .object(vm.listHandle(
                items.filter { item in other.contains { vm.javaObjectsEqual($0, item) } },
                className: "java.util.LinkedHashSet"
            ))
        }
        register("kotlin.collections.SetsKt.union(\(set)\(iterable))Ljava/util/Set;") { vm, args in
            var items = try vm.list(args, 0, "SetsKt.union").items
            for item in vm.broadItems(args, 1) where !items.contains(where: { vm.javaObjectsEqual($0, item) }) {
                items.append(item)
            }
            return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.SetsKt.subtract(\(set)\(iterable))Ljava/util/Set;") { vm, args in
            let items = try vm.list(args, 0, "SetsKt.subtract").items
            let remove = vm.broadItems(args, 1)
            return .object(vm.listHandle(
                items.filter { item in !remove.contains { vm.javaObjectsEqual($0, item) } },
                className: "java.util.LinkedHashSet"
            ))
        }
        register("kotlin.collections.SetsKt.setOf()Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle([], className: "java.util.LinkedHashSet"))
        }
        register("kotlin.collections.SetsKt.hashSetOf([Ljava/lang/Object;)Ljava/util/HashSet;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { items = array.words }
            return .object(vm.listHandle(items, className: "java.util.HashSet"))
        }
        register("kotlin.collections.SetsKt.linkedSetOf([Ljava/lang/Object;)Ljava/util/LinkedHashSet;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { items = array.words }
            return .object(vm.listHandle(items, className: "java.util.LinkedHashSet"))
        }
    }

    private func installKotlinTextBroadStandIns() {
        let owner = "kotlin.text.StringsKt"

        // Explicit (non-default) overloads of the text helpers.
        register("\(owner).indexOf(Ljava/lang/CharSequence;CIZ)I") { vm, args in
            .int(Int32(vm.javaIndexOfUnit(
                vm.broadUTF16(vm.handle(args, 0)),
                Int(UInt16(truncatingIfNeeded: vm.handle(args, 1))),
                from: max(Int(vm.int(args, 2)), 0)
            )))
        }
        register("\(owner).indexOf(Ljava/lang/CharSequence;Ljava/lang/String;IZ)I") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            let needle = vm.text(args, 1)
            let ignore = vm.int(args, 3) != 0
            let start = max(Int(vm.int(args, 2)), 0)
            let units = Array(text.utf16)
            guard start <= units.count else { return .int(-1) }
            let tail = String(decoding: units[start...], as: UTF16.self) as NSString
            let options: NSString.CompareOptions = ignore ? .caseInsensitive : []
            let found = tail.range(of: needle, options: options, range: NSRange(location: 0, length: tail.length))
            guard found.location != NSNotFound else { return .int(-1) }
            return .int(Int32(start + found.location))
        }
        for (method, startDefault) in [("lastIndexOf", Int32.max), ("indexOf", 0)] {
            register("\(owner).\(method)(Ljava/lang/CharSequence;CI)I") { vm, args in
                let units = vm.broadUTF16(vm.handle(args, 0))
                let wanted = Int(UInt16(truncatingIfNeeded: vm.handle(args, 1)))
                let start = vm.int(args, 2)
                if method == "lastIndexOf" {
                    let from = start == Int32.max ? units.count - 1 : Int(start)
                    return .int(Int32(vm.javaLastIndexOfUnit(units, wanted, from: from)))
                }
                return .int(Int32(vm.javaIndexOfUnit(units, wanted, from: Int(start))))
            }
            register("\(owner).\(method)(Ljava/lang/CharSequence;Ljava/lang/String;I)I") { vm, args in
                let text = vm.broadSequenceText(vm.handle(args, 0))
                let needle = vm.text(args, 1)
                if method == "lastIndexOf" {
                    return .int(vm.javaLastIndexOf(text, needle, from: Int(vm.int(args, 2))))
                }
                return .int(vm.javaIndexOf(text, needle, from: Int(vm.int(args, 2))))
            }
            register("\(owner).\(method)(Ljava/lang/CharSequence;CIZ)I") { vm, args in
                let units = vm.broadUTF16(vm.handle(args, 0))
                let wanted = Int(UInt16(truncatingIfNeeded: vm.handle(args, 1)))
                let start = vm.int(args, 2)
                if method == "lastIndexOf" {
                    let from = start == Int32.max ? units.count - 1 : Int(start)
                    return .int(Int32(vm.javaLastIndexOfUnit(units, wanted, from: from)))
                }
                return .int(Int32(vm.javaIndexOfUnit(units, wanted, from: Int(start))))
            }
            register("\(owner).\(method)(Ljava/lang/CharSequence;Ljava/lang/String;IZ)I") { vm, args in
                let text = vm.broadSequenceText(vm.handle(args, 0))
                let needle = vm.text(args, 1)
                let start = Int(vm.int(args, 2))
                if method == "lastIndexOf" {
                    return .int(vm.javaLastIndexOf(text, needle, from: start))
                }
                return .int(vm.javaIndexOf(text, needle, from: start))
            }
        }
        register("\(owner).lastIndexOf$default(Ljava/lang/CharSequence;Ljava/lang/String;IZILjava/lang/Object;)I") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            let needle = vm.text(args, 1)
            var start = Int(vm.int(args, 2))
            let mask = Int(vm.int(args, 4))
            if mask & 2 != 0 { start = Int(Int32.max) }
            return .int(vm.javaLastIndexOf(text, needle, from: start))
        }
        for (suffix, charSet) in [
            ("(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Z)Ljava/lang/String;", false),
            ("(Ljava/lang/String;CCZ)Ljava/lang/String;", true),
        ] {
            register("\(owner).replace\(suffix)") { vm, args in
                let text = vm.text(args, 0)
                let old = charSet ? String(UnicodeScalar(vm.handle(args, 1)) ?? " ") : vm.text(args, 1)
                let new = charSet ? String(UnicodeScalar(vm.handle(args, 2)) ?? " ") : vm.text(args, 2)
                let ignore = vm.int(args, charSet ? 3 : 3) != 0
                let result = ignore
                    ? text.replacingOccurrences(of: old, with: new, options: .caseInsensitive)
                    : text.replacingOccurrences(of: old, with: new)
                return .object(vm.stringHandle(result))
            }
        }
        register("\(owner).lowercase(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).lowercased()))
        }
        register("\(owner).uppercase(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.text(args, 0).uppercased()))
        }
        register("\(owner).capitalize(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            guard let first = text.first else { return .object(vm.stringHandle("")) }
            return .object(vm.stringHandle(String(first).uppercased() + text.dropFirst()))
        }
        register("\(owner).decapitalize(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            guard let first = text.first else { return .object(vm.stringHandle("")) }
            return .object(vm.stringHandle(String(first).lowercased() + text.dropFirst()))
        }
        register("\(owner).repeat(Ljava/lang/String;I)Ljava/lang/String;") { vm, args in
            let count = max(Int(vm.int(args, 1)), 0)
            return .object(vm.stringHandle(String(repeating: vm.text(args, 0), count: count)))
        }
        register("\(owner).substring(Ljava/lang/String;I)Ljava/lang/String;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let start = min(max(Int(vm.int(args, 1)), 0), units.count)
            return .object(vm.stringHandle(vm.broadSlice(units, start, units.count)))
        }
        register("\(owner).substring(Ljava/lang/String;II)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.broadSlice(vm.text(args, 0), Int(vm.int(args, 1)), Int(vm.int(args, 2)))))
        }
        register("\(owner).substring$default(Ljava/lang/String;IIILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            let start = min(max(Int(vm.int(args, 1)), 0), units.count)
            let end = (vm.int(args, 3) & 2) != 0
                ? units.count
                : min(max(Int(vm.int(args, 2)), start), units.count)
            return .object(vm.stringHandle(vm.broadSlice(units, start, end)))
        }
        register("\(owner).padStart$default(Ljava/lang/String;ICILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let length = Int(vm.int(args, 1))
            var pad = " "
            if vm.int(args, 3) & 2 == 0 {
                pad = String(UnicodeScalar(vm.handle(args, 2)) ?? " ")
            }
            let missing = length - text.count
            return .object(vm.stringHandle(missing > 0 ? String(repeating: pad, count: missing) + text : text))
        }
        register("\(owner).padEnd$default(Ljava/lang/String;ICILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            let length = Int(vm.int(args, 1))
            var pad = " "
            if vm.int(args, 3) & 2 == 0 {
                pad = String(UnicodeScalar(vm.handle(args, 2)) ?? " ")
            }
            let missing = length - text.count
            return .object(vm.stringHandle(missing > 0 ? text + String(repeating: pad, count: missing) : text))
        }
        register("\(owner).isNullOrEmpty(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.handle(args, 0) == 0 || vm.broadSequenceText(vm.handle(args, 0)).isEmpty ? 1 : 0)
        }
        register("\(owner).isNullOrBlank(Ljava/lang/CharSequence;)Z") { vm, args in
            .int(vm.handle(args, 0) == 0 || vm.broadSequenceText(vm.handle(args, 0)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 1 : 0)
        }
        register("\(owner).toByteArray(Ljava/lang/String;)[B") { vm, args in
            .object(vm.byteArray(vm.broadEncode(vm.text(args, 0), charset: "UTF-8")))
        }
        register("\(owner).toByteArray(Ljava/lang/String;Ljava/nio/charset/Charset;)[B") { vm, args in
            .object(vm.byteArray(vm.broadEncode(vm.text(args, 0), charset: vm.broadCharsetName(vm.handle(args, 1)))))
        }
        register("\(owner).toByteArray$default(Ljava/lang/String;Ljava/nio/charset/Charset;ILjava/lang/Object;)[B") { vm, args in
            let charset = (vm.int(args, 2) & 1) != 0 || vm.handle(args, 1) == 0
                ? "UTF-8"
                : vm.broadCharsetName(vm.handle(args, 1))
            return .object(vm.byteArray(vm.broadEncode(vm.text(args, 0), charset: charset)))
        }
        register("\(owner).split(Ljava/lang/CharSequence;[CZI)Ljava/util/List;") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            var separators: [String] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for word in array.words {
                    if let scalar = Unicode.Scalar(word) { separators.append(String(scalar)) }
                }
            }
            let ignore = vm.int(args, 2) != 0
            let limit = Int(vm.int(args, 3))
            var remaining = text
            var pieces: [String] = []
            while true {
                var earliest: String.Index?
                var matched = ""
                for separator in separators where !separator.isEmpty {
                    if let range = remaining.range(of: separator, options: ignore ? .caseInsensitive : []) {
                        if earliest == nil || range.lowerBound < earliest! {
                            earliest = range.lowerBound
                            matched = separator
                        }
                    }
                }
                guard let found = earliest else { break }
                pieces.append(String(remaining[..<found]))
                let step = max(matched.count, 1)
                let next = remaining.index(found, offsetBy: step, limitedBy: remaining.endIndex) ?? remaining.endIndex
                remaining = String(remaining[next...])
                if limit > 0, pieces.count + 1 >= limit { break }
            }
            pieces.append(remaining)
            return .object(vm.listHandle(pieces.map { vm.stringHandle($0) }))
        }
        register("\(owner).split(Ljava/lang/CharSequence;[Ljava/lang/String;ZI)Ljava/util/List;") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            var separators: [String] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                for word in array.words { separators.append(vm.string(at: word) ?? "") }
            }
            let pieces: [String]
            if separators.isEmpty {
                pieces = [text]
            } else {
                var result = [text]
                for separator in separators where !separator.isEmpty {
                    result = result.flatMap { $0.components(separatedBy: separator) }
                }
                pieces = result
            }
            return .object(vm.listHandle(pieces.map { vm.stringHandle($0) }))
        }
        register("\(owner).commonPrefixWith(Ljava/lang/String;Ljava/lang/String;Z)Ljava/lang/String;") { vm, args in
            let left = Array(vm.text(args, 0))
            let right = Array(vm.text(args, 1))
            var count = 0
            let ignore = vm.int(args, 2) != 0
            while count < min(left.count, right.count) {
                let a = String(left[count]), b = String(right[count])
                if ignore ? a.lowercased() != b.lowercased() : a != b { break }
                count += 1
            }
            return .object(vm.stringHandle(String(left.prefix(count))))
        }
        register("\(owner).isDigitsOnly(Ljava/lang/CharSequence;)Z") { vm, args in
            let text = vm.broadSequenceText(vm.handle(args, 0))
            return .int(!text.isEmpty && text.allSatisfy { $0.isNumber } ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isJavaIdentifierStart(C)Z") { vm, args in
            let character = Character(UnicodeScalar(UInt32(vm.handle(args, 0))) ?? " ")
            return .int(character == "_" || character == "$" || character.isLetter ? 1 : 0)
        }
        register("kotlin.text.CharsKt.isJavaIdentifierPart(C)Z") { vm, args in
            let character = Character(UnicodeScalar(UInt32(vm.handle(args, 0))) ?? " ")
            return .int(character == "_" || character == "$" || character.isLetter || character.isNumber ? 1 : 0)
        }
    }

    private func installKotlinMathBroadStandIns() {
        let math = "kotlin.math.MathKt"
        register("\(math).abs(F)F") { vm, args in .float(abs(vm.float(args, 0))) }
        register("\(math).abs(I)I") { vm, args in .int(abs(vm.int(args, 0))) }
        register("\(math).abs(J)J") { vm, args in .long(abs(vm.long(args, 0))) }
        register("\(math).min(DD)D") { vm, args in .double(min(vm.double(args, 0), vm.double(args, 2))) }
        register("\(math).max(DD)D") { vm, args in .double(max(vm.double(args, 0), vm.double(args, 2))) }
        register("\(math).min(FF)F") { vm, args in .float(min(vm.float(args, 0), vm.float(args, 1))) }
        register("\(math).max(FF)F") { vm, args in .float(max(vm.float(args, 0), vm.float(args, 1))) }
        register("\(math).min(II)I") { vm, args in .int(min(vm.int(args, 0), vm.int(args, 1))) }
        register("\(math).max(II)I") { vm, args in .int(max(vm.int(args, 0), vm.int(args, 1))) }
        register("\(math).min(JJ)J") { vm, args in .long(min(vm.long(args, 0), vm.long(args, 2))) }
        register("\(math).max(JJ)J") { vm, args in .long(max(vm.long(args, 0), vm.long(args, 2))) }
        register("\(math).exp(D)D") { vm, args in .double(Foundation.exp(vm.double(args, 0))) }
        register("\(math).ln(D)D") { vm, args in .double(Foundation.log(vm.double(args, 0))) }
        register("\(math).log2(D)D") { vm, args in .double(Foundation.log2(vm.double(args, 0))) }
        register("\(math).sin(D)D") { vm, args in .double(Foundation.sin(vm.double(args, 0))) }
        register("\(math).cos(D)D") { vm, args in .double(Foundation.cos(vm.double(args, 0))) }
        register("\(math).tan(D)D") { vm, args in .double(Foundation.tan(vm.double(args, 0))) }
        register("\(math).atan2(DD)D") { vm, args in .double(Foundation.atan2(vm.double(args, 0), vm.double(args, 2))) }
        register("\(math).hypot(DD)D") { vm, args in .double(Foundation.hypot(vm.double(args, 0), vm.double(args, 2))) }
        register("\(math).sign(D)D") { vm, args in
            let value = vm.double(args, 0)
            return .double(value == 0 ? 0 : (value > 0 ? 1 : -1))
        }
        register("\(math).truncate(D)D") { vm, args in .double(vm.double(args, 0).rounded(.towardZero)) }
        register("\(math).roundToInt(F)I") { vm, args in .int(Int32(vm.float(args, 0).rounded())) }
        register("\(math).roundToLong(F)J") { vm, args in .long(Int64(vm.float(args, 0).rounded())) }
        register("\(math).toRadians(D)D") { vm, args in .double(vm.double(args, 0) * .pi / 180) }
        register("\(math).toDegrees(D)D") { vm, args in .double(vm.double(args, 0) * 180 / .pi) }
        register("kotlin.ranges.RangesKt.coerceIn(JJJ)J") { vm, args in
            let value = vm.long(args, 0), low = vm.long(args, 2), high = vm.long(args, 4)
            return .long(min(max(value, low), high))
        }
        register("kotlin.ranges.RangesKt.coerceIn(DDD)D") { vm, args in
            let value = vm.double(args, 0), low = vm.double(args, 2), high = vm.double(args, 4)
            return .double(min(max(value, low), high))
        }
        register("kotlin.ranges.RangesKt.coerceIn(FFF)F") { vm, args in
            let value = vm.float(args, 0), low = vm.float(args, 1), high = vm.float(args, 2)
            return .float(min(max(value, low), high))
        }
        register("kotlin.ranges.RangesKt.coerceAtLeast(FF)F") { vm, args in .float(max(vm.float(args, 0), vm.float(args, 1))) }
        register("kotlin.ranges.RangesKt.coerceAtMost(FF)F") { vm, args in .float(min(vm.float(args, 0), vm.float(args, 1))) }
        register("kotlin.ranges.RangesKt.coerceAtLeast(DD)D") { vm, args in .double(max(vm.double(args, 0), vm.double(args, 2))) }
        register("kotlin.ranges.RangesKt.coerceAtMost(DD)D") { vm, args in .double(min(vm.double(args, 0), vm.double(args, 2))) }
    }
}
