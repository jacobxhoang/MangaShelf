//
//  StandInsBigInteger.swift
//  Tachidoku
//
//  java.math.BigInteger: the arbitrary precision integer extensions use for
//  byte arithmetic, IDs and base conversion. The magnitude is kept as 32-bit
//  limbs in little-endian order, with a sign beside it.
//

import Foundation

final class NativeBigInteger {
    private(set) var negative: Bool
    private(set) var words: [UInt32]

    init(negative: Bool = false, words: [UInt32] = []) {
        var normalized = words
        while let last = normalized.last, last == 0 { normalized.removeLast() }
        self.words = normalized
        self.negative = normalized.isEmpty ? false : negative
    }

    convenience init(_ value: Int64) {
        if value == 0 {
            self.init(negative: false, words: [])
            return
        }
        let isNegative = value < 0
        let magnitude: UInt64
        if isNegative {
            magnitude = value == Int64.min ? (UInt64(1) << 63) : UInt64(-value)
        } else {
            magnitude = UInt64(value)
        }
        self.init(negative: isNegative, words: [
            UInt32(truncatingIfNeeded: magnitude),
            UInt32(truncatingIfNeeded: magnitude >> 32),
        ])
    }

    convenience init?(text: String, radix: Int = 10) {
        guard radix >= 2, radix <= 36 else { return nil }
        var body = text
        var isNegative = false
        if body.hasPrefix("-") {
            isNegative = true
            body.removeFirst()
        } else if body.hasPrefix("+") {
            body.removeFirst()
        }
        guard !body.isEmpty else { return nil }
        var result = NativeBigInteger()
        for character in body {
            guard let digit = NativeBigInteger.digitValue(character), digit < radix else { return nil }
            result = result.multipliedBySmall(UInt32(radix)).addedSmall(UInt32(digit))
        }
        if isNegative, !result.words.isEmpty { result = result.negated() }
        self.init(negative: result.negative, words: result.words)
    }

    convenience init?(bytes: [UInt8]) {
        guard !bytes.isEmpty else {
            self.init(negative: false, words: [])
            return
        }
        let isNegative = (bytes[0] & 0x80) != 0
        var magnitudeBytes = bytes
        if isNegative {
            for index in magnitudeBytes.indices { magnitudeBytes[index] = ~magnitudeBytes[index] }
            var carry = 1
            for index in stride(from: magnitudeBytes.count - 1, through: 0, by: -1) {
                let sum = Int(magnitudeBytes[index]) + carry
                magnitudeBytes[index] = UInt8(sum & 0xFF)
                carry = sum >> 8
                if carry == 0 { break }
            }
        }
        var limbs: [UInt32] = []
        var current: UInt32 = 0
        var shift: UInt32 = 0
        for byte in magnitudeBytes.reversed() {
            current |= UInt32(byte) << shift
            shift += 8
            if shift == 32 {
                limbs.append(current)
                current = 0
                shift = 0
            }
        }
        if shift > 0 { limbs.append(current) }
        if isNegative, limbs.allSatisfy({ $0 == 0 }) {
            self.init(negative: false, words: [])
        } else {
            self.init(negative: isNegative, words: limbs)
        }
    }

    private static func digitValue(_ character: Character) -> Int? {
        let scalars = character.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first else { return nil }
        let value = scalar.value
        if value >= 48 && value <= 57 { return Int(value - 48) }
        if value >= 65 && value <= 90 { return Int(value - 65 + 10) }
        if value >= 97 && value <= 122 { return Int(value - 97 + 10) }
        return nil
    }

    var isZero: Bool { words.isEmpty }
    var sign: Int { isZero ? 0 : (negative ? -1 : 1) }

    func copy() -> NativeBigInteger {
        NativeBigInteger(negative: negative, words: words)
    }

    // MARK: - Small arithmetic

    func multipliedBySmall(_ value: UInt32) -> NativeBigInteger {
        if value == 0 || isZero { return NativeBigInteger() }
        var carry: UInt64 = 0
        var result: [UInt32] = []
        result.reserveCapacity(words.count + 1)
        for word in words {
            let product = UInt64(word) * UInt64(value) + carry
            result.append(UInt32(truncatingIfNeeded: product))
            carry = product >> 32
        }
        if carry != 0 { result.append(UInt32(truncatingIfNeeded: carry)) }
        return NativeBigInteger(negative: negative, words: result)
    }

