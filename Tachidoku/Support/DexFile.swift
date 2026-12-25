//
//  DexFile.swift
//  Yomu
//
//  The first component of an on-device Android runtime: a reader for the DEX
//  bytecode that a Mihon extension is compiled to. It reports what is inside an
//  extension — its classes, their methods, and the code each method carries —
//  which is what an interpreter has to walk before it can execute anything.
//

import Foundation

enum DexError: LocalizedError {
    case notDex
    case unsupportedEndian
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .notDex:
            return "This is not a DEX file."
        case .unsupportedEndian:
            return "This DEX file uses an unsupported byte order."
        case .malformed(let detail):
            return "The DEX file is damaged (\(detail))."
        }
    }
}

/// A try block: the code units it covers, and the handlers it can go to. A
/// handler with no type catches anything.
struct DexTry {
    let start: Int
    let count: Int
    let handlers: [(type: String?, address: Int)]
}

struct DexMethodInfo {
    let name: String
    let descriptor: String
    let accessFlags: UInt32
    let registerCount: Int
    /// Size of the method's code in 16-bit code units, straight from its code item.
    let codeUnits: Int
    /// Where the method's code item starts in the file.
    let codeOffset: Int
    /// The method's try blocks, for the exceptions its own code catches.
    let tries: [DexTry]
    /// Where the method sits in its class's method list, for the call stack to name
    /// it without the interpreter retaining its name string on every call.
    let index: Int

    var isStatic: Bool { accessFlags & 0x0008 != 0 }
    var isAbstractOrNative: Bool { accessFlags & (0x0400 | 0x0100) != 0 }

    var displayName: String { "\(name)\(descriptor)" }
}

struct DexClassInfo {
    let name: String
    let superName: String?
    /// The interfaces the class implements, which a type check has to see.
    let interfaces: [String]
    let accessFlags: UInt32
    let methods: [DexMethodInfo]
    /// Where the class sits in the file's class list, for the call stack to name it
    /// without the interpreter retaining its name string on every call.
    let index: Int

    var isPublic: Bool { accessFlags & 0x0001 != 0 }
}

struct DexFile {
    let classes: [DexClassInfo]
    let stringCount: Int
    let typeCount: Int
    let methodReferenceCount: Int
    /// The pools the interpreter resolves constants, types, fields and calls through.
    let strings: [String]
    let types: [String]
    let methodReferences: [DexMethodReference]
    let fieldReferences: [DexFieldReference]
    /// Where each class sits in `classes`, by its name.
    let classIndex: [String: Int]
    private let bytes: [UInt8]

    /// The class of that name, if the package carries one.
    func classNamed(_ name: String) -> DexClassInfo? {
        guard let index = classIndex[name], classes.indices.contains(index) else { return nil }
        return classes[index]
    }

    /// The 16-bit code units of one method, read from its code item.
    func codeUnits(at codeOffset: Int, count: Int) -> [UInt16] {
        guard codeOffset > 0, count > 0 else { return [] }
        let start = codeOffset + 16
        guard start + count * 2 <= bytes.count else { return [] }

        var units: [UInt16] = []
        units.reserveCapacity(count)
        for index in 0..<count {
            let position = start + index * 2
            units.append(UInt16(bytes[position]) | (UInt16(bytes[position + 1]) << 8))
        }
        return units
    }

    var methodCount: Int { classes.reduce(0) { $0 + $1.methods.count } }
    var codeUnitCount: Int {
        classes.reduce(0) { total, dexClass in
            total + dexClass.methods.reduce(0) { $0 + $1.codeUnits }
        }
    }

