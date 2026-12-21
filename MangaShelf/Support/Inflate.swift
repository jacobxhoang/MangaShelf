//
//  Inflate.swift
//  MangaShelf
//
//  A raw DEFLATE decoder (RFC 1951), because an extension package is a ZIP and
//  the system frameworks will not inflate a raw stream without a zlib wrapper.
//  The algorithm was checked against the platform's own deflate output before
//  being written here.
//

import Foundation

enum InflateError: LocalizedError {
    case truncated
    case invalidData(String)

    var errorDescription: String? {
        switch self {
        case .truncated:
            return "The compressed data ended early."
        case .invalidData(let detail):
            return "The compressed data is damaged (\(detail))."
        }
    }
}

enum Inflate {
    /// One canonical Huffman code: how many codes of each length, the symbols in
    /// canonical order, and the longest code length.
    struct CanonicalCode {
        let count: [Int]
        let symbols: [Int]
        let maxBits: Int
    }

    struct HuffmanTable {
        let literal: CanonicalCode
        let distance: CanonicalCode
    }

    static func raw(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        return Data(try rawBytes(bytes))
    }

    /// Inflates one deflate stream and reports how many input bytes it used, which
    /// is what a gzip member needs in order to find its trailer.
    static func rawPrefix(_ bytes: [UInt8]) throws -> (data: Data, consumed: Int) {
        var reader = BitReader(bytes: bytes)
        var output: [UInt8] = []
        output.reserveCapacity(max(bytes.count * 3, 4096))

        var isFinal = false
        while !isFinal {
            isFinal = try reader.bits(1) == 1
            let type = try reader.bits(2)

            switch type {
            case 0:
                try copyStoredBlock(reader: &reader, output: &output)
            case 1:
                try copyHuffmanBlock(
                    reader: &reader,
                    output: &output,
                    table: HuffmanTable(literal: fixedLiteral, distance: fixedDistance)
                )
            case 2:
                let table = try readDynamicTable(reader: &reader)
                try copyHuffmanBlock(reader: &reader, output: &output, table: table)
            default:
                throw InflateError.invalidData("unknown block type")
            }
        }

        return (Data(output), reader.consumedBytes)
    }

    // MARK: - Blocks

    private static func rawBytes(_ bytes: [UInt8]) throws -> [UInt8] {
        var reader = BitReader(bytes: bytes)
        var output: [UInt8] = []
        output.reserveCapacity(max(bytes.count * 3, 4096))

        var isFinal = false
        while !isFinal {
            isFinal = try reader.bits(1) == 1
            let type = try reader.bits(2)

            switch type {
            case 0:
                try copyStoredBlock(reader: &reader, output: &output)
            case 1:
                try copyHuffmanBlock(
                    reader: &reader,
                    output: &output,
                    table: HuffmanTable(literal: fixedLiteral, distance: fixedDistance)
                )
            case 2:
                let table = try readDynamicTable(reader: &reader)
                try copyHuffmanBlock(reader: &reader, output: &output, table: table)
            default:
                throw InflateError.invalidData("unknown block type")
            }
        }

        return output
    }

    private static func copyStoredBlock(reader: inout BitReader, output: inout [UInt8]) throws {
        reader.alignToByte()

        let length = Int(try reader.byte()) | (Int(try reader.byte()) << 8)
        let complement = Int(try reader.byte()) | (Int(try reader.byte()) << 8)

        guard length == (~complement & 0xFFFF) else {
            throw InflateError.invalidData("stored block length mismatch")
        }

        for _ in 0..<length {
            output.append(try reader.byte())
        }
    }

    private static func copyHuffmanBlock(
        reader: inout BitReader,
        output: inout [UInt8],
        table: HuffmanTable
    ) throws {
        while true {
            let symbol = try decode(reader: &reader, code: table.literal)

            if symbol < 256 {
                output.append(UInt8(symbol))
                continue
            }

            if symbol == 256 {
                return
            }

            let lengthIndex = symbol - 257
            guard Tables.lengthBase.indices.contains(lengthIndex) else {
                throw InflateError.invalidData("bad length symbol")
            }

            let length = Tables.lengthBase[lengthIndex] + (try reader.bits(Tables.lengthExtra[lengthIndex]))

            let distanceSymbol = try decode(reader: &reader, code: table.distance)
            guard Tables.distanceBase.indices.contains(distanceSymbol) else {
                throw InflateError.invalidData("bad distance symbol")
            }

            let distance = Tables.distanceBase[distanceSymbol] + (try reader.bits(Tables.distanceExtra[distanceSymbol]))
            guard distance > 0, distance <= output.count else {
                throw InflateError.invalidData("distance before start of data")
            }

            var index = output.count - distance
            for _ in 0..<length {
                output.append(output[index])
                index += 1
            }
        }
    }

    // MARK: - Tables

