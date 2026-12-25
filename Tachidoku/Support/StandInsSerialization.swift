//
//  StandInsSerialization.swift
//  Yomu
//
//  Stand-ins for kotlinx.serialization: the JSON element tree its json module
//  reads and writes, and the decoders and encoders an extension's generated
//  serializers call, so an extension's own @Serializable classes round-trip
//  here as they do on Android.
//

import Foundation
import CoreFoundation

// MARK: - Payloads

/// A boxed java.lang.Long.
final class NativeLongBox {
    let value: Int64

    init(_ value: Int64) {
        self.value = value
    }
}

/// A boxed java.lang.Double or Float.
final class NativeDoubleBox {
    let value: Double

    init(_ value: Double) {
        self.value = value
    }
}

/// A JsonElement: an object, an array, or a primitive.
final class NativeJson {
    enum Kind {
        case object
        case array
        case string
        case number
        case boolean
        case null
    }

    var kind: Kind
    var members: [(key: String, value: UInt32)] = []
    var elements: [UInt32] = []
    var string: String = ""
    var number: String = ""
    var boolean = false

    init(kind: Kind = .object) {
        self.kind = kind
    }

    var content: String {
        switch kind {
        case .string: return string
        case .number: return number
        case .boolean: return boolean ? "true" : "false"
        case .null: return "null"
        default: return ""
        }
    }

    func member(_ key: String) -> UInt32? {
        members.first(where: { $0.key == key })?.value
    }

    func setMember(_ key: String, _ value: UInt32) {
        if let index = members.firstIndex(where: { $0.key == key }) {
            members[index].value = value
        } else {
            members.append((key, value))
        }
    }

    var className: String {
        switch kind {
        case .object: return "kotlinx.serialization.json.JsonObject"
        case .array: return "kotlinx.serialization.json.JsonArray"
        case .string, .number, .boolean: return "kotlinx.serialization.json.JsonPrimitive"
        case .null: return "kotlinx.serialization.json.JsonNull"
        }
    }
}

/// A SerialDescriptor: the name of a serializable shape and its elements.
final class NativeSerialDescriptor {
    let name: String
    var elements: [(name: String, optional: Bool)] = []
    /// The descriptors of the elements, where the runtime made them itself.
    var elementDescriptors: [UInt32] = []
    /// 0 for a class, 1 for an object, 2 for a list, and so on.
    var kind: Int = 0

    init(name: String) {
        self.name = name
    }

    /// Adds an element, keeping its descriptor in step with the names.
    func addElement(_ name: String, optional: Bool, descriptor: UInt32 = 0) {
        if elementDescriptors.count < elements.count {
            elementDescriptors += Array(repeating: 0, count: elements.count - elementDescriptors.count)
        }
        elements.append((name, optional))
        elementDescriptors.append(descriptor)
    }
}

/// The serializers a library holds: a list's element serializer, or a map's
/// key and value serializers.
final class NativeSerializerBox {
    let first: UInt32
    let second: UInt32

    init(first: UInt32 = 0, second: UInt32 = 0) {
        self.first = first
        self.second = second
    }
}

/// A KType: a class's name, and the types its arguments stand for.
final class NativeKType {
    let className: String
    var arguments: [UInt32] = []

    init(className: String) {
        self.className = className
    }
}

/// A KTypeProjection: one type argument of a KType.
final class NativeKTypeProjection {
    let ktype: UInt32

    init(ktype: UInt32) {
        self.ktype = ktype
    }
}

/// A KClass: the class a KType's classifier names.
final class NativeKClass {
    let name: String

    init(name: String) {
        self.name = name
    }
}

/// Where a JsonTreeDecoder is reading from.
final class NativeJsonDecoder {
    /// The element this decoder answers for, or 0 when a structure has begun.
    var element: UInt32
    var descriptor: UInt32 = 0
    /// For a structure: the element indices answered so far.
    var lastIndex = -1
    var lastKeyIsUnknown = false
    /// For a collection: which element is next.
    var position = 0

    init(element: UInt32) {
        self.element = element
    }
}

/// Where a JsonTreeEncoder is writing to.
final class NativeJsonEncoder {
    /// The element filled so far: an object or an array once a structure began.
    var container: UInt32 = 0
    /// The single value written, when no structure was begun.
    var value: UInt32 = 0
    var descriptor: UInt32 = 0
    var isCollection = false

    /// The element this encoder produced, once written.
    var result: UInt32 {
        if container != 0 { return container }
        return value
    }
}

// MARK: - Reading and writing JSON text

extension VirtualMachine {
    /// A JsonElement from what JSONSerialization read.
    func jsonHandle(from object: Any) -> UInt32 {
        if let dictionary = object as? [String: Any] {
            let json = NativeJson(kind: .object)
            let handle = allocateForeign("kotlinx.serialization.json.JsonObject", json)
            for (key, value) in dictionary {
                json.members.append((key, jsonHandle(from: value)))
            }
            return handle
        }
        if let array = object as? [Any] {
            let json = NativeJson(kind: .array)
            let handle = allocateForeign("kotlinx.serialization.json.JsonArray", json)
            json.elements = array.map { jsonHandle(from: $0) }
            return handle
        }
        if object is NSNull {
            return allocateForeign("kotlinx.serialization.json.JsonNull", NativeJson(kind: .null))
        }
        if let text = object as? String {
            return jsonStringHandle(text)
        }
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return jsonBooleanHandle(number.boolValue)
            }
            return jsonNumberHandle(number.stringValue)
        }
        return allocateForeign("kotlinx.serialization.json.JsonNull", NativeJson(kind: .null))
    }

    func jsonStringHandle(_ text: String) -> UInt32 {
        let json = NativeJson(kind: .string)
        json.string = text
        return allocateForeign("kotlinx.serialization.json.JsonPrimitive", json)
    }

    func jsonNumberHandle(_ text: String) -> UInt32 {
        let json = NativeJson(kind: .number)
        json.number = text
        return allocateForeign("kotlinx.serialization.json.JsonPrimitive", json)
    }

    func jsonBooleanHandle(_ value: Bool) -> UInt32 {
        let json = NativeJson(kind: .boolean)
        json.boolean = value
        return allocateForeign("kotlinx.serialization.json.JsonPrimitive", json)
    }

    func jsonNullHandle() -> UInt32 {
        allocateForeign("kotlinx.serialization.json.JsonNull", NativeJson(kind: .null))
    }

    func json(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeJson {
        guard let value = payload(at: handle(arguments, index), as: NativeJson.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a JsonElement")
        }
        return value
    }

    /// The JsonElement a handle carries, if the handle carries one.
    func jsonElement(at handle: UInt32) -> NativeJson? {
        if let value = payload(at: handle, as: NativeJson.self) { return value }
        if let object = object(at: handle), case .instance(let instance) = object,
           instance.className == "kotlinx.serialization.json.JsonNull" {
            return NativeJson(kind: .null)
        }
        return nil
    }

    /// Parses JSON text into the element tree.
    func jsonHandle(fromText text: String) throws -> UInt32 {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ProcessInfo.processInfo.environment["YOMU_JSON_TRACE"] != nil {
            print("[json] \(trimmed.prefix(140).debugDescription)")
        }
        guard !trimmed.isEmpty else {
            throw InterpreterError.javaException("SerializationException: Empty input")
        }
        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else {
            throw InterpreterError.javaException("SerializationException: Unexpected JSON token")
        }
        return jsonHandle(from: object)
    }

    /// The value JSONSerialization takes for a JsonElement.
    func jsonObject(from handle: UInt32) -> Any {
        guard let json = jsonElement(at: handle) else { return NSNull() }
        switch json.kind {
        case .object:
            var dictionary: [String: Any] = [:]
            for member in json.members {
                dictionary[member.key] = jsonObject(from: member.value)
            }
            return dictionary
        case .array:
            return json.elements.map { jsonObject(from: $0) }
        case .string:
            return json.string
        case .number:
            if let int = Int64(json.number) {
                return NSNumber(value: int)
            }
            if let double = Double(json.number) {
                return NSNumber(value: double)
            }
            return NSNumber(value: 0)
        case .boolean:
            return json.boolean
        case .null:
            return NSNull()
        }
    }

    /// The JSON text a JsonElement writes as.
    func jsonText(from handle: UInt32) -> String {
        let object = jsonObject(from: handle)
        guard JSONSerialization.isValidJSONObject(object)
            || object is String
            || object is NSNumber
            || object is NSNull
        else { return "null" }
        let options: JSONSerialization.WritingOptions = [.fragmentsAllowed, .withoutEscapingSlashes]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options),
              let text = String(data: data, encoding: .utf8)
        else { return "null" }
        return text
    }

    /// The text a primitive carries, as the JSON serializer would read it.
    func jsonPrimitiveText(_ handle: UInt32) -> String? {
        guard let json = jsonElement(at: handle) else { return nil }
        switch json.kind {
        case .string, .number, .boolean: return json.content
        case .null: return "null"
        default: return nil
        }
    }
}

// MARK: - Serializers

extension VirtualMachine {
    func descriptor(_ arguments: [UInt32], _ index: Int) -> NativeSerialDescriptor? {
        payload(at: handle(arguments, index), as: NativeSerialDescriptor.self)
    }

    func descriptorNames(_ handle: UInt32) -> [String] {
        if let descriptor = payload(at: handle, as: NativeSerialDescriptor.self) {
            return descriptor.elements.map { $0.name }
        }
        return []
    }

    /// Reads an element with a serializer, whether the extension wrote the
    /// serializer or the library did.
    func decodeSerializable(_ serializer: UInt32, element: UInt32) throws -> RuntimeValue {
        if serializer == 0 {
            throw InterpreterError.javaException("SerializationException: no serializer")
        }
        let decoder = allocateForeign(
            "kotlinx.serialization.json.internal.JsonTreeDecoder",
            NativeJsonDecoder(element: element)
        )
        return try call(
            method: "deserialize",
            descriptor: "(Lkotlinx/serialization/encoding/Decoder;)Ljava/lang/Object;",
            on: serializer,
            arguments: [.object(decoder)]
        ).value
    }

    /// Writes a value with a serializer, whether the extension wrote the
    /// serializer or the library did, to the element it makes.
    func encodeSerializable(_ serializer: UInt32, value: UInt32) throws -> UInt32 {
        if serializer == 0 { return jsonNullHandle() }
        let encoder = allocateForeign(
            "kotlinx.serialization.json.internal.JsonTreeEncoder",
            NativeJsonEncoder()
        )
        _ = try call(
            method: "serialize",
            descriptor: "(Lkotlinx/serialization/encoding/Encoder;Ljava/lang/Object;)V",
            on: serializer,
            arguments: [.object(encoder), .object(value)]
        )
        guard let payload = payload(at: encoder, as: NativeJsonEncoder.self) else { return jsonNullHandle() }
        if payload.result != 0 { return payload.result }
        return jsonNullHandle()
    }

