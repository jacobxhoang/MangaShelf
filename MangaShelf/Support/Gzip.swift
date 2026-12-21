//
//  Gzip.swift
//  MangaShelf
//
//  A repository index comes as index.pb: gzip-compressed protobuf. This unwraps
//  the gzip container so the protobuf reader can see it.
//

import Foundation

enum GzipError: LocalizedError {
    case notGzip
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .notGzip:
            return "The index is not gzip data."
        case .malformed(let detail):
            return "The index is damaged (\(detail))."
        }
    }
}

enum Gzip {
    static func isGzip(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.startIndex + 1] == 0x8B
    }

    static func decompress(_ data: Data) throws -> Data {
        guard isGzip(data) else { throw GzipError.notGzip }

        let bytes = [UInt8](data)
        var position = 0
        var output = Data()
        var sawMember = false

        while position + 18 <= bytes.count {
            // Header
            guard bytes[position] == 0x1F, bytes[position + 1] == 0x8B else { break }
            guard bytes[position + 2] == 8 else {
                throw GzipError.malformed("unknown compression method")
            }

            let flags = bytes[position + 3]
            position += 10

            if flags & 0x04 != 0 { // FEXTRA
                guard position + 2 <= bytes.count else { throw GzipError.malformed("extra field") }
                let length = Int(bytes[position]) | (Int(bytes[position + 1]) << 8)
                position += 2 + length
            }

            if flags & 0x08 != 0 { // FNAME
                while position < bytes.count, bytes[position] != 0 { position += 1 }
                position += 1
            }

            if flags & 0x10 != 0 { // FCOMMENT
                while position < bytes.count, bytes[position] != 0 { position += 1 }
                position += 1
            }

            if flags & 0x02 != 0 { // FHCRC
                position += 2
            }

            guard position < bytes.count else { throw GzipError.malformed("truncated header") }

            // The deflate stream runs until the inflater has consumed a final block.
            let (inflated, consumed) = try Inflate.rawPrefix(Array(bytes[position...]))
            output.append(inflated)
            position += consumed

            // Trailer: CRC32 and the uncompressed size.
            guard position + 8 <= bytes.count else { break }
            position += 8
            sawMember = true
        }

        guard sawMember, !output.isEmpty else {
            throw GzipError.malformed("no content")
        }

        return output
    }
}
