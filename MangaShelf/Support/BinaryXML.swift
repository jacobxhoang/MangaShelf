//
//  BinaryXML.swift
//  MangaShelf
//
//  AndroidManifest.xml inside an APK is binary XML. This reads enough of it to
//  know what an extension is: its package, its version, its extension metadata
//  and the source classes it declares.
//

import Foundation

enum BinaryXMLError: LocalizedError {
    case notBinaryXML
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .notBinaryXML:
            return "The manifest is not Android binary XML."
        case .malformed(let detail):
            return "The manifest is damaged (\(detail))."
        }
    }
}

struct BinaryXMLAttribute {
    let namespace: String?
    let name: String
    let resourceID: UInt32?
    let value: String
}

struct BinaryXMLNode {
    let name: String
    var attributes: [BinaryXMLAttribute] = []
    var children: [BinaryXMLNode] = []

    func attribute(named name: String) -> String? {
        attributes.first { $0.name == name }?.value
    }

    func attribute(resourceID: UInt32) -> String? {
        attributes.first { $0.resourceID == resourceID }?.value
    }

    func children(named name: String) -> [BinaryXMLNode] {
        children.filter { $0.name == name }
    }

    func firstChild(named name: String) -> BinaryXMLNode? {
        children.first { $0.name == name }
    }

    /// Attributes the app cares about can be named or identified by resource id,
    /// depending on how the extension was built.
    func value(named name: String, resourceID: UInt32) -> String? {
        attribute(named: name) ?? attribute(resourceID: resourceID)
    }
}

enum BinaryXML {
    // Android attribute resource ids.
    static let androidName: UInt32 = 0x0101_0003
    static let androidValue: UInt32 = 0x0101_0024
    static let androidVersionCode: UInt32 = 0x0101_021B
    static let androidVersionName: UInt32 = 0x0101_021C
    static let androidLabel: UInt32 = 0x0101_0001
    static let androidIcon: UInt32 = 0x0101_0002

    static func parse(_ data: Data) throws -> BinaryXMLNode {
        let bytes = [UInt8](data)
        guard bytes.count > 8 else { throw BinaryXMLError.notBinaryXML }

        let type = readUInt16(bytes, 0)
        let headerSize = Int(readUInt16(bytes, 2))
        let declaredSize = Int(readUInt32(bytes, 4))

        guard type == 0x0003 else { throw BinaryXMLError.notBinaryXML }

        let end = min(declaredSize > 0 ? declaredSize : bytes.count, bytes.count)

        // First pass: the string pool and the resource map.
        var strings: [String] = []
        var resourceIDs: [UInt32] = []

        var offset = max(headerSize, 8)
        while offset + 8 <= end {
            let chunkType = readUInt16(bytes, offset)
            let chunkSize = Int(readUInt32(bytes, offset + 4))
            guard chunkSize >= 8, offset + chunkSize <= end else { break }

            switch chunkType {
            case 0x0001:
                strings = readStringPool(bytes, chunkOffset: offset, chunkSize: chunkSize)
            case 0x0180:
                resourceIDs = readResourceMap(bytes, chunkOffset: offset, chunkSize: chunkSize)
            default:
                break
            }

            offset += chunkSize
        }

        // Second pass: the element tree.
        var root: BinaryXMLNode?
        var stack: [BinaryXMLNode] = []

        offset = max(headerSize, 8)
        while offset + 8 <= end {
            let chunkType = readUInt16(bytes, offset)
            let chunkSize = Int(readUInt32(bytes, offset + 4))
            guard chunkSize >= 8, offset + chunkSize <= end else { break }

            if chunkType == 0x0102 {
                let nameIndex = Int(readUInt32(bytes, offset + 20))
                var node = BinaryXMLNode(name: string(at: nameIndex, in: strings) ?? "")

                let attributeStart = Int(readUInt16(bytes, offset + 24))
                let attributeSize = Int(readUInt16(bytes, offset + 26))
                let attributeCount = Int(readUInt16(bytes, offset + 28))

                var position = offset + 16 + attributeStart
                for _ in 0..<attributeCount {
                    guard position + 20 <= offset + chunkSize else { break }

                    let namespaceIndex = readUInt32(bytes, position)
                    let attributeNameIndex = Int(readUInt32(bytes, position + 4))
                    let rawValueIndex = readUInt32(bytes, position + 8)
                    let valueType = bytes[position + 15]
                    let valueData = readUInt32(bytes, position + 16)

                    let name = string(at: attributeNameIndex, in: strings) ?? ""
                    let resourceID = attributeNameIndex < resourceIDs.count
                        ? resourceIDs[attributeNameIndex]
                        : nil

                    let value: String
                    if rawValueIndex != 0xFFFF_FFFF, let raw = string(at: Int(rawValueIndex), in: strings) {
                        value = raw
                    } else if valueType == 0x03, let resolved = string(at: Int(valueData), in: strings) {
                        value = resolved
                    } else if valueType == 0x12 {
                        value = valueData == 0 ? "false" : "true"
                    } else if valueType == 0x10 {
                        value = String(valueData)
                    } else if valueType == 0x04 {
                        // TYPE_FLOAT: an extension's lib version is stored this way.
                        let number = Float(bitPattern: valueData)
                        value = number == number.rounded()
                            ? String(Int(number))
                            : String(number)
                    } else {
                        value = String(valueData)
                    }

                    let namespace = namespaceIndex == 0xFFFF_FFFF
                        ? nil
                        : string(at: Int(namespaceIndex), in: strings)

                    node.attributes.append(
                        BinaryXMLAttribute(
                            namespace: namespace,
                            name: name,
                            resourceID: resourceID,
                            value: value
                        )
                    )

                    position += max(attributeSize, 20)
                }

                if stack.isEmpty {
                    root = node
                }
                stack.append(node)
            } else if chunkType == 0x0103 {
                if let finished = stack.popLast() {
                    if stack.isEmpty {
                        root = finished
                    } else {
                        stack[stack.count - 1].children.append(finished)
                    }
                }
            }

            offset += chunkSize
        }

        guard let root else { throw BinaryXMLError.malformed("no elements") }
        return root
    }