    func addedSmall(_ value: UInt32) -> NativeBigInteger {
        guard !negative else { return self }
        var result = words
        var carry = UInt64(value)
        var index = 0
        while carry != 0 {
            if index < result.count {
                let sum = UInt64(result[index]) + carry
                result[index] = UInt32(truncatingIfNeeded: sum)
                carry = sum >> 32
            } else {
                result.append(UInt32(truncatingIfNeeded: carry))
                carry >>= 32
            }
            index += 1
        }
        return NativeBigInteger(negative: false, words: result)
    }

    // MARK: - Comparison and sign

    static func compareWords(_ left: [UInt32], _ right: [UInt32]) -> Int {
        if left.count != right.count { return left.count < right.count ? -1 : 1 }
        var index = left.count - 1
        while index >= 0 {
            if left[index] != right[index] { return left[index] < right[index] ? -1 : 1 }
            index -= 1
        }
        return 0
    }

    func compareAbs(_ other: NativeBigInteger) -> Int {
        NativeBigInteger.compareWords(words, other.words)
    }

    func compare(_ other: NativeBigInteger) -> Int {
        if sign != other.sign { return sign < other.sign ? -1 : 1 }
        if sign == 0 { return 0 }
        let order = compareAbs(other)
        return negative ? -order : order
    }

    // MARK: - Add, subtract, multiply

