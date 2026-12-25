//
//  StandInsJavaExtras.swift
//  Tachidoku
//
//  The Java and Kotlin library calls the newer KeiSource extensions make that
//  the older stand-ins did not cover: 64-bit counters, byte buffers, unsigned
//  byte arrays, ranges of longs, a few string and collection helpers, and the
//  timing helpers the coroutine bridges use.
//

import Foundation

/// A 64-bit counter, as java.util.concurrent.atomic.AtomicLong keeps one.
final class NativeAtomicLong {
    var value: Int64

    init(_ value: Int64) {
        self.value = value
    }
}

/// A byte array with a read cursor, as a java.nio.ByteBuffer keeps one.
final class NativeByteBuffer {
    let data: Data
    var position = 0

    init(_ data: Data) {
        self.data = data
    }

    var remaining: Int {
        max(data.count - position, 0)
    }
}

/// A boxed Kotlin UByteArray: the byte array it stands for.
final class NativeUByteArray {
    let array: UInt32

    init(_ array: UInt32) {
        self.array = array
    }
}

/// A LongRange: the bounds Hitomi's byte-range reads ask for.
final class NativeLongRange {
    let first: Int64
    let last: Int64

    init(first: Int64, last: Int64) {
        self.first = first
        self.last = last
    }
}

extension VirtualMachine {
    func installJavaExtraStandIns() {
        installAtomicLongStandIns()
        installByteBufferStandIns()
        installKotlinArrayExtras()
        installKotlinTextExtrasForNewSources()
        installKotlinCollectionExtrasForNewSources()
        installTimingExtras()
        installMapKeyStandIns()
        installRangeIterableStandIns()
        installClassForNameCheck()
        installHeadersFromBuilder()
    }