    init(data: Data) throws {
        let reader = ByteReader(bytes: [UInt8](data))
        bytes = [UInt8](data)

        guard reader.count >= 0x70,
              reader.byte(0) == 0x64, reader.byte(1) == 0x65, reader.byte(2) == 0x78
        else { throw DexError.notDex }

        guard reader.u32(0x28) == 0x1234_5678 else { throw DexError.unsupportedEndian }

        let fileSize = Int(reader.u32(0x20))
        guard fileSize <= reader.count else { throw DexError.malformed("file size") }

        let stringsSize = Int(reader.u32(0x38))
        let stringsOffset = Int(reader.u32(0x3C))
        let typesSize = Int(reader.u32(0x40))
        let typesOffset = Int(reader.u32(0x44))
        let protosSize = Int(reader.u32(0x48))
        let protosOffset = Int(reader.u32(0x4C))
        let fieldRefsSize = Int(reader.u32(0x50))
        let fieldRefsOffset = Int(reader.u32(0x54))
        let methodRefsSize = Int(reader.u32(0x58))
        let methodRefsOffset = Int(reader.u32(0x5C))
        let classDefsSize = Int(reader.u32(0x60))
        let classDefsOffset = Int(reader.u32(0x64))

        guard stringsOffset + stringsSize * 4 <= reader.count,
              typesOffset + typesSize * 4 <= reader.count,
              protosOffset + protosSize * 12 <= reader.count,
              fieldRefsOffset + fieldRefsSize * 8 <= reader.count,
              methodRefsOffset + methodRefsSize * 8 <= reader.count,
              classDefsOffset + classDefsSize * 32 <= reader.count
        else { throw DexError.malformed("header offsets") }

        // Strings
        var strings: [String] = []
        strings.reserveCapacity(stringsSize)
        for index in 0..<stringsSize {
            let dataOffset = Int(reader.u32(stringsOffset + index * 4))
            guard dataOffset > 0, dataOffset < reader.count else {
                strings.append("")
                continue
            }
            let afterLength = reader.uleb128(at: dataOffset).next
            strings.append(reader.mutf8String(at: afterLength))
        }

        // Type descriptors
        var descriptors: [String] = []
        descriptors.reserveCapacity(typesSize)
        for index in 0..<typesSize {
            let stringIndex = Int(reader.u32(typesOffset + index * 4))
            descriptors.append(stringIndex < strings.count ? strings[stringIndex] : "")
        }

        // Method prototypes, as descriptors
        var prototypes: [String] = []
        prototypes.reserveCapacity(protosSize)
        for index in 0..<protosSize {
            let base = protosOffset + index * 12
            let returnType = Int(reader.u32(base + 4))
            let parametersOffset = Int(reader.u32(base + 8))

            var parameters = ""
            if parametersOffset != 0, parametersOffset + 4 <= reader.count {
                let size = Int(reader.u32(parametersOffset))
                if parametersOffset + 4 + size * 2 <= reader.count {
                    for parameter in 0..<size {
                        let typeIndex = Int(reader.u16(parametersOffset + 4 + parameter * 2))
                        parameters += typeIndex < descriptors.count ? descriptors[typeIndex] : ""
                    }
                }
            }

            let returnDescriptor = returnType < descriptors.count ? descriptors[returnType] : "V"
            prototypes.append("(\(parameters))\(returnDescriptor)")
        }

        // The method table classes point into
        var methodReferences: [DexMethodReference] = []
        methodReferences.reserveCapacity(methodRefsSize)
        for index in 0..<methodRefsSize {
            let base = methodRefsOffset + index * 8
            let classIndex = Int(reader.u16(base))
            let prototypeIndex = Int(reader.u16(base + 2))
            let nameIndex = Int(reader.u32(base + 4))

            methodReferences.append(
                DexMethodReference(
                    owner: classIndex < descriptors.count
                        ? Self.className(from: descriptors[classIndex])
                        : "",
                    name: nameIndex < strings.count ? strings[nameIndex] : "",
                    descriptor: prototypeIndex < prototypes.count ? prototypes[prototypeIndex] : "()V"
                )
            )
        }

        // The field table fields point into
        var fieldReferences: [DexFieldReference] = []
        fieldReferences.reserveCapacity(fieldRefsSize)
        for index in 0..<fieldRefsSize {
            let base = fieldRefsOffset + index * 8
            let classIndex = Int(reader.u16(base))
            let typeIndex = Int(reader.u16(base + 2))
            let nameIndex = Int(reader.u32(base + 4))

            fieldReferences.append(
                DexFieldReference(
                    owner: classIndex < descriptors.count
                        ? Self.className(from: descriptors[classIndex])
                        : "",
                    type: typeIndex < descriptors.count ? descriptors[typeIndex] : "",
                    name: nameIndex < strings.count ? strings[nameIndex] : ""
                )
            )
        }

        // Classes, their methods and code
        var parsedClasses: [DexClassInfo] = []
        parsedClasses.reserveCapacity(classDefsSize)

        for index in 0..<classDefsSize {
            let base = classDefsOffset + index * 32
            let classIndex = Int(reader.u32(base))
            let accessFlags = reader.u32(base + 4)
            let superIndex = reader.u32(base + 8)
            let interfacesOffset = Int(reader.u32(base + 12))
            let classDataOffset = Int(reader.u32(base + 24))

            let name = classIndex < descriptors.count
                ? Self.className(from: descriptors[classIndex])
                : "unknown"

            let superName: String? = (superIndex == 0xFFFF_FFFF || Int(superIndex) >= descriptors.count)
                ? nil
                : Self.className(from: descriptors[Int(superIndex)])

            // The interfaces the class implements, from its type list.
            var interfaces: [String] = []
            if interfacesOffset > 0, interfacesOffset + 4 <= reader.count {
                let interfaceCount = Int(reader.u32(interfacesOffset))
                if interfaceCount <= (reader.count - interfacesOffset - 4) / 2 {
                    for slot in 0..<interfaceCount {
                        let typeIndex = Int(reader.u16(interfacesOffset + 4 + slot * 2))
                        if typeIndex < descriptors.count {
                            interfaces.append(Self.className(from: descriptors[typeIndex]))
                        }
                    }
                }
            }

            var methods: [DexMethodInfo] = []
            if classDataOffset > 0, classDataOffset < reader.count {
                methods = Self.readClassData(
                    reader: reader,
                    offset: classDataOffset,
                    methodReferences: methodReferences,
                    types: descriptors
                )
            }

            parsedClasses.append(
                DexClassInfo(
                    name: name,
                    superName: superName,
                    interfaces: interfaces,
                    accessFlags: accessFlags,
                    methods: methods,
                    index: parsedClasses.count
                )
            )
        }

        self.classes = parsedClasses
        self.stringCount = strings.count
        self.typeCount = typesSize
        self.methodReferenceCount = methodRefsSize
        self.strings = strings
        self.types = descriptors
        self.methodReferences = methodReferences
        self.fieldReferences = fieldReferences

        var index: [String: Int] = [:]
        index.reserveCapacity(parsedClasses.count)
        for (position, dexClass) in parsedClasses.enumerated() {
            index[dexClass.name] = position
        }
        self.classIndex = index
    }