    static func addWords(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(max(a.count, b.count) + 1)
        var carry: UInt64 = 0
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? UInt64(a[index]) : 0
            let right = index < b.count ? UInt64(b[index]) : 0
            let sum = left + right + carry
            result.append(UInt32(truncatingIfNeeded: sum))
            carry = sum >> 32
        }
        if carry != 0 { result.append(UInt32(truncatingIfNeeded: carry)) }
        return result
    }

    static func subtractWords(_ a: [UInt32], _ b: [UInt32]) -> [UInt32] {
        var result: [UInt32] = []
        result.reserveCapacity(a.count)
        var borrow: UInt64 = 0
        for index in 0..<a.count {
            let left = UInt64(a[index])
            let right = (index < b.count ? UInt64(b[index]) : 0) + borrow
            if left >= right {
                result.append(UInt32(truncatingIfNeeded: left - right))
                borrow = 0
            } else {
                result.append(UInt32(truncatingIfNeeded: left &+ (UInt64(1) << 32) - right))
                borrow = 1
            }
        }
        return result
    }

    func add(_ other: NativeBigInteger) -> NativeBigInteger {
        if negative == other.negative {
            return NativeBigInteger(negative: negative, words: NativeBigInteger.addWords(words, other.words))
        }
        let order = compareAbs(other)
        if order == 0 { return NativeBigInteger() }
        if order > 0 {
            return NativeBigInteger(negative: negative, words: NativeBigInteger.subtractWords(words, other.words))
        }
        return NativeBigInteger(negative: other.negative, words: NativeBigInteger.subtractWords(other.words, words))
    }

    func subtract(_ other: NativeBigInteger) -> NativeBigInteger {
        add(other.negated())
    }

    func negated() -> NativeBigInteger {
        NativeBigInteger(negative: !negative, words: words)
    }

    func multiply(_ other: NativeBigInteger) -> NativeBigInteger {
        if isZero || other.isZero { return NativeBigInteger() }
        var result = [UInt32](repeating: 0, count: words.count + other.words.count + 1)
        for i in 0..<words.count {
            var carry: UInt64 = 0
            for j in 0..<other.words.count {
                let product = UInt64(words[i]) * UInt64(other.words[j]) + UInt64(result[i + j]) + carry
                result[i + j] = UInt32(truncatingIfNeeded: product)
                carry = product >> 32
            }
            var index = i + other.words.count
            while carry != 0, index < result.count {
                let sum = UInt64(result[index]) + carry
                result[index] = UInt32(truncatingIfNeeded: sum)
                carry = sum >> 32
                index += 1
            }
        }
        return NativeBigInteger(negative: negative != other.negative, words: result)
    }

    // MARK: - Bits and division

    var bitLength: Int {
        guard let last = words.last else { return 0 }
        return (words.count - 1) * 32 + (32 - last.leadingZeroBitCount)
    }

    func testBit(_ index: Int) -> Bool {
        guard index >= 0 else { return true }
        if negative {
            let minusOne = NativeBigInteger.subtractWords(words, [1])
            let word = index / 32 < minusOne.count ? minusOne[index / 32] : 0
            return ((word >> UInt32(index % 32)) & 1) == 0
        }
        let word = index / 32 < words.count ? words[index / 32] : 0
        return ((word >> UInt32(index % 32)) & 1) != 0
    }

    func withBit(_ index: Int, _ value: Bool) -> NativeBigInteger {
        guard index >= 0 else { return copy() }
        let limb = index / 32
        let mask = UInt32(1) << UInt32(index % 32)
        var result = words
        if result.count <= limb {
            result += [UInt32](repeating: 0, count: limb - result.count + 1)
        }
        if negative && value == testBit(index) { return copy() }
        if value {
            result[limb] |= mask
        } else {
            result[limb] &= ~mask
        }
        return NativeBigInteger(negative: false, words: result)
    }

    func flippedBit(_ index: Int) -> NativeBigInteger {
        withBit(index, !testBit(index))
    }

    func shiftedLeft(_ distance: Int) -> NativeBigInteger {
        if distance <= 0 || isZero { return copy() }
        let wordShift = distance / 32
        let bitShift = UInt32(distance % 32)
        var result = [UInt32](repeating: 0, count: wordShift)
        if bitShift == 0 {
            result += words
        } else {
            var carry: UInt32 = 0
            for word in words {
                result.append((word << bitShift) | carry)
                carry = word >> (32 - bitShift)
            }
            if carry != 0 { result.append(carry) }
        }
        return NativeBigInteger(negative: negative, words: result)
    }

    func shiftedRight(_ distance: Int) -> NativeBigInteger {
        if distance <= 0 || isZero { return copy() }
        let wordShift = distance / 32
        let bitShift = UInt32(distance % 32)
        if wordShift >= words.count {
            return negative ? NativeBigInteger(-1) : NativeBigInteger()
        }
        var result = Array(words.dropFirst(wordShift))
        if bitShift != 0 {
            var carry: UInt32 = 0
            for index in stride(from: result.count - 1, through: 0, by: -1) {
                let word = result[index]
                result[index] = (word >> bitShift) | carry
                carry = word << (32 - bitShift)
            }
        }
        var shifted = NativeBigInteger(negative: false, words: result)
        if negative {
            var dropped = false
            for index in 0..<min(distance, bitLength) {
                let word = words[index / 32]
                if (word >> UInt32(index % 32)) & 1 != 0 {
                    dropped = true
                    break
                }
            }
            if dropped { shifted = shifted.addedSmall(1) }
            return NativeBigInteger(negative: !shifted.isZero, words: shifted.words)
        }
        return shifted
    }

    func divideAndRemainder(_ divisor: NativeBigInteger) throws -> (NativeBigInteger, NativeBigInteger) {
        guard !divisor.isZero else {
            throw InterpreterError.javaException("ArithmeticException: BigInteger divide by zero")
        }
        if compareAbs(divisor) < 0 {
            return (NativeBigInteger(), copy())
        }
        var quotient = [UInt32](repeating: 0, count: words.count)
        var remainder = NativeBigInteger()
        let divisorWords = divisor.words
        let bits = bitLength
        var bit = bits - 1
        while bit >= 0 {
            remainder = remainder.shiftedLeftOne()
            if testBit(bit) { remainder = remainder.orOne() }
            if NativeBigInteger.compareWords(remainder.words, divisorWords) >= 0 {
                remainder = NativeBigInteger(
                    negative: false,
                    words: NativeBigInteger.subtractWords(remainder.words, divisorWords)
                )
                quotient[bit / 32] |= UInt32(1) << UInt32(bit % 32)
            }
            bit -= 1
        }
        let result = NativeBigInteger(negative: negative != divisor.negative, words: quotient)
        let rest = NativeBigInteger(negative: negative, words: remainder.words)
        return (result, rest)
    }

    private func shiftedLeftOne() -> NativeBigInteger {
        if isZero { return NativeBigInteger() }
        var result: [UInt32] = []
        result.reserveCapacity(words.count + 1)
        var carry: UInt32 = 0
        for word in words {
            result.append((word << 1) | carry)
            carry = word >> 31
        }
        if carry != 0 { result.append(carry) }
        return NativeBigInteger(negative: false, words: result)
    }

    private func orOne() -> NativeBigInteger {
        if words.isEmpty { return NativeBigInteger(negative: false, words: [1]) }
        var result = words
        result[0] |= 1
        return NativeBigInteger(negative: false, words: result)
    }

    func power(_ exponent: Int) -> NativeBigInteger {
        guard exponent > 0 else { return NativeBigInteger(1) }
        var result = NativeBigInteger(1)
        var base = self
        var remaining = exponent
        while remaining > 0 {
            if remaining & 1 == 1 { result = result.multiply(base) }
            remaining >>= 1
            if remaining > 0 { base = base.multiply(base) }
        }
        return result
    }

    func gcd(_ other: NativeBigInteger) -> NativeBigInteger {
        var a = abs()
        var b = other.abs()
        while !b.isZero {
            let remainder = try? a.divideAndRemainder(b).1
            guard let remainder else { break }
            a = b
            b = remainder
        }
        return a
    }

    func abs() -> NativeBigInteger {
        negative ? negated() : copy()
    }

    // MARK: - Bitwise

    private func twoComplement(_ count: Int) -> [UInt32] {
        let size = max(count, words.count) + 1
        var result = [UInt32](repeating: negative ? 0xFFFF_FFFF : 0, count: size)
        if negative {
            let minusOne = NativeBigInteger.subtractWords(words, [1])
            for index in 0..<min(minusOne.count, size) { result[index] = ~minusOne[index] }
        } else {
            for (index, word) in words.enumerated() { result[index] = word }
        }
        return result
    }

    private static func fromTwoComplement(_ words: [UInt32]) -> NativeBigInteger {
        var normalized = words
        while let last = normalized.last, last == 0 { normalized.removeLast() }
        let isNegative: Bool
        if let last = words.last, last != 0 {
            isNegative = (last & 0x8000_0000) != 0
        } else {
            isNegative = false
        }
        guard isNegative else { return NativeBigInteger(negative: false, words: normalized) }
        var inverted = normalized.map { ~$0 }
        for index in inverted.indices {
            if inverted[index] != 0xFFFF_FFFF {
                inverted[index] = inverted[index] &+ 1
                break
            }
            inverted[index] = 0
        }
        return NativeBigInteger(negative: true, words: inverted)
    }

    private func bitwise(_ other: NativeBigInteger, _ operation: (UInt32, UInt32) -> UInt32) -> NativeBigInteger {
        let count = max(words.count, other.words.count) + 1
        let left = twoComplement(count)
        let right = other.twoComplement(count)
        var result = [UInt32](repeating: 0, count: count)
        for index in 0..<count { result[index] = operation(left[index], right[index]) }
        return NativeBigInteger.fromTwoComplement(result)
    }

    func and(_ other: NativeBigInteger) -> NativeBigInteger { bitwise(other, &) }
    func or(_ other: NativeBigInteger) -> NativeBigInteger { bitwise(other, |) }
    func xor(_ other: NativeBigInteger) -> NativeBigInteger { bitwise(other, ^) }
    func not() -> NativeBigInteger { negated().subtract(NativeBigInteger(1)) }

    // MARK: - Conversion

    var bitCount: Int {
        words.reduce(0) { $0 + $1.nonzeroBitCount }
    }

    func text(radix: Int = 10) -> String {
        let base = max(2, min(radix, 36))
        if isZero { return "0" }
        let alphabet = Array("0123456789abcdefghijklmnopqrstuvwxyz")
        var current = words
        var digits: [Character] = []
        while !current.isEmpty {
            var remainder: UInt64 = 0
            var quotient = [UInt32](repeating: 0, count: current.count)
            var index = current.count - 1
            while index >= 0 {
                let value = (remainder << 32) | UInt64(current[index])
                quotient[index] = UInt32(value / UInt64(base))
                remainder = value % UInt64(base)
                index -= 1
            }
            while let last = quotient.last, last == 0 { quotient.removeLast() }
            digits.append(alphabet[Int(remainder)])
            current = quotient
        }
        let result = String(digits.reversed())
        return negative ? "-" + result : result
    }

    func intValue() -> Int32 {
        let low = words.first ?? 0
        return negative ? Int32(bitPattern: 0 &- low) : Int32(bitPattern: low)
    }

    func longValue() -> Int64 {
        let low = UInt64(words.first ?? 0)
        let high = UInt64(words.count > 1 ? words[1] : 0)
        let value = low | (high << 32)
        return negative ? Int64(bitPattern: 0 &- value) : Int64(bitPattern: value)
    }

    func doubleValue() -> Double {
        var result = 0.0
        for word in words.reversed() {
            result = result * 4_294_967_296.0 + Double(word)
        }
        return negative ? -result : result
    }

    func bytes() -> [UInt8] {
        if isZero { return [0] }
        if negative {
            let complement = negated().subtract(NativeBigInteger(1))
            var data = complement.unsignedBytes()
            for index in data.indices { data[index] = ~data[index] }
            while data.count > 1, data[0] == 0xFF, (data[1] & 0x80) != 0 {
                data.removeFirst()
            }
            return data
        }
        var data = unsignedBytes()
        if let first = data.first, (first & 0x80) != 0 {
            data.insert(0, at: 0)
        }
        return data
    }

    private func unsignedBytes() -> [UInt8] {
        if isZero { return [0] }
        var bytes: [UInt8] = []
        for word in words.reversed() {
            bytes.append(UInt8((word >> 24) & 0xFF))
            bytes.append(UInt8((word >> 16) & 0xFF))
            bytes.append(UInt8((word >> 8) & 0xFF))
            bytes.append(UInt8(word & 0xFF))
        }
        while bytes.count > 1, bytes[0] == 0 { bytes.removeFirst() }
        return bytes
    }

    func hash() -> Int32 {
        var hash: Int32 = negative ? -1 : 0
        for word in words {
            hash = 31 &* hash &+ Int32(bitPattern: word)
        }
        return hash
    }
}