    func jsonDecoder(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeJsonDecoder {
        guard let decoder = payload(at: handle(arguments, index), as: NativeJsonDecoder.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a decoder")
        }
        return decoder
    }

    func jsonEncoder(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeJsonEncoder {
        guard let encoder = payload(at: handle(arguments, index), as: NativeJsonEncoder.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not an encoder")
        }
        return encoder
    }

    /// The element a field of the structure being read stands for.
    func elementFor(_ arguments: [UInt32], _ descriptorIndex: Int, _ indexIndex: Int) -> (UInt32, String) {
        let fieldIndex = Int(int(arguments, indexIndex))
        let descriptorHandle = handle(arguments, descriptorIndex)
        let names = descriptorNames(descriptorHandle)
        let name = fieldIndex >= 0 && fieldIndex < names.count ? names[fieldIndex] : ""
        guard let parent = payload(at: handle(arguments, 0), as: NativeJsonDecoder.self),
              let object = jsonElement(at: parent.element),
              object.kind == .object
        else { return (0, name) }
        return (object.member(name) ?? 0, name)
    }

    /// The member name of a field being written.
    func memberName(descriptor descriptorHandle: UInt32, index: Int32) -> String {
        let names = descriptorNames(descriptorHandle)
        let position = Int(index)
        return position >= 0 && position < names.count ? names[position] : ""
    }

    /// The element an encoder writes a member into, making the object or
    /// array the first time.
    func writingContainer(_ encoder: NativeJsonEncoder, collection: Bool = false) -> UInt32 {
        if encoder.container != 0 { return encoder.container }
        let json = NativeJson(kind: collection ? .array : .object)
        let handle = allocateForeign(json.className, json)
        encoder.container = handle
        return handle
    }

    func writeMember(_ encoder: NativeJsonEncoder, key: String, value: UInt32) {
        let container = writingContainer(encoder)
        jsonElement(at: container)?.setMember(key, value)
    }

    func appendElement(_ encoder: NativeJsonEncoder, value: UInt32) {
        let container = writingContainer(encoder, collection: true)
        jsonElement(at: container)?.elements.append(value)
    }

    // MARK: Parsing numbers out of primitives

    func primitiveInt(_ handle: UInt32) -> Int32 {
        guard let text = jsonPrimitiveText(handle) else { return 0 }
        if let value = Int32(text) { return value }
        if let double = Double(text) { return Int32(double) }
        switch text {
        case "true": return 1
        default: return 0
        }
    }

    func primitiveLong(_ handle: UInt32) -> Int64 {
        guard let text = jsonPrimitiveText(handle) else { return 0 }
        if let value = Int64(text) { return value }
        if let double = Double(text) { return Int64(double) }
        return text == "true" ? 1 : 0
    }

    func primitiveDouble(_ handle: UInt32) -> Double {
        guard let text = jsonPrimitiveText(handle) else { return 0 }
        return Double(text) ?? 0
    }

    func primitiveBoolean(_ handle: UInt32) -> Bool {
        guard let json = jsonElement(at: handle) else { return false }
        switch json.kind {
        case .boolean: return json.boolean
        case .string, .number: return json.content.lowercased() == "true"
        default: return false
        }
    }

    func boxedInt(_ value: Int32) -> UInt32 {
        allocateForeign("java.lang.Integer", NativeBox(UInt32(bitPattern: value)))
    }

    func boxedLong(_ value: Int64) -> UInt32 {
        allocateForeign("java.lang.Long", NativeLongBox(value))
    }

    func boxedDouble(_ value: Double) -> UInt32 {
        allocateForeign("java.lang.Double", NativeDoubleBox(value))
    }

    func boxedFloat(_ value: Float) -> UInt32 {
        allocateForeign("java.lang.Float", NativeDoubleBox(Double(value)))
    }

    func boxedBoolean(_ value: Bool) -> UInt32 {
        allocateForeign("java.lang.Boolean", NativeBox(value ? 1 : 0))
    }
}



// MARK: - Boxes read back

extension VirtualMachine {
    /// The float a box of `java.lang.Float` holds: unlike an Integer box's,
    /// its bits are a float's and not a whole number.
    func floatBox(_ handle: UInt32) -> Float? {
        guard let box = payload(at: handle, as: NativeBox.self) else { return nil }
        if case .instance(let instance)? = object(at: handle), instance.className == "java.lang.Float" {
            return Float(bitPattern: box.bits)
        }
        return nil
    }

    func intOf(_ handle: UInt32) -> Int32 {
        if let value = floatBox(handle) { return Int32(value) }
        if let box = payload(at: handle, as: NativeBox.self) { return Int32(bitPattern: box.bits) }
        if let box = payload(at: handle, as: NativeLongBox.self) { return Int32(truncatingIfNeeded: box.value) }
        if let box = payload(at: handle, as: NativeDoubleBox.self) { return Int32(box.value) }
        if let text = string(at: handle) { return Int32(text) ?? (Double(text).map { Int32($0) } ?? 0) }
        return 0
    }

    func longOf(_ handle: UInt32) -> Int64 {
        if let value = floatBox(handle) { return Int64(value) }
        if let box = payload(at: handle, as: NativeLongBox.self) { return box.value }
        if let box = payload(at: handle, as: NativeDoubleBox.self) { return Int64(box.value) }
        if let box = payload(at: handle, as: NativeBox.self) { return Int64(Int32(bitPattern: box.bits)) }
        if let text = string(at: handle) { return Int64(text) ?? (Double(text).map { Int64($0) } ?? 0) }
        return 0
    }

    func doubleOf(_ handle: UInt32) -> Double {
        if let value = floatBox(handle) { return Double(value) }
        if let box = payload(at: handle, as: NativeDoubleBox.self) { return box.value }
        if let box = payload(at: handle, as: NativeLongBox.self) { return Double(box.value) }
        if let box = payload(at: handle, as: NativeBox.self) { return Double(Int32(bitPattern: box.bits)) }
        if let text = string(at: handle) { return Double(text) ?? 0 }
        return 0
    }

    func boolOf(_ handle: UInt32) -> Bool {
        if let box = payload(at: handle, as: NativeBox.self) { return box.bits != 0 }
        if let enumerator = payload(at: handle, as: NativeEnum.self) { return enumerator.name.uppercased() == "TRUE" }
        if let text = string(at: handle) { return text.lowercased() == "true" }
        return false
    }

    func textOf(_ handle: UInt32) -> String {
        if let text = string(at: handle) { return text }
        if let json = jsonElement(at: handle) { return json.content }
        if let value = floatBox(handle) { return String(value) }
        if let box = payload(at: handle, as: NativeLongBox.self) { return String(box.value) }
        if let box = payload(at: handle, as: NativeDoubleBox.self) { return String(box.value) }
        if let box = payload(at: handle, as: NativeBox.self) { return String(Int32(bitPattern: box.bits)) }
        return describe(.object(handle))
    }

    func installSerializationStandIns() {
        installJsonElementStandIns()
        installJsonBuilderStandIns()
        installJsonFormatStandIns()
        installSerializerStandIns()
        installDescriptorStandIns()
        installBoxStandIns()
        installReflectionStandIns()
    }

    /// kotlin.reflect: the types a reified call hands the serializer lookup.
    private func installReflectionStandIns() {
        register("kotlin.jvm.internal.Reflection.typeOf(Ljava/lang/Class;)Lkotlin/reflect/KType;") { vm, args in
            let className = vm.className(ofClassHandle: vm.handle(args, 0))
            return .object(vm.allocateForeign("kotlin.reflect.KType", NativeKType(className: className)))
        }
        register("kotlin.jvm.internal.Reflection.typeOf(Ljava/lang/Class;Lkotlin/reflect/KTypeProjection;)Lkotlin/reflect/KType;") { vm, args in
            let className = vm.className(ofClassHandle: vm.handle(args, 0))
            let ktype = NativeKType(className: className)
            ktype.arguments = [vm.handle(args, 1)]
            return .object(vm.allocateForeign("kotlin.reflect.KType", ktype))
        }
        register("kotlin.jvm.internal.Reflection.getOrCreateKotlinClass(Ljava/lang/Class;)Lkotlin/reflect/KClass;") { vm, args in
            let className = vm.className(ofClassHandle: vm.handle(args, 0))
            return .object(vm.allocateForeign("kotlin.reflect.KClass", NativeKClass(name: className)))
        }
        register("kotlin.reflect.KTypeProjection$Companion.invariant(Lkotlin/reflect/KType;)Lkotlin/reflect/KTypeProjection;") { vm, args in
            .object(vm.allocateForeign("kotlin.reflect.KTypeProjection", NativeKTypeProjection(ktype: vm.handle(args, 1))))
        }
        register("kotlin.reflect.KType.getClassifier()Lkotlin/reflect/KClassifier;") { vm, args in
            guard let ktype = vm.payload(at: vm.handle(args, 0), as: NativeKType.self) else { return .object(0) }
            return .object(vm.allocateForeign("kotlin.reflect.KClass", NativeKClass(name: ktype.className)))
        }
        register("kotlin.jvm.internal.ClassReference.getSimpleName()Ljava/lang/String;") { vm, args in
            let name = vm.className(ofClassHandle: vm.handle(args, 0))
            let simple = name.split(separator: ".").last.map(String.init) ?? name
            return .object(vm.stringHandle(simple))
        }
        // A function reference (`::something`) keeps its receiver, owner and
        // signature; the code that calls it calls the method straight, or reads
        // the bound receiver back from the field Kotlin stores it in.
        func bindReceiver(_ value: UInt32, on handle: UInt32, in vm: VirtualMachine) throws {
            guard value != 0 else { return }
            for owner in [
                "kotlin.jvm.internal.FunctionReferenceImpl",
                "kotlin.jvm.internal.AdaptedFunctionReference",
                "kotlin.jvm.internal.PropertyReference0Impl",
                "kotlin.jvm.internal.PropertyReference1Impl",
                "kotlin.jvm.internal.PropertyReference2Impl",
            ] {
                if let index = vm.fieldReferenceIndex(owner: owner, name: "receiver") {
                    try vm.setField(index, on: handle, to: value)
                }
            }
        }
        register("kotlin.jvm.internal.FunctionReferenceImpl.<init>(ILjava/lang/Object;Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;I)V") { vm, args in
            let handle = vm.handle(args, 0)
            guard handle != 0 else { throw InterpreterError.nullReference("FunctionReferenceImpl.<init>") }
            vm.foreign[handle] = NSNull()
            try bindReceiver(vm.handle(args, 2), on: handle, in: vm)
            return .void
        }
        register("kotlin.jvm.internal.AdaptedFunctionReference.<init>(ILjava/lang/Object;Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;I)V") { vm, args in
            let handle = vm.handle(args, 0)
            guard handle != 0 else { throw InterpreterError.nullReference("AdaptedFunctionReference.<init>") }
            vm.foreign[handle] = NSNull()
            try bindReceiver(vm.handle(args, 2), on: handle, in: vm)
            return .void
        }
        register("kotlin.jvm.internal.PropertyReference0Impl.<init>(Ljava/lang/Object;Ljava/lang/Class;Ljava/lang/String;Ljava/lang/String;I)V") { vm, args in
            let handle = vm.handle(args, 0)
            guard handle != 0 else { throw InterpreterError.nullReference("PropertyReference0Impl.<init>") }
            vm.foreign[handle] = NSNull()
            try bindReceiver(vm.handle(args, 1), on: handle, in: vm)
            return .void
        }

        // The descriptor of the list, set and map serializers the runtime makes.
        for (owner, name) in [
            ("kotlinx.serialization.internal.ArrayListSerializer", "kotlin.collections.ArrayList"),
            ("kotlinx.serialization.internal.LinkedHashSetSerializer", "kotlin.collections.LinkedHashSet"),
            ("kotlinx.serialization.internal.HashSetSerializer", "kotlin.collections.HashSet"),
        ] {
            register("\(owner).getDescriptor()Lkotlinx/serialization/descriptors/SerialDescriptor;") { vm, args in
                let inner = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)?.first ?? 0
                let descriptor = NativeSerialDescriptor(name: name)
                descriptor.kind = 2
                descriptor.elements = [("element", false)]
                if inner != 0,
                   let outcome = try? vm.call(method: "getDescriptor", descriptor: "()Lkotlinx/serialization/descriptors/SerialDescriptor;", on: inner),
                   case .object(let element) = outcome.value {
                    descriptor.elementDescriptors = [element]
                }
                return .object(vm.allocateForeign("kotlinx.serialization.descriptors.SerialDescriptor", descriptor))
            }
        }
    }

    /// The name of the class a java.lang.Class handle stands for.
    func className(ofClassHandle handle: UInt32) -> String {
        if case .classObject(let descriptor)? = object(at: handle) {
            return DexFile.className(from: descriptor)
        }
        if let name = string(at: handle) { return name }
        return ""
    }

    /// A serializer for a KType or a class: a primitive's own, a list or map of its elements',
    /// or a class's generated `$$serializer` object from the package.
    func serializerHandle(forType handle: UInt32) -> UInt32? {
        guard let ktype = payload(at: handle, as: NativeKType.self) else { return nil }
        return serializerHandle(named: ktype.className, arguments: ktype.arguments)
    }

    func serializerHandle(named name: String, arguments: [UInt32]) -> UInt32? {
        let primitives: [String: String] = [
            "kotlin.String": "kotlinx.serialization.internal.StringSerializer",
            "java.lang.String": "kotlinx.serialization.internal.StringSerializer",
            "kotlin.jvm.internal.StringCompanionObject": "kotlinx.serialization.internal.StringSerializer",
            "kotlin.Int": "kotlinx.serialization.internal.IntSerializer",
            "java.lang.Integer": "kotlinx.serialization.internal.IntSerializer",
            "kotlin.jvm.internal.IntCompanionObject": "kotlinx.serialization.internal.IntSerializer",
            "kotlin.Long": "kotlinx.serialization.internal.LongSerializer",
            "java.lang.Long": "kotlinx.serialization.internal.LongSerializer",
            "kotlin.jvm.internal.LongCompanionObject": "kotlinx.serialization.internal.LongSerializer",
            "kotlin.Double": "kotlinx.serialization.internal.DoubleSerializer",
            "java.lang.Double": "kotlinx.serialization.internal.DoubleSerializer",
            "kotlin.jvm.internal.DoubleCompanionObject": "kotlinx.serialization.internal.DoubleSerializer",
            "kotlin.Float": "kotlinx.serialization.internal.FloatSerializer",
            "java.lang.Float": "kotlinx.serialization.internal.FloatSerializer",
            "kotlin.jvm.internal.FloatCompanionObject": "kotlinx.serialization.internal.FloatSerializer",
            "kotlin.Boolean": "kotlinx.serialization.internal.BooleanSerializer",
            "java.lang.Boolean": "kotlinx.serialization.internal.BooleanSerializer",
            "kotlin.jvm.internal.BooleanCompanionObject": "kotlinx.serialization.internal.BooleanSerializer",
            "kotlin.Short": "kotlinx.serialization.internal.ShortSerializer",
            "java.lang.Short": "kotlinx.serialization.internal.ShortSerializer",
            "kotlin.jvm.internal.ShortCompanionObject": "kotlinx.serialization.internal.ShortSerializer",
            "kotlin.Byte": "kotlinx.serialization.internal.ByteSerializer",
            "java.lang.Byte": "kotlinx.serialization.internal.ByteSerializer",
            "kotlin.jvm.internal.ByteCompanionObject": "kotlinx.serialization.internal.ByteSerializer",
            "kotlin.Char": "kotlinx.serialization.internal.CharSerializer",
            "java.lang.Character": "kotlinx.serialization.internal.CharSerializer",
            "kotlin.jvm.internal.CharCompanionObject": "kotlinx.serialization.internal.CharSerializer",
            "kotlin.Unit": "kotlinx.serialization.internal.UnitSerializer",
            "kotlin.jvm.internal.UnitCompanionObject": "kotlinx.serialization.internal.UnitSerializer",
        ]
        if let primitive = primitives[name] {
            return allocateForeign(primitive, NSNull())
        }
        var nested: [UInt32] = []
        for projectionHandle in arguments {
            guard let projection = payload(at: projectionHandle, as: NativeKTypeProjection.self) else { continue }
            if let inner = serializerHandle(forType: projection.ktype) {
                nested.append(inner)
            } else {
                nested.append(allocateForeign("kotlinx.serialization.internal.UnitSerializer", NSNull()))
            }
        }
        let generated = name + "$$serializer"
        switch name {
        case "kotlin.collections.List", "kotlin.collections.MutableList", "java.util.ArrayList", "java.util.List":
            if let element = nested.first {
                return allocateForeign(
                    "kotlinx.serialization.internal.ArrayListSerializer",
                    NativeSerializerBox(first: element)
                )
            }
        case "kotlin.collections.Set", "kotlin.collections.MutableSet", "java.util.LinkedHashSet", "java.util.HashSet":
            if let element = nested.first {
                return allocateForeign(
                    "kotlinx.serialization.internal.LinkedHashSetSerializer",
                    NativeSerializerBox(first: element)
                )
            }
        case "kotlin.collections.Map", "kotlin.collections.MutableMap", "java.util.LinkedHashMap":
            if nested.count >= 2 {
                return allocateForeign(
                    "kotlinx.serialization.internal.LinkedHashMapSerializer",
                    NativeSerializerBox(first: nested[0], second: nested[1])
                )
            }
        default:
            if hasDexClass(generated) {
                return singleton(of: generated)
            }
        }
        if hasDexClass(generated) {
            return singleton(of: generated)
        }
        return nil
    }

    // MARK: JsonElement

    private func installJsonElementStandIns() {
        for owner in ["kotlinx.serialization.json.JsonElementKt", "kotlinx.serialization.json.JsonElementBuildersKt"] {
            register("\(owner).JsonPrimitive(Ljava/lang/String;)Lkotlinx/serialization/json/JsonPrimitive;") { vm, args in
                .object(vm.jsonStringHandle(vm.text(args, 0)))
            }
            register("\(owner).JsonPrimitive(Ljava/lang/Number;)Lkotlinx/serialization/json/JsonPrimitive;") { vm, args in
                .object(vm.jsonNumberHandle(vm.textOf(vm.handle(args, 0))))
            }
            register("\(owner).JsonPrimitive(Ljava/lang/Boolean;)Lkotlinx/serialization/json/JsonPrimitive;") { vm, args in
                .object(vm.jsonBooleanHandle(vm.boolOf(vm.handle(args, 0))))
            }
            register("\(owner).JsonPrimitive(Ljava/lang/Object;)Lkotlinx/serialization/json/JsonPrimitive;") { vm, args in
                let handle = vm.handle(args, 0)
                if let text = vm.string(at: handle) {
                    return .object(vm.jsonStringHandle(text))
                }
                if vm.payload(at: handle, as: NativeBox.self) != nil || vm.payload(at: handle, as: NativeLongBox.self) != nil || vm.payload(at: handle, as: NativeDoubleBox.self) != nil {
                    if vm.payload(at: handle, as: NativeBox.self)?.bits == 0 || vm.payload(at: handle, as: NativeBox.self)?.bits == 1 {
                        // A Boolean box is a NativeBox too; its class decides.
                        if case .instance(let instance)? = vm.object(at: handle), instance.className == "java.lang.Boolean" {
                            return .object(vm.jsonBooleanHandle(vm.boolOf(handle)))
                        }
                    }
                    return .object(vm.jsonNumberHandle(vm.textOf(handle)))
                }
                return .object(vm.jsonStringHandle(vm.textOf(handle)))
            }
        }
        for owner in ["kotlinx.serialization.json.JsonElementKt", "kotlinx.serialization.json.JsonPrimitive"] {
            let accessors: [(String, String)] = [
                ("getContent", "string"),
                ("getContentOrNull", "string"),
                ("getInt", "int"),
                ("getIntOrNull", "int"),
                ("getLong", "long"),
                ("getLongOrNull", "long"),
                ("getDouble", "double"),
                ("getDoubleOrNull", "double"),
                ("getFloat", "float"),
                ("getBoolean", "boolean"),
                ("getBooleanOrNull", "boolean"),
            ]
            for (method, kind) in accessors {
                let returnType: String
                switch method {
                case "getContent", "getContentOrNull": returnType = "Ljava/lang/String;"
                case "getInt": returnType = "I"
                case "getIntOrNull": returnType = "Ljava/lang/Integer;"
                case "getLong": returnType = "J"
                case "getLongOrNull": returnType = "Ljava/lang/Long;"
                case "getDouble": returnType = "D"
                case "getDoubleOrNull": returnType = "Ljava/lang/Double;"
                case "getFloat": returnType = "F"
                default: returnType = "Z"
                }
                register("\(owner).\(method)()\(returnType)") { vm, args in
                    let handle = vm.handle(args, 0)
                    let optional = method.hasSuffix("OrNull")
                    guard let json = vm.jsonElement(at: handle), json.kind == .string || json.kind == .number || json.kind == .boolean else {
                        return optional ? .object(0) : .int(0)
                    }
                    switch kind {
                    case "string":
                        if optional && json.kind != .string { return .object(0) }
                        return .object(vm.stringHandle(json.content))
                    case "int":
                        if optional {
                            guard vm.jsonPrimitiveText(handle).flatMap({ Int32($0) }) != nil else { return .object(0) }
                            return .object(vm.boxedInt(vm.primitiveInt(handle)))
                        }
                        return .int(vm.primitiveInt(handle))
                    case "long":
                        if optional {
                            guard vm.jsonPrimitiveText(handle).flatMap({ Int64($0) }) != nil else { return .object(0) }
                            return .object(vm.boxedLong(vm.primitiveLong(handle)))
                        }
                        return .long(vm.primitiveLong(handle))
                    case "double":
                        if optional { return .object(vm.boxedDouble(vm.primitiveDouble(handle))) }
                        return .double(vm.primitiveDouble(handle))
                    case "float":
                        return .float(Float(vm.primitiveDouble(handle)))
                    default:
                        if optional { return .object(vm.boxedBoolean(vm.primitiveBoolean(handle))) }
                        return .int(vm.primitiveBoolean(handle) ? 1 : 0)
                    }
                }
            }
            register("\(owner).isString()Z") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)) else { return .int(0) }
                return .int(json.kind == .string ? 1 : 0)
            }
            register("\(owner).getId()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.textOf(vm.handle(args, 0))))
            }
        }

        for owner in ["kotlinx.serialization.json.JsonElementKt", "kotlinx.serialization.json.JsonObject", "kotlinx.serialization.json.JsonArray", "kotlinx.serialization.json.JsonPrimitive"] {
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.jsonText(from: vm.handle(args, 0))))
            }
        }

        for (method, returnType) in [
            ("getContent", "Ljava/lang/String;"),
            ("getContentOrNull", "Ljava/lang/String;"),
            ("getInt", "I"),
            ("getIntOrNull", "Ljava/lang/Integer;"),
            ("getLong", "J"),
            ("getLongOrNull", "Ljava/lang/Long;"),
            ("getDouble", "D"),
            ("getDoubleOrNull", "Ljava/lang/Double;"),
            ("getFloat", "F"),
            ("getBoolean", "Z"),
            ("getBooleanOrNull", "Ljava/lang/Boolean;"),
        ] {
            register("kotlinx.serialization.json.JsonElementKt.\(method)(Lkotlinx/serialization/json/JsonPrimitive;)\(returnType)") { vm, args in
                let handle = vm.handle(args, 0)
                guard let json = vm.jsonElement(at: handle), json.kind == .string || json.kind == .number || json.kind == .boolean else {
                    return method.hasSuffix("OrNull") ? .object(0) : .int(0)
                }
                switch method {
                case "getContent":
                    return .object(vm.stringHandle(json.content))
                case "getContentOrNull":
                    return json.kind == .string ? .object(vm.stringHandle(json.content)) : .object(0)
                case "getInt":
                    return .int(vm.primitiveInt(handle))
                case "getIntOrNull":
                    return vm.jsonPrimitiveText(handle).flatMap { Int32($0) }
                        .map { _ in RuntimeValue.object(vm.boxedInt(vm.primitiveInt(handle))) } ?? .object(0)
                case "getLong":
                    return .long(vm.primitiveLong(handle))
                case "getLongOrNull":
                    return vm.jsonPrimitiveText(handle).flatMap { Int64($0) }
                        .map { _ in RuntimeValue.object(vm.boxedLong(vm.primitiveLong(handle))) } ?? .object(0)
                case "getDouble":
                    return .double(vm.primitiveDouble(handle))
                case "getDoubleOrNull":
                    return .object(vm.boxedDouble(vm.primitiveDouble(handle)))
                case "getFloat":
                    return .float(Float(vm.primitiveDouble(handle)))
                case "getBoolean":
                    return .int(vm.primitiveBoolean(handle) ? 1 : 0)
                default:
                    return .object(vm.boxedBoolean(vm.primitiveBoolean(handle)))
                }
            }
        }

        register("kotlinx.serialization.json.JsonElementKt.getJsonObject(Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonObject;") { vm, args in
            let handle = vm.handle(args, 0)
            guard let json = vm.jsonElement(at: handle), json.kind == .object else { return .object(0) }
            return .object(handle)
        }
        register("kotlinx.serialization.json.JsonElementKt.getJsonArray(Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonArray;") { vm, args in
            let handle = vm.handle(args, 0)
            guard let json = vm.jsonElement(at: handle), json.kind == .array else { return .object(0) }
            return .object(handle)
        }
        register("kotlinx.serialization.json.JsonElementKt.getJsonPrimitive(Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonPrimitive;") { vm, args in
            let handle = vm.handle(args, 0)
            guard let json = vm.jsonElement(at: handle), json.kind == .string || json.kind == .number || json.kind == .boolean else { return .object(0) }
            return .object(handle)
        }
        register("kotlinx.serialization.json.JsonElementKt.getJsonNull(Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonNull;") { vm, args in
            let handle = vm.handle(args, 0)
            guard let json = vm.jsonElement(at: handle), json.kind == .null else { return .object(0) }
            return .object(handle)
        }

        // JsonObject: the string-keyed map its class is.
        for owner in ["kotlinx.serialization.json.JsonObject", "kotlinx.serialization.json.JsonObject$Companion"] {
            register("\(owner).get(Ljava/lang/String;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else { return .object(0) }
                return .object(json.member(vm.text(args, 1)) ?? 0)
            }
            register("\(owner).get(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else { return .object(0) }
                return .object(json.member(vm.textOf(vm.handle(args, 1))) ?? 0)
            }
            register("\(owner).containsKey(Ljava/lang/Object;)Z") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else { return .int(0) }
                return .int(json.member(vm.textOf(vm.handle(args, 1))) != nil ? 1 : 0)
            }
            register("\(owner).getOrDefault(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else { return .object(vm.handle(args, 2)) }
                return .object(json.member(vm.textOf(vm.handle(args, 1))) ?? vm.handle(args, 2))
            }
            register("\(owner).size()I") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else { return .int(0) }
                return .int(Int32(json.members.count))
            }
            register("\(owner).isEmpty()Z") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else { return .int(1) }
                return .int(json.members.isEmpty ? 1 : 0)
            }
            register("\(owner).keySet()Ljava/util/Set;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else {
                    return .object(vm.listHandle([]))
                }
                return .object(vm.listHandle(json.members.map { vm.stringHandle($0.key) }))
            }
            register("\(owner).getKeys()Ljava/util/Set;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else {
                    return .object(vm.listHandle([]))
                }
                return .object(vm.listHandle(json.members.map { vm.stringHandle($0.key) }))
            }
            register("\(owner).values()Ljava/util/Collection;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else {
                    return .object(vm.listHandle([]))
                }
                return .object(vm.listHandle(json.members.map { $0.value }))
            }
            register("\(owner).getValues()Ljava/util/Collection;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else {
                    return .object(vm.listHandle([]))
                }
                return .object(vm.listHandle(json.members.map { $0.value }))
            }
            register("\(owner).iterator()Ljava/util/Iterator;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .object else {
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator([])))
                }
                let entries = json.members.map { member -> UInt32 in
                    let entry = NativeMapEntry(key: vm.stringHandle(member.key), value: member.value)
                    return vm.allocateForeign("kotlinx.serialization.json.JsonObjectEntry", entry)
                }
                return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(entries)))
            }
        }
        for owner in ["kotlinx.serialization.json.JsonObject$Entry", "kotlinx.serialization.json.JsonObjectEntry", "java.util.Map$Entry"] {
            register("\(owner).getKey()Ljava/lang/Object;") { vm, args in
                guard let entry = vm.payload(at: vm.handle(args, 0), as: NativeMapEntry.self) else { return .object(0) }
                return .object(entry.key)
            }
            register("\(owner).getValue()Ljava/lang/Object;") { vm, args in
                guard let entry = vm.payload(at: vm.handle(args, 0), as: NativeMapEntry.self) else { return .object(0) }
                return .object(entry.value)
            }
        }

        // JsonArray: the list its class is.
        for owner in ["kotlinx.serialization.json.JsonArray", "kotlinx.serialization.json.JsonArray$Companion"] {
            register("\(owner).size()I") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else { return .int(0) }
                return .int(Int32(json.elements.count))
            }
            register("\(owner).isEmpty()Z") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else { return .int(1) }
                return .int(json.elements.isEmpty ? 1 : 0)
            }
            register("\(owner).get(I)Lkotlinx/serialization/json/JsonElement;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else { return .object(0) }
                let index = Int(vm.int(args, 1))
                guard json.elements.indices.contains(index) else { return .object(0) }
                return .object(json.elements[index])
            }
            register("\(owner).get(I)Ljava/lang/Object;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else { return .object(0) }
                let index = Int(vm.int(args, 1))
                guard json.elements.indices.contains(index) else { return .object(0) }
                return .object(json.elements[index])
            }
            register("\(owner).iterator()Ljava/util/Iterator;") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else {
                    return .object(vm.allocateForeign("java.util.Iterator", NativeIterator([])))
                }
                return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(json.elements)))
            }
            register("\(owner).contains(Ljava/lang/Object;)Z") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else { return .int(0) }
                return .int(json.elements.contains(vm.handle(args, 1)) ? 1 : 0)
            }
            register("\(owner).indexOf(Ljava/lang/Object;)I") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)), json.kind == .array else { return .int(-1) }
                return .int(Int32(json.elements.firstIndex(of: vm.handle(args, 1)) ?? -1))
            }
        }

        // JsonObjectBuilder and JsonArrayBuilder
        register("kotlinx.serialization.json.JsonObjectBuilder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JsonObjectBuilder.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeJson(kind: .object)
            return .void
        }
        register("kotlinx.serialization.json.JsonArrayBuilder.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JsonArrayBuilder.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeJson(kind: .array)
            return .void
        }

        let objectBuilder = "kotlinx.serialization.json.JsonObjectBuilder"
        let builderType = "Lkotlinx/serialization/json/JsonObjectBuilder;"
        register("\(objectBuilder).put(Ljava/lang/String;Lkotlinx/serialization/json/JsonElement;)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.handle(args, 2))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;Ljava/lang/String;)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonStringHandle(vm.text(args, 2)))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;Ljava/lang/Number;)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonNumberHandle(vm.textOf(vm.handle(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;Ljava/lang/Boolean;)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonBooleanHandle(vm.boolOf(vm.handle(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;Z)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonBooleanHandle(vm.int(args, 2) != 0))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;I)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonNumberHandle(String(vm.int(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;J)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonNumberHandle(String(vm.long(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;D)\(builderType)") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonNumberHandle(String(vm.double(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(objectBuilder).put(Ljava/lang/String;Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            guard let json = vm.jsonElement(at: vm.handle(args, 0)) else { return .object(0) }
            let previous = json.member(vm.text(args, 1)) ?? 0
            json.setMember(vm.text(args, 1), vm.handle(args, 2))
            return .object(previous)
        }
        register("\(objectBuilder).build()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            .object(vm.handle(args, 0))
        }

        let arrayBuilder = "kotlinx.serialization.json.JsonArrayBuilder"
        let arrayBuilderType = "Lkotlinx/serialization/json/JsonArrayBuilder;"
        for (method, kind) in [
            ("add(Lkotlinx/serialization/json/JsonElement;)Z", "element"),
            ("add(Ljava/lang/String;)Z", "string"),
            ("add(Ljava/lang/Number;)Z", "number"),
            ("add(Ljava/lang/Boolean;)Z", "boolean"),
            ("add(Z)Z", "booleanValue"),
        ] {
            register("\(arrayBuilder).\(method)") { vm, args in
                guard let json = vm.jsonElement(at: vm.handle(args, 0)) else { return .int(0) }
                let value: UInt32
                switch kind {
                case "element": value = vm.handle(args, 1)
                case "string": value = vm.jsonStringHandle(vm.text(args, 1))
                case "number": value = vm.jsonNumberHandle(vm.textOf(vm.handle(args, 1)))
                case "boolean": value = vm.jsonBooleanHandle(vm.boolOf(vm.handle(args, 1)))
                default: value = vm.jsonBooleanHandle(vm.int(args, 1) != 0)
                }
                json.elements.append(value)
                return .int(1)
            }
        }
        register("\(arrayBuilder).build()Lkotlinx/serialization/json/JsonArray;") { vm, args in
            .object(vm.handle(args, 0))
        }
        let builders = "kotlinx.serialization.json.JsonElementBuildersKt"
        let builderParameter = "(Lkotlinx/serialization/json/JsonObjectBuilder;Ljava/lang/String;"
        register("\(builders).put\(builderParameter)Ljava/lang/String;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonStringHandle(vm.text(args, 2)))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(builders).put\(builderParameter)Ljava/lang/Number;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonNumberHandle(vm.textOf(vm.handle(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(builders).put\(builderParameter)Ljava/lang/Boolean;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.jsonBooleanHandle(vm.boolOf(vm.handle(args, 2))))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(builders).put\(builderParameter)Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            if let json = vm.jsonElement(at: vm.handle(args, 0)) {
                json.setMember(vm.text(args, 1), vm.handle(args, 2))
            }
            return .object(vm.handle(args, 0))
        }
        register("kotlinx.serialization.json.JsonElementBuildersKt.buildJsonObject(Lkotlin/jvm/functions/Function1;)Lkotlinx/serialization/json/JsonObject;") { vm, args in            let builder = vm.allocateForeign(objectBuilder, NativeJson(kind: .object))
            let lambda = vm.handle(args, 0)
            _ = try? vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: lambda, arguments: [.object(builder)])
            return .object(builder)
        }
        register("kotlinx.serialization.json.JsonElementBuildersKt.buildJsonArray(Lkotlin/jvm/functions/Function1;)Lkotlinx/serialization/json/JsonArray;") { vm, args in
            let builder = vm.allocateForeign(arrayBuilder, NativeJson(kind: .array))
            let lambda = vm.handle(args, 0)
            _ = try? vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: lambda, arguments: [.object(builder)])
            return .object(builder)
        }
        register("kotlinx.serialization.json.JsonElementBuildersKt.putJsonObject(Lkotlinx/serialization/json/JsonObjectBuilder;Ljava/lang/String;Lkotlin/jvm/functions/Function1;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            let builder = vm.allocateForeign(objectBuilder, NativeJson(kind: .object))
            _ = try? vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: vm.handle(args, 2), arguments: [.object(builder)])
            if let parent = vm.jsonElement(at: vm.handle(args, 0)) {
                parent.setMember(vm.text(args, 1), builder)
            }
            return .object(builder)
        }
        register("kotlinx.serialization.json.JsonElementBuildersKt.putJsonArray(Lkotlinx/serialization/json/JsonObjectBuilder;Ljava/lang/String;Lkotlin/jvm/functions/Function1;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
            let builder = vm.allocateForeign(arrayBuilder, NativeJson(kind: .array))
            _ = try? vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: vm.handle(args, 2), arguments: [.object(builder)])
            if let parent = vm.jsonElement(at: vm.handle(args, 0)) {
                parent.setMember(vm.text(args, 1), builder)
            }
            return .object(builder)
        }
        register("kotlinx.serialization.json.JsonElementBuildersKt.addJsonObject(Lkotlinx/serialization/json/JsonArrayBuilder;Lkotlin/jvm/functions/Function1;)Z") { vm, args in
            let builder = vm.allocateForeign(objectBuilder, NativeJson(kind: .object))
            _ = try? vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: vm.handle(args, 1), arguments: [.object(builder)])
            vm.jsonElement(at: vm.handle(args, 0))?.elements.append(builder)
            return .int(1)
        }
        register("kotlinx.serialization.json.JsonElementBuildersKt.addJsonArray(Lkotlinx/serialization/json/JsonArrayBuilder;Lkotlin/jvm/functions/Function1;)Z") { vm, args in
            let builder = vm.allocateForeign(arrayBuilder, NativeJson(kind: .array))
            _ = try? vm.call(method: "invoke", descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;", on: vm.handle(args, 1), arguments: [.object(builder)])
            vm.jsonElement(at: vm.handle(args, 0))?.elements.append(builder)
            return .int(1)
        }

        // JsonNull
        register("kotlinx.serialization.json.JsonNull.toString()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("null"))
        }
        _ = arrayBuilderType
    }

    // MARK: Json builder

    private func installJsonBuilderStandIns() {
        register("kotlinx.serialization.json.JsonKt.Json(Lkotlin/jvm/functions/Function1;)Lkotlinx/serialization/json/Json;") { vm, args in
            let builder = vm.allocateForeign("kotlinx.serialization.json.JsonBuilder", NativeJsonBuilder())
            if vm.handle(args, 0) != 0 {
                _ = try? vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                    on: vm.handle(args, 0),
                    arguments: [.object(builder)]
                )
            }
            return .object(vm.allocateForeign("kotlinx.serialization.json.Json", NativeJsonBuilder()))
        }
        register("kotlinx.serialization.json.JsonKt.Json$default(Lkotlinx/serialization/json/Json;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)Lkotlinx/serialization/json/Json;") { vm, args in
            // With the action left out, the base format is the one asked for.
            if vm.int(args, 2) & 2 != 0 { return .object(vm.handle(args, 0)) }
            let builder = vm.allocateForeign("kotlinx.serialization.json.JsonBuilder", NativeJsonBuilder())
            if vm.handle(args, 1) != 0 {
                _ = try? vm.call(
                    method: "invoke",
                    descriptor: "(Ljava/lang/Object;)Ljava/lang/Object;",
                    on: vm.handle(args, 1),
                    arguments: [.object(builder)]
                )
            }
            return .object(vm.allocateForeign("kotlinx.serialization.json.Json", NativeJsonBuilder()))
        }
        let builder = "kotlinx.serialization.json.JsonBuilder"
        for property in [
            "ignoreUnknownKeys", "isLenient", "coerceInputValues", "explicitNulls", "encodeDefaults",
            "prettyPrint", "allowStructuredMapKeys", "useArrayPolymorphism", "allowSpecialFloatingPointValues",
        ] {
            register("\(builder).set\(property.prefix(1).uppercased())\(property.dropFirst())(Z)V") { _, _ in .void }
            register("\(builder).get\(property.prefix(1).uppercased())\(property.dropFirst())()Z") { _, _ in .int(0) }
        }
        register("\(builder).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("JsonBuilder.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeJsonBuilder()
            return .void
        }
    }

    // MARK: Json format

    private func installJsonFormatStandIns() {
        for owner in [
            "kotlinx.serialization.json.Json",
            "kotlinx.serialization.json.Json$Default",
            "kotlinx.serialization.json.JsonImpl",
            "android.app.Application",
        ] {
            register("\(owner).parseToJsonElement(Ljava/lang/String;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
                .object(try vm.jsonHandle(fromText: vm.text(args, 1)))
            }
            register("\(owner).decodeFromString(Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
                .object(try vm.jsonHandle(fromText: vm.text(args, 1)))
            }
            register("\(owner).decodeFromString(Lkotlinx/serialization/DeserializationStrategy;Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
                let element = try vm.jsonHandle(fromText: vm.text(args, 2))
                return try vm.decodeSerializable(vm.handle(args, 1), element: element)
            }
            register("\(owner).decodeFromJsonElement(Lkotlinx/serialization/DeserializationStrategy;Lkotlinx/serialization/json/JsonElement;)Ljava/lang/Object;") { vm, args in
                let element = vm.handle(args, 2)
                return try vm.decodeSerializable(vm.handle(args, 1), element: element == 0 ? vm.jsonNullHandle() : element)
            }
            register("\(owner).encodeToJsonElement(Lkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;)Lkotlinx/serialization/json/JsonElement;") { vm, args in
                .object(try vm.encodeSerializable(vm.handle(args, 1), value: vm.handle(args, 2)))
            }
            register("\(owner).encodeToString(Lkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
                let element = try vm.encodeSerializable(vm.handle(args, 1), value: vm.handle(args, 2))
                return .object(vm.stringHandle(vm.jsonText(from: element)))
            }
        }
        for owner in [
            "kotlinx.serialization.json.okio.OkioStreamsKt",
            "kotlinx.serialization.json.internal.StreamsKt",
        ] {
            register("\(owner).decodeFromBufferedSource(Lkotlinx/serialization/json/Json;Lkotlinx/serialization/DeserializationStrategy;Lokio/BufferedSource;)Ljava/lang/Object;") { vm, args in
                let sourceHandle = vm.handle(args, 2)
                var text = ""
                if let source = vm.payload(at: sourceHandle, as: NativeSource.self) {
                    text = String(decoding: source.data, as: UTF8.self)
                    source.offset = source.data.count
                } else if let data = vm.payload(at: sourceHandle, as: Data.self) {
                    text = String(decoding: data, as: UTF8.self)
                } else if let textValue = vm.string(at: sourceHandle) {
                    text = textValue
                }
                let element = try vm.jsonHandle(fromText: text)
                return try vm.decodeSerializable(vm.handle(args, 1), element: element)
            }
            register("\(owner).decodeFromStream(Lkotlinx/serialization/json/Json;Lkotlinx/serialization/DeserializationStrategy;Ljava/io/InputStream;)Ljava/lang/Object;") { vm, args in
                let streamHandle = vm.handle(args, 2)
                var text = ""
                if let data = vm.payload(at: streamHandle, as: Data.self) {
                    text = String(decoding: data, as: UTF8.self)
                } else if let source = vm.payload(at: streamHandle, as: NativeSource.self) {
                    text = String(decoding: source.data, as: UTF8.self)
                }
                let element = try vm.jsonHandle(fromText: text)
                return try vm.decodeSerializable(vm.handle(args, 1), element: element)
            }
            register("\(owner).decodeFromBufferedSource$default(Lkotlinx/serialization/json/Json;Lkotlinx/serialization/DeserializationStrategy;Lokio/BufferedSource;ILjava/lang/Object;)Ljava/lang/Object;") { vm, args in
                var text = ""
                if let source = vm.payload(at: vm.handle(args, 2), as: NativeSource.self) {
                    text = String(decoding: source.data, as: UTF8.self)
                }
                let element = try vm.jsonHandle(fromText: text)
                return try vm.decodeSerializable(vm.handle(args, 1), element: element)
            }
            register("\(owner).encodeToBufferedSink(Lkotlinx/serialization/json/Json;Lkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;Lokio/BufferedSink;)V") { vm, args in
                let element = try vm.encodeSerializable(vm.handle(args, 1), value: vm.handle(args, 2))
                let text = vm.jsonText(from: element)
                if let sink = vm.payload(at: vm.handle(args, 3), as: NativeSource.self) {
                    sink.data = Data(text.utf8)
                    sink.persist()
                }
                return .void
            }
        }
    }
}

