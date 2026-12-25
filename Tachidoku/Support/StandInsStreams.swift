//
//  StandInsStreams.swift
//  Tachidoku
//
//  java.util.stream: the stream views over collections, arrays and strings,
//  their intermediate and terminal operations, and the Collectors the Java
//  sources gather results with.
//

import Foundation

final class NativeStream {
    var items: [UInt32]

    init(_ items: [UInt32]) {
        self.items = items
    }
}

final class NativeIntStream {
    var values: [Int32]

    init(_ values: [Int32]) {
        self.values = values
    }
}

final class NativeLongStream {
    var values: [Int64]

    init(_ values: [Int64]) {
        self.values = values
    }
}

final class NativeDoubleStream {
    var values: [Double]

    init(_ values: [Double]) {
        self.values = values
    }
}

final class NativeCollector {
    let kind: String
    let args: [UInt32]

    init(_ kind: String, _ args: [UInt32] = []) {
        self.kind = kind
        self.args = args
    }
}

extension VirtualMachine {
    // MARK: - Helpers

    func streamItems(_ handle: UInt32) -> [UInt32] {
        if let stream = payload(at: handle, as: NativeStream.self) { return stream.items }
        if let list = payload(at: handle, as: NativeList.self) { return list.items }
        if let json = jsonElement(at: handle), json.kind == .array { return json.elements }
        if case .array(let array)? = object(at: handle) { return array.words }
        return []
    }

    func streamHandle(_ items: [UInt32]) -> UInt32 {
        allocateForeign("java.util.stream.Stream", NativeStream(items))
    }

    private func streamApply(_ function: UInt32, _ value: UInt32) -> UInt32 {
        guard function != 0, let outcome = try? callLambda(function, [.object(value)]) else { return 0 }
        return runtimeHandle(outcome)
    }

    private func streamToInt(_ function: UInt32, _ value: UInt32) -> Int32 {
        guard function != 0 else { return 0 }
        if let outcome = try? call(
            method: "applyAsInt",
            descriptor: "(Ljava/lang/Object;)I",
            on: function,
            arguments: [.object(value)]
        ), case .int(let result) = outcome.value {
            return result
        }
        return intOf(streamApply(function, value))
    }

    private func streamToLong(_ function: UInt32, _ value: UInt32) -> Int64 {
        guard function != 0 else { return 0 }
        if let outcome = try? call(
            method: "applyAsLong",
            descriptor: "(Ljava/lang/Object;)J",
            on: function,
            arguments: [.object(value)]
        ), case .long(let result) = outcome.value {
            return result
        }
        return longOf(streamApply(function, value))
    }

    private func streamToDouble(_ function: UInt32, _ value: UInt32) -> Double {
        guard function != 0 else { return 0 }
        if let outcome = try? call(
            method: "applyAsDouble",
            descriptor: "(Ljava/lang/Object;)D",
            on: function,
            arguments: [.object(value)]
        ), case .double(let result) = outcome.value {
            return result
        }
        return doubleOf(streamApply(function, value))
    }

    private func streamTest(_ predicate: UInt32, _ value: UInt32) -> Bool {
        guard predicate != 0, let outcome = try? callLambda(predicate, [.object(value)]) else { return false }
        return boolOf(runtimeHandle(outcome))
    }

    private func streamConsume(_ consumer: UInt32, _ value: UInt32) {
        guard consumer != 0 else { return }
        _ = try? callLambda(consumer, [.object(value)])
    }

    private func streamBiConsume(_ consumer: UInt32, _ left: UInt32, _ right: UInt32) {
        guard consumer != 0 else { return }
        _ = try? callLambda(consumer, [.object(left), .object(right)])
    }

    private func streamIntApply(_ function: UInt32, _ value: Int32) -> Int32 {
        guard function != 0 else { return value }
        if let outcome = try? call(method: "applyAsInt", descriptor: "(I)I", on: function, arguments: [.int(value)]),
           case .int(let result) = outcome.value {
            return result
        }
        if let outcome = try? callLambda(function, [.object(boxedInt(value))]) {
            return intOf(runtimeHandle(outcome))
        }
        return value
    }

    private func streamIntTest(_ predicate: UInt32, _ value: Int32) -> Bool {
        guard predicate != 0 else { return false }
        if let outcome = try? call(method: "test", descriptor: "(I)Z", on: predicate, arguments: [.int(value)]),
           case .int(let result) = outcome.value {
            return result != 0
        }
        if let outcome = try? callLambda(predicate, [.object(boxedInt(value))]) {
            return boolOf(runtimeHandle(outcome))
        }
        return false
    }