    // MARK: - Class data

    private static func readClassData(
        reader: ByteReader,
        offset: Int,
        methodReferences: [DexMethodReference],
        types: [String]
    ) -> [DexMethodInfo] {
        var position = offset

        var counts: [Int] = []
        for _ in 0..<4 {
            let value = reader.uleb128(at: position)
            counts.append(Int(value.value))
            position = value.next
        }

        let staticFields = counts[0]
        let instanceFields = counts[1]
        let directMethods = counts[2]
        let virtualMethods = counts[3]

        // Encoded fields carry two uleb128 values each; they are not needed here.
        for _ in 0..<(staticFields + instanceFields) {
            position = reader.uleb128(at: position).next
            position = reader.uleb128(at: position).next
        }

        var methods: [DexMethodInfo] = []

        // Direct and virtual methods are each diffed from the start of their list.
        for count in [directMethods, virtualMethods] {
            var methodIndex = -1
            for _ in 0..<count {
                let difference = reader.uleb128(at: position)
                position = difference.next
                let accessFlags = reader.uleb128(at: position)
                position = accessFlags.next
                let codeOffset = reader.uleb128(at: position)
                position = codeOffset.next

                methodIndex = methodIndex < 0
                    ? Int(difference.value)
                    : methodIndex + Int(difference.value)

                guard methodIndex >= 0, methodIndex < methodReferences.count else { continue }
                let reference = methodReferences[methodIndex]

                var registerCount = 0
                var codeUnits = 0
                var tries: [DexTry] = []

                let code = Int(codeOffset.value)
                if code > 0, code + 16 <= reader.count {
                    registerCount = Int(reader.u16(code))
                    codeUnits = Int(reader.u32(code + 12))
                    tries = Self.readTries(reader: reader, code: code, codeUnits: codeUnits, types: types)
                }

                methods.append(
                    DexMethodInfo(
                        name: reference.name,
                        descriptor: reference.descriptor,
                        accessFlags: UInt32(accessFlags.value),
                        registerCount: registerCount,
                        codeUnits: codeUnits,
                        codeOffset: code,
                        tries: tries,
                        index: methods.count
                    )
                )
            }
        }

        return methods
    }

    /// The try blocks of a method's code item, with the handlers they go to.
    private static func readTries(reader: ByteReader, code: Int, codeUnits: Int, types: [String]) -> [DexTry] {
        let triesSize = Int(reader.u16(code + 6))
        guard triesSize > 0 else { return [] }

        let insnsStart = code + 16
        let afterInsns = insnsStart + codeUnits * 2
        // The try array lines up on a four-byte boundary of the code item.
        let triesStart = afterInsns + (codeUnits % 2 == 1 ? 2 : 0)
        guard triesStart + triesSize * 8 <= reader.count else { return [] }
        let handlersStart = triesStart + triesSize * 8
        guard handlersStart < reader.count else { return [] }

        var lists: [Int: [(type: String?, address: Int)]] = [:]
        var position = reader.uleb128(at: handlersStart).next
        let listCount = Int(reader.uleb128(at: handlersStart).value)
        for _ in 0..<listCount {
            let listOffset = position - handlersStart
            let size = Self.sleb128(reader, at: position)
            position = size.next
            var handlers: [(type: String?, address: Int)] = []
            for _ in 0..<abs(size.value) {
                let typeIndex = reader.uleb128(at: position)
                position = typeIndex.next
                let address = reader.uleb128(at: position)
                position = address.next
                let type = Int(typeIndex.value) < types.count ? types[Int(typeIndex.value)] : nil
                handlers.append((type, Int(address.value)))
            }
            if size.value <= 0 {
                let catchAll = reader.uleb128(at: position)
                position = catchAll.next
                handlers.append((nil, Int(catchAll.value)))
            }
            lists[listOffset] = handlers
        }

        var tries: [DexTry] = []
        for index in 0..<triesSize {
            let base = triesStart + index * 8
            let start = Int(reader.u32(base))
            let count = Int(reader.u16(base + 4))
            let handlerOffset = Int(reader.u16(base + 6))
            tries.append(DexTry(start: start, count: count, handlers: lists[handlerOffset] ?? []))
        }
        return tries
    }

