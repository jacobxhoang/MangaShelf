//
//  StandInsRanges.swift
//  Yomu
//
//  Stand-ins for kotlin.ranges: an IntRange or IntProgression, and the
//  iterator a loop walks it with.
//

import Foundation

final class NativeRange {
    let first: Int32
    let last: Int32
    let step: Int32

    init(first: Int32, last: Int32, step: Int32 = 1) {
        self.first = first
        self.last = last
        self.step = step == 0 ? 1 : step
    }
}

final class NativeRangeIterator {
    var current: Int32
    let last: Int32
    let step: Int32

    init(first: Int32, last: Int32, step: Int32) {
        self.current = first
        self.last = last
        self.step = step == 0 ? 1 : step
    }

    var hasNext: Bool {
        step > 0 ? current <= last : current >= last
    }

    func next() -> Int32 {
        let value = current
        current = current &+ step
        return value
    }
}

/// The comparator a compareBy call makes: the selector it sorts by, and
/// which way round.
final class NativeSelectorComparator {
    let selector: UInt32
    let descending: Bool

    init(selector: UInt32, descending: Bool) {
        self.selector = selector
        self.descending = descending
    }
}

extension VirtualMachine {
    /// The part of a text before or after its separator, as kotlin.text cuts it.
    static func substring(_ text: String, separator: String, missing: String, last: Bool, after: Bool) -> String {
        guard !separator.isEmpty else { return missing }
        if after {
            if let range = last ? text.range(of: separator, options: .backwards) : text.range(of: separator) {
                return String(text[range.upperBound...])
            }
            return missing
        } else {
            if let range = last ? text.range(of: separator, options: .backwards) : text.range(of: separator) {
                return String(text[..<range.lowerBound])
            }
            return missing
        }
    }

    func compareWith(_ comparator: UInt32, _ left: UInt32, _ right: UInt32) throws -> Int32 {
        let outcome = try call(
            method: "compare",
            descriptor: "(Ljava/lang/Object;Ljava/lang/Object;)I",
            on: comparator,
            arguments: [.object(left), .object(right)]
        )
        if case .int(let result) = outcome.value { return result }
        return 0
    }

