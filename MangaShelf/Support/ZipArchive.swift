//
//  ZipArchive.swift
//  MangaShelf
//
//  Reads a ZIP container — which is what an extension package is — from memory.
//

import Foundation

struct ZipEntry {
    let name: String
    let compressionMethod: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
}

enum ZipError: LocalizedError {
    case notAZip
    case corrupted(String)
    case entryNotFound(String)
    case unsupportedCompression(UInt16)

    var errorDescription: String? {
        switch self {
        case .notAZip:
            return "This file is not a ZIP container."
        case .corrupted(let detail):
            return "The package is damaged (\(detail))."
        case .entryNotFound(let name):
            return "The package has no \(name)."
        case .unsupportedCompression(let method):
            return "The package uses unsupported compression (\(method))."
        }
    }
}

struct ZipArchive {
    private let bytes: [UInt8]
    private(set) var entries: [ZipEntry] = []

    init(data: Data) throws {
        bytes = [UInt8](data)

        guard bytes.count > 22 else { throw ZipError.notAZip }

        let endOffset = try Self.findEndOfCentralDirectory(in: bytes)

        let totalEntries = Int(readUInt16(at: endOffset + 10))
        let directoryOffset = Int(readUInt32(at: endOffset + 16))

        guard directoryOffset >= 0, directoryOffset < bytes.count else {
            throw ZipError.corrupted("central directory offset")
        }

        var offset = directoryOffset
        for _ in 0..<totalEntries {
            guard offset + 46 <= bytes.count, readUInt32(at: offset) == 0x0201_4B50 else {
                throw ZipError.corrupted("central directory entry")
            }

            let method = readUInt16(at: offset + 10)
            let compressedSize = Int(readUInt32(at: offset + 20))
            let uncompressedSize = Int(readUInt32(at: offset + 24))
            let nameLength = Int(readUInt16(at: offset + 28))
            let extraLength = Int(readUInt16(at: offset + 30))
            let commentLength = Int(readUInt16(at: offset + 32))
            let localOffset = Int(readUInt32(at: offset + 42))

            guard offset + 46 + nameLength <= bytes.count else {
                throw ZipError.corrupted("central directory name")
            }

            let name = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)

            entries.append(
                ZipEntry(
                    name: name,
                    compressionMethod: method,
                    compressedSize: compressedSize,
                    uncompressedSize: uncompressedSize,
                    localHeaderOffset: localOffset
                )
            )

            offset += 46 + nameLength + extraLength + commentLength
        }
    }

    var names: [String] {
        entries.map(\.name)
    }

    func entry(named name: String) -> ZipEntry? {
        entries.first { $0.name == name }
    }

    func contains(_ name: String) -> Bool {
        entry(named: name) != nil
    }

    /// All entries below a folder, in natural file-name order.
    func entries(inFolder folder: String) -> [ZipEntry] {
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return entries
            .filter { $0.name.hasPrefix(prefix) && !$0.name.hasSuffix("/") }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func data(for entry: ZipEntry) throws -> Data {
        let offset = entry.localHeaderOffset
        guard offset + 30 <= bytes.count, readUInt32(at: offset) == 0x0403_4B50 else {
            throw ZipError.corrupted("local header")
        }

        let nameLength = Int(readUInt16(at: offset + 26))
        let extraLength = Int(readUInt16(at: offset + 28))
        let start = offset + 30 + nameLength + extraLength

        guard start + entry.compressedSize <= bytes.count else {
            throw ZipError.corrupted("entry data")
        }

        let payload = Data(bytes[start..<(start + entry.compressedSize)])

        switch entry.compressionMethod {
        case 0:
            return payload
        case 8:
            return try Inflate.raw(payload)
        default:
            throw ZipError.unsupportedCompression(entry.compressionMethod)
        }
    }

    func data(forName name: String) throws -> Data {
        guard let entry = entry(named: name) else {
            throw ZipError.entryNotFound(name)
        }
        return try data(for: entry)
    }

    // MARK: - Bytes

    private func readUInt16(at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func findEndOfCentralDirectory(in bytes: [UInt8]) throws -> Int {
        let minimum = 22
        let limit = max(bytes.count - 66_000, 0)

        var offset = bytes.count - minimum
        while offset >= limit {
            if bytes[offset] == 0x50,
               bytes[offset + 1] == 0x4B,
               bytes[offset + 2] == 0x05,
               bytes[offset + 3] == 0x06 {
                return offset
            }
            offset -= 1
        }

        throw ZipError.notAZip
    }
}