    private static func sleb128(_ reader: ByteReader, at offset: Int) -> (value: Int, next: Int) {
        var result: Int64 = 0
        var shift: Int64 = 0
        var position = offset
        while position < reader.count {
            let byte = reader.byte(position)
            position += 1
            result |= Int64(byte & 0x7F) << shift
            shift += 7
            if byte & 0x80 == 0 {
                if shift < 64, byte & 0x40 != 0 {
                    result |= -(1 << shift)
                }
                break
            }
        }
        return (Int(result), position)
    }

    static func className(from descriptor: String) -> String {
        var name = descriptor
        if name.hasPrefix("L") { name.removeFirst() }
        if name.hasSuffix(";") { name.removeLast() }
        return name.replacingOccurrences(of: "/", with: ".")
    }
}

// MARK: - Method table entries

/// A method table entry. A class, not a struct: the interpreter fetches one for every
/// `invoke`, and a reference is copied rather than four strings being retained each time.
final class DexMethodReference {
    let owner: String
    let name: String
    let descriptor: String
    /// The name and parameters the method is looked up by, without its owner.
    let member: String
    /// The whole name the method is looked up by: owner, name and parameters.
    let key: String

    init(owner: String, name: String, descriptor: String) {
        self.owner = owner
        self.name = name
        self.descriptor = descriptor
        let member = "\(name)\(descriptor)"
        self.member = member
        self.key = "\(owner).\(member)"
    }
}

struct DexFieldReference {
    let owner: String
    /// The field's type, as its descriptor ("I", "Ljava/lang/String;").
    let type: String
    let name: String
}

// MARK: - Bytes

private struct ByteReader {
    let bytes: [UInt8]

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    var count: Int { bytes.count }

    func byte(_ offset: Int) -> UInt8 {
        guard offset >= 0, offset < bytes.count else { return 0 }
        return bytes[offset]
    }

    func u16(_ offset: Int) -> UInt16 {
        guard offset >= 0, offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    func u32(_ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    func uleb128(at offset: Int) -> (value: UInt32, next: Int) {
        var result: UInt32 = 0
        var shift: UInt32 = 0
        var position = offset

        while position < bytes.count, shift < 35 {
            let current = bytes[position]
            position += 1
            result |= UInt32(current & 0x7F) << shift
            if current & 0x80 == 0 { break }
            shift += 7
        }

        return (result, position)
    }

    /// DEX strings are MUTF-8: like UTF-8, but with a two-byte NUL and surrogate
    /// pairs written as two three-byte sequences.
    func mutf8String(at offset: Int) -> String {
        var units: [UInt16] = []
        var position = offset
        var pendingHigh: UInt16?

        while position < bytes.count {
            let first = bytes[position]
            if first == 0 { break }

            if first < 0x80 {
                append(UInt16(first))
                position += 1
            } else if first & 0xE0 == 0xC0, position + 1 < bytes.count {
                let value = (UInt16(first & 0x1F) << 6) | UInt16(bytes[position + 1] & 0x3F)
                append(value)
                position += 2
            } else if first & 0xF0 == 0xE0, position + 2 < bytes.count {
                let value = (UInt16(first & 0x0F) << 12)
                    | (UInt16(bytes[position + 1] & 0x3F) << 6)
                    | UInt16(bytes[position + 2] & 0x3F)
                append(value)
                position += 3
            } else {
                position += 1
            }
        }

        return String(decoding: units, as: UTF16.self)

        func append(_ unit: UInt16) {
            if (0xD800...0xDBFF).contains(unit) {
                pendingHigh = unit
                return
            }
            if (0xDC00...0xDFFF).contains(unit), let high = pendingHigh {
                let scalar = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(unit) - 0xDC00)
                units.append(contentsOf: Array(String(Unicode.Scalar(scalar) ?? "?").utf16))
                pendingHigh = nil
                return
            }
            units.append(unit)
        }
    }
}