    func sorted(_ items: [UInt32], by areInIncreasingOrder: (UInt32, UInt32) throws -> Int32) rethrows -> [UInt32] {
        var result: [UInt32] = []
        for item in items {
            var low = 0
            var high = result.count
            while low < high {
                let middle = (low + high) / 2
                if try areInIncreasingOrder(result[middle], item) <= 0 {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            result.insert(item, at: low)
        }
        return result
    }

    func selectComparable(_ selector: UInt32, _ value: UInt32) throws -> UInt32 {
        let outcome = try call(
            method: "invoke",
            descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
            on: selector,
            arguments: [.object(value)]
        )
        return runtimeHandle(outcome.value)
    }

    /// Cuts a text at every place a pattern matches, as Regex.split does.
    func regexSplit(_ expression: NSRegularExpression, _ input: String, limit: Int) -> [String] {
        var pieces: [String] = []
        var cursor = input.startIndex
        while true {
            let searchRange = NSRange(cursor..., in: input)
            guard let match = expression.firstMatch(in: input, range: searchRange),
                  let range = Range(match.range, in: input)
            else { break }
            pieces.append(String(input[cursor..<range.lowerBound]))
            cursor = range.upperBound
            if limit > 0, pieces.count >= limit { break }
            if range.isEmpty && cursor == input.endIndex { break }
        }
        pieces.append(String(input[cursor...]))
        return pieces
    }

    func range(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeRange {        guard let value = payload(at: handle(arguments, index), as: NativeRange.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a range")
        }
        return value
    }

    func hexString(_ handle: UInt32) -> String {
        guard case .array(let array)? = object(at: handle) else { return "" }
        return array.words.map { String(format: "%02X", $0 & 0xFF) }.joined()
    }

    func hexBytes(_ text: String) -> UInt32 {
        var bytes: [UInt32] = []
        let chars = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var index = 0
        while index + 1 < chars.count {
            if let value = UInt8(String(chars[index...index + 1]), radix: 16) {
                bytes.append(UInt32(value))
            }
            index += 2
        }
        return allocate(.array(HeapArray(typeDescriptor: "[B", words: bytes)))
    }

    func installRangeStandIns() {
        register("kotlin.ranges.IntRange.<init>(II)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("IntRange.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRange(first: vm.int(args, 1), last: vm.int(args, 2))
            return .void
        }
        register("kotlin.ranges.CharRange.<init>(CC)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CharRange.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRange(first: vm.int(args, 1), last: vm.int(args, 2))
            return .void
        }
        register("kotlin.ranges.RangesKt.until(CC)Lkotlin/ranges/CharRange;") { vm, args in
            .object(vm.allocateForeign(
                "kotlin.ranges.CharRange",
                NativeRange(first: vm.int(args, 0), last: vm.int(args, 1) &- 1)
            ))
        }
        register("kotlin.ranges.RangesKt.rangeTo(CC)Lkotlin/ranges/CharRange;") { vm, args in
            .object(vm.allocateForeign(
                "kotlin.ranges.CharRange",
                NativeRange(first: vm.int(args, 0), last: vm.int(args, 1))
            ))
        }
        for owner in ["kotlin.ranges.CharRange", "kotlin.ranges.CharProgression"] {
            register("\(owner).getFirst()C") { vm, args in
                .int(try vm.range(args, 0, "\(owner).getFirst").first)
            }
            register("\(owner).getLast()C") { vm, args in
                .int(try vm.range(args, 0, "\(owner).getLast").last)
            }
            register("\(owner).isEmpty()Z") { vm, args in
                let range = try vm.range(args, 0, "\(owner).isEmpty")
                return .int(range.first > range.last ? 1 : 0)
            }
            register("\(owner).contains(C)Z") { vm, args in
                let range = try vm.range(args, 0, "\(owner).contains")
                let value = vm.int(args, 1)
                return .int(value >= range.first && value <= range.last ? 1 : 0)
            }
            register("\(owner).iterator()Lkotlin/collections/CharIterator;") { vm, args in
                let range = try vm.range(args, 0, "\(owner).iterator")
                let iterator = NativeRangeIterator(first: range.first, last: range.last, step: range.step)
                return .object(vm.allocateForeign("kotlin.ranges.CharProgressionIterator", iterator))
            }
        }
        for owner in ["kotlin.ranges.CharProgressionIterator", "kotlin.collections.CharIterator"] {
            register("\(owner).hasNext()Z") { vm, args in
                guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeRangeIterator.self) else {
                    return .int(0)
                }
                return .int(iterator.hasNext ? 1 : 0)
            }
            register("\(owner).nextChar()C") { vm, args in
                guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeRangeIterator.self) else {
                    return .int(0)
                }
                return .int(iterator.next())
            }
            register("\(owner).next()Ljava/lang/Object;") { vm, args in
                guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeRangeIterator.self) else {
                    return .object(0)
                }
                return .object(vm.boxedInt(iterator.next()))
            }
        }
        register("kotlin.ranges.IntProgression.<init>(III)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("IntProgression.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRange(first: vm.int(args, 1), last: vm.int(args, 2), step: vm.int(args, 3))
            return .void
        }
        register("kotlin.ranges.IntProgression.<init>(II)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("IntProgression.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRange(first: vm.int(args, 1), last: vm.int(args, 2))
            return .void
        }
        for owner in ["kotlin.ranges.IntRange", "kotlin.ranges.IntProgression", "kotlin.ranges.ClosedRange"] {
            register("\(owner).getFirst()I") { vm, args in
                .int(try vm.range(args, 0, "\(owner).getFirst").first)
            }
            register("\(owner).getLast()I") { vm, args in
                .int(try vm.range(args, 0, "\(owner).getLast").last)
            }
            register("\(owner).getStep()I") { vm, args in
                .int(try vm.range(args, 0, "\(owner).getStep").step)
            }
            register("\(owner).isEmpty()Z") { vm, args in
                let range = try vm.range(args, 0, "\(owner).isEmpty")
                let empty = range.step > 0 ? range.first > range.last : range.first < range.last
                return .int(empty ? 1 : 0)
            }
            register("\(owner).contains(I)Z") { vm, args in
                let range = try vm.range(args, 0, "\(owner).contains")
                let value = vm.int(args, 1)
                let inside = range.step > 0
                    ? (value >= range.first && value <= range.last)
                    : (value <= range.first && value >= range.last)
                return .int(inside ? 1 : 0)
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                let range = try vm.range(args, 0, "\(owner).toString")
                return .object(vm.stringHandle("\(range.first)..\(range.last) step \(range.step)"))
            }
            register("\(owner).iterator()Lkotlin/collections/IntIterator;") { vm, args in
                let range = try vm.range(args, 0, "\(owner).iterator")
                let iterator = NativeRangeIterator(first: range.first, last: range.last, step: range.step)
                return .object(vm.allocateForeign("kotlin.ranges.IntProgressionIterator", iterator))
            }
        }
        for owner in ["kotlin.ranges.IntProgressionIterator", "kotlin.collections.IntIterator"] {
            register("\(owner).hasNext()Z") { vm, args in
                guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeRangeIterator.self) else {
                    return .int(0)
                }
                return .int(iterator.hasNext ? 1 : 0)
            }
            register("\(owner).nextInt()I") { vm, args in
                guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeRangeIterator.self) else {
                    return .int(0)
                }
                return .int(iterator.next())
            }
            register("\(owner).next()Ljava/lang/Object;") { vm, args in
                guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeRangeIterator.self) else {
                    return .object(0)
                }
                return .object(vm.boxedInt(iterator.next()))
            }
            register("\(owner).remove()V") { _, _ in .void }
        }

        register("kotlin.ranges.RangesKt.until(II)Lkotlin/ranges/IntRange;") { vm, args in
            let start = vm.int(args, 0)
            let end = vm.int(args, 1)
            return .object(vm.allocateForeign("kotlin.ranges.IntRange", NativeRange(first: start, last: end &- 1)))
        }
        register("kotlin.ranges.RangesKt.downTo(II)Lkotlin/ranges/IntProgression;") { vm, args in
            .object(vm.allocateForeign(
                "kotlin.ranges.IntProgression",
                NativeRange(first: vm.int(args, 0), last: vm.int(args, 1), step: -1)
            ))
        }
        register("kotlin.ranges.RangesKt.rangeTo(II)Lkotlin/ranges/IntRange;") { vm, args in
            .object(vm.allocateForeign(
                "kotlin.ranges.IntRange",
                NativeRange(first: vm.int(args, 0), last: vm.int(args, 1))
            ))
        }
        register("kotlin.ranges.RangesKt.step(Lkotlin/ranges/IntProgression;I)Lkotlin/ranges/IntProgression;") { vm, args in
            guard let range = try? vm.range(args, 0, "RangesKt.step") else { return .object(0) }
            let step = vm.int(args, 1)
            let magnitude = abs(step)
            let signed = range.step < 0 ? -magnitude : magnitude
            return .object(vm.allocateForeign(
                "kotlin.ranges.IntProgression",
                NativeRange(first: range.first, last: range.last, step: signed)
            ))
        }
        register("kotlin.ranges.RangesKt.reversed(Lkotlin/ranges/IntProgression;)Lkotlin/ranges/IntProgression;") { vm, args in
            guard let range = try? vm.range(args, 0, "RangesKt.reversed") else { return .object(0) }
            let count = range.step > 0
                ? (range.last &- range.first) / range.step
                : (range.first &- range.last) / -range.step
            let lastValue = range.first &+ count * range.step
            return .object(vm.allocateForeign(
                "kotlin.ranges.IntProgression",
                NativeRange(first: lastValue, last: range.first, step: -range.step)
            ))
        }
        register("kotlin.ranges.RangesKt.first(Lkotlin/ranges/IntProgression;)I") { vm, args in
            .int(try vm.range(args, 0, "RangesKt.first").first)
        }
        register("kotlin.ranges.RangesKt.last(Lkotlin/ranges/IntProgression;)I") { vm, args in
            .int(try vm.range(args, 0, "RangesKt.last").last)
        }
        register("kotlin.ranges.RangesKt.random(Lkotlin/ranges/IntRange;Lkotlin/random/Random;)I") { vm, args in
            let range = try vm.range(args, 0, "RangesKt.random")
            guard range.first <= range.last else {
                throw InterpreterError.javaException("IllegalArgumentException: Cannot get random in empty range")
            }
            return .int(Int32.random(in: range.first...range.last))
        }
        register("kotlin.ranges.RangesKt.random(Lkotlin/ranges/CharRange;Lkotlin/random/Random;)C") { vm, args in
            let range = try vm.range(args, 0, "RangesKt.random")
            guard range.first <= range.last else {
                throw InterpreterError.javaException("IllegalArgumentException: Cannot get random in empty range")
            }
            return .int(Int32.random(in: range.first...range.last))
        }
        register("kotlin.ranges.RangesKt.random(Lkotlin/ranges/LongRange;Lkotlin/random/Random;)J") { vm, args in
            let range = try vm.range(args, 0, "RangesKt.random")
            guard range.first <= range.last else {
                throw InterpreterError.javaException("IllegalArgumentException: Cannot get random in empty range")
            }
            return .long(Int64.random(in: Int64(range.first)...Int64(range.last)))
        }
    }
}