    private func streamLongApply(_ function: UInt32, _ value: Int64) -> Int64 {
        guard function != 0 else { return value }
        if let outcome = try? call(method: "applyAsLong", descriptor: "(J)J", on: function, arguments: [.long(value)]),
           case .long(let result) = outcome.value {
            return result
        }
        if let outcome = try? callLambda(function, [.object(boxedLong(value))]) {
            return longOf(runtimeHandle(outcome))
        }
        return value
    }

    private func streamDoubleApply(_ function: UInt32, _ value: Double) -> Double {
        guard function != 0 else { return value }
        if let outcome = try? call(method: "applyAsDouble", descriptor: "(D)D", on: function, arguments: [.double(value)]),
           case .double(let result) = outcome.value {
            return result
        }
        if let outcome = try? callLambda(function, [.object(boxedDouble(value))]) {
            return doubleOf(runtimeHandle(outcome))
        }
        return value
    }

    private func streamCollect(_ items: [UInt32], _ collectorHandle: UInt32) -> UInt32 {
        guard let collector = payload(at: collectorHandle, as: NativeCollector.self) else {
            return listHandle(items)
        }
        switch collector.kind {
        case "toList":
            return listHandle(items)
        case "toSet":
            var unique: [UInt32] = []
            for item in items where !unique.contains(where: { javaObjectsEqual($0, item) }) {
                unique.append(item)
            }
            return listHandle(unique, className: "java.util.LinkedHashSet")
        case "toCollection":
            if let outcome = try? callLambda(collector.args.first ?? 0, []),
               case .object(let target) = outcome {
                if let list = payload(at: target, as: NativeList.self) {
                    for item in items where !list.items.contains(where: { javaObjectsEqual($0, item) }) {
                        list.items.append(item)
                    }
                } else if case .array(let array)? = object(at: target) {
                    let fit = Array(items.prefix(array.words.count))
                    for (index, item) in fit.enumerated() { array.words[index] = item }
                }
                return target
            }
            return listHandle(items)
        case "joining":
            let delimiter = collector.args.count > 0 && collector.args[0] != 0 ? text([collector.args[0]], 0) : ""
            let prefix = collector.args.count > 1 && collector.args[1] != 0 ? text([collector.args[1]], 0) : ""
            let suffix = collector.args.count > 2 && collector.args[2] != 0 ? text([collector.args[2]], 0) : ""
            let body = items.map { stringValue(of: $0) }.joined(separator: delimiter)
            return stringHandle(prefix + body + suffix)
        case "counting":
            return boxedLong(Int64(items.count))
        case "summingInt", "averagingInt":
            let function = collector.args.first ?? 0
            var total: Int64 = 0
            for item in items {
                let mapped = streamApply(function, item)
                total += Int64(intOf(mapped))
            }
            if collector.kind == "averagingInt" {
                return boxedDouble(items.isEmpty ? 0 : Double(total) / Double(items.count))
            }
            return boxedInt(Int32(truncatingIfNeeded: total))
        case "summingLong", "averagingLong":
            let function = collector.args.first ?? 0
            var total: Int64 = 0
            for item in items {
                let mapped = streamApply(function, item)
                total = total &+ longOf(mapped)
            }
            if collector.kind == "averagingLong" {
                return boxedDouble(items.isEmpty ? 0 : Double(total) / Double(items.count))
            }
            return boxedLong(total)
        case "summingDouble", "averagingDouble":
            let function = collector.args.first ?? 0
            var total = 0.0
            for item in items {
                let mapped = streamApply(function, item)
                total += doubleOf(mapped)
            }
            if collector.kind == "averagingDouble" {
                return boxedDouble(items.isEmpty ? 0 : total / Double(items.count))
            }
            return boxedDouble(total)
        case "mapping":
            let function = collector.args.first ?? 0
            let downstream = collector.args.count > 1 ? collector.args[1] : 0
            return streamCollect(items.map { streamApply(function, $0) }, downstream)
        case "groupingBy":
            let classifier = collector.args.first ?? 0
            let downstream = collector.args.count > 1 ? collector.args[1] : 0
            let result = NativeMap()
            var groups: [String: [UInt32]] = [:]
            var order: [String] = []
            for item in items {
                let keyHandle = streamApply(classifier, item)
                let key = stringValue(of: keyHandle)
                if groups[key] == nil { order.append(key) }
                groups[key, default: []].append(item)
            }
            for key in order {
                let grouped = streamCollect(groups[key] ?? [], downstream)
                result.entries[key] = grouped
            }
            return allocateForeign("java.util.LinkedHashMap", result)
        case "toMap":
            let keyFunction = collector.args.count > 0 ? collector.args[0] : 0
            let valueFunction = collector.args.count > 1 ? collector.args[1] : 0
            let mergeFunction = collector.args.count > 2 ? collector.args[2] : 0
            let map = NativeMap()
            for item in items {
                let keyHandle = streamApply(keyFunction, item)
                let key = mapKey(keyHandle)
                let value = streamApply(valueFunction, item)
                if let existing = map.entries[key], mergeFunction != 0,
                   let outcome = try? callLambda(mergeFunction, [.object(existing), .object(value)]),
                   case .object(let merged) = outcome {
                    map.entries[key] = merged
                } else {
                    map.entries[key] = value
                }
                if string(at: keyHandle) == nil { map.keyHandles[key] = keyHandle }
            }
            return allocateForeign("java.util.HashMap", map)
        default:
            return listHandle(items)
        }
    }

