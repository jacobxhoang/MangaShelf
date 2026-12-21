//
//  ProtobufReader.swift
//  MangaShelf
//
//  Just enough protobuf wire format to read a Mihon extension index (index.pb).
//

import Foundation

enum ProtobufError: LocalizedError {
    case malformed

    var errorDescription: String? {
        "The repository index is not readable protobuf."
    }
}

/// One field of a message: its number, and either an integer, a string, or the
/// bytes of a nested message.
struct ProtobufField {
    let number: Int
    let value: Value

    enum Value {
        case integer(UInt64)
        case bytes([UInt8])
        case fixed(UInt64)
    }

    var string: String? {
        guard case .bytes(let bytes) = value else { return nil }
        let text = String(decoding: bytes, as: UTF8.self)
        return text.isEmpty ? nil : text
    }

    var integer: Int? {
        guard case .integer(let value) = value else { return nil }
        return Int(value)
    }

    var fields: [ProtobufField] {
        guard case .bytes(let bytes) = value else { return [] }
        return (try? ProtobufReader.fields(in: bytes)) ?? []
    }
}

enum ProtobufReader {
    static func fields(in data: Data) throws -> [ProtobufField] {
        try fields(in: [UInt8](data))
    }

    static func fields(in bytes: [UInt8]) throws -> [ProtobufField] {
        var reader = Reader(bytes: bytes)
        var result: [ProtobufField] = []

        while !reader.isAtEnd {
            let key = try reader.varint()
            let number = Int(key >> 3)
            let wireType = Int(key & 0x7)

            switch wireType {
            case 0:
                result.append(ProtobufField(number: number, value: .integer(try reader.varint())))
            case 1:
                result.append(ProtobufField(number: number, value: .fixed(try reader.fixed64())))
            case 2:
                let length = Int(try reader.varint())
                result.append(ProtobufField(number: number, value: .bytes(try reader.bytes(count: length))))
            case 5:
                result.append(ProtobufField(number: number, value: .fixed(try reader.fixed32())))
            default:
                throw ProtobufError.malformed
            }
        }

        return result
    }

    struct Reader {
        private let bytes: [UInt8]
        private var position = 0

        init(bytes: [UInt8]) {
            self.bytes = bytes
        }

        var isAtEnd: Bool { position >= bytes.count }

        mutating func varint() throws -> UInt64 {
            var result: UInt64 = 0
            var shift: UInt64 = 0

            while position < bytes.count {
                let byte = bytes[position]
                position += 1
                result |= UInt64(byte & 0x7F) << shift

                if byte & 0x80 == 0 {
                    return result
                }

                shift += 7
                if shift > 63 { break }
            }

            throw ProtobufError.malformed
        }

        mutating func bytes(count: Int) throws -> [UInt8] {
            guard count >= 0, position + count <= bytes.count else {
                throw ProtobufError.malformed
            }
            let slice = Array(bytes[position..<(position + count)])
            position += count
            return slice
        }

        mutating func fixed32() throws -> UInt64 {
            let chunk = try bytes(count: 4)
            return chunk.enumerated().reduce(UInt64(0)) { result, pair in
                result | (UInt64(pair.element) << UInt64(pair.offset * 8))
            }
        }

        mutating func fixed64() throws -> UInt64 {
            let chunk = try bytes(count: 8)
            return chunk.enumerated().reduce(UInt64(0)) { result, pair in
                result | (UInt64(pair.element) << UInt64(pair.offset * 8))
            }
        }
    }
}