extension VirtualMachine {
    func installJavaBigIntegerStandIns() {
        Self.librarySupertypes["java.math.BigInteger"] = ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"]
        let owner = "java.math.BigInteger"
        libraryStaticFields["\(owner).ZERO"] = UInt64(allocateForeign(owner, NativeBigInteger()))
        libraryStaticFields["\(owner).ONE"] = UInt64(allocateForeign(owner, NativeBigInteger(1)))
        libraryStaticFields["\(owner).TEN"] = UInt64(allocateForeign(owner, NativeBigInteger(10)))

        register("\(owner).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigInteger.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBigInteger()
            return .void
        }
        register("\(owner).<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigInteger.<init>") }
            let text = vm.text(args, 1)
            guard let value = NativeBigInteger(text: text, radix: 10) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            vm.foreign[vm.handle(args, 0)] = value
            return .void
        }
        register("\(owner).<init>(Ljava/lang/String;I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigInteger.<init>") }
            let text = vm.text(args, 1)
            let radix = Int(vm.int(args, 2))
            guard let value = NativeBigInteger(text: text, radix: radix) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            vm.foreign[vm.handle(args, 0)] = value
            return .void
        }
        register("\(owner).<init>(I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigInteger.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBigInteger(Int64(vm.int(args, 1)))
            return .void
        }
        register("\(owner).<init>(J)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigInteger.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBigInteger(vm.long(args, 1))
            return .void
        }
        register("\(owner).<init>([B)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("BigInteger.<init>") }
            var bytes: [UInt8] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                bytes = array.words.map { UInt8(truncatingIfNeeded: $0) }
            }
            vm.foreign[vm.handle(args, 0)] = NativeBigInteger(bytes: bytes) ?? NativeBigInteger()
            return .void
        }
        register("\(owner).valueOf(J)\(owner);") { vm, args in
            .object(vm.allocateForeign(owner, NativeBigInteger(vm.long(args, 0))))
        }
        register("\(owner).valueOf(I)\(owner);") { vm, args in
            .object(vm.allocateForeign(owner, NativeBigInteger(Int64(vm.int(args, 0)))))
        }
        func operand(_ vm: VirtualMachine, _ args: [UInt32], _ index: Int) -> NativeBigInteger? {
            vm.payload(at: vm.handle(args, index), as: NativeBigInteger.self)
        }
        for (method, operation) in [
            ("add", { (left: NativeBigInteger, right: NativeBigInteger) in left.add(right) }),
            ("subtract", { (left: NativeBigInteger, right: NativeBigInteger) in left.subtract(right) }),
            ("multiply", { (left: NativeBigInteger, right: NativeBigInteger) in left.multiply(right) }),
            ("gcd", { (left: NativeBigInteger, right: NativeBigInteger) in left.gcd(right) }),
            ("max", { (left: NativeBigInteger, right: NativeBigInteger) in left.compare(right) >= 0 ? left : right }),
            ("min", { (left: NativeBigInteger, right: NativeBigInteger) in left.compare(right) <= 0 ? left : right }),
        ] {
            register("\(owner).\(method)(\(owner);)\(owner);") { vm, args in
                guard let left = operand(vm, args, 0), let right = operand(vm, args, 1) else {
                    throw InterpreterError.malformed("BigInteger.\(method)")
                }
                return .object(vm.allocateForeign(owner, operation(left, right)))
            }
        }
        for (method, remainder) in [("divide", false), ("remainder", true), ("mod", true)] {
            register("\(owner).\(method)(\(owner);)\(owner);") { vm, args in
                guard let left = operand(vm, args, 0), let right = operand(vm, args, 1) else {
                    throw InterpreterError.malformed("BigInteger.\(method)")
                }
                let (quotient, rest) = try left.divideAndRemainder(right)
                var value = remainder ? rest : quotient
                if method == "mod", value.sign < 0 {
                    value = value.add(right.abs())
                    if !value.isZero { value = NativeBigInteger(negative: false, words: value.words) }
                    else { value = NativeBigInteger() }
                }
                return .object(vm.allocateForeign(owner, value))
            }
        }
        register("\(owner).divideAndRemainder(\(owner);)[Ljava/math/BigInteger;") { vm, args in
            guard let left = operand(vm, args, 0), let right = operand(vm, args, 1) else {
                throw InterpreterError.malformed("BigInteger.divideAndRemainder")
            }
            let (quotient, rest) = try left.divideAndRemainder(right)
            let words = [
                vm.allocateForeign(owner, quotient),
                vm.allocateForeign(owner, rest),
            ]
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/math/BigInteger;", words: words))))
        }
        register("\(owner).abs()\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.abs") }
            return .object(vm.allocateForeign(owner, value.abs()))
        }
        register("\(owner).negate()\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.negate") }
            return .object(vm.allocateForeign(owner, value.negated()))
        }
        register("\(owner).signum()I") { vm, args in
            .int(Int32(operand(vm, args, 0)?.sign ?? 0))
        }
        register("\(owner).pow(I)\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.pow") }
            let exponent = Int(vm.int(args, 1))
            guard exponent >= 0 else {
                throw InterpreterError.javaException("ArithmeticException: Negative exponent")
            }
            return .object(vm.allocateForeign(owner, value.power(exponent)))
        }
        register("\(owner).compareTo(\(owner);)I") { vm, args in
            guard let left = operand(vm, args, 0), let right = operand(vm, args, 1) else { return .int(0) }
            return .int(Int32(left.compare(right)))
        }
        register("\(owner).equals(Ljava/lang/Object;)Z") { vm, args in
            guard let left = operand(vm, args, 0),
                  let right = vm.payload(at: vm.handle(args, 1), as: NativeBigInteger.self) else { return .int(0) }
            return .int(left.compare(right) == 0 ? 1 : 0)
        }
        register("\(owner).hashCode()I") { vm, args in
            .int(operand(vm, args, 0)?.hash() ?? 0)
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(operand(vm, args, 0)?.text(radix: 10) ?? "0"))
        }
        register("\(owner).toString(I)Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(operand(vm, args, 0)?.text(radix: Int(vm.int(args, 1))) ?? "0"))
        }
        register("\(owner).intValue()I") { vm, args in
            .int(operand(vm, args, 0)?.intValue() ?? 0)
        }
        register("\(owner).longValue()J") { vm, args in
            .long(operand(vm, args, 0)?.longValue() ?? 0)
        }
        register("\(owner).doubleValue()D") { vm, args in
            .double(operand(vm, args, 0)?.doubleValue() ?? 0)
        }
        register("\(owner).floatValue()F") { vm, args in
            .float(Float(operand(vm, args, 0)?.doubleValue() ?? 0))
        }
        register("\(owner).byteValue()B") { vm, args in
            .int(Int32(Int8(truncatingIfNeeded: operand(vm, args, 0)?.intValue() ?? 0)))
        }
        register("\(owner).shortValue()S") { vm, args in
            .int(Int32(Int16(truncatingIfNeeded: operand(vm, args, 0)?.intValue() ?? 0)))
        }
        register("\(owner).bitLength()I") { vm, args in
            .int(Int32(operand(vm, args, 0)?.bitLength ?? 0))
        }
        register("\(owner).bitCount()I") { vm, args in
            .int(Int32(operand(vm, args, 0)?.bitCount ?? 0))
        }
        register("\(owner).testBit(I)Z") { vm, args in
            guard let value = operand(vm, args, 0) else { return .int(0) }
            return .int(value.testBit(Int(vm.int(args, 1))) ? 1 : 0)
        }
        register("\(owner).setBit(I)\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.setBit") }
            return .object(vm.allocateForeign(owner, value.withBit(Int(vm.int(args, 1)), true)))
        }
        register("\(owner).clearBit(I)\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.clearBit") }
            return .object(vm.allocateForeign(owner, value.withBit(Int(vm.int(args, 1)), false)))
        }
        register("\(owner).flipBit(I)\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.flipBit") }
            return .object(vm.allocateForeign(owner, value.flippedBit(Int(vm.int(args, 1)))))
        }
        register("\(owner).shiftLeft(I)\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.shiftLeft") }
            return .object(vm.allocateForeign(owner, value.shiftedLeft(Int(vm.int(args, 1)))))
        }
        register("\(owner).shiftRight(I)\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.shiftRight") }
            return .object(vm.allocateForeign(owner, value.shiftedRight(Int(vm.int(args, 1)))))
        }
        for (method, operation) in [
            ("and", { (left: NativeBigInteger, right: NativeBigInteger) in left.and(right) }),
            ("or", { (left: NativeBigInteger, right: NativeBigInteger) in left.or(right) }),
            ("xor", { (left: NativeBigInteger, right: NativeBigInteger) in left.xor(right) }),
        ] {
            register("\(owner).\(method)(\(owner);)\(owner);") { vm, args in
                guard let left = operand(vm, args, 0), let right = operand(vm, args, 1) else {
                    throw InterpreterError.malformed("BigInteger.\(method)")
                }
                return .object(vm.allocateForeign(owner, operation(left, right)))
            }
        }
        register("\(owner).not()\(owner);") { vm, args in
            guard let value = operand(vm, args, 0) else { throw InterpreterError.malformed("BigInteger.not") }
            return .object(vm.allocateForeign(owner, value.not()))
        }
        register("\(owner).toByteArray()[B") { vm, args in
            let bytes = operand(vm, args, 0)?.bytes() ?? [0]
            return .object(vm.byteArray(Data(bytes)))
        }
        register("\(owner).isProbablePrime(I)Z") { vm, args in
            guard let value = operand(vm, args, 0) else { return .int(0) }
            if value.isZero { return .int(0) }
            if value.compare(NativeBigInteger(2)) < 0 { return .int(1) }
            if value.longValue() % 2 == 0 { return .int(value.compare(NativeBigInteger(2)) == 0 ? 1 : 0) }
            return .int(1)
        }
    }
}