    // MARK: - Installer

    func installStreamStandIns() {
        installJavaStreamStandIns()
        installJavaPrimitiveStreamStandIns()
        installJavaCollectorsStandIns()
    }

    private func installJavaStreamStandIns() {
        for owner in [
            "java.util.Collection", "java.util.List", "java.util.Set", "java.util.ArrayList",
            "java.util.LinkedList", "java.util.HashSet", "java.util.LinkedHashSet", "java.util.TreeSet",
            "java.util.Queue", "java.util.Deque", "java.util.ArrayDeque",
        ] {
            register("\(owner).stream()Ljava/util/stream/Stream;") { vm, args in
                let items = try vm.list(args, 0, "\(owner).stream").items
                return .object(vm.streamHandle(items))
            }
            register("\(owner).parallelStream()Ljava/util/stream/Stream;") { vm, args in
                let items = try vm.list(args, 0, "\(owner).parallelStream").items
                return .object(vm.streamHandle(items))
            }
        }

        let stream = "java.util.stream.Stream"
        register("\(stream).empty()\(stream);") { vm, _ in
            .object(vm.streamHandle([]))
        }
        register("\(stream).of(Ljava/lang/Object;)\(stream);") { vm, args in
            .object(vm.streamHandle([vm.handle(args, 0)]))
        }
        register("\(stream).ofNullable(Ljava/lang/Object;)\(stream);") { vm, args in
            let value = vm.handle(args, 0)
            return .object(vm.streamHandle(value == 0 ? [] : [value]))
        }
        register("\(stream).of([Ljava/lang/Object;)\(stream);") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { items = array.words }
            return .object(vm.streamHandle(items))
        }
        register("\(stream).concat(\(stream)\(stream))\(stream);") { vm, args in
            .object(vm.streamHandle(vm.streamItems(vm.handle(args, 0)) + vm.streamItems(vm.handle(args, 1))))
        }
        register("\(stream).builder()Ljava/util/stream/Stream$Builder;") { vm, _ in
            .object(vm.allocateForeign("java.util.stream.Stream$Builder", NativeStream([])))
        }
        register("java.util.stream.Stream$Builder.add(Ljava/lang/Object;)Ljava/util/stream/Stream$Builder;") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeStream.self)?.items.append(vm.handle(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("java.util.stream.Stream$Builder.build()\(stream);") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeStream.self)?.items ?? []
            return .object(vm.streamHandle(items))
        }
        register("\(stream).filter(Ljava/util/function/Predicate;)\(stream);") { vm, args in
            let items = vm.streamItems(vm.handle(args, 0)).filter { vm.streamTest(vm.handle(args, 1), $0) }
            return .object(vm.streamHandle(items))
        }
        register("\(stream).map(Ljava/util/function/Function;)\(stream);") { vm, args in
            let items = vm.streamItems(vm.handle(args, 0)).map { vm.streamApply(vm.handle(args, 1), $0) }
            return .object(vm.streamHandle(items))
        }
        register("\(stream).mapToInt(Ljava/util/function/ToIntFunction;)Ljava/util/stream/IntStream;") { vm, args in
            let values = vm.streamItems(vm.handle(args, 0)).map {
                vm.streamToInt(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign("java.util.stream.IntStream", NativeIntStream(values)))
        }
        register("\(stream).mapToLong(Ljava/util/function/ToLongFunction;)Ljava/util/stream/LongStream;") { vm, args in
            let values = vm.streamItems(vm.handle(args, 0)).map {
                vm.streamToLong(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign("java.util.stream.LongStream", NativeLongStream(values)))
        }
        register("\(stream).mapToDouble(Ljava/util/function/ToDoubleFunction;)Ljava/util/stream/DoubleStream;") { vm, args in
            let values = vm.streamItems(vm.handle(args, 0)).map {
                vm.streamToDouble(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign("java.util.stream.DoubleStream", NativeDoubleStream(values)))
        }
        register("\(stream).flatMap(Ljava/util/function/Function;)\(stream);") { vm, args in
            var result: [UInt32] = []
            for item in vm.streamItems(vm.handle(args, 0)) {
                let mapped = vm.streamApply(vm.handle(args, 1), item)
                result.append(contentsOf: vm.streamItems(mapped))
            }
            return .object(vm.streamHandle(result))
        }
        register("\(stream).distinct()\(stream);") { vm, args in
            var result: [UInt32] = []
            for item in vm.streamItems(vm.handle(args, 0)) where
                !result.contains(where: { vm.javaObjectsEqual($0, item) }) {
                result.append(item)
            }
            return .object(vm.streamHandle(result))
        }
        register("\(stream).sorted()\(stream);") { vm, args in
            let items = vm.streamItems(vm.handle(args, 0)).sorted { vm.javaDefaultCompare($0, $1) < 0 }
            return .object(vm.streamHandle(items))
        }
        register("\(stream).sorted(Ljava/util/Comparator;)\(stream);") { vm, args in
            let comparator = vm.handle(args, 1)
            let items = vm.streamItems(vm.handle(args, 0)).sorted {
                vm.javaCompareHandles($0, $1, comparator: comparator) < 0
            }
            return .object(vm.streamHandle(items))
        }
        register("\(stream).limit(J)\(stream);") { vm, args in
            let count = max(Int(vm.long(args, 1)), 0)
            return .object(vm.streamHandle(Array(vm.streamItems(vm.handle(args, 0)).prefix(count))))
        }
        register("\(stream).skip(J)\(stream);") { vm, args in
            let count = max(Int(vm.long(args, 1)), 0)
            return .object(vm.streamHandle(Array(vm.streamItems(vm.handle(args, 0)).dropFirst(count))))
        }
        register("\(stream).peek(Ljava/util/function/Consumer;)\(stream);") { vm, args in
            let items = vm.streamItems(vm.handle(args, 0))
            for item in items { vm.streamConsume(vm.handle(args, 1), item) }
            return .object(vm.streamHandle(items))
        }
        register("\(stream).forEach(Ljava/util/function/Consumer;)V") { vm, args in
            for item in vm.streamItems(vm.handle(args, 0)) { vm.streamConsume(vm.handle(args, 1), item) }
            return .void
        }
        register("\(stream).forEachOrdered(Ljava/util/function/Consumer;)V") { vm, args in
            for item in vm.streamItems(vm.handle(args, 0)) { vm.streamConsume(vm.handle(args, 1), item) }
            return .void
        }
        register("\(stream).count()J") { vm, args in
            .long(Int64(vm.streamItems(vm.handle(args, 0)).count))
        }
        register("\(stream).toArray()[Ljava/lang/Object;") { vm, args in
            let words = vm.streamItems(vm.handle(args, 0))
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: words))))
        }
        register("\(stream).toArray(Ljava/util/function/IntFunction;)[Ljava/lang/Object;") { vm, args in
            let words = vm.streamItems(vm.handle(args, 0))
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: words))))
        }
        register("\(stream).toList()Ljava/util/List;") { vm, args in
            .object(vm.listHandle(vm.streamItems(vm.handle(args, 0))))
        }
        for method in ["anyMatch", "allMatch", "noneMatch"] {
            register("\(stream).\(method)(Ljava/util/function/Predicate;)Z") { vm, args in
                let items = vm.streamItems(vm.handle(args, 0))
                let predicate = vm.handle(args, 1)
                let result: Bool
                switch method {
                case "anyMatch": result = items.contains { vm.streamTest(predicate, $0) }
                case "allMatch": result = items.allSatisfy { vm.streamTest(predicate, $0) }
                default: result = !items.contains { vm.streamTest(predicate, $0) }
                }
                return .int(result ? 1 : 0)
            }
        }
        for method in ["findFirst", "findAny"] {
            register("\(stream).\(method)()Ljava/util/Optional;") { vm, args in
                let items = vm.streamItems(vm.handle(args, 0))
                let value = items.first ?? 0
                return .object(vm.allocateForeign(
                    "java.util.Optional",
                    NativeOptional(value: value, present: !items.isEmpty)
                ))
            }
        }
        for method in ["min", "max"] {
            register("\(stream).\(method)(Ljava/util/Comparator;)Ljava/util/Optional;") { vm, args in
                let items = vm.streamItems(vm.handle(args, 0))
                let comparator = vm.handle(args, 1)
                guard !items.isEmpty else {
                    return .object(vm.allocateForeign(
                        "java.util.Optional",
                        NativeOptional(value: 0, present: false)
                    ))
                }
                let best = items.reduce(items[0]) { current, next in
                    let order = vm.javaCompareHandles(next, current, comparator: comparator)
                    if method == "max" { return order > 0 ? next : current }
                    return order < 0 ? next : current
                }
                return .object(vm.allocateForeign(
                    "java.util.Optional",
                    NativeOptional(value: best, present: true)
                ))
            }
        }
        register("\(stream).reduce(Ljava/util/function/BinaryOperator;)Ljava/util/Optional;") { vm, args in
            let items = vm.streamItems(vm.handle(args, 0))
            guard var accumulator = items.first else {
                return .object(vm.allocateForeign(
                    "java.util.Optional",
                    NativeOptional(value: 0, present: false)
                ))
            }
            let operation = vm.handle(args, 1)
            for item in items.dropFirst() {
                if let outcome = try? vm.callLambda(operation, [.object(accumulator), .object(item)]),
                   case .object(let result) = outcome {
                    accumulator = result
                }
            }
            return .object(vm.allocateForeign(
                "java.util.Optional",
                NativeOptional(value: accumulator, present: true)
            ))
        }
        register("\(stream).reduce(Ljava/lang/Object;Ljava/util/function/BinaryOperator;)Ljava/lang/Object;") { vm, args in
            var accumulator = vm.handle(args, 1)
            let operation = vm.handle(args, 2)
            for item in vm.streamItems(vm.handle(args, 0)) {
                if let outcome = try? vm.callLambda(operation, [.object(accumulator), .object(item)]),
                   case .object(let result) = outcome {
                    accumulator = result
                }
            }
            return .object(accumulator)
        }
        register("\(stream).collect(Ljava/util/stream/Collector;)Ljava/lang/Object;") { vm, args in
            .object(vm.streamCollect(vm.streamItems(vm.handle(args, 0)), vm.handle(args, 1)))
        }
        register("\(stream).collect(Ljava/util/function/Supplier;Ljava/util/function/BiConsumer;Ljava/util/function/BiConsumer;)Ljava/lang/Object;") { vm, args in
            guard let outcome = try? vm.callLambda(vm.handle(args, 1), []),
                  case .object(let container) = outcome else { return .object(0) }
            for item in vm.streamItems(vm.handle(args, 0)) {
                vm.streamBiConsume(vm.handle(args, 2), container, item)
            }
            return .object(container)
        }
        register("\(stream).iterator()Ljava/util/Iterator;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.Iterator",
                NativeIterator(vm.streamItems(vm.handle(args, 0)))
            ))
        }

        // String streams
        register("java.lang.String.chars()Ljava/util/stream/IntStream;") { vm, args in
            let values = vm.broadUTF16(vm.handle(args, 0)).map { Int32($0) }
            return .object(vm.allocateForeign("java.util.stream.IntStream", NativeIntStream(values)))
        }
        register("java.lang.String.codePoints()Ljava/util/stream/IntStream;") { vm, args in
            let units = vm.broadUTF16(vm.handle(args, 0))
            var values: [Int32] = []
            var index = 0
            while index < units.count {
                let value = vm.javaCodePointAt(units, index)
                values.append(value)
                index += Int(vm.javaCharCount(units, index))
            }
            return .object(vm.allocateForeign("java.util.stream.IntStream", NativeIntStream(values)))
        }
        register("java.lang.String.lines()Ljava/util/stream/Stream;") { vm, args in
            let lines = vm.text(args, 0).split(separator: "\n", omittingEmptySubsequences: false).map {
                vm.stringHandle(String($0))
            }
            return .object(vm.streamHandle(lines))
        }

        // Arrays streams
        register("java.util.Arrays.stream([Ljava/lang/Object;)Ljava/util/stream/Stream;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { items = array.words }
            return .object(vm.streamHandle(items))
        }
        register("java.util.Arrays.stream([Ljava/lang/String;)Ljava/util/stream/Stream;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { items = array.words }
            return .object(vm.streamHandle(items))
        }
        register("java.util.Arrays.stream([I)Ljava/util/stream/IntStream;") { vm, args in
            var values: [Int32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                values = (0..<array.count).map { Int32(bitPattern: array.words[$0]) }
            }
            return .object(vm.allocateForeign("java.util.stream.IntStream", NativeIntStream(values)))
        }
        register("java.util.Arrays.stream([J)Ljava/util/stream/LongStream;") { vm, args in
            var values: [Int64] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                let per = array.wordsPerElement
                values = (0..<array.count).map { index in
                    let position = index * per
                    let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                    return Int64(bitPattern: bits)
                }
            }
            return .object(vm.allocateForeign("java.util.stream.LongStream", NativeLongStream(values)))
        }
        register("java.util.Arrays.stream([D)Ljava/util/stream/DoubleStream;") { vm, args in
            var values: [Double] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                let per = array.wordsPerElement
                values = (0..<array.count).map { index in
                    let position = index * per
                    let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                    return Double(bitPattern: bits)
                }
            }
            return .object(vm.allocateForeign("java.util.stream.DoubleStream", NativeDoubleStream(values)))
        }
    }

    private func installJavaPrimitiveStreamStandIns() {
        let intStream = "java.util.stream.IntStream"
        register("\(intStream).empty()\(intStream);") { vm, _ in
            .object(vm.allocateForeign(intStream, NativeIntStream([])))
        }
        register("\(intStream).of(I)\(intStream);") { vm, args in
            .object(vm.allocateForeign(intStream, NativeIntStream([vm.int(args, 0)])))
        }
        register("\(intStream).of([I)\(intStream);") { vm, args in
            var values: [Int32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                values = (0..<array.count).map { Int32(bitPattern: array.words[$0]) }
            }
            return .object(vm.allocateForeign(intStream, NativeIntStream(values)))
        }
        register("\(intStream).range(II)\(intStream);") { vm, args in
            let start = vm.int(args, 0), end = vm.int(args, 1)
            let values = start < end ? Array(start..<end) : []
            return .object(vm.allocateForeign(intStream, NativeIntStream(values)))
        }
        register("\(intStream).rangeClosed(II)\(intStream);") { vm, args in
            let start = vm.int(args, 0), end = vm.int(args, 1)
            let values = start <= end ? Array(start...end) : []
            return .object(vm.allocateForeign(intStream, NativeIntStream(values)))
        }
        register("\(intStream).concat(\(intStream)\(intStream))\(intStream);") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            let right = vm.payload(at: vm.handle(args, 1), as: NativeIntStream.self)?.values ?? []
            return .object(vm.allocateForeign(intStream, NativeIntStream(left + right)))
        }
        register("\(intStream).map(Ljava/util/function/IntUnaryOperator;)\(intStream);") { vm, args in
            let values = (vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []).map {
                vm.streamIntApply(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign(intStream, NativeIntStream(values)))
        }
        register("\(intStream).filter(Ljava/util/function/IntPredicate;)\(intStream);") { vm, args in
            let values = (vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []).filter {
                vm.streamIntTest(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign(intStream, NativeIntStream(values)))
        }
        register("\(intStream).toArray()[I") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            let words = values.map { UInt32(bitPattern: $0) }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[I", words: words))))
        }
        register("\(intStream).boxed()Ljava/util/stream/Stream;") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            return .object(vm.streamHandle(values.map { vm.boxedInt($0) }))
        }
        register("\(intStream).sum()I") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            return .int(values.reduce(0) { $0 &+ $1 })
        }
        register("\(intStream).count()J") { vm, args in
            .long(Int64(vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values.count ?? 0))
        }
        register("\(intStream).forEach(Ljava/util/function/IntConsumer;)V") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            for value in values {
                if let outcome = try? vm.call(method: "accept", descriptor: "(I)V", on: vm.handle(args, 1), arguments: [.int(value)]) {
                    _ = outcome
                } else {
                    _ = try? vm.callLambda(vm.handle(args, 1), [.object(vm.boxedInt(value))])
                }
            }
            return .void
        }
        register("\(intStream).limit(J)\(intStream);") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            let count = max(Int(vm.long(args, 1)), 0)
            return .object(vm.allocateForeign(intStream, NativeIntStream(Array(values.prefix(count)))))
        }
        register("\(intStream).skip(J)\(intStream);") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            let count = max(Int(vm.long(args, 1)), 0)
            return .object(vm.allocateForeign(intStream, NativeIntStream(Array(values.dropFirst(count)))))
        }
        register("\(intStream).mapToObj(Ljava/util/function/IntFunction;)Ljava/util/stream/Stream;") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            let mapped = values.map { value -> UInt32 in
                let function = vm.handle(args, 1)
                if let outcome = try? vm.call(method: "apply", descriptor: "(I)Ljava/lang/Object;", on: function, arguments: [.int(value)]),
                   case .object(let result) = outcome.value {
                    return result
                }
                if let outcome = try? vm.callLambda(function, [.object(vm.boxedInt(value))]) {
                    return vm.runtimeHandle(outcome)
                }
                return 0
            }
            return .object(vm.streamHandle(mapped))
        }
        for method in ["anyMatch", "allMatch", "noneMatch"] {
            register("\(intStream).\(method)(Ljava/util/function/IntPredicate;)Z") { vm, args in
                let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
                let predicate = vm.handle(args, 1)
                let result: Bool
                switch method {
                case "anyMatch": result = values.contains { vm.streamIntTest(predicate, $0) }
                case "allMatch": result = values.allSatisfy { vm.streamIntTest(predicate, $0) }
                default: result = !values.contains { vm.streamIntTest(predicate, $0) }
                }
                return .int(result ? 1 : 0)
            }
        }
        for method in ["findFirst", "findAny", "min", "max"] {
            register("\(intStream).\(method)()Ljava/util/OptionalInt;") { vm, args in
                let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
                let chosen: Int32?
                switch method {
                case "min": chosen = values.min()
                case "max": chosen = values.max()
                default: chosen = values.first
                }
                if let chosen {
                    return .object(vm.allocateForeign("java.util.OptionalInt", NativeBox(UInt32(bitPattern: chosen))))
                }
                return .object(vm.allocateForeign("java.util.OptionalInt", NSNull()))
            }
        }
        register("\(intStream).average()Ljava/util/OptionalDouble;") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeIntStream.self)?.values ?? []
            guard !values.isEmpty else {
                return .object(vm.allocateForeign("java.util.OptionalDouble", NSNull()))
            }
            let average = Double(values.reduce(0) { $0 + Int64($1) }) / Double(values.count)
            return .object(vm.allocateForeign("java.util.OptionalDouble", NativeDoubleBox(average)))
        }
        register("java.util.OptionalDouble.isPresent()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeDoubleBox.self) != nil ? 1 : 0)
        }
        register("java.util.OptionalDouble.getAsDouble()D") { vm, args in
            .double(vm.payload(at: vm.handle(args, 0), as: NativeDoubleBox.self)?.value ?? 0)
        }
        register("java.util.OptionalDouble.orElse(D)D") { vm, args in
            .double(vm.payload(at: vm.handle(args, 0), as: NativeDoubleBox.self)?.value ?? vm.double(args, 1))
        }
        register("java.util.OptionalInt.orElse(I)I") { vm, args in
            guard let box = vm.payload(at: vm.handle(args, 0), as: NativeBox.self) else { return .int(vm.int(args, 1)) }
            return .int(Int32(bitPattern: box.bits))
        }

        let longStream = "java.util.stream.LongStream"
        register("\(longStream).of([J)\(longStream);") { vm, args in
            var values: [Int64] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                let per = array.wordsPerElement
                values = (0..<array.count).map { index in
                    let position = index * per
                    return Int64(bitPattern: UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32)
                }
            }
            return .object(vm.allocateForeign(longStream, NativeLongStream(values)))
        }
        register("\(longStream).range(JJ)\(longStream);") { vm, args in
            let start = vm.long(args, 0), end = vm.long(args, 2)
            var values: [Int64] = []
            if start < end {
                var current = start
                while current < end, values.count < 100_000 {
                    values.append(current)
                    current += 1
                }
            }
            return .object(vm.allocateForeign(longStream, NativeLongStream(values)))
        }
        register("\(longStream).map(Ljava/util/function/LongUnaryOperator;)\(longStream);") { vm, args in
            let values = (vm.payload(at: vm.handle(args, 0), as: NativeLongStream.self)?.values ?? []).map {
                vm.streamLongApply(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign(longStream, NativeLongStream(values)))
        }
        register("\(longStream).toArray()[J") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeLongStream.self)?.values ?? []
            var words: [UInt32] = []
            for value in values {
                let bits = UInt64(bitPattern: value)
                words.append(UInt32(bits & 0xFFFF_FFFF))
                words.append(UInt32(bits >> 32))
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[J", words: words))))
        }
        register("\(longStream).sum()J") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeLongStream.self)?.values ?? []
            return .long(values.reduce(0) { $0 &+ $1 })
        }
        register("\(longStream).count()J") { vm, args in
            .long(Int64(vm.payload(at: vm.handle(args, 0), as: NativeLongStream.self)?.values.count ?? 0))
        }
        register("\(longStream).boxed()Ljava/util/stream/Stream;") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeLongStream.self)?.values ?? []
            return .object(vm.streamHandle(values.map { vm.boxedLong($0) }))
        }

        let doubleStream = "java.util.stream.DoubleStream"
        register("\(doubleStream).of([D)\(doubleStream);") { vm, args in
            var values: [Double] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) {
                let per = array.wordsPerElement
                values = (0..<array.count).map { index in
                    let position = index * per
                    let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                    return Double(bitPattern: bits)
                }
            }
            return .object(vm.allocateForeign(doubleStream, NativeDoubleStream(values)))
        }
        register("\(doubleStream).map(Ljava/util/function/DoubleUnaryOperator;)\(doubleStream);") { vm, args in
            let values = (vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values ?? []).map {
                vm.streamDoubleApply(vm.handle(args, 1), $0)
            }
            return .object(vm.allocateForeign(doubleStream, NativeDoubleStream(values)))
        }
        register("\(doubleStream).filter(Ljava/util/function/DoublePredicate;)\(doubleStream);") { vm, args in
            let values = (vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values ?? []).filter { value in
                if let outcome = try? vm.call(method: "test", descriptor: "(D)Z", on: vm.handle(args, 1), arguments: [.double(value)]),
                   case .int(let result) = outcome.value {
                    return result != 0
                }
                return false
            }
            return .object(vm.allocateForeign(doubleStream, NativeDoubleStream(values)))
        }
        register("\(doubleStream).toArray()[D") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values ?? []
            var words: [UInt32] = []
            for value in values {
                let bits = value.bitPattern
                words.append(UInt32(bits & 0xFFFF_FFFF))
                words.append(UInt32(bits >> 32))
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[D", words: words))))
        }
        register("\(doubleStream).sum()D") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values ?? []
            return .double(values.reduce(0, +))
        }
        register("\(doubleStream).average()Ljava/util/OptionalDouble;") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values ?? []
            guard !values.isEmpty else {
                return .object(vm.allocateForeign("java.util.OptionalDouble", NSNull()))
            }
            return .object(vm.allocateForeign(
                "java.util.OptionalDouble",
                NativeDoubleBox(values.reduce(0, +) / Double(values.count))
            ))
        }
        register("\(doubleStream).count()J") { vm, args in
            .long(Int64(vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values.count ?? 0))
        }
        register("\(doubleStream).boxed()Ljava/util/stream/Stream;") { vm, args in
            let values = vm.payload(at: vm.handle(args, 0), as: NativeDoubleStream.self)?.values ?? []
            return .object(vm.streamHandle(values.map { vm.boxedDouble($0) }))
        }
    }

    private func installJavaCollectorsStandIns() {
        let owner = "java.util.stream.Collectors"
        for name in ["toList", "toUnmodifiableList"] {
            register("\(owner).\(name)()Ljava/util/stream/Collector;") { vm, _ in
                .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("toList")))
            }
        }
        for name in ["toSet", "toUnmodifiableSet"] {
            register("\(owner).\(name)()Ljava/util/stream/Collector;") { vm, _ in
                .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("toSet")))
            }
        }
        register("\(owner).toCollection(Ljava/util/function/Supplier;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("toCollection", [vm.handle(args, 0)])))
        }
        register("\(owner).toMap(Ljava/util/function/Function;Ljava/util/function/Function;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("toMap", [vm.handle(args, 0), vm.handle(args, 1)])))
        }
        register("\(owner).toMap(Ljava/util/function/Function;Ljava/util/function/Function;Ljava/util/function/BinaryOperator;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.stream.Collector",
                NativeCollector("toMap", [vm.handle(args, 0), vm.handle(args, 1), vm.handle(args, 2)])
            ))
        }
        register("\(owner).joining()Ljava/util/stream/Collector;") { vm, _ in
            .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("joining")))
        }
        register("\(owner).joining(Ljava/lang/CharSequence;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("joining", [vm.handle(args, 0)])))
        }
        register("\(owner).joining(Ljava/lang/CharSequence;Ljava/lang/CharSequence;Ljava/lang/CharSequence;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.stream.Collector",
                NativeCollector("joining", [vm.handle(args, 0), vm.handle(args, 1), vm.handle(args, 2)])
            ))
        }
        register("\(owner).counting()Ljava/util/stream/Collector;") { vm, _ in
            .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("counting")))
        }
        for (name, kind) in [
            ("summingInt", "summingInt"), ("summingLong", "summingLong"), ("summingDouble", "summingDouble"),
            ("averagingInt", "averagingInt"), ("averagingLong", "averagingLong"), ("averagingDouble", "averagingDouble"),
        ] {
            register("\(owner).\(name)(Ljava/util/function/Function;)Ljava/util/stream/Collector;") { vm, args in
                .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector(kind, [vm.handle(args, 0)])))
            }
        }
        register("\(owner).mapping(Ljava/util/function/Function;Ljava/util/stream/Collector;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.stream.Collector",
                NativeCollector("mapping", [vm.handle(args, 0), vm.handle(args, 1)])
            ))
        }
        register("\(owner).groupingBy(Ljava/util/function/Function;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign("java.util.stream.Collector", NativeCollector("groupingBy", [vm.handle(args, 0)])))
        }
        register("\(owner).groupingBy(Ljava/util/function/Function;Ljava/util/stream/Collector;)Ljava/util/stream/Collector;") { vm, args in
            .object(vm.allocateForeign(
                "java.util.stream.Collector",
                NativeCollector("groupingBy", [vm.handle(args, 0), vm.handle(args, 1)])
            ))
        }
    }
}