    private func installRangeIterableStandIns() {
        for owner in [
            "kotlin.ranges.IntRange", "kotlin.ranges.IntProgression",
            "kotlin.ranges.CharRange", "kotlin.ranges.CharProgression",
            "kotlin.ranges.LongRange", "kotlin.ranges.ClosedRange",
        ] {
            Self.librarySupertypes[owner] = ["java.lang.Iterable"]
        }
        for owner in ["java.lang.Iterable", "kotlin.collections.Iterable"] {
            register("\(owner).iterator()Ljava/util/Iterator;") { vm, args in
                let handle = vm.handle(args, 0)
                if let list = vm.payload(at: handle, as: NativeList.self) {
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(list.items)))
                }
                if let range = vm.payload(at: handle, as: NativeRange.self) {
                    let iterator = NativeRangeIterator(first: range.first, last: range.last, step: range.step)
                    return .object(vm.allocateForeign("kotlin.ranges.IntProgressionIterator", iterator))
                }
                if let longRange = vm.payload(at: handle, as: NativeLongRange.self) {
                    let items = self.swiftRange(longRange).map { vm.boxedLong($0) }
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(items)))
                }
                if let map = vm.payload(at: handle, as: NativeMap.self) {
                    let entries = map.entries.map { key, value in
                        vm.allocateForeign(
                            "java.util.Map$Entry",
                            NativeMapEntry(key: map.keyHandles[key] ?? vm.stringHandle(key), value: value)
                        )
                    }
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(entries)))
                }
                if let sequence = vm.payload(at: handle, as: NativeSequence.self) {
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(sequence.items)))
                }
                if case .array(let array)? = vm.object(at: handle) {
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(array.words)))
                }
                return .object(vm.allocateForeign("java.util.Iterator", NativeIterator([])))
            }
        }
    }

    private func swiftRange(_ range: NativeLongRange) -> [Int64] {
        guard range.first <= range.last else { return [] }
        var values: [Int64] = []
        var value = range.first
        while value <= range.last, values.count < 1_000_000 {
            values.append(value)
            value &+= 1
        }
        return values
    }

    /// The key a map entry is stored under: a string as itself, and a boxed number,
    /// boolean, char or enum by its value, so maps keyed by Int find their entries.
    func mapKey(_ handle: UInt32) -> String {
        guard handle != 0 else { return "null" }
        if let text = string(at: handle) { return text }
        if let box = payload(at: handle, as: NativeBox.self), let object = object(at: handle) {
            switch runtimeClassName(of: object) {
            case "java.lang.Boolean": return "#b\(box.bits != 0 ? 1 : 0)"
            case "java.lang.Character": return "#c\(box.bits)"
            default: return "#i\(Int32(bitPattern: box.bits))"
            }
        }
        if let box = payload(at: handle, as: NativeLongBox.self) { return "#l\(box.value)" }
        if let box = payload(at: handle, as: NativeDoubleBox.self) { return "#d\(box.value)" }
        if let value = payload(at: handle, as: NativeEnum.self) { return "#e\(value.name)" }
        if let json = jsonElement(at: handle) { return "#j\(jsonText(from: handle))" }
        return "#o\(stringValue(of: handle))"
    }

    private func installMapKeyStandIns() {
        let owners = [
            "java.util.Map", "java.util.HashMap", "java.util.LinkedHashMap",
            "java.util.TreeMap", "java.util.EnumMap", "java.util.concurrent.ConcurrentHashMap",
            "kotlin.collections.MapBuilder",
        ]
        for owner in owners {
            register("\(owner).get(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).get")
                return .object(map.entries[vm.mapKey(vm.handle(args, 1))] ?? 0)
            }
            register("\(owner).getOrDefault(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).getOrDefault")
                return .object(map.entries[vm.mapKey(vm.handle(args, 1))] ?? vm.handle(args, 2))
            }
            register("\(owner).containsKey(Ljava/lang/Object;)Z") { vm, args in
                let map = try vm.map(args, 0, "\(owner).containsKey")
                return .int(map.entries[vm.mapKey(vm.handle(args, 1))] != nil ? 1 : 0)
            }
            register("\(owner).put(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).put")
                let keyHandle = vm.handle(args, 1)
                let key = vm.mapKey(keyHandle)
                let previous = map.entries[key] ?? 0
                map.entries[key] = vm.handle(args, 2)
                if vm.string(at: keyHandle) == nil { map.keyHandles[key] = keyHandle }
                return .object(previous)
            }
            register("\(owner).putIfAbsent(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).putIfAbsent")
                let keyHandle = vm.handle(args, 1)
                let key = vm.mapKey(keyHandle)
                if let existing = map.entries[key] { return .object(existing) }
                map.entries[key] = vm.handle(args, 2)
                if vm.string(at: keyHandle) == nil { map.keyHandles[key] = keyHandle }
                return .object(0)
            }
            register("\(owner).remove(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).remove")
                let key = vm.mapKey(vm.handle(args, 1))
                map.keyHandles[key] = nil
                return .object(map.entries.removeValue(forKey: key) ?? 0)
            }
            register("\(owner).entrySet()Ljava/util/Set;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).entrySet")
                let entries = map.entries.map { key, value in
                    vm.allocateForeign(
                        "java.util.Map$Entry",
                        NativeMapEntry(key: map.keyHandles[key] ?? vm.stringHandle(key), value: value)
                    )
                }
                return .object(vm.listHandle(entries))
            }
            register("\(owner).keySet()Ljava/util/Set;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).keySet")
                let keys = map.entries.keys.map { key in
                    map.keyHandles[key] ?? vm.stringHandle(key)
                }
                return .object(vm.listHandle(keys))
            }
        }
    }

    // MARK: - Atomics

    private func installAtomicLongStandIns() {
        let owner = "java.util.concurrent.atomic.AtomicLong"
        for descriptor in ["()V", "(J)V"] {
            register("\(owner).<init>\(descriptor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AtomicLong.<init>") }
                let initial: Int64 = descriptor == "(J)V" ? vm.long(args, 1) : 0
                vm.foreign[vm.handle(args, 0)] = NativeAtomicLong(initial)
                return .void
            }
        }
        register("\(owner).get()J") { vm, args in
            .long(vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self)?.value ?? 0)
        }
        register("\(owner).set(J)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self)?.value = vm.long(args, 1)
            return .void
        }
        register("\(owner).getAndSet(J)J") { vm, args in
            guard let counter = vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self) else { return .long(0) }
            let previous = counter.value
            counter.value = vm.long(args, 1)
            return .long(previous)
        }
        register("\(owner).incrementAndGet()J") { vm, args in
            guard let counter = vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self) else { return .long(1) }
            counter.value = counter.value &+ 1
            return .long(counter.value)
        }
        register("\(owner).decrementAndGet()J") { vm, args in
            guard let counter = vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self) else { return .long(-1) }
            counter.value = counter.value &- 1
            return .long(counter.value)
        }
        register("\(owner).addAndGet(J)J") { vm, args in
            guard let counter = vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self) else { return .long(0) }
            counter.value = counter.value &+ vm.long(args, 1)
            return .long(counter.value)
        }
        register("\(owner).getAndIncrement()J") { vm, args in
            guard let counter = vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self) else { return .long(0) }
            let previous = counter.value
            counter.value = previous &+ 1
            return .long(previous)
        }
        register("\(owner).compareAndSet(JJ)Z") { vm, args in
            guard let counter = vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self) else { return .int(0) }
            if counter.value == vm.long(args, 1) {
                counter.value = vm.long(args, 3)
                return .int(1)
            }
            return .int(0)
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(String(vm.payload(at: vm.handle(args, 0), as: NativeAtomicLong.self)?.value ?? 0)))
        }

        let atomicBoolean = "java.util.concurrent.atomic.AtomicBoolean"
        register("\(atomicBoolean).set(Z)V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeBox(vm.int(args, 1) != 0 ? 1 : 0)
            return .void
        }
        register("\(atomicBoolean).get()Z") { vm, args in
            .int((vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) != 0 ? 1 : 0)
        }
        register("\(atomicBoolean).getAndSet(Z)Z") { vm, args in
            let previous = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) != 0
            vm.foreign[vm.handle(args, 0)] = NativeBox(vm.int(args, 1) != 0 ? 1 : 0)
            return .int(previous ? 1 : 0)
        }
        register("\(atomicBoolean).compareAndSet(ZZ)Z") { vm, args in
            let current = (vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0) != 0
            if current == (vm.int(args, 1) != 0) {
                vm.foreign[vm.handle(args, 0)] = NativeBox(vm.int(args, 2) != 0 ? 1 : 0)
                return .int(1)
            }
            return .int(0)
        }
    }

    // MARK: - ByteBuffer

    private func installByteBufferStandIns() {
        Self.librarySupertypes["java.nio.Buffer"] = []
        Self.librarySupertypes["java.nio.ByteBuffer"] = ["java.nio.Buffer"]

        register("java.nio.ByteBuffer.wrap([B)Ljava/nio/ByteBuffer;") { vm, args in
            var data = Data()
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            }
            return .object(vm.allocateForeign("java.nio.ByteBuffer", NativeByteBuffer(data)))
        }
        register("java.nio.ByteBuffer.order(Ljava/nio/ByteOrder;)Ljava/nio/ByteBuffer;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("java.nio.ByteBuffer.getInt()I") { vm, args in
            guard let buffer = vm.payload(at: vm.handle(args, 0), as: NativeByteBuffer.self),
                  buffer.position + 4 <= buffer.data.count
            else { return .int(0) }
            var value: UInt32 = 0
            for offset in 0..<4 {
                value = (value << 8) | UInt32(buffer.data[buffer.position + offset])
            }
            buffer.position += 4
            return .int(Int32(bitPattern: value))
        }
        register("java.nio.ByteBuffer.getLong()J") { vm, args in
            guard let buffer = vm.payload(at: vm.handle(args, 0), as: NativeByteBuffer.self),
                  buffer.position + 8 <= buffer.data.count
            else { return .long(0) }
            var value: UInt64 = 0
            for offset in 0..<8 {
                value = (value << 8) | UInt64(buffer.data[buffer.position + offset])
            }
            buffer.position += 8
            return .long(Int64(bitPattern: value))
        }
        register("java.nio.ByteBuffer.position()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeByteBuffer.self)?.position ?? 0))
        }
        register("java.nio.ByteBuffer.position(I)Ljava/nio/Buffer;") { vm, args in
            if let buffer = vm.payload(at: vm.handle(args, 0), as: NativeByteBuffer.self) {
                buffer.position = Int(vm.int(args, 1))
            }
            return .object(vm.handle(args, 0))
        }
        for owner in ["java.nio.ByteBuffer", "java.nio.Buffer"] {
            register("\(owner).position()I") { vm, args in
                .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeByteBuffer.self)?.position ?? 0))
            }
            register("\(owner).remaining()I") { vm, args in
                .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeByteBuffer.self)?.remaining ?? 0))
            }
        }
    }

    // MARK: - Unsigned arrays, long ranges and destructuring

    private func installKotlinArrayExtras() {
        let ubyte = "kotlin.UByteArray"
        register("\(ubyte).box-impl([B)Lkotlin/UByteArray;") { vm, args in
            .object(vm.allocateForeign(ubyte, NativeUByteArray(vm.handle(args, 0))))
        }
        register("\(ubyte).constructor-impl([B)[B") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("\(ubyte).unbox-impl()[B") { vm, args in
            guard let boxed = vm.payload(at: vm.handle(args, 0), as: NativeUByteArray.self) else { return .object(0) }
            return .object(boxed.array)
        }
        register("\(ubyte).get-w2LRezQ([BI)B") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(0) }
            let index = Int(vm.int(args, 1))
            guard array.words.indices.contains(index) else { return .int(0) }
            return .int(Int32(Int8(truncatingIfNeeded: array.words[index])))
        }
        register("\(ubyte).getSize-impl([B)I") { vm, args in
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                return .int(Int32(array.words.count))
            }
            return .int(0)
        }
        register("kotlin.collections.unsigned.UArraysKt.sliceArray-c0bezYM([BLkotlin/ranges/IntRange;)[B") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)),
                  let range = vm.payload(at: vm.handle(args, 1), as: NativeRange.self)
            else { return .object(vm.handle(args, 0)) }
            let start = min(max(Int(range.first), 0), array.words.count)
            let end = min(max(Int(range.last) + 1, start), array.words.count)
            let words = Array(array.words[start..<end])
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: words))))
        }
        register("kotlin.collections.ArraysKt.getIndices([B)Lkotlin/ranges/IntRange;") { vm, args in
            let count: Int
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                count = array.words.count
            } else {
                count = 0
            }
            return .object(vm.allocateForeign("kotlin.ranges.IntRange", NativeRange(first: 0, last: Int32(count - 1))))
        }
        register("kotlin.ranges.RangesKt.until(JJ)Lkotlin/ranges/LongRange;") { vm, args in
            let first = vm.long(args, 0)
            let end = vm.long(args, 2)
            return .object(vm.allocateForeign("kotlin.ranges.LongRange", NativeLongRange(first: first, last: end - 1)))
        }
        register("kotlin.ranges.LongRange.getFirst()J") { vm, args in
            .long(vm.payload(at: vm.handle(args, 0), as: NativeLongRange.self)?.first ?? 0)
        }
        register("kotlin.ranges.LongRange.getLast()J") { vm, args in
            .long(vm.payload(at: vm.handle(args, 0), as: NativeLongRange.self)?.last ?? 0)
        }
        register("kotlin.text.MatchResult$Destructured.toList()Ljava/util/List;") { vm, args in
            guard let destructured = vm.payload(at: vm.handle(args, 0), as: NativeMatchDestructured.self) else {
                return .object(vm.listHandle([]))
            }
            let groups = destructured.result.groups.dropFirst().map { vm.stringHandle($0) }
            return .object(vm.listHandle(groups))
        }
        register("kotlin.jvm.internal.PropertyReference1Impl.<init>(Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;I)V") { vm, args in
            let handle = vm.handle(args, 0)
            guard handle != 0 else { throw InterpreterError.nullReference("PropertyReference1Impl.<init>") }
            vm.foreign[handle] = NSNull()
            return .void
        }
    }

    // MARK: - Text

    private func installKotlinTextExtrasForNewSources() {
        let strings = "kotlin.text.StringsKt"
        register("\(strings).decodeToString([B)Ljava/lang/String;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else {
                return .object(vm.stringHandle(""))
            }
            let data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            return .object(vm.stringHandle(String(decoding: data, as: UTF8.self)))
        }
        register("\(strings).firstOrNull(Ljava/lang/CharSequence;)Ljava/lang/Character;") { vm, args in
            guard let text = vm.string(at: vm.handle(args, 0)), let scalar = text.unicodeScalars.first else {
                return .object(0)
            }
            return .object(vm.allocateForeign("java.lang.Character", NativeBox(scalar.value)))
        }
        register("\(strings).startsWith$default(Ljava/lang/CharSequence;CZILjava/lang/Object;)Z") { vm, args in
            let text = vm.toString(args, 0)
            let prefix = String(UnicodeScalar(vm.handle(args, 1)) ?? " ")
            let ignoreCase = vm.int(args, 2) != 0
            let matches = ignoreCase
                ? text.lowercased().hasPrefix(prefix.lowercased())
                : text.hasPrefix(prefix)
            return .int(matches ? 1 : 0)
        }
        register("\(strings).substring(Ljava/lang/String;Lkotlin/ranges/IntRange;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            guard let range = vm.payload(at: vm.handle(args, 1), as: NativeRange.self) else {
                return .object(vm.stringHandle(text))
            }
            let characters = Array(text)
            let start = min(max(Int(range.first), 0), characters.count)
            let end = min(max(Int(range.last) + 1, start), characters.count)
            return .object(vm.stringHandle(String(characters[start..<end])))
        }
        for (method, before) in [("substringBefore", true), ("substringAfter", false)] {
            register("\(strings).\(method)$default(Ljava/lang/String;CLjava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
                let source = vm.text(args, 0)
                let delimiter = String(UnicodeScalar(vm.handle(args, 1)) ?? " ")
                let missing = vm.text(args, 2)
                guard !delimiter.isEmpty, let range = source.range(of: delimiter) else {
                    return .object(vm.stringHandle(before ? source : missing))
                }
                let value = before ? String(source[..<range.lowerBound]) : String(source[range.upperBound...])
                return .object(vm.stringHandle(value))
            }
            register("\(strings).\(method)(Ljava/lang/String;C)Ljava/lang/String;") { vm, args in
                let source = vm.text(args, 0)
                let delimiter = String(UnicodeScalar(vm.handle(args, 1)) ?? " ")
                guard !delimiter.isEmpty, let range = source.range(of: delimiter) else {
                    return .object(vm.stringHandle(source))
                }
                let value = before ? String(source[..<range.lowerBound]) : String(source[range.upperBound...])
                return .object(vm.stringHandle(value))
            }
        }
        register("\(strings).substringAfterLast$default(Ljava/lang/String;CLjava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
            let source = vm.text(args, 0)
            let delimiter = String(UnicodeScalar(vm.handle(args, 1)) ?? " ")
            let missing = vm.text(args, 2)
            guard !delimiter.isEmpty, let range = source.range(of: delimiter, options: .backwards) else {
                return .object(vm.stringHandle(missing))
            }
            return .object(vm.stringHandle(String(source[range.upperBound...])))
        }
    }

    private func toString(_ arguments: [UInt32], _ index: Int) -> String {
        guard let handle = Optional(handle(arguments, index)), handle != 0 else { return "" }
        if let text = string(at: handle) { return text }
        if case .instance? = object(at: handle) {
            if let builder = payload(at: handle, as: NativeStringBuilder.self) { return builder.text }
        }
        if case .array(let array)? = object(at: handle) {
            let data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
            return String(decoding: data, as: UTF8.self)
        }
        return stringValue(of: handle)
    }

    // MARK: - Collections

    private func installKotlinCollectionExtrasForNewSources() {
        let list = "Ljava/util/List;"
        let iterable = "Ljava/lang/Iterable;"
        let collection = "Ljava/util/Collection;"
        let map = "Ljava/util/Map;"

        register("kotlin.collections.CollectionsKt.contains(\(iterable)Ljava/lang/Object;)Z") { vm, args in
            let items = try vm.list(args, 0, "contains").items
            let wanted = vm.handle(args, 1)
            let wantedText = vm.string(at: wanted)
            let found = items.contains { item in
                if item == wanted { return true }
                if let a = vm.string(at: item), let b = wantedText { return a == b }
                if let a = vm.payload(at: item, as: NativeBox.self), let b = vm.payload(at: wanted, as: NativeBox.self) {
                    return a.bits == b.bits
                }
                return false
            }
            return .int(found ? 1 : 0)
        }
        register("kotlin.collections.CollectionsKt.random(\(collection)Lkotlin/random/Random;)Ljava/lang/Object;") { vm, args in
            let items = try vm.list(args, 0, "random").items
            guard !items.isEmpty else { throw InterpreterError.javaException("NoSuchElementException: Collection is empty.") }
            return .object(items[Int.random(in: 0..<items.count)])
        }
        register("kotlin.collections.CollectionsKt.toCollection(\(iterable)\(collection))\(collection)") { vm, args in
            let source = try vm.list(args, 0, "toCollection").items
            let target = try vm.list(args, 1, "toCollection")
            for item in source where !target.items.contains(item) { target.items.append(item) }
            return .object(vm.handle(args, 1))
        }
        register("kotlin.collections.CollectionsKt.single(\(list))Ljava/lang/Object;") { vm, args in
            let items = try vm.list(args, 0, "single").items
            guard items.count == 1, let item = items.first else {
                throw InterpreterError.javaException("IllegalArgumentException: List has more than one element.")
            }
            return .object(item)
        }
        register("kotlin.collections.CollectionsKt.singleOrNull(\(list))Ljava/lang/Object;") { vm, args in
            let items = try vm.list(args, 0, "singleOrNull").items
            return .object(items.count == 1 ? items[0] : 0)
        }
        register("kotlin.collections.MapsKt.build(\(map))Ljava/util/Map;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("kotlin.collections.MapsKt.createMapBuilder()Ljava/util/Map;") { vm, _ in
            .object(vm.allocateForeign("kotlin.collections.MapBuilder", NativeMap()))
        }
        register("kotlin.collections.MapsKt.plus(\(map)Lkotlin/Pair;)Ljava/util/Map;") { vm, args in
            let source = try vm.map(args, 0, "MapsKt.plus")
            let copy = NativeMap()
            copy.entries = source.entries
            if let pair = vm.payload(at: vm.handle(args, 1), as: NativePair.self) {
                copy.entries[vm.stringValue(of: pair.first)] = pair.second
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", copy))
        }
    }

    // MARK: - Timing and coroutines

    private func installTimingExtras() {
        let unit = "Lkotlin/time/DurationUnit;"
        register("kotlin.time.DurationKt.toDuration(J\(unit))J") { vm, args in
            let value = vm.long(args, 0)
            let name = vm.payload(at: vm.handle(args, 2), as: NativeEnum.self)?.name ?? "NANOSECONDS"
            return .long(Self.durationNanoseconds(value, unit: name))
        }
        register("kotlin.time.DurationKt.toDuration(I\(unit))J") { vm, args in
            let value = Int64(vm.int(args, 0))
            let name = vm.payload(at: vm.handle(args, 1), as: NativeEnum.self)?.name ?? "NANOSECONDS"
            return .long(Self.durationNanoseconds(value, unit: name))
        }
        register("kotlinx.coroutines.DelayKt.delay-VtjQ1oo(JLkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            .object(vm.allocateForeign("kotlin.Unit", NSNull()))
        }
        register("kotlinx.coroutines.Dispatchers.getIO()Lkotlinx/coroutines/CoroutineDispatcher;") { vm, _ in
            .object(vm.runtimeInstance("kotlinx.coroutines.CoroutineDispatcher"))
        }
        // A rate limiter waits on a condition with the time it has left: let the clock move
        // on, so the next pass of its loop finds the window open.
        register("java.util.concurrent.locks.Condition.awaitNanos(J)J") { vm, args in
            let nanoseconds = vm.long(args, 1)
            let seconds = min(max(Double(nanoseconds) / 1_000_000_000, 0), 2)
            if seconds > 0.001 {
                Thread.sleep(forTimeInterval: seconds)
            }
            return .long(0)
        }
    }

    private static func durationNanoseconds(_ value: Int64, unit: String) -> Int64 {
        switch unit.uppercased() {
        case "NANOSECONDS": return value
        case "MICROSECONDS": return value &* 1_000
        case "MILLISECONDS": return value &* 1_000_000
        case "SECONDS": return value &* 1_000_000_000
        case "MINUTES": return value &* 60_000_000_000
        case "HOURS": return value &* 3_600_000_000_000
        case "DAYS": return value &* 86_400_000_000_000
        default: return value
        }
    }

    // MARK: - Reflection and headers

    private func installClassForNameCheck() {
        register("java.lang.Class.forName(Ljava/lang/String;)Ljava/lang/Class;") { vm, args in
            let name = vm.text(args, 0)
            let known = vm.hasDexClass(name)
                || Self.librarySupertypes[name] != nil
                || ["java.", "javax.", "kotlin.", "kotlinx.", "android.", "androidx.", "okhttp3.", "okio.", "org.jsoup."]
                    .contains(where: { name.hasPrefix($0) })
            guard known else {
                throw InterpreterError.javaException("ClassNotFoundException: \(name)")
            }
            return .object(vm.classHandle(name))
        }
    }

    /// The headers a source sends are the ones its own builder makes: KeiSource adds the
    /// Referer and browser headers there, and the older stand-in returned only the agent.
    private func installHeadersFromBuilder() {
        register("eu.kanade.tachiyomi.source.online.HttpSource.getHeaders()Lokhttp3/Headers;") { vm, args in
            let source = vm.handle(args, 0)
            if let builder = try? vm.call(
                method: "headersBuilder",
                descriptor: "()Lokhttp3/Headers$Builder;",
                on: source
            ), case .object(let builderHandle) = builder.value,
               builderHandle != 0,
               let built = try? vm.call(
                   method: "build",
                   descriptor: "()Lokhttp3/Headers;",
                   on: builderHandle
               ), case .object(let headers) = built.value, headers != 0 {
                return .object(headers)
            }
            let headers = NativeHeaders()
            headers.entries.append(("User-Agent", browserUserAgent))
            return .object(vm.allocateForeign("okhttp3.Headers", headers))
        }
    }
}