    // MARK: - Chunks

    private static func readStringPool(_ bytes: [UInt8], chunkOffset: Int, chunkSize: Int) -> [String] {
        guard chunkOffset + 28 <= bytes.count else { return [] }

        let stringCount = Int(readUInt32(bytes, chunkOffset + 8))
        let flags = readUInt32(bytes, chunkOffset + 16)
        let stringsStart = Int(readUInt32(bytes, chunkOffset + 20))
        let isUTF8 = (flags & 0x100) != 0

        var result: [String] = []
        result.reserveCapacity(stringCount)

        for index in 0..<stringCount {
            let offsetPosition = chunkOffset + 28 + index * 4
            guard offsetPosition + 4 <= chunkOffset + chunkSize else { break }

            var position = chunkOffset + stringsStart + Int(readUInt32(bytes, offsetPosition))
            guard position < bytes.count else { continue }

            if isUTF8 {
                var characterLength = Int(bytes[position])
                position += 1
                if characterLength & 0x80 != 0 {
                    characterLength = ((characterLength & 0x7F) << 8) | Int(bytes[position])
                    position += 1
                }

                var byteLength = Int(bytes[position])
                position += 1
                if byteLength & 0x80 != 0 {
                    byteLength = ((byteLength & 0x7F) << 8) | Int(bytes[position])
                    position += 1
                }

                guard position + byteLength <= bytes.count else { continue }
                result.append(String(decoding: bytes[position..<(position + byteLength)], as: UTF8.self))
            } else {
                var length = Int(readUInt16(bytes, position))
                position += 2
                if length & 0x8000 != 0 {
                    length = ((length & 0x7FFF) << 16) | Int(readUInt16(bytes, position))
                    position += 2
                }

                guard position + length * 2 <= bytes.count else { continue }
                var units: [UInt16] = []
                units.reserveCapacity(length)
                for _ in 0..<length {
                    units.append(readUInt16(bytes, position))
                    position += 2
                }
                result.append(String(decoding: units, as: UTF16.self))
            }
        }

        return result
    }

    private static func readResourceMap(_ bytes: [UInt8], chunkOffset: Int, chunkSize: Int) -> [UInt32] {
        var result: [UInt32] = []
        var position = chunkOffset + 8
        while position + 4 <= chunkOffset + chunkSize {
            result.append(readUInt32(bytes, position))
            position += 4
        }
        return result
    }

    private static func string(at index: Int, in strings: [String]) -> String? {
        guard index >= 0, index < strings.count else { return nil }
        return strings[index]
    }

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