final class NativeJsonBuilder {
    var ignoreUnknownKeys = false
}

final class NativeMapEntry {
    let key: UInt32
    let value: UInt32

    init(key: UInt32, value: UInt32) {
        self.key = key
        self.value = value
    }
}



// MARK: - Decoders, encoders and the library's own serializers

extension VirtualMachine {
    func elementText(_ handle: UInt32) -> String {
        if handle == 0 { return "" }
        if let json = jsonElement(at: handle), json.kind == .string || json.kind == .number || json.kind == .boolean {
            return json.content
        }
        if let text = string(at: handle) { return text }
        return ""
    }

    func elementInt(_ handle: UInt32) -> Int32 {
        handle == 0 ? 0 : primitiveInt(handle)
    }

    func elementLong(_ handle: UInt32) -> Int64 {
        handle == 0 ? 0 : primitiveLong(handle)
    }

    func elementDouble(_ handle: UInt32) -> Double {
        handle == 0 ? 0 : primitiveDouble(handle)
    }

    func elementBoolean(_ handle: UInt32) -> Bool {
        handle == 0 ? false : primitiveBoolean(handle)
    }

    func elementChar(_ handle: UInt32) -> Int32 {
        let text = elementText(handle)
        guard let scalar = text.unicodeScalars.first else { return 0 }
        return Int32(scalar.value)
    }