    private static func canonical(_ lengths: [Int]) -> CanonicalCode {
        let maxBits = max(lengths.max() ?? 0, 1)
        var count = [Int](repeating: 0, count: maxBits + 1)

        for length in lengths where length > 0 {
            count[length] += 1
        }

        var offsets = [Int](repeating: 0, count: maxBits + 2)
        for length in 1...maxBits {
            offsets[length + 1] = offsets[length] + count[length]
        }

        var symbols = [Int](repeating: 0, count: lengths.count)
        for (symbol, length) in lengths.enumerated() where length > 0 {
            symbols[offsets[length]] = symbol
            offsets[length] += 1
        }

        return CanonicalCode(count: count, symbols: symbols, maxBits: maxBits)
    }

    private static let fixedLiteral: CanonicalCode = {
        var lengths = [Int](repeating: 8, count: 288)
        for symbol in 144..<256 { lengths[symbol] = 9 }
        for symbol in 256..<280 { lengths[symbol] = 7 }
        return canonical(lengths)
    }()

    private static let fixedDistance: CanonicalCode = canonical([Int](repeating: 5, count: 30))

    private static func decode(reader: inout BitReader, code: CanonicalCode) throws -> Int {
        var value = 0
        var first = 0
        var index = 0

        for length in 1...code.maxBits {
            value |= try reader.bits(1)

            let bucket = code.count[length]
            if value - first < bucket {
                return code.symbols[index + (value - first)]
            }

            index += bucket
            first = (first + bucket) << 1
            value <<= 1
        }

        throw InflateError.invalidData("invalid Huffman code")
    }

    private static func readDynamicTable(reader: inout BitReader) throws -> HuffmanTable {
        let literalCount = try reader.bits(5) + 257
        let distanceCount = try reader.bits(5) + 1
        let codeLengthCount = try reader.bits(4) + 4

        var codeLengths = [Int](repeating: 0, count: 19)
        for index in 0..<codeLengthCount {
            codeLengths[Tables.codeLengthOrder[index]] = try reader.bits(3)
        }

        let codeLengthCode = canonical(codeLengths)
        var lengths: [Int] = []
        lengths.reserveCapacity(literalCount + distanceCount)

        while lengths.count < literalCount + distanceCount {
            let symbol = try decode(reader: &reader, code: codeLengthCode)

            switch symbol {
            case 0..<16:
                lengths.append(symbol)
            case 16:
                guard let previous = lengths.last else {
                    throw InflateError.invalidData("repeat with no previous length")
                }
                for _ in 0..<(3 + (try reader.bits(2))) { lengths.append(previous) }
            case 17:
                for _ in 0..<(3 + (try reader.bits(3))) { lengths.append(0) }
            case 18:
                for _ in 0..<(11 + (try reader.bits(7))) { lengths.append(0) }
            default:
                throw InflateError.invalidData("bad code length symbol")
            }
        }

        return HuffmanTable(
            literal: canonical(Array(lengths[0..<literalCount])),
            distance: canonical(Array(lengths[literalCount..<(literalCount + distanceCount)]))
        )
    }

    // MARK: - Bits

    private struct BitReader {
        private let bytes: [UInt8]
        private var position = 0
        private var buffer: UInt32 = 0
        private var bitCount = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        mutating func bits(_ count: Int) throws -> Int {
            guard count > 0 else { return 0 }

            while bitCount < count {
                guard position < bytes.count else { throw InflateError.truncated }
                buffer |= UInt32(bytes[position]) << UInt32(bitCount)
                position += 1
                bitCount += 8
            }

            let mask: UInt32 = count >= 32 ? .max : (UInt32(1) << UInt32(count)) - 1
            let value = Int(buffer & mask)
            buffer >>= UInt32(count)
            bitCount -= count
            return value
        }

        mutating func alignToByte() {
            let drop = bitCount % 8
            if drop > 0 {
                buffer >>= UInt32(drop)
                bitCount -= drop
            }
        }

        mutating func byte() throws -> UInt8 {
            if bitCount == 0 {
                guard position < bytes.count else { throw InflateError.truncated }
                let value = bytes[position]
                position += 1
                return value
            }
            return UInt8(try bits(8))
        }

        /// How far into the input the decoder has read, counting whole bytes it
        /// has not yet pulled apart in the bit buffer.
        var consumedBytes: Int {
            position - (bitCount / 8)
        }
    }

    private enum Tables {
        static let lengthBase = [
            3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59,
            67, 83, 99, 115, 131, 163, 195, 227, 258,
        ]
        static let lengthExtra = [
            0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3,
            4, 4, 4, 4, 5, 5, 5, 5, 0,
        ]
        static let distanceBase = [
            1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
            1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
        ]
        static let distanceExtra = [
            0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8,
            9, 9, 10, 10, 11, 11, 12, 12, 13, 13,
        ]
        static let codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    }
}