    func runtimeHandle(_ value: RuntimeValue) -> UInt32 {
        switch value {
        case .object(let handle): return handle
        case .int(let number): return boxedInt(number)
        case .long(let number): return boxedLong(number)
        case .double(let number): return boxedDouble(number)
        case .float(let number): return boxedFloat(number)
        case .void: return 0
        }
    }

    private func installSerializerStandIns() {
        installDecoderStandIns()
        installEncoderStandIns()
        installBuiltInSerializers()
    }

    private func installDecoderStandIns() {
        let decoder = "kotlinx.serialization.json.internal.JsonTreeDecoder"
        let descriptorType = "Lkotlinx/serialization/descriptors/SerialDescriptor;"
        let composite = "Lkotlinx/serialization/encoding/CompositeDecoder;"

        register("\(decoder).beginStructure(\(descriptorType))\(composite)") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "beginStructure")
            payload.descriptor = vm.handle(args, 1)
            payload.lastIndex = -1
            return .object(vm.handle(args, 0))
        }
        register("\(decoder).decodeElementIndex(\(descriptorType))I") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeElementIndex")
            let names = vm.descriptorNames(vm.handle(args, 1))
            guard let object = vm.jsonElement(at: payload.element), object.kind == .object else {
                return .int(-1)
            }
            var index = payload.lastIndex + 1
            while index < names.count {
                if object.member(names[index]) != nil {
                    payload.lastIndex = index
                    return .int(Int32(index))
                }
                index += 1
            }
            payload.lastIndex = names.count
            return .int(-1)
        }
        register("\(decoder).decodeSequentially()Z") { _, _ in .int(0) }
        register("\(decoder).decodeCollectionSize(\(descriptorType))I") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeCollectionSize")
            guard let json = vm.jsonElement(at: payload.element), json.kind == .array else { return .int(0) }
            return .int(Int32(json.elements.count))
        }
        register("\(decoder).decodeStringElement(\(descriptorType)I)Ljava/lang/String;") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .object(vm.stringHandle(vm.elementText(element)))
        }
        register("\(decoder).decodeIntElement(\(descriptorType)I)I") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .int(vm.elementInt(element))
        }
        register("\(decoder).decodeLongElement(\(descriptorType)I)J") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .long(vm.elementLong(element))
        }
        register("\(decoder).decodeBooleanElement(\(descriptorType)I)Z") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .int(vm.elementBoolean(element) ? 1 : 0)
        }
        register("\(decoder).decodeFloatElement(\(descriptorType)I)F") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .float(Float(vm.elementDouble(element)))
        }
        register("\(decoder).decodeDoubleElement(\(descriptorType)I)D") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .double(vm.elementDouble(element))
        }
        register("\(decoder).decodeByteElement(\(descriptorType)I)B") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .int(Int32(Int8(truncatingIfNeeded: vm.elementInt(element))))
        }
        register("\(decoder).decodeShortElement(\(descriptorType)I)S") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .int(Int32(Int16(truncatingIfNeeded: vm.elementInt(element))))
        }
        register("\(decoder).decodeCharElement(\(descriptorType)I)C") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .int(vm.elementChar(element))
        }
        register("\(decoder).decodeSerializableElement(\(descriptorType)ILkotlinx/serialization/DeserializationStrategy;)Ljava/lang/Object;") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return try vm.decodeSerializable(vm.handle(args, 3), element: element == 0 ? vm.jsonNullHandle() : element)
        }
        register("\(decoder).decodeNullableSerializableElement(\(descriptorType)ILkotlinx/serialization/DeserializationStrategy;)Ljava/lang/Object;") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            if element == 0 { return .object(0) }
            if let json = vm.jsonElement(at: element), json.kind == .null { return .object(0) }
            return try vm.decodeSerializable(vm.handle(args, 3), element: element)
        }
        register("\(decoder).decodeInlineElement(\(descriptorType)I)Ljava/lang/Object;") { vm, args in
            let (element, _) = vm.elementFor(args, 1, 2)
            return .object(element)
        }
        for owner in [decoder, "kotlinx.serialization.encoding.CompositeDecoder"] {
            register("\(owner).decodeSerializableElement(\(descriptorType)ILkotlinx/serialization/DeserializationStrategy;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let (element, _) = vm.elementFor(args, 1, 2)
                if element == 0 { return .object(vm.handle(args, 4)) }
                return try vm.decodeSerializable(vm.handle(args, 3), element: element)
            }
            register("\(owner).decodeNullableSerializableElement(\(descriptorType)ILkotlinx/serialization/DeserializationStrategy;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let (element, _) = vm.elementFor(args, 1, 2)
                if element == 0 { return .object(vm.handle(args, 4)) }
                if let json = vm.jsonElement(at: element), json.kind == .null { return .object(vm.handle(args, 4)) }
                return try vm.decodeSerializable(vm.handle(args, 3), element: element)
            }
        }
        register("\(decoder).endStructure(\(descriptorType))V") { _, _ in .void }
        register("\(decoder).decodeNotNullMark()Z") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeNotNullMark")
            guard let json = vm.jsonElement(at: payload.element) else { return .int(0) }
            return .int(json.kind == .null ? 0 : 1)
        }
        register("\(decoder).decodeNull()Ljava/lang/Object;") { _, _ in .object(0) }
        register("\(decoder).decodeSerializableValue(Lkotlinx/serialization/DeserializationStrategy;)Ljava/lang/Object;") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeSerializableValue")
            return try vm.decodeSerializable(vm.handle(args, 1), element: payload.element)
        }
        register("\(decoder).decodeInline(Lkotlinx/serialization/DeserializationStrategy;)Ljava/lang/Object;") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeInline")
            return try vm.decodeSerializable(vm.handle(args, 1), element: payload.element)
        }
        register("\(decoder).decodeString()Ljava/lang/String;") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeString")
            return .object(vm.stringHandle(vm.elementText(payload.element)))
        }
        register("\(decoder).decodeInt()I") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeInt")
            return .int(vm.elementInt(payload.element))
        }
        register("\(decoder).decodeLong()J") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeLong")
            return .long(vm.elementLong(payload.element))
        }
        register("\(decoder).decodeBoolean()Z") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeBoolean")
            return .int(vm.elementBoolean(payload.element) ? 1 : 0)
        }
        register("\(decoder).decodeFloat()F") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeFloat")
            return .float(Float(vm.elementDouble(payload.element)))
        }
        register("\(decoder).decodeDouble()D") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeDouble")
            return .double(vm.elementDouble(payload.element))
        }
        register("\(decoder).decodeByte()B") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeByte")
            return .int(Int32(Int8(truncatingIfNeeded: vm.elementInt(payload.element))))
        }
        register("\(decoder).decodeShort()S") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeShort")
            return .int(Int32(Int16(truncatingIfNeeded: vm.elementInt(payload.element))))
        }
        register("\(decoder).decodeChar()C") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeChar")
            return .int(vm.elementChar(payload.element))
        }
        register("\(decoder).decodeEnum(Lkotlinx/serialization/descriptors/SerialDescriptor;)Ljava/lang/Object;") { vm, args in
            let payload = try vm.jsonDecoder(args, 0, "decodeEnum")
            return .int(vm.elementInt(payload.element))
        }
    }

    private func installEncoderStandIns() {
        let encoder = "kotlinx.serialization.json.internal.JsonTreeEncoder"
        let descriptorType = "Lkotlinx/serialization/descriptors/SerialDescriptor;"
        let composite = "Lkotlinx/serialization/encoding/CompositeEncoder;"

        register("\(encoder).beginStructure(\(descriptorType))\(composite)") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "beginStructure")
            payload.descriptor = vm.handle(args, 1)
            if payload.container == 0 {
                payload.container = vm.allocateForeign("kotlinx.serialization.json.JsonObject", NativeJson(kind: .object))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(encoder).beginCollection(\(descriptorType)I)\(composite)") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "beginCollection")
            payload.descriptor = vm.handle(args, 1)
            payload.isCollection = true
            if payload.container == 0 {
                payload.container = vm.allocateForeign("kotlinx.serialization.json.JsonArray", NativeJson(kind: .array))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(encoder).endStructure(\(descriptorType))V") { _, _ in .void }
        register("\(encoder).shouldEncodeElementDefault(\(descriptorType)I)Z") { _, _ in .int(0) }

        register("\(encoder).encodeStringElement(\(descriptorType)ILjava/lang/String;)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeStringElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonStringHandle(vm.text(args, 3)))
            return .void
        }
        register("\(encoder).encodeIntElement(\(descriptorType)II)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeIntElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonNumberHandle(String(vm.int(args, 3))))
            return .void
        }
        register("\(encoder).encodeLongElement(\(descriptorType)IJ)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeLongElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonNumberHandle(String(vm.long(args, 3))))
            return .void
        }
        register("\(encoder).encodeBooleanElement(\(descriptorType)IZ)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeBooleanElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonBooleanHandle(vm.int(args, 3) != 0))
            return .void
        }
        register("\(encoder).encodeFloatElement(\(descriptorType)IF)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeFloatElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            let value = Float(bitPattern: vm.handle(args, 3))
            vm.writeMember(payload, key: name, value: vm.jsonNumberHandle(String(value)))
            return .void
        }
        register("\(encoder).encodeDoubleElement(\(descriptorType)ID)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeDoubleElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonNumberHandle(String(vm.double(args, 3))))
            return .void
        }
        register("\(encoder).encodeShortElement(\(descriptorType)IS)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeShortElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonNumberHandle(String(Int16(truncatingIfNeeded: vm.int(args, 3)))))
            return .void
        }
        register("\(encoder).encodeByteElement(\(descriptorType)IB)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeByteElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            vm.writeMember(payload, key: name, value: vm.jsonNumberHandle(String(Int8(truncatingIfNeeded: vm.int(args, 3)))))
            return .void
        }
        register("\(encoder).encodeCharElement(\(descriptorType)IC)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeCharElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            let scalar = Unicode.Scalar(vm.handle(args, 3)) ?? " "
            vm.writeMember(payload, key: name, value: vm.jsonStringHandle(String(scalar)))
            return .void
        }
        register("\(encoder).encodeSerializableElement(\(descriptorType)ILkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeSerializableElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            let value = try vm.encodeSerializable(vm.handle(args, 3), value: vm.handle(args, 4))
            vm.writeMember(payload, key: name, value: value)
            return .void
        }
        register("\(encoder).encodeNullableSerializableElement(\(descriptorType)ILkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeNullableSerializableElement")
            let name = vm.memberName(descriptor: vm.handle(args, 1), index: vm.int(args, 2))
            if vm.handle(args, 4) == 0 {
                vm.writeMember(payload, key: name, value: vm.jsonNullHandle())
            } else {
                let value = try vm.encodeSerializable(vm.handle(args, 3), value: vm.handle(args, 4))
                vm.writeMember(payload, key: name, value: value)
            }
            return .void
        }

        register("\(encoder).encodeString(Ljava/lang/String;)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeString")
            payload.value = vm.jsonStringHandle(vm.text(args, 1))
            return .void
        }
        register("\(encoder).encodeInt(I)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeInt")
            payload.value = vm.jsonNumberHandle(String(vm.int(args, 1)))
            return .void
        }
        register("\(encoder).encodeLong(J)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeLong")
            payload.value = vm.jsonNumberHandle(String(vm.long(args, 1)))
            return .void
        }
        register("\(encoder).encodeBoolean(Z)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeBoolean")
            payload.value = vm.jsonBooleanHandle(vm.int(args, 1) != 0)
            return .void
        }
        register("\(encoder).encodeFloat(F)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeFloat")
            payload.value = vm.jsonNumberHandle(String(Float(bitPattern: vm.handle(args, 1))))
            return .void
        }
        register("\(encoder).encodeDouble(D)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeDouble")
            payload.value = vm.jsonNumberHandle(String(vm.double(args, 1)))
            return .void
        }
        register("\(encoder).encodeShort(S)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeShort")
            payload.value = vm.jsonNumberHandle(String(Int16(truncatingIfNeeded: vm.int(args, 1))))
            return .void
        }
        register("\(encoder).encodeByte(B)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeByte")
            payload.value = vm.jsonNumberHandle(String(Int8(truncatingIfNeeded: vm.int(args, 1))))
            return .void
        }
        register("\(encoder).encodeChar(C)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeChar")
            let scalar = Unicode.Scalar(vm.handle(args, 1)) ?? " "
            payload.value = vm.jsonStringHandle(String(scalar))
            return .void
        }
        register("\(encoder).encodeNull()V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeNull")
            payload.value = vm.jsonNullHandle()
            return .void
        }
        register("\(encoder).encodeNotNullMark()V") { _, _ in .void }
        register("\(encoder).encodeSerializableValue(Lkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;)V") { vm, args in
            let payload = try vm.jsonEncoder(args, 0, "encodeSerializableValue")
            payload.value = try vm.encodeSerializable(vm.handle(args, 1), value: vm.handle(args, 2))
            return .void
        }
        register("\(encoder).encodeInline(Lkotlinx/serialization/SerializationStrategy;)Lkotlinx/serialization/encoding/Encoder;") { vm, args in
            .object(vm.handle(args, 0))
        }
    }

    private func installBuiltInSerializers() {
        let decoderType = "(Lkotlinx/serialization/encoding/Decoder;)Ljava/lang/Object;"
        let encoderType = "(Lkotlinx/serialization/encoding/Encoder;Ljava/lang/Object;)V"
        let stringType = "kotlinx.serialization.internal.StringSerializer"
        let intType = "kotlinx.serialization.internal.IntSerializer"
        let longType = "kotlinx.serialization.internal.LongSerializer"
        let doubleType = "kotlinx.serialization.internal.DoubleSerializer"
        let floatType = "kotlinx.serialization.internal.FloatSerializer"
        let booleanType = "kotlinx.serialization.internal.BooleanSerializer"
        let shortType = "kotlinx.serialization.internal.ShortSerializer"
        let byteType = "kotlinx.serialization.internal.ByteSerializer"
        let charType = "kotlinx.serialization.internal.CharSerializer"
        let unitType = "kotlinx.serialization.internal.UnitSerializer"

        register("\(stringType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "StringSerializer.deserialize")
            return .object(vm.stringHandle(vm.elementText(payload.element)))
        }
        register("\(stringType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "StringSerializer.serialize")
            payload.value = vm.jsonStringHandle(vm.textOf(vm.handle(args, 2)))
            return .void
        }
        register("\(intType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "IntSerializer.deserialize")
            return .object(vm.boxedInt(vm.elementInt(payload.element)))
        }
        register("\(intType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "IntSerializer.serialize")
            payload.value = vm.jsonNumberHandle(String(vm.intOf(vm.handle(args, 2))))
            return .void
        }
        register("\(longType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "LongSerializer.deserialize")
            return .object(vm.boxedLong(vm.elementLong(payload.element)))
        }
        register("\(longType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "LongSerializer.serialize")
            payload.value = vm.jsonNumberHandle(String(vm.longOf(vm.handle(args, 2))))
            return .void
        }
        register("\(doubleType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "DoubleSerializer.deserialize")
            return .object(vm.boxedDouble(vm.elementDouble(payload.element)))
        }
        register("\(doubleType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "DoubleSerializer.serialize")
            payload.value = vm.jsonNumberHandle(String(vm.doubleOf(vm.handle(args, 2))))
            return .void
        }
        register("\(floatType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "FloatSerializer.deserialize")
            return .object(vm.boxedFloat(Float(vm.elementDouble(payload.element))))
        }
        register("\(floatType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "FloatSerializer.serialize")
            payload.value = vm.jsonNumberHandle(String(vm.doubleOf(vm.handle(args, 2))))
            return .void
        }
        register("\(booleanType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "BooleanSerializer.deserialize")
            return .object(vm.boxedBoolean(vm.elementBoolean(payload.element)))
        }
        register("\(booleanType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "BooleanSerializer.serialize")
            payload.value = vm.jsonBooleanHandle(vm.boolOf(vm.handle(args, 2)))
            return .void
        }
        register("\(shortType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "ShortSerializer.deserialize")
            return .object(vm.boxedInt(Int32(Int16(truncatingIfNeeded: vm.elementInt(payload.element)))))
        }
        register("\(shortType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "ShortSerializer.serialize")
            payload.value = vm.jsonNumberHandle(String(Int16(truncatingIfNeeded: vm.intOf(vm.handle(args, 2)))))
            return .void
        }
        register("\(byteType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "ByteSerializer.deserialize")
            return .object(vm.boxedInt(Int32(Int8(truncatingIfNeeded: vm.elementInt(payload.element)))))
        }
        register("\(byteType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "ByteSerializer.serialize")
            payload.value = vm.jsonNumberHandle(String(Int8(truncatingIfNeeded: vm.intOf(vm.handle(args, 2)))))
            return .void
        }
        register("\(charType).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "CharSerializer.deserialize")
            return .int(vm.elementChar(payload.element))
        }
        register("\(charType).serialize\(encoderType)") { vm, args in
            let payload = try vm.jsonEncoder(args, 1, "CharSerializer.serialize")
            let scalar = Unicode.Scalar(vm.handle(args, 2)) ?? " "
            payload.value = vm.jsonStringHandle(String(scalar))
            return .void
        }
        register("\(unitType).deserialize\(decoderType)") { vm, _ in
            .object(vm.runtimeInstance("kotlin.Unit"))
        }
        register("\(unitType).serialize\(encoderType)") { _, _ in .void }

        // Lists, sets and maps of serializable things.
        let listType = "kotlinx.serialization.internal.ArrayListSerializer"
        let setType = "kotlinx.serialization.internal.LinkedHashSetSerializer"
        let mapType = "kotlinx.serialization.internal.LinkedHashMapSerializer"

        register("\(listType).<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ArrayListSerializer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSerializerBox(first: vm.handle(args, 1))
            return .void
        }
        register("\(setType).<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("LinkedHashSetSerializer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSerializerBox(first: vm.handle(args, 1))
            return .void
        }
        register("\(mapType).<init>(Lkotlinx/serialization/KSerializer;Lkotlinx/serialization/KSerializer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("LinkedHashMapSerializer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSerializerBox(first: vm.handle(args, 1), second: vm.handle(args, 2))
            return .void
        }
        for owner in [
            "kotlinx.serialization.internal.HashSetSerializer",
            "kotlinx.serialization.internal.LinkedHashSetSerializer",
        ] {
            register("\(owner).<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SetSerializer.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeSerializerBox(first: vm.handle(args, 1))
                return .void
            }
        }
        for owner in [listType, setType, "kotlinx.serialization.internal.HashSetSerializer"] {
            register("\(owner).deserialize\(decoderType)") { vm, args in
                let payload = try vm.jsonDecoder(args, 1, "CollectionSerializer.deserialize")
                let elementSerializer = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)?.first ?? 0
                guard let json = vm.jsonElement(at: payload.element), json.kind == .array else {
                    return .object(vm.listHandle([]))
                }
                var items: [UInt32] = []
                for item in json.elements {
                    let value = try vm.decodeSerializable(elementSerializer, element: item)
                    items.append(vm.runtimeHandle(value))
                }
                return .object(vm.listHandle(items, className: owner == listType ? "java.util.ArrayList" : "java.util.LinkedHashSet"))
            }
            register("\(owner).serialize\(encoderType)") { vm, args in
                let encoder = try vm.jsonEncoder(args, 1, "CollectionSerializer.serialize")
                let elementSerializer = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)?.first ?? 0
                let array = NativeJson(kind: .array)
                let arrayHandle = vm.allocateForeign("kotlinx.serialization.json.JsonArray", array)
                if let list = vm.payload(at: vm.handle(args, 2), as: NativeList.self) {
                    for item in list.items {
                        let element = try vm.encodeSerializable(elementSerializer, value: item)
                        array.elements.append(element)
                    }
                }
                encoder.value = arrayHandle
                return .void
            }
        }
        for owner in [mapType, "kotlinx.serialization.internal.HashMapSerializer"] {
            register("\(owner).<init>(Lkotlinx/serialization/KSerializer;Lkotlinx/serialization/KSerializer;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("MapSerializer.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeSerializerBox(first: vm.handle(args, 1), second: vm.handle(args, 2))
                return .void
            }
            register("\(owner).deserialize\(decoderType)") { vm, args in
                let payload = try vm.jsonDecoder(args, 1, "MapSerializer.deserialize")
                let box = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)
                let map = NativeMap()
                if let json = vm.jsonElement(at: payload.element), json.kind == .object {
                    for member in json.members {
                        let keyHandle: UInt32
                        if let keySerializer = box?.first, keySerializer != 0 {
                            keyHandle = vm.runtimeHandle(try vm.decodeSerializable(keySerializer, element: vm.jsonStringHandle(member.key)))
                        } else {
                            keyHandle = vm.stringHandle(member.key)
                        }
                        let valueHandle: UInt32
                        if let valueSerializer = box?.second, valueSerializer != 0 {
                            valueHandle = vm.runtimeHandle(try vm.decodeSerializable(valueSerializer, element: member.value))
                        } else {
                            valueHandle = member.value
                        }
                        map.entries[vm.textOf(keyHandle)] = valueHandle
                    }
                }
                return .object(vm.allocateForeign("java.util.LinkedHashMap", map))
            }
            register("\(owner).serialize\(encoderType)") { vm, args in
                let encoder = try vm.jsonEncoder(args, 1, "MapSerializer.serialize")
                let box = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)
                let result = NativeJson(kind: .object)
                let resultHandle = vm.allocateForeign("kotlinx.serialization.json.JsonObject", result)
                if let map = vm.payload(at: vm.handle(args, 2), as: NativeMap.self) {
                    for entry in map.entries {
                        var keyHandle: UInt32 = vm.stringHandle(entry.key)
                        if let keySerializer = box?.first, keySerializer != 0 {
                            keyHandle = try vm.encodeSerializable(keySerializer, value: keyHandle)
                        }
                        let valueHandle = try vm.encodeSerializable(box?.second ?? 0, value: entry.value)
                        result.members.append((vm.textOf(keyHandle), valueHandle))
                    }
                }
                encoder.value = resultHandle
                return .void
            }
        }

        // Nullable values
        let nullable = "kotlinx.serialization.internal.NullableSerializer"
        register("\(nullable).<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("NullableSerializer.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSerializerBox(first: vm.handle(args, 1))
            return .void
        }
        register("\(nullable).deserialize\(decoderType)") { vm, args in
            let payload = try vm.jsonDecoder(args, 1, "NullableSerializer.deserialize")
            if payload.element == 0 { return .object(0) }
            if let json = vm.jsonElement(at: payload.element), json.kind == .null { return .object(0) }
            let inner = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)?.first ?? 0
            return try vm.decodeSerializable(inner, element: payload.element)
        }
        register("\(nullable).serialize\(encoderType)") { vm, args in
            let encoder = try vm.jsonEncoder(args, 1, "NullableSerializer.serialize")
            if vm.handle(args, 2) == 0 {
                encoder.value = vm.jsonNullHandle()
                return .void
            }
            let inner = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)?.first ?? 0
            encoder.value = try vm.encodeSerializable(inner, value: vm.handle(args, 2))
            return .void
        }

        // The JsonElement serializers, which pass their value straight through.
        for owner in [
            "kotlinx.serialization.json.JsonElementSerializer",
            "kotlinx.serialization.json.JsonObjectSerializer",
            "kotlinx.serialization.json.JsonArraySerializer",
            "kotlinx.serialization.json.JsonPrimitiveSerializer",
        ] {
            register("\(owner).deserialize\(decoderType)") { vm, args in
                let payload = try vm.jsonDecoder(args, 1, "JsonElementSerializer.deserialize")
                return .object(payload.element)
            }
            register("\(owner).serialize\(encoderType)") { vm, args in
                let encoder = try vm.jsonEncoder(args, 1, "JsonElementSerializer.serialize")
                encoder.value = vm.handle(args, 2)
                return .void
            }
        }
        register("kotlinx.serialization.json.JsonObject$Companion.serializer()Lkotlinx/serialization/KSerializer;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.JsonObjectSerializer", NSNull()))
        }
        register("kotlinx.serialization.json.JsonElement$Companion.serializer()Lkotlinx/serialization/KSerializer;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.JsonElementSerializer", NSNull()))
        }
        register("kotlinx.serialization.json.JsonNull$Companion.serializer()Lkotlinx/serialization/KSerializer;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.JsonElementSerializer", NSNull()))
        }
        register("kotlinx.serialization.json.JsonArray$Companion.serializer()Lkotlinx/serialization/KSerializer;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.JsonArraySerializer", NSNull()))
        }
        register("kotlinx.serialization.json.JsonPrimitive$Companion.serializer()Lkotlinx/serialization/KSerializer;") { vm, _ in
            .object(vm.allocateForeign("kotlinx.serialization.json.JsonPrimitiveSerializer", NSNull()))
        }

        // Builtin serializers made by hand, and the reflection entry point.
        let builtins = "kotlinx.serialization.builtins.BuiltinSerializersKt"
        register("\(builtins).ListSerializer(Lkotlinx/serialization/KSerializer;)Lkotlinx/serialization/KSerializer;") { vm, args in
            .object(vm.allocateForeign(listType, NativeSerializerBox(first: vm.handle(args, 0))))
        }
        register("\(builtins).SetSerializer(Lkotlinx/serialization/KSerializer;)Lkotlinx/serialization/KSerializer;") { vm, args in
            .object(vm.allocateForeign(setType, NativeSerializerBox(first: vm.handle(args, 0))))
        }
        register("\(builtins).MapSerializer(Lkotlinx/serialization/KSerializer;Lkotlinx/serialization/KSerializer;)Lkotlinx/serialization/KSerializer;") { vm, args in
            .object(vm.allocateForeign(mapType, NativeSerializerBox(first: vm.handle(args, 0), second: vm.handle(args, 1))))
        }
        register("\(builtins).NullableSerializer(Lkotlinx/serialization/KSerializer;)Lkotlinx/serialization/KSerializer;") { vm, args in
            .object(vm.allocateForeign(nullable, NativeSerializerBox(first: vm.handle(args, 0))))
        }
        register("\(builtins).getNullable(Lkotlinx/serialization/KSerializer;)Lkotlinx/serialization/KSerializer;") { vm, args in
            .object(vm.allocateForeign(nullable, NativeSerializerBox(first: vm.handle(args, 0))))
        }
        for lookupOwner in [
            "kotlinx.serialization.builtins.BuiltinSerializersKt",
            "kotlinx.serialization.SerializersKt",
            "kotlinx.serialization.SerializersKt__SerializersKt",
        ] {
            register("\(lookupOwner).serializer(Lkotlin/reflect/KType;)Lkotlinx/serialization/KSerializer;") { vm, args in
                if let serializer = vm.serializerHandle(forType: vm.handle(args, 0)) {
                    return .object(serializer)
                }
                return .object(vm.allocateForeign(nullable, NativeSerializerBox(first: 0)))
            }
            register("\(lookupOwner).serializer(Lkotlin/reflect/KClass;)Lkotlinx/serialization/KSerializer;") { vm, args in
                let name = vm.className(ofClassHandle: vm.handle(args, 0))
                if let serializer = vm.serializerHandle(named: name, arguments: []) {
                    return .object(serializer)
                }
                return .object(vm.allocateForeign(unitType, NSNull()))
            }
            let module = "Lkotlinx/serialization/modules/SerializersModule;"
            register("\(lookupOwner).serializer(\(module)Lkotlin/reflect/KType;)Lkotlinx/serialization/KSerializer;") { vm, args in
                if let serializer = vm.serializerHandle(forType: vm.handle(args, 1)) {
                    return .object(serializer)
                }
                return .object(vm.allocateForeign(nullable, NativeSerializerBox(first: 0)))
            }
            register("\(lookupOwner).serializer(\(module)Lkotlin/reflect/KClass;)Lkotlinx/serialization/KSerializer;") { vm, args in
                let name = vm.className(ofClassHandle: vm.handle(args, 1))
                if let serializer = vm.serializerHandle(named: name, arguments: []) {
                    return .object(serializer)
                }
                return .object(vm.allocateForeign(unitType, NSNull()))
            }
        }
        for owner in [
            "kotlinx.serialization.json.Json",
            "kotlinx.serialization.json.Json$Default",
            "kotlinx.serialization.json.JsonImpl",
            "android.app.Application",
        ] {
            register("\(owner).getSerializersModule()Lkotlinx/serialization/modules/SerializersModule;") { vm, _ in
                .object(vm.allocateForeign("kotlinx.serialization.modules.SerializersModule", NSNull()))
            }
        }
        register("\(builtins).serializer(Lkotlin/reflect/KType;)Lkotlinx/serialization/KSerializer;") { vm, args in
            if let serializer = vm.serializerHandle(forType: vm.handle(args, 0)) {
                return .object(serializer)
            }
            return .object(vm.allocateForeign(nullable, NativeSerializerBox(first: 0)))
        }

        // `serializer<String>()` and the rest: a reified lookup hands its class (or that class's
        // companion object) over, and the answer is that type's own serializer instance.
        let byClass: [String: String] = [
            "kotlin.String": stringType,
            "kotlin.jvm.internal.StringCompanionObject": stringType,
            "kotlin.Int": intType,
            "kotlin.jvm.internal.IntCompanionObject": intType,
            "kotlin.Long": longType,
            "kotlin.jvm.internal.LongCompanionObject": longType,
            "kotlin.Double": doubleType,
            "kotlin.jvm.internal.DoubleCompanionObject": doubleType,
            "kotlin.Float": floatType,
            "kotlin.jvm.internal.FloatCompanionObject": floatType,
            "kotlin.Boolean": booleanType,
            "kotlin.jvm.internal.BooleanCompanionObject": booleanType,
            "kotlin.Short": shortType,
            "kotlin.jvm.internal.ShortCompanionObject": shortType,
            "kotlin.Byte": byteType,
            "kotlin.jvm.internal.ByteCompanionObject": byteType,
            "kotlin.Char": charType,
            "kotlin.jvm.internal.CharCompanionObject": charType,
            "kotlin.Unit": unitType,
            "kotlin.jvm.internal.UnitCompanionObject": unitType,
        ]
        for (className, serializer) in byClass {
            let descriptor = "L\(className.replacingOccurrences(of: ".", with: "/"));"
            register("\(builtins).serializer(\(descriptor))Lkotlinx/serialization/KSerializer;") { vm, _ in
                .object(vm.allocateForeign(serializer, NSNull()))
            }
            // A class object handed over instead of the companion.
            register("\(builtins).serializer(Lkotlin/reflect/KClass;)Lkotlinx/serialization/KSerializer;") { vm, args in
                let name = vm.className(ofClassHandle: vm.handle(args, 0))
                if let serializer = vm.serializerHandle(named: name, arguments: []) {
                    return .object(serializer)
                }
                return .object(vm.allocateForeign(byClass[name] ?? serializer, NSNull()))
            }
        }
        register("\(builtins).serializer(Lkotlin/reflect/KClass;)Lkotlinx/serialization/KSerializer;") { vm, args in
            let name = vm.className(ofClassHandle: vm.handle(args, 0))
            if let serializer = vm.serializerHandle(named: name, arguments: []) {
                return .object(serializer)
            }
            return .object(vm.allocateForeign(unitType, NSNull()))
        }

        // JsonTransformingSerializer: a serializer an extension writes to reshape the
        // JSON before, or after, the serializer it wraps reads it.
        let transforming = "kotlinx.serialization.json.JsonTransformingSerializer"
        register("\(transforming).<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
            let handle = vm.handle(args, 0)
            guard handle != 0 else { throw InterpreterError.nullReference("JsonTransformingSerializer.<init>") }
            vm.foreign[handle] = NativeSerializerBox(first: vm.handle(args, 1))
            return .void
        }
        register("\(transforming).getDescriptor()Lkotlinx/serialization/descriptors/SerialDescriptor;") { vm, args in
            let inner = vm.payload(at: vm.handle(args, 0), as: NativeSerializerBox.self)?.first ?? 0
            guard inner != 0 else { return .object(0) }
            return (try? vm.call(
                method: "getDescriptor",
                descriptor: "()Lkotlinx/serialization/descriptors/SerialDescriptor;",
                on: inner
            ))?.value ?? .object(0)
        }
        register("\(transforming).deserialize(Lkotlinx/serialization/encoding/Decoder;)Ljava/lang/Object;") { vm, args in
            let receiver = vm.handle(args, 0)
            let inner = vm.payload(at: receiver, as: NativeSerializerBox.self)?.first ?? 0
            let decoder = try vm.jsonDecoder(args, 1, "JsonTransformingSerializer.deserialize")
            var element = decoder.element
            // The extension's own class reshapes the element; when it leaves
            // transformDeserialize alone, the element goes on to the wrapped serializer as it is.
            if let outcome = try? vm.call(
                method: "transformDeserialize",
                descriptor: "(Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonElement;",
                on: receiver,
                arguments: [.object(element)]
            ), case .object(let transformed) = outcome.value, transformed != 0 {
                element = transformed
            }
            return try vm.decodeSerializable(inner, element: element)
        }
        register("\(transforming).serialize(Lkotlinx/serialization/encoding/Encoder;Ljava/lang/Object;)V") { vm, args in
            let receiver = vm.handle(args, 0)
            let inner = vm.payload(at: receiver, as: NativeSerializerBox.self)?.first ?? 0
            let encoder = try vm.jsonEncoder(args, 1, "JsonTransformingSerializer.serialize")
            var element = try vm.encodeSerializable(inner, value: vm.handle(args, 2))
            if let outcome = try? vm.call(
                method: "transformSerialize",
                descriptor: "(Lkotlinx/serialization/json/JsonElement;)Lkotlinx/serialization/json/JsonElement;",
                on: receiver,
                arguments: [.object(element)]
            ), case .object(let transformed) = outcome.value, transformed != 0 {
                element = transformed
            }
            encoder.value = element
            return .void
        }
    }

    private func installDescriptorStandIns() {
        let generated = "kotlinx.serialization.internal.PluginGeneratedSerialDescriptor"
        register("\(generated).<init>(Ljava/lang/String;Lkotlinx/serialization/internal/GeneratedSerializer;I)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("PluginGeneratedSerialDescriptor.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NativeSerialDescriptor(name: vm.text(args, 1))
            return .void
        }
        register("\(generated).addElement(Ljava/lang/String;Z)V") { vm, args in
            if let descriptor = vm.payload(at: vm.handle(args, 0), as: NativeSerialDescriptor.self) {
                descriptor.addElement(vm.text(args, 1), optional: vm.int(args, 2) != 0)
            }
            return .void
        }
        register("\(generated).addElement(Ljava/lang/String;Lkotlinx/serialization/descriptors/SerialDescriptor;Z)V") { vm, args in
            if let descriptor = vm.payload(at: vm.handle(args, 0), as: NativeSerialDescriptor.self) {
                descriptor.addElement(vm.text(args, 1), optional: vm.int(args, 3) != 0, descriptor: vm.handle(args, 2))
            }
            return .void
        }
        // The annotations a generated descriptor carries — @SerialName, @JsonNames and
        // the rest — are not modelled: adding them must not stop the class's setup, or
        // the descriptor field would stay empty and every decoded shape would look bare.
        register("\(generated).pushAnnotation(Ljava/lang/annotation/Annotation;)V") { _, _ in .void }
        register("\(generated).pushClassAnnotation(Ljava/lang/annotation/Annotation;)V") { _, _ in .void }
        for owner in [generated, "kotlinx.serialization.descriptors.SerialDescriptor"] {
            register("\(owner).getElementsCount()I") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .int(0) }
                return .int(Int32(descriptor.elements.count))
            }
            register("\(owner).getElementName(I)Ljava/lang/String;") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .object(vm.stringHandle("")) }
                let index = Int(vm.int(args, 1))
                guard descriptor.elements.indices.contains(index) else { return .object(vm.stringHandle("")) }
                return .object(vm.stringHandle(descriptor.elements[index].name))
            }
            register("\(owner).getElementIndex(Ljava/lang/String;)I") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .int(-1) }
                let name = vm.text(args, 1)
                return .int(Int32(descriptor.elements.firstIndex(where: { $0.name == name }) ?? -1))
            }
            register("\(owner).getElementDescriptor(I)Lkotlinx/serialization/descriptors/SerialDescriptor;") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .object(0) }
                let index = Int(vm.int(args, 1))
                if descriptor.elementDescriptors.indices.contains(index), descriptor.elementDescriptors[index] != 0 {
                    return .object(descriptor.elementDescriptors[index])
                }
                // An element the runtime does not model (a string, a number):
                // answer with a descriptor that is not nullable, as theirs are not.
                guard descriptor.elements.indices.contains(index) else { return .object(0) }
                return .object(vm.allocateForeign(
                    "kotlinx.serialization.descriptors.SerialDescriptor",
                    NativeSerialDescriptor(name: "kotlin.Any")
                ))
            }
            register("\(owner).isElementOptional(I)Z") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .int(0) }
                let index = Int(vm.int(args, 1))
                guard descriptor.elements.indices.contains(index) else { return .int(0) }
                return .int(descriptor.elements[index].optional ? 1 : 0)
            }
            register("\(owner).getSerialName()Ljava/lang/String;") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .object(vm.stringHandle("")) }
                return .object(vm.stringHandle(descriptor.name))
            }
            register("\(owner).getKind()Lkotlinx/serialization/descriptors/SerialKind;") { vm, _ in
                .object(vm.enumConstant(owner: "kotlinx.serialization.descriptors.SerialKind", names: ["CLASS"], wanted: "CLASS"))
            }
            register("\(owner).getAnnotations()Ljava/util/List;") { vm, _ in
                .object(vm.listHandle([]))
            }
            register("\(owner).getElementAnnotations(I)Ljava/util/List;") { vm, _ in
                .object(vm.listHandle([]))
            }
            register("\(owner).isNullable()Z") { _, _ in .int(0) }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                guard let descriptor = vm.descriptor(args, 0) else { return .object(vm.stringHandle("")) }
                return .object(vm.stringHandle(descriptor.name))
            }
        }
        register("kotlinx.serialization.internal.PluginExceptionsKt.throwMissingFieldException(ILkotlinx/serialization/descriptors/SerialDescriptor;)V") { vm, args in
            let index = Int(vm.int(args, 0))
            let names = vm.descriptorNames(vm.handle(args, 1))
            let field = index >= 0 && index < names.count ? names[index] : "\(index)"
            let serialName = vm.payload(at: vm.handle(args, 1), as: NativeSerialDescriptor.self)?.name ?? "?"
            throw InterpreterError.javaException("MissingFieldException: Field '\(field)' is required for type with serial name '\(serialName)'")
        }
        register("kotlinx.serialization.internal.PluginExceptionsKt.throwMissingFieldException(IILkotlinx/serialization/descriptors/SerialDescriptor;)V") { vm, args in
            // A shape whose fields the site left out, as every listing of a drifted API does —
            // iken's chapters carry no featured image. Kotlin raises here instead of building the
            // object; the object is what the reader needs, and the fields it did send are the
            // ones shown, so the shape is built with its own defaults and the listing loads.
            // (Throwing failed the whole page over one absent field.)
            if ProcessInfo.processInfo.environment["YOMU_FIELD_TRACE"] != nil {
                let descriptor = vm.handle(args, 2)
                let names = vm.descriptorNames(descriptor)
                let serialName = vm.payload(at: descriptor, as: NativeSerialDescriptor.self)?.name ?? "?"
                print("[missing] \(serialName) seen=\(vm.int(args, 0)) mask=\(vm.int(args, 1)) fields=\(names)")
            }
            return .void
        }
        for owner in [
            "kotlinx.serialization.SerializationException",
            "kotlinx.serialization.MissingFieldException",
            "kotlinx.serialization.UnknownFieldException",
        ] {
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(nil)
                return .void
            }
            register("\(owner).<init>(Ljava/lang/String;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.text(args, 1))
                return .void
            }
            register("\(owner).<init>(Ljava/lang/String;Ljava/lang/Throwable;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable(vm.text(args, 1))
                return .void
            }
            register("\(owner).<init>(I)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("\(owner).<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeThrowable("Unknown field index \(vm.int(args, 1))")
                return .void
            }
        }
    }

    private func installBoxStandIns() {
        register("java.lang.Long.valueOf(J)Ljava/lang/Long;") { vm, args in
            .object(vm.boxedLong(vm.long(args, 0)))
        }
        register("java.lang.Long.longValue()J") { vm, args in
            .long(vm.longOf(vm.handle(args, 0)))
        }
        register("java.lang.Long.intValue()I") { vm, args in
            .int(vm.intOf(vm.handle(args, 0)))
        }
        register("java.lang.Double.valueOf(D)Ljava/lang/Double;") { vm, args in
            .object(vm.boxedDouble(vm.double(args, 0)))
        }
        register("java.lang.Double.doubleValue()D") { vm, args in
            .double(vm.doubleOf(vm.handle(args, 0)))
        }
        register("java.lang.Double.floatValue()F") { vm, args in
            .float(Float(vm.doubleOf(vm.handle(args, 0))))
        }
        register("java.lang.Float.valueOf(F)Ljava/lang/Float;") { vm, args in
            .object(vm.boxedFloat(Float(bitPattern: vm.handle(args, 0))))
        }
        register("kotlin.coroutines.jvm.internal.Boxing.boxDouble(D)Ljava/lang/Double;") { vm, args in
            .object(vm.boxedDouble(vm.double(args, 0)))
        }
        register("java.lang.Float.floatValue()F") { vm, args in
            if let value = vm.floatBox(vm.handle(args, 0)) { return .float(value) }
            return .float(Float(vm.doubleOf(vm.handle(args, 0))))
        }
        register("java.lang.Number.intValue()I") { vm, args in
            .int(vm.intOf(vm.handle(args, 0)))
        }
        register("java.lang.Number.longValue()J") { vm, args in
            .long(vm.longOf(vm.handle(args, 0)))
        }
        register("java.lang.Number.doubleValue()D") { vm, args in
            .double(vm.doubleOf(vm.handle(args, 0)))
        }
        register("java.lang.Number.floatValue()F") { vm, args in
            if let value = vm.floatBox(vm.handle(args, 0)) { return .float(value) }
            return .float(Float(vm.doubleOf(vm.handle(args, 0))))
        }
        register("java.lang.Integer.longValue()J") { vm, args in
            .long(Int64(vm.intOf(vm.handle(args, 0))))
        }
        register("java.lang.Integer.doubleValue()D") { vm, args in
            .double(Double(vm.intOf(vm.handle(args, 0))))
        }
    }
}
