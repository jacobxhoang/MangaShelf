//
//  Interpreter.swift
//  Yomu
//
//  The register machine: executes the Dalvik bytecode read out of an extension.
//  A method runs on its own register file, objects live on a small heap, and a
//  handful of java.lang/String and Kotlin calls are answered natively. Anything
//  else the code calls is reported by name instead of guessed at.
//

import Foundation

enum InterpreterError: LocalizedError {
    case missingMethod(String)
    case missingClass(String)
    case unsupportedOpcode(String)
    case javaException(String)
    case nullReference(String)
    case badRegister(Int)
    case badIndex(String)
    case arguments(String)
    case result(String)
    case cast(String)
    case arrayIndex(Int, Int)
    case divideByZero(String)
    case stackOverflow
    case budget
    case malformed(String)

    var errorDescription: String? {
        switch self {
        case .missingMethod(let name):
            return "Nothing to run for \(name)."
        case .missingClass(let name):
            return "The package has no class \(name)."
        case .javaException(let detail):
            return "The extension threw \(detail)."
        case .unsupportedOpcode(let name):
            return "The interpreter does not run \(name) yet."
        case .nullReference(let name):
            return "Null reference in \(name)."
        case .badRegister(let index):
            return "The code reads register v\(index), which the method does not have."
        case .badIndex(let detail):
            return "The code points at a \(detail) that is not in the file."
        case .arguments(let detail):
            return "The call does not fit the method's registers (\(detail))."
        case .result(let detail):
            return "\(detail) did not follow a call with a result."
        case .cast(let detail):
            return detail
        case .arrayIndex(let index, let count):
            return "Array index \(index) is outside 0..<\(count)."
        case .divideByZero(let detail):
            return "Division by zero in \(detail)."
        case .stackOverflow:
            return "The call stack is too deep (limit 256 calls)."
        case .budget:
            return "The method ran past the instruction budget."
        case .malformed(let detail):
            return "The bytecode is not what the interpreter expects: \(detail)."
        }
    }
}

extension InterpreterError {
    /// The Java exception class this error stands for, for an extension's own catch blocks.
    var thrownType: String {
        switch self {
        case .nullReference: return "java.lang.NullPointerException"
        case .cast: return "java.lang.ClassCastException"
        case .arrayIndex: return "java.lang.ArrayIndexOutOfBoundsException"
        case .divideByZero: return "java.lang.ArithmeticException"
        case .javaException(let detail):
            let head = detail.split(separator: ":", maxSplits: 1)
                .first.map(String.init)?
                .trimmingCharacters(in: .whitespaces) ?? detail
            let token = head.split(separator: " ").first.map(String.init) ?? head
            if token.contains(".") {
                if token.hasSuffix("Exception") || token.hasSuffix("Error") || token.hasSuffix("Throwable") {
                    return token
                }
                return "java.lang.Exception"
            }
            if token.hasSuffix("Exception") || token.hasSuffix("Error") || token.hasSuffix("Throwable") {
                switch token {
                case "IOException", "FileNotFoundException": return "java.io.\(token)"
                case "SerializationException", "MissingFieldException": return "kotlinx.serialization.\(token)"
                case "HttpException": return "eu.kanade.tachiyomi.network.HttpException"
                case "ProtocolException", "StreamResetException": return "okhttp3.\(token)"
                default: return "java.lang.\(token)"
                }
            }
            return "java.lang.Exception"
        default:
            return "java.lang.Exception"
        }
    }

    /// The message without the class name in front of it.
    var thrownMessage: String {
        switch self {
        case .nullReference(let name): return "Null reference in \(name)"
        case .cast(let detail): return detail
        case .arrayIndex(let index, let count): return "Array index \(index) outside 0..<\(count)"
        case .divideByZero(let detail): return "Division by zero in \(detail)"
        case .javaException(let detail):
            if let separator = detail.firstIndex(of: ":") {
                let head = String(detail[..<separator]).trimmingCharacters(in: .whitespaces)
                let isClassName = !head.isEmpty
                    && !head.contains(" ")
                    && head.allSatisfy { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" || $0 == "$" }
                    && (head.contains(".") || thrownType.hasSuffix(".\(head)"))
                if isClassName {
                    return String(detail[detail.index(after: separator)...])
                        .trimmingCharacters(in: .whitespaces)
                }
            }
            return detail
        default:
            return localizedDescription
        }
    }
}

/// A value a method returned, or an object held on the heap. `.object` carries
/// a handle, where 0 is null.
enum RuntimeValue {
    case void
    case int(Int32)
    case long(Int64)
    case float(Float)
    case double(Double)
    case object(UInt32)
}

/// An instance's fields, keyed by the package's field reference index. A sorted run of
/// pairs instead of a dictionary: an object has a handful of fields, and a lookup is
/// then a few integer comparisons rather than a hash table probe.
struct InstanceFields {
    private var entries: [(key: Int, value: UInt64)] = []

    var isEmpty: Bool { entries.isEmpty }

    subscript(key: Int) -> UInt64? {
        get {
            var low = 0
            var high = entries.count
            while low < high {
                let middle = (low + high) >> 1
                if entries[middle].key < key {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            if low < entries.count, entries[low].key == key { return entries[low].value }
            return nil
        }
        set {
            var low = 0
            var high = entries.count
            while low < high {
                let middle = (low + high) >> 1
                if entries[middle].key < key {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            if low < entries.count, entries[low].key == key {
                if let value = newValue {
                    entries[low].value = value
                } else {
                    entries.remove(at: low)
                }
            } else if let value = newValue {
                entries.insert((key: key, value: value), at: low)
            }
        }
    }
}

final class HeapInstance {
    let className: String
    var fields = InstanceFields()

    init(className: String) {
        self.className = className
    }
}

final class HeapArray {
    let typeDescriptor: String
    let wordsPerElement: Int
    var words: [UInt32]

    init(typeDescriptor: String, words: [UInt32]) {
        self.typeDescriptor = typeDescriptor
        self.wordsPerElement = HeapArray.wordsPerElement(of: typeDescriptor)
        self.words = words
    }

    var count: Int {
        wordsPerElement > 0 ? words.count / wordsPerElement : 0
    }

    static func wordsPerElement(of descriptor: String) -> Int {
        let element = descriptor.hasPrefix("[") ? String(descriptor.dropFirst()) : descriptor
        return element == "J" || element == "D" ? 2 : 1
    }
}

enum HeapObject {
    case string(String)
    case instance(HeapInstance)
    case array(HeapArray)
    case classObject(String)
}

/// One method's registers. Reads and writes are checked so malformed code
/// becomes an error rather than a crash. The words live in a raw buffer reused for
/// the depth's calls: register accesses are the interpreter's hottest instructions,
/// and a pointer read has no bounds or reference-count check of its own.
final class Registers {
    private var words: UnsafeMutablePointer<UInt32>
    private var capacity: Int
    private var count: Int

    init(count: Int) {
        self.count = max(count, 0)
        capacity = max(self.count, 1)
        words = UnsafeMutablePointer<UInt32>.allocate(capacity: capacity)
        words.initialize(repeating: 0, count: capacity)
    }

    deinit {
        words.deallocate()
    }

    /// Fits the file to a call of that many registers, zeroed: a file kept from an earlier
    /// call at the same depth is used again instead of allocating a new one.
    func reset(count newCount: Int) {
        let wanted = max(newCount, 0)
        if wanted > capacity {
            words.deallocate()
            capacity = wanted
            words = UnsafeMutablePointer<UInt32>.allocate(capacity: capacity)
            words.initialize(repeating: 0, count: capacity)
        } else if wanted > 0 {
            words.update(repeating: 0, count: wanted)
        }
        count = wanted
    }

    /// Copies a call's argument words into the registers that hold them.
    func setWords(_ values: [UInt32], at start: Int) {
        let end = start + values.count
        guard start >= 0, end <= count else {
            for (offset, word) in values.enumerated() {
                let index = start + offset
                if index >= 0, index < count { words[index] = word }
            }
            return
        }
        for offset in 0..<values.count {
            words[start + offset] = values[offset]
        }
    }

    @inline(__always)
    func word(_ index: Int) throws -> UInt32 {
        guard index >= 0, index < count else { throw InterpreterError.badRegister(index) }
        return words[index]
    }

    @inline(__always)
    func setWord(_ value: UInt32, _ index: Int) throws {
        guard index >= 0, index < count else { throw InterpreterError.badRegister(index) }
        words[index] = value
    }

    @inline(__always)
    func int(_ index: Int) throws -> Int32 {
        Int32(bitPattern: try word(index))
    }

    @inline(__always)
    func setInt(_ value: Int32, _ index: Int) throws {
        try setWord(UInt32(bitPattern: value), index)
    }

    @inline(__always)
    func long(_ index: Int) throws -> Int64 {
        guard index >= 0, index + 1 < count else {
            if index < 0 || index >= count { throw InterpreterError.badRegister(index) }
            throw InterpreterError.badRegister(index + 1)
        }
        let low = words[index]
        let high = words[index + 1]
        return Int64(bitPattern: UInt64(low) | UInt64(high) << 32)
    }

    @inline(__always)
    func setLong(_ value: Int64, _ index: Int) throws {
        guard index >= 0, index + 1 < count else {
            if index < 0 || index >= count { throw InterpreterError.badRegister(index) }
            throw InterpreterError.badRegister(index + 1)
        }
        let bits = UInt64(bitPattern: value)
        words[index] = UInt32(bits & 0xFFFF_FFFF)
        words[index + 1] = UInt32(bits >> 32)
    }

    @inline(__always)
    func float(_ index: Int) throws -> Float {
        Float(bitPattern: try word(index))
    }

    @inline(__always)
    func setFloat(_ value: Float, _ index: Int) throws {
        try setWord(value.bitPattern, index)
    }

    @inline(__always)
    func double(_ index: Int) throws -> Double {
        guard index >= 0, index + 1 < count else {
            if index < 0 || index >= count { throw InterpreterError.badRegister(index) }
            throw InterpreterError.badRegister(index + 1)
        }
        let low = words[index]
        let high = words[index + 1]
        return Double(bitPattern: UInt64(low) | UInt64(high) << 32)
    }

    @inline(__always)
    func setDouble(_ value: Double, _ index: Int) throws {
        guard index >= 0, index + 1 < count else {
            if index < 0 || index >= count { throw InterpreterError.badRegister(index) }
            throw InterpreterError.badRegister(index + 1)
        }
        let bits = value.bitPattern
        words[index] = UInt32(bits & 0xFFFF_FFFF)
        words[index + 1] = UInt32(bits >> 32)
    }
}

final class VirtualMachine {
    struct Outcome {
        let value: RuntimeValue
        let machine: VirtualMachine
        let instructions: Int
        let calls: Int

        /// The value in words, built only when something asks for it.
        var text: String { machine.describe(value) }
    }

    typealias Native = (VirtualMachine, [UInt32]) throws -> RuntimeValue

    /// What a call is made through: a bound package method, a stand-in, or nothing.
    /// Held by reference so the caches hold one pointer per call site.
    private enum Callable {
        case bound(BoundMethod)
        case native(Native)
        case missing

        init(_ classInfo: DexClassInfo, _ method: DexMethodInfo) {
            self = .bound(BoundMethod(classInfo, method))
        }
    }

    /// One resolved method, held by reference so a cached call copies a pointer
    /// rather than a class and method with their strings and arrays.
    private final class BoundMethod {
        let classInfo: DexClassInfo
        let method: DexMethodInfo
        init(_ classInfo: DexClassInfo, _ method: DexMethodInfo) {
            self.classInfo = classInfo
            self.method = method
        }
    }

    /// What one virtual call site has resolved so far: the calls by receiver class,
    /// and the receiver class that answered last. A call in a loop is almost always
    /// on the same class again, and that answer is compared without hashing a key.
    private final class VirtualCallSite {
        var byOwner: [String: Callable] = [:]
        var lastOwner: String?
        var lastCallable: Callable?
    }

    private let dex: DexFile
    private let budget: Int
    private let maxDepth = 256

    private var heap: [HeapObject] = []
    private var stringHandles: [String: UInt32] = [:]
    /// The UTF-16 units of the strings the extension's code has counted or
    /// indexed, kept by their string handle.
    private var utf16Units: [UInt32: [UInt16]] = [:]
    private var classHandles: [String: UInt32] = [:]
    private let staticFieldCount: Int
    private let staticFieldValues: UnsafeMutablePointer<UInt64>
    private let staticFieldFlags: UnsafeMutablePointer<UInt64>
    private var natives: [String: Native] = [:]
    /// Stand-ins that take any descriptor under one class and method name, for constructors
    /// whose Kotlin default arguments produce several shapes (Video, Hoster and their peers).
    var wildcardNatives: [String: (VirtualMachine, [UInt32], String) throws -> RuntimeValue] = [:]
    /// One method's decoded form: its code units, and a slot per code unit. Kept by the
    /// code item's offset, so a call reads both with one dictionary lookup and decoding
    /// happens once per method. A slot holds the instruction's index in `operationStore`,
    /// `unread` until the code unit is first reached, or the negated size of the payload
    /// that starts there.
    private final class CompiledMethod {
        let units: [UInt16]
        /// One slot per code unit: an instruction index in `operationStore`, the
        /// unread marker until first reached, or the negated size of a payload.
        let slots: UnsafeMutablePointer<Int32>

        init(units: [UInt16]) {
            self.units = units
            slots = UnsafeMutablePointer<Int32>.allocate(capacity: max(units.count, 1))
            slots.initialize(repeating: CompiledMethod.unread, count: max(units.count, 1))
        }

        deinit {
            slots.deinitialize(count: max(units.count, 1))
            slots.deallocate()
        }

        static let unread: Int32 = Int32.min
    }
    private var compiledMethods: [Int: CompiledMethod] = [:]
    private var operationStore: [Dalvik.Operation] = []
    /// Register files by call depth, reused instead of allocated for every call.
    private var registerFiles: [Registers] = []
    /// Argument words handed to a call, one buffer per call depth, so an invoke in a loop
    /// reuses its array instead of making one per instruction.
    private var argumentBuffers: [[UInt32]] = []
    /// String handles for the package's constant strings, by their string index.
    private var constantStrings: [Int: UInt32] = [:]
    /// Class names for type descriptors, by the type's pool index.
    private var typeNames: [Int: String] = [:]
    /// The calls already looked up: static and direct calls by their method reference in the
    /// package, virtual calls by that reference and the receiver's class, and calls made by
    /// name from the stand-ins by class and member. Kept apart so a call reads its
    /// resolution with one lookup of an index or a name it already holds.
    private var staticCallables: [Int: Callable] = [:]
    private var virtualCallables: [Int: VirtualCallSite] = [:]
    private var namedCallables: [String: [CallName: Callable]] = [:]
    /// A class's methods by name and descriptor, built the first time one is looked up.
    private var methodIndexes: [String: [String: DexMethodInfo]] = [:]
    /// A class and everything it inherits from, built once per class: a lookup walks the
    /// chain on every call, and building it walks the whole file.
    private var supertypeChains: [String: [String]] = [:]
    /// What a type check needs for a class: everything it is, and whether its chain leaves
    /// this file (in which case the check cannot say no).
    private struct TypeChain {
        let names: Set<String>
        let isOpen: Bool
    }
    private var typeChains: [String: TypeChain] = [:]

    /// Swift objects behind handles the interpreter holds but does not model —
    /// a URL, a list, an HTML element — for the library stand-ins.
    var foreign: [UInt32: Any] = [:]
    /// Per-source data the stand-ins keep for a source object (a client, headers, a preference
    /// screen), keyed by the source handle so two sources never share one.
    var hostState: [UInt32: Any] = [:]
    /// SharedPreferences an extension keeps, one store per preference file name.
    var preferencesStore: [String: NativePreferences] = [:]
    /// The package an extension comes from, used to keep its preferences apart on disk.
    var preferencesNamespace: String = ""
    /// The app's application context handle, made once per machine.
    var applicationContextHandle: UInt32 = 0
    private var initializedClasses: Set<String> = []
    var lazyInitializers: [UInt32: UInt32] = [:]
    var suspendedHandle: UInt32 = 0

    private(set) var instructionCount = 0
    private(set) var callCount = 0
    private var depth = 0

    /// When on, the last operations are kept, to say where a run stopped.
    var trace = false
    var recentOperations: [String] = []

    /// Where the files the package carries come from — its assets — looked
    /// up by the name its class loader asks for.
    var resources: ((String) -> Data?)?

    /// Opens a page in a real browser view and lets its scripts run, the way
    /// the app gets past a site's challenge: asked when a request comes back
    /// guarded, with the address and the user agent to open it as.
    var webChallenge: ((String, String) -> WebChallengeResult?)?

    /// Makes a page the app runs for real, for an extension that loads its site's own
    /// JavaScript in a web view: the page's scripts execute, and the Java objects it was
    /// given hear what it sends them.
    var makeLivePage: (() -> LiveWebPage?)?

    /// The user agent the app's requests and its web view both wear.
    var webUserAgent: String?

    /// The methods running right now, outermost first, and the stack as it stood
    /// when a call last failed — the pair that turns "it broke" into a location.
    /// Kept as the class and method's places in the file: neither retains a string on
    /// every call, and the text is built only when something fails.
    private struct CallFrame {
        let classIndex: Int
        let methodIndex: Int
    }
    private var frames: [CallFrame] = []
    var callStack: [String] {
        frames.map { frame in
            let dexClass = dex.classes[frame.classIndex]
            let method = dexClass.methods[frame.methodIndex]
            return "\(dexClass.name).\(method.name)"
        }
    }
    private(set) var lastFailureStack: [String] = []

    /// Library enum constants handed out by stand-ins, cached by owner and name.
    var enumCache: [String: UInt32] = [:]

    /// Values for library static fields the stand-ins know by heart, such as
    /// Calendar's constants, whose class the package does not carry.
    var libraryStaticFields: [String: UInt64] = [:]

    init(dex: DexFile, budget: Int = 20_000_000) {
        self.dex = dex
        self.budget = budget
        staticFieldCount = dex.fieldReferences.count
        staticFieldValues = UnsafeMutablePointer<UInt64>.allocate(capacity: max(staticFieldCount, 1))
        staticFieldValues.initialize(repeating: 0, count: max(staticFieldCount, 1))
        staticFieldFlags = UnsafeMutablePointer<UInt64>.allocate(capacity: max((staticFieldCount + 63) / 64, 1))
        staticFieldFlags.initialize(repeating: 0, count: max((staticFieldCount + 63) / 64, 1))
        installNatives()
    }

    deinit {
        staticFieldValues.deallocate()
        staticFieldFlags.deallocate()
    }

    /// Counts a call from nothing, so a machine kept for the next call spends
    /// its budget on that call alone.
    func startCall() {
        instructionCount = 0
        callCount = 0
    }

    // MARK: - Running

    func run(
        className: String,
        methodName: String,
        descriptor: String,
        arguments: [RuntimeValue] = []
    ) throws -> Outcome {
        guard let (classInfo, method) = resolve(
            owner: className,
            name: methodName,
            descriptor: descriptor
        ) else {
            throw InterpreterError.missingMethod("\(className).\(methodName)\(descriptor)")
        }

        let before = instructionCount
        let value = try execute(method: method, of: classInfo, arguments: words(for: arguments))
        return Outcome(
            value: value,
            machine: self,
            instructions: instructionCount - before,
            calls: callCount
        )
    }

    private func words(for arguments: [RuntimeValue]) -> [UInt32] {
        var words: [UInt32] = []
        words.reserveCapacity(arguments.count)
        appendWords(arguments, to: &words)
        return words
    }

    private func appendWords(_ arguments: [RuntimeValue], to words: inout [UInt32]) {
        for argument in arguments {
            switch argument {
            case .void:
                break
            case .int(let value):
                words.append(UInt32(bitPattern: value))
            case .float(let value):
                words.append(value.bitPattern)
            case .long(let value):
                let bits = UInt64(bitPattern: value)
                words.append(UInt32(bits & 0xFFFF_FFFF))
                words.append(UInt32(bits >> 32))
            case .double(let value):
                let bits = value.bitPattern
                words.append(UInt32(bits & 0xFFFF_FFFF))
                words.append(UInt32(bits >> 32))
            case .object(let handle):
                words.append(handle)
            }
        }
    }

    /// Creates an instance of a class from the package, running the class's
    /// static initialiser and its no-argument constructor.
    func instantiate(className: String) throws -> UInt32 {
        guard let classInfo = dex.classNamed(className) else {
            throw InterpreterError.missingClass(className)
        }
        try initialize(classInfo)

        let handle = allocate(.instance(HeapInstance(className: classInfo.name)))
        if let initializer = classInfo.methods.first(where: {
            $0.name == "<init>" && $0.descriptor == "()V"
        }) {
            _ = try execute(method: initializer, of: classInfo, arguments: [handle])
        }
        return handle
    }

    /// Calls a method on an instance the runtime holds. The method's resolution is looked
    /// up once per class and member and kept, so a callback called in a loop pays only the
    /// call itself after the first.
    func call(
        method name: String,
        descriptor: String,
        on receiver: UInt32,
        arguments: [RuntimeValue] = []
    ) throws -> Outcome {
        guard let object = object(at: receiver) else {
            throw InterpreterError.nullReference(name)
        }
        let className = runtimeClassName(of: object)
        let before = instructionCount
        var words: [UInt32] = []
        words.reserveCapacity(arguments.count + 1)
        words.append(receiver)
        appendWords(arguments, to: &words)

        switch callableNamed(owner: className, name: name, descriptor: descriptor) {
        case .bound(let bound):
            let value: RuntimeValue
            do {
                value = try execute(method: bound.method, of: bound.classInfo, arguments: words)
            } catch {
                // Keep the path that reached the failure, after the stack unwinds.
                lastFailureStack = callStack + ["\(bound.classInfo.name).\(bound.method.name)"]
                throw error
            }
            return Outcome(
                value: value,
                machine: self,
                instructions: instructionCount - before,
                calls: callCount
            )
        case .native(let native):
            let value = try native(self, words)
            return Outcome(
                value: value,
                machine: self,
                instructions: instructionCount - before,
                calls: callCount
            )
        case .missing:
            throw InterpreterError.missingMethod("\(className).\(name)\(descriptor)")
        }
    }

    /// The first stand-in along a class's own classes, its packages' classes, the interfaces it
    /// implements and the library classes those extend. A class in the package answers with its
    /// own method first; a library class answers from the stand-ins registered for it or for any
    /// of its supertypes.
    private func nativeFor(owner: String, name: String, descriptor: String) -> Native? {
        let member = "\(name)\(descriptor)"
        for current in supertypeChain(of: owner) {
            if let native = natives["\(current).\(member)"] { return native }
            if let wildcard = wildcardNatives["\(current).\(name)"] {
                let shape = descriptor
                return { vm, args in try wildcard(vm, args, shape) }
            }
        }
        return nil
    }

    /// A class and every class, interface and library supertype it inherits from, breadth first.
    func supertypeChain(of owner: String) -> [String] {
        supertypeChainCached(of: owner)
    }

    /// The chain as one lookup, kept per class so a call does not walk the file again.
    private func supertypeChainCached(of owner: String) -> [String] {
        if let cached = supertypeChains[owner] { return cached }

        var result: [String] = []
        var queue: [String] = [owner]
        var seen = Set<String>()
        while !queue.isEmpty {
            let current = queue.removeFirst()
            guard seen.insert(current).inserted else { continue }
            result.append(current)
            if let classInfo = dex.classNamed(current) {
                if let superName = classInfo.superName, !superName.isEmpty { queue.append(superName) }
                queue.append(contentsOf: classInfo.interfaces)
            }
            if let library = Self.librarySupertypes[current] {
                queue.append(contentsOf: library)
            }
        }
        if !seen.contains("java.lang.Object") {
            result.append("java.lang.Object")
        }
        supertypeChains[owner] = result
        return result
    }

    /// A class's own methods by name and descriptor, built once: a resolve walks a
    /// chain and scans every class's method list, and this keeps it to one dictionary.
    private func methodIndex(for owner: String) -> [String: DexMethodInfo] {
        if let cached = methodIndexes[owner] { return cached }
        var index: [String: DexMethodInfo] = [:]
        if let classInfo = dex.classNamed(owner) {
            index.reserveCapacity(classInfo.methods.count)
            for method in classInfo.methods {
                index["\(method.name)\(method.descriptor)"] = method
            }
        }
        methodIndexes[owner] = index
        return index
    }

    /// The first method along the class's chain with a name and descriptor, given as
    /// the member key ("name(descriptor)") the method indexes hold.
    private func resolve(
        owner: String,
        member: String
    ) -> (DexClassInfo, DexMethodInfo)? {
        for current in supertypeChainCached(of: owner) {
            if let method = methodIndex(for: current)[member] {
                if let classInfo = dex.classNamed(current) {
                    return (classInfo, method)
                }
            }
        }
        return nil
    }

    private func resolve(
        owner: String,
        name: String,
        descriptor: String
    ) -> (DexClassInfo, DexMethodInfo)? {
        resolve(owner: owner, member: "\(name)\(descriptor)")
    }

    /// The name and descriptor of a method a stand-in calls, as a dictionary key: both
    /// are strings already at hand, so a lookup does not build a joined key string.
    private struct CallName: Hashable {
        let name: String
        let descriptor: String
    }

    /// The call one of the library stand-ins makes by name, looked up once per class
    /// and member and kept for the calls that follow.
    private func callableNamed(owner: String, name: String, descriptor: String) -> Callable {
        let key = CallName(name: name, descriptor: descriptor)
        if let known = namedCallables[owner]?[key] { return known }

        let member = "\(name)\(descriptor)"
        let found: Callable
        if let (classInfo, method) = resolve(owner: owner, member: member) {
            found = Callable(classInfo, method)
        } else if let native = nativeFor(owner: owner, name: name, descriptor: descriptor) {
            found = .native(native)
        } else {
            found = .missing
        }
        namedCallables[owner, default: [:]][key] = found
        return found
    }

    /// Whether an instance has a method, in the package's code or a stand-in.
    func responds(to name: String, descriptor: String, on receiver: UInt32) -> Bool {
        guard let object = object(at: receiver) else { return false }
        let className = runtimeClassName(of: object)
        if resolve(owner: className, name: name, descriptor: descriptor) != nil { return true }
        return nativeFor(owner: className, name: name, descriptor: descriptor) != nil
    }

    /// Whether the package's own classes implement a method, as opposed to a library stand-in.
    func definesOwnMethod(_ name: String, descriptor: String, on receiver: UInt32) -> Bool {
        guard let object = object(at: receiver) else { return false }
        return resolve(owner: runtimeClassName(of: object), name: name, descriptor: descriptor) != nil
    }

    /// Whether objects of a class have a method with these parameter types: in the
    /// package's own code (or a superclass's) or in a stand-in. `Class.getMethod` asks.
    func hasMethod(ofType descriptor: String, name: String, parameters: String) -> Bool {
        methodDescriptor(ofType: descriptor, name: name, parameters: parameters) != nil
    }

    /// The descriptor of a class's method with these parameter types, return type
    /// included: from the package's own code (or a superclass's) or a stand-in.
    func methodDescriptor(ofType descriptor: String, name: String, parameters: String) -> String? {
        if Self.objectMethods.contains(where: { $0.name == name && $0.parameters == parameters }) {
            return parameters + "V"
        }
        let owner = DexFile.className(from: descriptor)
        for current in supertypeChain(of: owner) {
            if let key = natives.keys.first(where: { $0.hasPrefix("\(current).\(name)\(parameters)") }) {
                let prefix = "\(current).\(name)"
                return String(key.dropFirst(prefix.count))
            }
            if let classInfo = dex.classNamed(current),
               let method = classInfo.methods.first(where: { $0.name == name && $0.descriptor.hasPrefix(parameters) }) {
                return method.descriptor
            }
        }
        return nil
    }

    /// Whether a class has a constructor with these parameter types, in its own
    /// code or a stand-in. `Class.getConstructor` asks.
    func hasConstructor(ofType descriptor: String, parameters: String) -> Bool {
        let current = DexFile.className(from: descriptor)
        if natives.keys.contains(where: { $0.hasPrefix("\(current).<init>\(parameters)") }) { return true }
        guard let classInfo = dex.classNamed(current) else { return false }
        return classInfo.methods.contains(where: { $0.name == "<init>" && $0.descriptor == parameters + "V" })
    }

    /// The methods every object answers itself, which no class lists.
    private static let objectMethods: [(name: String, parameters: String)] = [
        ("toString", "()"), ("hashCode", "()"), ("getClass", "()"), ("equals", "(Ljava/lang/Object;)"),
        ("notify", "()"), ("notifyAll", "()"),
    ]

    /// The parameter descriptors of a `Class[]` a reflection call is given, as the
    /// start of a method descriptor: "()" for none, "(Ljava/lang/String;I)" for two.
    func parameterDescriptor(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> String {
        let arrayHandle = handle(arguments, index)
        if arrayHandle == 0 { return "()" }
        guard case .array(let array)? = object(at: arrayHandle) else {
            throw InterpreterError.javaException("IllegalArgumentException: \(name) needs a Class array")
        }
        var parameters = "("
        for word in array.words {
            guard case .classObject(let descriptor)? = object(at: word) else {
                throw InterpreterError.javaException("IllegalArgumentException: \(name) needs class values")
            }
            parameters += descriptor
        }
        return parameters + ")"
    }

    func runtimeClassName(of object: HeapObject) -> String {
        switch object {
        case .instance(let instance): return instance.className
        case .string: return "java.lang.String"
        case .array: return "java.lang.Object"
        case .classObject: return "java.lang.Class"
        }
    }

    /// Runs a class's static initialiser once, after its superclass's.
    private func initialize(_ classInfo: DexClassInfo) throws {
        guard !initializedClasses.contains(classInfo.name) else { return }
        initializedClasses.insert(classInfo.name)

        if let superName = classInfo.superName,
           let superClass = dex.classNamed(superName) {
            try initialize(superClass)
        }
        if let initializer = classInfo.methods.first(where: {
            $0.name == "<clinit>" && $0.descriptor == "()V"
        }) {
            _ = try execute(method: initializer, of: classInfo, arguments: [])
        }
    }

    func runtimeInstance(_ className: String) -> UInt32 {
        allocate(.instance(HeapInstance(className: className)))
    }

    /// The single instance of a Kotlin object or a companion object, built by
    /// its own constructor once so its fields are set: an instance made without
    /// its constructor has none.
    private var singletons: [String: UInt32] = [:]

    func singleton(of name: String) -> UInt32 {
        if let existing = singletons[name] { return existing }

        var handle: UInt32
        if let classInfo = dex.classNamed(name) {
            do {
                try initialize(classInfo)
                let instance = allocate(.instance(HeapInstance(className: classInfo.name)))
                // Kept before its constructor runs: one that asks for itself
                // gets this very instance instead of building another.
                singletons[name] = instance
                if let initializer = classInfo.methods.first(where: {
                    $0.name == "<init>" && (
                        $0.descriptor == "()V"
                            || $0.descriptor == "(Lkotlin/jvm/internal/DefaultConstructorMarker;)V"
                    )
                }) {
                    _ = try execute(method: initializer, of: classInfo, arguments: [instance, 0])
                }
                handle = instance
            } catch {
                if trace { recentOperations.append("singleton \(name) failed: \(error.localizedDescription)") }
                handle = runtimeInstance(name)
            }
        } else {
            handle = runtimeInstance(name)
        }
        singletons[name] = handle
        return handle
    }

    func register(_ key: String, _ native: @escaping Native) {
        natives[key] = native
    }

    /// Registers a stand-in under another class's name: the same method on a
    /// sibling type, as StrictMath is to Math.
    func registerAlias(_ key: String, _ source: String) {
        if let native = natives[source] { natives[key] = native }
    }

    func registerWildcard(_ key: String, _ native: @escaping (VirtualMachine, [UInt32], String) throws -> RuntimeValue) {
        wildcardNatives[key] = native
    }

    /// An instance that carries a Swift object, for a library stand-in.
    func allocateForeign(_ className: String, _ payload: Any) -> UInt32 {
        let handle = allocate(.instance(HeapInstance(className: className)))
        foreign[handle] = payload
        if trace { recentOperations.append("foreign \(className)@\(String(handle, radix: 16))") }
        return handle
    }

    func payload<T>(at handle: UInt32, as type: T.Type) -> T? {
        foreign[handle] as? T
    }

    /// Writes a field a stand-in models on an instance the package made, by the
    /// field reference the package's own code reads it with.
    func setField(_ reference: Int, on handle: UInt32, to value: UInt32) throws {
        let instance = try instanceObject(at: handle)
        instance.fields[reference] = UInt64(value)
    }

    /// The field reference in this package for a library field, when the
    /// package reads it — a function reference's bound receiver, say.
    func fieldReferenceIndex(owner: String, name: String) -> Int? {
        dex.fieldReferences.firstIndex { $0.owner == owner && $0.name == name }
    }

    /// The elements of a list the runtime produced (a `listOf`, a `List`).
    func elements(of handle: UInt32) -> [UInt32]? {
        if let list = foreign[handle] as? NativeList { return list.items }
        guard case .array(let array)? = object(at: handle) else { return nil }
        return array.words
    }

    /// A static field's stored value, if one has been set: a slot array with a presence
    /// bitmap, so `sget` in a loop (every Kotlin `object` reads its `INSTANCE`) never
    /// hashes a dictionary key.
    @inline(__always)
    private func storedStaticField(at index: Int) -> UInt64? {
        guard index >= 0, index < staticFieldCount else { return nil }
        let mask = UInt64(1) << UInt64(index & 63)
        guard staticFieldFlags[index >> 6] & mask != 0 else { return nil }
        return staticFieldValues[index]
    }

    @inline(__always)
    private func storeStaticField(_ value: UInt64, at index: Int) {
        guard index >= 0, index < staticFieldCount else { return }
        staticFieldValues[index] = value
        staticFieldFlags[index >> 6] |= UInt64(1) << UInt64(index & 63)
    }

    /// A static field's value. A class in the package is initialised the first
    /// time one of its static fields is read; a library class's companion
    /// object has not been set by anything, so one is made for it, to be
    /// answered by a stand-in.
    private func staticValue(at index: Int) -> UInt64 {
        if let stored = storedStaticField(at: index) { return stored }
        guard index >= 0, index < dex.fieldReferences.count else { return 0 }

        let field = dex.fieldReferences[index]
        if let owner = dex.classNamed(field.owner) {
            if !initializedClasses.contains(owner.name) {
                do {
                    try initialize(owner)
                } catch {
                    if trace { recentOperations.append("init \(owner.name) failed: \(error.localizedDescription)") }
                }
                if let stored = storedStaticField(at: index) { return stored }
            }
        }
        if (field.name == "Companion" || field.name == "INSTANCE"),
           field.type.hasPrefix("L"), field.type.hasSuffix(";") {
            let handle = singleton(of: DexFile.className(from: field.type))
            storeStaticField(UInt64(handle), at: index)
            return UInt64(handle)
        }
        if let known = libraryStaticFields["\(field.owner).\(field.name)"] {
            storeStaticField(known, at: index)
            return known
        }

        // A library object held in a static field named after its class, the
        // way kotlin.random.Random.Default is a Random$Default: make one.
        if field.name != "<clinit>", field.type.hasPrefix("L"), field.type.hasSuffix(";") {
            let nestedName = DexFile.className(from: field.type)
            if nestedName == field.owner + "$" + field.name {
                let handle = runtimeInstance(nestedName)
                storeStaticField(UInt64(handle), at: index)
                return UInt64(handle)
            }
        }

        // A library enum's constant: a value of that enum, with its own name.
        if field.type.hasPrefix("L"), field.type.hasSuffix(";"),
           DexFile.className(from: field.type) == field.owner {
            let handle = allocateForeign(field.owner, NativeEnum(field.name, 0))
            storeStaticField(UInt64(handle), at: index)
            return UInt64(handle)
        }
        return 0
    }

    func classDescriptor(of name: String) -> String {
        name.hasPrefix("[") ? name : "L" + name.replacingOccurrences(of: ".", with: "/") + ";"
    }

    func hasDexClass(_ name: String) -> Bool {
        dex.classNamed(name) != nil
    }

    /// The superclass a package class names, when the package has one.
    func classSuperName(_ name: String) -> String? {
        dex.classNamed(name)?.superName
    }

    /// The interfaces a package class names directly.
    func classInterfaceNames(_ name: String) -> [String] {
        dex.classNamed(name)?.interfaces ?? []
    }

    /// A library enum constant, cached so the same object is handed out each time.
    func enumConstant(owner: String, names: [String], wanted: String) -> UInt32 {
        let key = "\(owner)|\(wanted)"
        if let existing = enumCache[key] { return existing }

        let index = names.firstIndex(of: wanted) ?? 0
        let handle = allocateForeign(owner, NativeEnum(wanted, Int32(index)))
        enumCache[key] = handle
        return handle
    }

    /// Makes a library enum's constants available by name at the ordinals its declaration gives,
    /// so `values()`, `ordinal()` and Kotlin's `when` switch maps all agree.
    func seedEnum(_ owner: String, _ names: [String]) {
        for name in names {
            let handle = enumConstant(owner: owner, names: names, wanted: name)
            libraryStaticFields["\(owner).\(name)"] = UInt64(handle)
        }
    }

    /// An empty kotlinx.serialization JsonObject, for models that must not see null.
    func emptyJSONObject() -> UInt32 {
        if let existing = enumCache["json.empty"] { return existing }

        let handle = allocateForeign("kotlinx.serialization.json.JsonObject", NativeJson())
        enumCache["json.empty"] = handle
        return handle
    }

    func describe(_ value: RuntimeValue) -> String {
        switch value {
        case .void:
            return "void"
        case .int(let value):
            return "\(value)"
        case .long(let value):
            return "\(value)"
        case .float(let value):
            return "\(value)"
        case .double(let value):
            return "\(value)"
        case .object(let handle):
            guard let object = object(at: handle) else { return "null" }
            switch object {
            case .string(let text):
                return "\"\(text)\""
            case .instance(let instance):
                return "\(instance.className)@\(String(handle, radix: 16))"
            case .array(let array):
                return "\(array.typeDescriptor)[\(array.count)]"
            case .classObject(let descriptor):
                return "class \(descriptor)"
            }
        }
    }

    /// Handles whose `toString()` is being asked for right now, so a `toString()` that
    /// stringifies itself falls back to the class name instead of recursing.
    private var stringifying: Set<UInt32> = []

    /// The text of an object the way Java's `String.valueOf` does: a string is itself, null is
    /// "null", and anything else answers its own `toString()` — a jsoup element its HTML,
    /// where `describe` gives "org.jsoup.nodes.Element@146".
    func stringValue(of handle: UInt32) -> String {
        guard handle != 0 else { return "null" }
        if let text = string(at: handle) { return text }
        // A boxed number or a decimal answers as the number it holds, the way Java prints one.
        if let box = payload(at: handle, as: NativeBox.self), let object = object(at: handle) {
            switch runtimeClassName(of: object) {
            case "java.lang.Double":
                return String(Double(bitPattern: UInt64(box.bits)))
            case "java.lang.Float":
                return String(Float(bitPattern: box.bits))
            case "java.lang.Long":
                return String(Int64(bitPattern: UInt64(box.bits)))
            case "java.lang.Character":
                return Unicode.Scalar(box.bits).map(String.init) ?? ""
            default:
                return String(Int32(bitPattern: box.bits))
            }
        }
        guard case .instance? = object(at: handle), !stringifying.contains(handle) else {
            return describe(.object(handle))
        }

        stringifying.insert(handle)
        defer { stringifying.remove(handle) }

        if let outcome = try? call(method: "toString", descriptor: "()Ljava/lang/String;", on: handle),
           case .object(let textHandle) = outcome.value,
           let text = string(at: textHandle) {
            return text
        }
        return describe(.object(handle))
    }

    // MARK: - Heap

    @inline(__always)
    func allocate(_ object: HeapObject) -> UInt32 {
        heap.append(object)
        return UInt32(heap.count)
    }

    /// Puts another value in the place of what a handle points at, for a
    /// stand-in whose constructor makes a string or another value.
    func replace(_ handle: UInt32, with object: HeapObject) {
        guard handle != 0, Int(handle) <= heap.count else { return }
        heap[Int(handle) - 1] = object
        utf16Units[handle] = nil
    }

    @inline(__always)
    func object(at handle: UInt32) -> HeapObject? {
        guard handle != 0, Int(handle) <= heap.count else { return nil }
        return heap[Int(handle) - 1]
    }

    @inline(__always)
    func string(at handle: UInt32) -> String? {
        guard handle != 0, Int(handle) <= heap.count else { return nil }
        if case .string(let text) = heap[Int(handle) - 1] { return text }
        return nil
    }

    /// The UTF-16 units of a string, the way Java counts and indexes them:
    /// built once for a string handle and kept, so an extension that scans a
    /// page a character at a time is not rebuilding it for every character.
    func utf16(at handle: UInt32) -> [UInt16]? {
        if let cached = utf16Units[handle] { return cached }
        guard let text = string(at: handle) else { return nil }
        let units = Array(text.utf16)
        utf16Units[handle] = units
        return units
    }

    /// A string object, for arguments handed to `run`.
    func makeString(_ text: String) -> RuntimeValue {
        .object(stringHandle(text))
    }

    @inline(__always)
    func stringHandle(_ text: String) -> UInt32 {
        if let existing = stringHandles[text] { return existing }
        let handle = allocate(.string(text))
        stringHandles[text] = handle
        return handle
    }

    func classHandle(_ descriptor: String) -> UInt32 {
        if let existing = classHandles[descriptor] { return existing }
        let handle = allocate(.classObject(descriptor))
        classHandles[descriptor] = handle
        return handle
    }

    private func arrayObject(at handle: UInt32) throws -> HeapArray {
        guard case .array(let array)? = object(at: handle) else {
            throw InterpreterError.nullReference("array")
        }
        return array
    }

    private func instanceObject(at handle: UInt32) throws -> HeapInstance {
        guard case .instance(let instance)? = object(at: handle) else {
            throw InterpreterError.nullReference("object")
        }
        return instance
    }

    // MARK: - Pools

    private func string(at index: Int) throws -> String {
        guard index >= 0, index < dex.strings.count else {
            throw InterpreterError.badIndex("string \(index)")
        }
        return dex.strings[index]
    }

    private func typeDescriptor(at index: Int) throws -> String {
        guard index >= 0, index < dex.types.count else {
            throw InterpreterError.badIndex("type \(index)")
        }
        return dex.types[index]
    }

    /// The class name a type descriptor stands for, kept by its type index: a cast, an
    /// `instance-of` and a `new-instance` in a loop ask for the same one every pass.
    private func typeClassName(at index: Int) throws -> String {
        if let cached = typeNames[index] { return cached }
        let name = DexFile.className(from: try typeDescriptor(at: index))
        typeNames[index] = name
        return name
    }

    private func checkFieldReference(_ index: Int) throws {
        guard index >= 0, index < dex.fieldReferences.count else {
            throw InterpreterError.badIndex("field \(index)")
        }
    }

    /// The handle for one of the package's constant strings, kept by its index so a
    /// `const-string` in a loop does not look the text up in the pool every time.
    private func constantStringHandle(_ index: Int) throws -> UInt32 {
        if let known = constantStrings[index] { return known }
        let handle = stringHandle(try string(at: index))
        constantStrings[index] = handle
        return handle
    }

    /// The register file for a call at this depth, fitted and zeroed for its register count.
    private func registerFile(at depth: Int, count: Int) -> Registers {
        while registerFiles.count <= depth {
            registerFiles.append(Registers(count: 0))
        }
        let file = registerFiles[depth]
        file.reset(count: count)
        return file
    }

    /// The argument words an invoke passes, gathered from the instruction's packed
    /// register list into a buffer reused per call depth.
    private func argumentWords(_ op: Dalvik.Operation, in regs: Registers, depth: Int) throws -> [UInt32] {
        while argumentBuffers.count <= depth {
            argumentBuffers.append([])
        }
        argumentBuffers[depth].removeAll(keepingCapacity: true)
        let count = op.argumentCount
        if op.hasRangeArguments {
            let first = op.argumentRegisters
            for position in 0..<count {
                argumentBuffers[depth].append(try regs.word(first + position))
            }
        } else {
            let packed = op.argumentRegisters
            for position in 0..<count {
                argumentBuffers[depth].append(try regs.word((packed >> (position * 4)) & 0xF))
            }
        }
        return argumentBuffers[depth]
    }

    // MARK: - Type checks

    /// The supertypes of the library classes the runtime models itself, so
    /// `is` and `as` answer for them the way the library's own classes do.
    static var librarySupertypes: [String: [String]] = [
        "java.lang.Object": [],
        "java.lang.Enum": [],
        "eu.kanade.tachiyomi.source.model.SManga": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$ContentRating": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$ReadingMode": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$Tracker": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$Rating": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$Stats": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$ExternalLink": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SManga$ExtraInfo": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SChapter": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SChapter$Stats": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SChapter$Thumbnail": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SChapter$ContentAccess": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.SChapter$ContentAccess$Open": ["eu.kanade.tachiyomi.source.model.SChapter$ContentAccess"],
        "eu.kanade.tachiyomi.source.model.SChapter$ContentAccess$Unlocked": ["eu.kanade.tachiyomi.source.model.SChapter$ContentAccess"],
        "eu.kanade.tachiyomi.source.model.SChapter$ContentAccess$Locked": ["eu.kanade.tachiyomi.source.model.SChapter$ContentAccess"],
        "eu.kanade.tachiyomi.source.model.SChapter$ContentAccess$Scheduled": ["eu.kanade.tachiyomi.source.model.SChapter$ContentAccess"],
        "eu.kanade.tachiyomi.source.model.UpdateStrategy": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.MangasPage": [],
        "eu.kanade.tachiyomi.source.model.Page": ["androidx.annotation.Keep"],
        "eu.kanade.tachiyomi.source.model.SMangaUpdate": [],
        "eu.kanade.tachiyomi.animesource.model.SAnime": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.SEpisode": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.AnimeUpdateStrategy": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.FetchType": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.Video": [],
        "eu.kanade.tachiyomi.animesource.model.Hoster": [],
        "eu.kanade.tachiyomi.animesource.model.Track": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.TimeStamp": ["java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.ChapterType": ["java.lang.Enum", "java.io.Serializable"],
        "eu.kanade.tachiyomi.source.model.Filter": [],
        "eu.kanade.tachiyomi.source.model.Filter$Header": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$Separator": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$Select": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$Text": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$CheckBox": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$TriState": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$Group": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$Sort": ["eu.kanade.tachiyomi.source.model.Filter"],
        "eu.kanade.tachiyomi.source.model.Filter$Sort$Selection": [],
        "eu.kanade.tachiyomi.source.Source": [],
        "eu.kanade.tachiyomi.source.CatalogueSource": ["eu.kanade.tachiyomi.source.Source"],
        "eu.kanade.tachiyomi.source.online.HttpSource": ["eu.kanade.tachiyomi.source.CatalogueSource"],
        "eu.kanade.tachiyomi.source.online.ParsedHttpSource": ["eu.kanade.tachiyomi.source.online.HttpSource"],
        "eu.kanade.tachiyomi.animesource.AnimeSource": [],
        "eu.kanade.tachiyomi.animesource.AnimeCatalogueSource": ["eu.kanade.tachiyomi.animesource.AnimeSource"],
        "eu.kanade.tachiyomi.animesource.online.AnimeHttpSource": ["eu.kanade.tachiyomi.animesource.AnimeCatalogueSource"],
        "eu.kanade.tachiyomi.animesource.online.ParsedAnimeHttpSource": ["eu.kanade.tachiyomi.animesource.online.AnimeHttpSource"],
        "okhttp3.Interceptor": [],
        "eu.kanade.tachiyomi.network.interceptor.UncaughtExceptionInterceptor": ["okhttp3.Interceptor"],
        "eu.kanade.tachiyomi.network.interceptor.UserAgentInterceptor": ["okhttp3.Interceptor"],
        "eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor": ["okhttp3.Interceptor"],
        "kotlinx.serialization.json.JsonElement": ["java.io.Serializable"],
        "kotlinx.serialization.json.JsonObject": ["kotlinx.serialization.json.JsonElement", "java.util.Map"],
        "kotlinx.serialization.json.JsonArray": ["kotlinx.serialization.json.JsonElement", "java.util.List"],
        "kotlinx.serialization.json.JsonPrimitive": ["kotlinx.serialization.json.JsonElement"],
        "kotlinx.serialization.json.JsonNull": ["kotlinx.serialization.json.JsonPrimitive"],
        "kotlinx.serialization.json.JsonObjectEntry": ["java.util.Map$Entry"],
        "kotlinx.serialization.json.Json": ["kotlinx.serialization.StringFormat"],
        "kotlinx.serialization.KSerializer": [
            "kotlinx.serialization.SerializationStrategy",
            "kotlinx.serialization.DeserializationStrategy",
        ],
        "kotlinx.serialization.SerializationStrategy": [],
        "kotlinx.serialization.DeserializationStrategy": [],
        "kotlinx.serialization.json.JsonTransformingSerializer": ["kotlinx.serialization.KSerializer"],
        "kotlinx.serialization.json.Json$Default": ["kotlinx.serialization.json.Json"],
        "kotlinx.serialization.json.JsonImpl": ["kotlinx.serialization.json.Json"],
        "java.util.ArrayList": ["java.util.List", "java.util.Collection", "java.lang.Iterable", "java.io.Serializable"],
        "java.util.LinkedList": ["java.util.List", "java.util.Collection", "java.lang.Iterable", "java.io.Serializable"],
        "java.util.HashSet": ["java.util.Set", "java.util.Collection", "java.lang.Iterable", "java.io.Serializable"],
        "java.util.LinkedHashSet": ["java.util.Set", "java.util.Collection", "java.lang.Iterable", "java.io.Serializable"],
        "java.util.TreeSet": ["java.util.Set", "java.util.Collection", "java.lang.Iterable", "java.io.Serializable"],
        "java.util.HashMap": ["java.util.Map", "java.io.Serializable"],
        "java.util.LinkedHashMap": ["java.util.Map", "java.io.Serializable"],
        "java.util.concurrent.ConcurrentHashMap": ["java.util.Map", "java.io.Serializable"],
        "java.util.Iterator": [],
        "java.lang.Number": ["java.io.Serializable"],
        "java.lang.CharSequence": [],
        "java.lang.Comparable": [],
        "java.lang.Cloneable": [],
        "java.lang.reflect.AccessibleObject": [],
        "java.lang.reflect.Field": ["java.lang.reflect.AccessibleObject"],
        "java.lang.reflect.Method": ["java.lang.reflect.AccessibleObject"],
        "java.lang.reflect.Constructor": ["java.lang.reflect.AccessibleObject"],
        "java.lang.Iterable": [],
        "java.io.Serializable": [],
        "java.io.Closeable": [],
        "java.util.Collection": ["java.lang.Iterable"],
        "java.util.List": ["java.util.Collection"],
        "java.util.Set": ["java.util.Collection"],
        "java.util.Map": [],
        "java.util.Map$Entry": [],
        "java.lang.Throwable": [],
        "java.lang.Error": ["java.lang.Throwable"],
        "kotlin.NotImplementedError": ["java.lang.Error"],
        "java.lang.Exception": ["java.lang.Throwable"],
        "java.lang.RuntimeException": ["java.lang.Exception"],
        "java.lang.IllegalArgumentException": ["java.lang.RuntimeException"],
        "java.lang.IllegalStateException": ["java.lang.RuntimeException"],
        "java.lang.NullPointerException": ["java.lang.RuntimeException"],
        "java.lang.ArithmeticException": ["java.lang.RuntimeException"],
        "java.lang.ClassCastException": ["java.lang.RuntimeException"],
        "java.lang.IndexOutOfBoundsException": ["java.lang.RuntimeException"],
        "java.lang.ArrayIndexOutOfBoundsException": ["java.lang.IndexOutOfBoundsException"],
        "java.lang.NumberFormatException": ["java.lang.IllegalArgumentException"],
        "java.lang.NoSuchElementException": ["java.lang.RuntimeException"],
        "java.lang.UnsupportedOperationException": ["java.lang.RuntimeException"],
        "java.io.IOException": ["java.lang.Exception"],
        "java.io.FileNotFoundException": ["java.io.IOException"],
        "java.net.SocketTimeoutException": ["java.io.IOException"],
        "java.net.UnknownHostException": ["java.io.IOException"],
        "javax.net.ssl.SSLException": ["java.io.IOException"],
        "okhttp3.ProtocolException": ["java.io.IOException"],
        "okhttp3.internal.http2.StreamResetException": ["java.io.IOException"],
        "kotlin.text.MatchNamedGroupCollection": ["kotlin.text.MatchGroupCollection", "java.util.Collection"],
        "kotlin.text.MatchGroupCollection": ["java.util.Collection"],
        "eu.kanade.tachiyomi.network.HttpException": ["java.lang.RuntimeException"],
        "kotlin.NoWhenBranchMatchedException": ["java.lang.RuntimeException"],
        "kotlinx.serialization.SerializationException": ["java.lang.IllegalArgumentException"],
        "kotlinx.serialization.MissingFieldException": ["kotlinx.serialization.SerializationException"],
        "kotlinx.serialization.StringFormat": ["kotlinx.serialization.SerialFormat"],
        "kotlinx.serialization.SerialFormat": [],
        "java.lang.Integer": ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"],
        "java.lang.Long": ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"],
        "java.lang.Double": ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"],
        "java.lang.Float": ["java.lang.Number", "java.lang.Comparable", "java.io.Serializable"],
        "java.lang.Boolean": ["java.lang.Comparable", "java.io.Serializable"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter": [],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilterList": ["java.util.List", "java.util.Collection", "java.lang.Iterable"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Header": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Separator": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Select": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Text": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$CheckBox": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$TriState": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Group": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Sort": ["eu.kanade.tachiyomi.animesource.model.AnimeFilter"],
        "eu.kanade.tachiyomi.animesource.model.AnimeFilter$Sort$Selection": [],
        "eu.kanade.tachiyomi.animesource.model.AnimeRelation": [],
        "eu.kanade.tachiyomi.animesource.model.AnimesPage": [],
        "eu.kanade.tachiyomi.animesource.model.SAnimeSeasonUpdate": [],
        "eu.kanade.tachiyomi.animesource.model.SAnimeEpisodeUpdate": [],
        "okhttp3.Headers": [],
        "androidx.preference.Preference": [],
        "androidx.preference.PreferenceGroup": ["androidx.preference.Preference"],
        "androidx.preference.PreferenceScreen": ["androidx.preference.PreferenceGroup"],
        "androidx.preference.PreferenceCategory": ["androidx.preference.PreferenceGroup"],
        "androidx.preference.DialogPreference": ["androidx.preference.Preference"],
        "androidx.preference.TwoStatePreference": ["androidx.preference.Preference"],
        "androidx.preference.SwitchPreference": ["androidx.preference.TwoStatePreference"],
        "androidx.preference.SwitchPreferenceCompat": ["androidx.preference.TwoStatePreference"],
        "androidx.preference.CheckBoxPreference": ["androidx.preference.TwoStatePreference"],
        "androidx.preference.ListPreference": ["androidx.preference.DialogPreference"],
        "androidx.preference.MultiSelectListPreference": ["androidx.preference.DialogPreference"],
        "androidx.preference.EditTextPreference": ["androidx.preference.DialogPreference"],
        "androidx.preference.PreferenceManager": [],
        "okhttp3.HttpUrl": ["java.io.Serializable"],
        "okhttp3.Response": ["java.io.Closeable"],
        "okhttp3.ResponseBody": ["java.io.Closeable"],
        "okio.Buffer": ["okio.BufferedSource", "okio.Source", "java.io.Closeable"],
        "okio.BufferedSource": ["okio.Source", "java.io.Closeable"],
        "okio.ByteString": ["java.io.Serializable", "java.lang.Comparable"],
    ]

    private func isInstance(_ handle: UInt32, ofTypeAt index: Int) throws -> Bool {
        let typeDescriptor = try typeDescriptor(at: index)
        guard let object = object(at: handle) else { return false }

        switch object {
        case .string:
            return typeDescriptor == "Ljava/lang/String;"
                || typeDescriptor == "Ljava/lang/Object;"
                || typeDescriptor == "Ljava/lang/CharSequence;"
                || typeDescriptor == "Ljava/lang/Comparable;"
                || typeDescriptor == "Ljava/io/Serializable;"
        case .array(let array):
            if typeDescriptor == "Ljava/lang/Object;" { return true }
            // An array is any array type: an array built as Object[] goes
            // where the code asks for String[].
            if typeDescriptor.hasPrefix("[") { return true }
            // And an array answers as a list: Kotlin's helpers hand one over
            // where a List is asked for. Java's arrays are Cloneable and
            // Serializable too.
            return array.typeDescriptor == typeDescriptor
                || typeDescriptor == "Ljava/lang/Iterable;"
                || typeDescriptor == "Ljava/util/Collection;"
                || typeDescriptor == "Ljava/util/List;"
                || typeDescriptor == "Ljava/util/Set;"
                || typeDescriptor == "Ljava/lang/Cloneable;"
                || typeDescriptor == "Ljava/io/Serializable;"
        case .instance(let instance):
            let target = try typeClassName(at: index)
            if target == "java.lang.Object" { return true }
            if instance.className == target { return true }

            let chain = typeChain(of: instance.className)
            if chain.names.contains(target) { return true }
            // The chain leaves this file, so the cast cannot be judged.
            return chain.isOpen
        case .classObject(let descriptor):
            return typeDescriptor == "Ljava/lang/Object;"
                || typeDescriptor == "Ljava/lang/Class;"
                || descriptor == typeDescriptor
        }
    }

    /// Everything an instance of a class is, and whether the chain leaves this file.
    /// Built once per class: a cast and an `instance-of` walk the graph on their own.
    private func typeChain(of className: String) -> TypeChain {
        if let cached = typeChains[className] { return cached }

        var names = Set<String>()
        var isOpen = false
        var pending: [String] = [className]
        while let current = pending.popLast() {
            guard names.insert(current).inserted else { continue }
            if let supertypes = Self.librarySupertypes[current] {
                pending.append(contentsOf: supertypes)
                continue
            }
            guard let classInfo = dex.classNamed(current) else {
                // The chain leaves this file, so the cast cannot be judged.
                isOpen = true
                continue
            }
            pending.append(contentsOf: classInfo.interfaces)
            if let superName = classInfo.superName {
                pending.append(superName)
            }
        }
        let chain = TypeChain(names: names, isOpen: isOpen)
        typeChains[className] = chain
        return chain
    }

    // MARK: - Calling

    private func invoke(
        referenceIndex: Int,
        opcode: UInt16,
        argumentWords: [UInt32],
        caller: DexClassInfo
    ) throws -> RuntimeValue {
        guard referenceIndex >= 0, referenceIndex < dex.methodReferences.count else {
            throw InterpreterError.badIndex("method \(referenceIndex)")
        }
        if trace { recentOperations.append("invoke \(dex.methodReferences[referenceIndex].key)") }

        switch opcode {
        case 0x6F, 0x75:
            // invoke-super: the superclass's method, not the receiver's own.
            if let superName = caller.superName {
                let target = callableVirtual(referenceIndex: referenceIndex, owner: superName)
                if case .missing = target {
                    // Fall through to the stand-in keyed by the reference's own owner.
                } else {
                    return try perform(target, argumentWords: argumentWords, referenceIndex: referenceIndex)
                }
            }
            let key = dex.methodReferences[referenceIndex].key
            if let native = natives[key] {
                return try native(self, argumentWords)
            }
            throw InterpreterError.missingMethod(key)

        case 0x71, 0x77, 0x70, 0x76:
            // invoke-static and invoke-direct
            let target = callableStatic(referenceIndex: referenceIndex)
            return try perform(target, argumentWords: argumentWords, referenceIndex: referenceIndex)

        default:
            // invoke-virtual, invoke-super and invoke-interface
            guard let receiver = argumentWords.first else {
                throw InterpreterError.arguments(
                    "\(dex.methodReferences[referenceIndex].key) has no receiver"
                )
            }
            guard receiver != 0 else {
                throw InterpreterError.nullReference(dex.methodReferences[referenceIndex].key)
            }

            let actualClass: String
            if let object = object(at: receiver) {
                actualClass = runtimeClassName(of: object)
            } else {
                throw InterpreterError.nullReference(dex.methodReferences[referenceIndex].key)
            }

            let target = callableVirtual(referenceIndex: referenceIndex, owner: actualClass)
            return try perform(target, argumentWords: argumentWords, referenceIndex: referenceIndex)
        }
    }

    /// The call a static or direct method reference lands on: the stand-in registered for
    /// its owner if there is one, the package's own method, or a stand-in along the chain.
    /// Looked up once per reference and kept for the calls that follow.
    private func callableStatic(referenceIndex: Int) -> Callable {
        if let known = staticCallables[referenceIndex] { return known }

        let reference = dex.methodReferences[referenceIndex]
        let found: Callable
        if let native = natives[reference.key] {
            found = .native(native)
        } else if let (classInfo, method) = resolve(owner: reference.owner, member: reference.member) {
            found = Callable(classInfo, method)
        } else if let native = nativeFor(owner: reference.owner, name: reference.name, descriptor: reference.descriptor) {
            found = .native(native)
        } else {
            found = .missing
        }
        staticCallables[referenceIndex] = found
        return found
    }

    /// The call a method reference lands on for an object of `owner`: the package's own
    /// method or a stand-in, looked up once per class and reference.
    private func callableVirtual(referenceIndex: Int, owner: String) -> Callable {
        let site: VirtualCallSite
        if let existing = virtualCallables[referenceIndex] {
            site = existing
            if let lastOwner = site.lastOwner, let last = site.lastCallable, lastOwner == owner {
                return last
            }
            if let known = site.byOwner[owner] {
                site.lastOwner = owner
                site.lastCallable = known
                return known
            }
        } else {
            let created = VirtualCallSite()
            virtualCallables[referenceIndex] = created
            site = created
        }

        let reference = dex.methodReferences[referenceIndex]
        let found: Callable
        if let (classInfo, method) = resolve(owner: owner, member: reference.member) {
            found = Callable(classInfo, method)
        } else if let native = nativeFor(owner: owner, name: reference.name, descriptor: reference.descriptor) {
            found = .native(native)
        } else {
            found = .missing
        }
        site.byOwner[owner] = found
        site.lastOwner = owner
        site.lastCallable = found
        return found
    }

    private func perform(
        _ callable: Callable,
        argumentWords: [UInt32],
        referenceIndex: Int
    ) throws -> RuntimeValue {
        switch callable {
        case .bound(let bound):
            return try execute(method: bound.method, of: bound.classInfo, arguments: argumentWords)
        case .native(let native):
            return try native(self, argumentWords)
        case .missing:
            throw InterpreterError.missingMethod(dex.methodReferences[referenceIndex].key)
        }
    }

    // MARK: - The machine

    private func execute(
        method: DexMethodInfo,
        of classInfo: DexClassInfo,
        arguments: [UInt32]
    ) throws -> RuntimeValue {
        guard depth < maxDepth else { throw InterpreterError.stackOverflow }
        depth += 1
        let level = depth
        defer { depth -= 1 }
        guard method.codeUnits > 0, method.codeOffset > 0 else {
            throw InterpreterError.missingMethod(
                "\(classInfo.name).\(method.name)\(method.descriptor)"
            )
        }

        let compiled: CompiledMethod
        if let cached = compiledMethods[method.codeOffset] {
            compiled = cached
        } else {
            let loaded = dex.codeUnits(at: method.codeOffset, count: method.codeUnits)
            let created = CompiledMethod(units: loaded)
            compiledMethods[method.codeOffset] = created
            compiled = created
        }
        let units = compiled.units
        let slots = compiled.slots
        guard method.registerCount >= arguments.count else {
            throw InterpreterError.arguments("\(classInfo.name).\(method.name)")
        }
        let regs = registerFile(at: level, count: method.registerCount)
        if !arguments.isEmpty {
            regs.setWords(arguments, at: method.registerCount - arguments.count)
        }

        // The return type decides how a return-wide reads its register, and the
        // descriptor cannot change while the method runs: ask once per call.
        let returnsFloat = method.descriptor.hasSuffix(")F")
        let returnsDouble = method.descriptor.hasSuffix(")D")

        callCount += 1
        frames.append(CallFrame(classIndex: classInfo.index, methodIndex: method.index))
        defer { _ = frames.popLast() }

        var pc = 0
        var pending: RuntimeValue?
        /// The exception a handler is about to take, for move-exception.
        var raised: InterpreterError?

        while pc < units.count {
            guard instructionCount < budget else { throw InterpreterError.budget }
            instructionCount += 1

            // The instruction at this code unit, decoded once: a payload is data
            // embedded in the code stream (the spec says not to step into one, so
            // its words are skipped) and is kept in the same slot as a skip count.
            let op: Dalvik.Operation
            let slot = slots[pc]
            if slot >= 0 {
                op = operationStore[Int(slot)]
            } else if slot > Int32.min {
                pc -= Int(slot)
                continue
            } else if Dalvik.isPayloadMarker(units[pc]) {
                let skip = payloadSize(units: units, at: pc)
                slots[pc] = Int32(-skip)
                pc += skip
                continue
            } else if let decoded = Dalvik.operation(units: units, at: pc) {
                operationStore.append(decoded)
                slots[pc] = Int32(operationStore.count - 1)
                op = decoded
            } else {
                throw InterpreterError.malformed("an instruction at code unit \(pc)")
            }

            if trace {
                recentOperations.append("\(classInfo.name).\(method.name)@\(pc) \(op.name)")
                if recentOperations.count > 40 {
                    recentOperations.removeFirst(recentOperations.count - 40)
                }
            }

            let lastResult = pending
            pending = nil
            var next = pc + op.width
            let instructionPC = pc

            do {
            switch op.opcode {
            // MARK: nop
            case 0x00:
                break

            // MARK: moves
            case 0x01...0x03, 0x07...0x09:
                try regs.setWord(try regs.word(op.b), op.a)
            case 0x04...0x06:
                try regs.setLong(try regs.long(op.b), op.a)
            case 0x0A:
                guard let lastResult else { throw InterpreterError.result("move-result") }
                switch lastResult {
                case .int(let value):
                    try regs.setInt(value, op.a)
                case .float(let value):
                    try regs.setFloat(value, op.a)
                default:
                    throw InterpreterError.malformed("move-result on \(describe(lastResult))")
                }
            case 0x0B:
                guard let lastResult else { throw InterpreterError.result("move-result-wide") }
                switch lastResult {
                case .long(let value):
                    try regs.setLong(value, op.a)
                case .double(let value):
                    try regs.setDouble(value, op.a)
                default:
                    throw InterpreterError.malformed("move-result-wide on \(describe(lastResult))")
                }
            case 0x0C:
                guard let lastResult else { throw InterpreterError.result("move-result-object") }
                guard case .object(let handle) = lastResult else {
                    throw InterpreterError.malformed("move-result-object on \(describe(lastResult))")
                }
                try regs.setWord(handle, op.a)

            // MARK: returns
            case 0x0D:
                if let thrown = raised {
                    raised = nil
                    let type = thrown.thrownType
                    let message = thrown.thrownMessage
                    let handle = allocateForeign(
                        type,
                        NativeThrowable(message.isEmpty ? nil : message)
                    )
                    try regs.setWord(handle, op.a)
                } else {
                    try regs.setWord(0, op.a)
                }
            case 0x0E:
                return .void
            case 0x0F:
                if returnsFloat {
                    return .float(try regs.float(op.a))
                }
                return .int(try regs.int(op.a))
            case 0x10:
                if returnsDouble {
                    return .double(try regs.double(op.a))
                }
                return .long(try regs.long(op.a))
            case 0x11:
                return .object(try regs.word(op.a))

            // MARK: constants
            case 0x12...0x15:
                try regs.setInt(Int32(truncatingIfNeeded: op.literal), op.a)
            case 0x16...0x19:
                try regs.setLong(op.literal, op.a)
            case 0x1A, 0x1B:
                try regs.setWord(constantStringHandle(op.reference), op.a)
            case 0x1C:
                let descriptor = try typeDescriptor(at: op.reference)
                if trace { recentOperations.append("class \(descriptor)") }
                try regs.setWord(classHandle(descriptor), op.a)

            // MARK: monitors (single-threaded, so nothing to lock)
            case 0x1D, 0x1E:
                let handle = try regs.word(op.a)
                guard handle != 0 else {
                    throw InterpreterError.nullReference(op.name)
                }

            // MARK: types
            case 0x1F:
                let handle = try regs.word(op.a)
                if handle != 0 {
                    if trace { recentOperations.append("cast \(try typeDescriptor(at: op.reference))") }
                    guard try isInstance(handle, ofTypeAt: op.reference) else {
                        throw InterpreterError.cast(
                            "\(describe(.object(handle))) cannot be cast to \(try typeDescriptor(at: op.reference))"
                        )
                    }
                }
            case 0x20:
                let handle = try regs.word(op.b)
                if trace { recentOperations.append("instanceof \(try typeDescriptor(at: op.reference))") }
                let matches = try isInstance(handle, ofTypeAt: op.reference)
                try regs.setInt(matches ? 1 : 0, op.a)
            case 0x27:
                let handle = try regs.word(op.a)
                guard handle != 0 else { throw InterpreterError.nullReference("throw") }
                var type = "java.lang.Throwable"
                if case .instance(let instance)? = object(at: handle) {
                    let name = instance.className
                    if name.hasSuffix("Exception") || name.hasSuffix("Error") || name.hasSuffix("Throwable") {
                        type = name
                    }
                }
                let detail = message(of: handle) ?? ""
                throw InterpreterError.javaException(detail.isEmpty ? "\(type):" : "\(type): \(detail)")

            // MARK: arrays
            case 0x21:
                let array = try arrayObject(at: try regs.word(op.b))
                try regs.setInt(Int32(array.count), op.a)

            case 0x22:
                if trace { recentOperations.append("new \(try typeDescriptor(at: op.reference))") }
                let className = try typeClassName(at: op.reference)
                try regs.setWord(allocate(.instance(HeapInstance(className: className))), op.a)

            case 0x23:
                let descriptor = try typeDescriptor(at: op.reference)
                guard descriptor.hasPrefix("[") else {
                    throw InterpreterError.malformed("new-array of \(descriptor)")
                }
                let size = Int(try regs.int(op.b))
                guard size >= 0 else {
                    throw InterpreterError.malformed("new-array of size \(size)")
                }
                let width = HeapArray.wordsPerElement(of: descriptor)
                let array = HeapArray(
                    typeDescriptor: descriptor,
                    words: [UInt32](repeating: 0, count: size * width)
                )
                try regs.setWord(allocate(.array(array)), op.a)

            case 0x24, 0x25:
                let descriptor = try typeDescriptor(at: op.reference)
                guard descriptor.hasPrefix("[") else {
                    throw InterpreterError.malformed("filled-new-array of \(descriptor)")
                }
                var words: [UInt32] = []
                words.reserveCapacity(op.argumentCount)
                if op.hasRangeArguments {
                    let first = op.argumentRegisters
                    for position in 0..<op.argumentCount {
                        words.append(try regs.word(first + position))
                    }
                } else {
                    let packed = op.argumentRegisters
                    for position in 0..<op.argumentCount {
                        words.append(try regs.word((packed >> (position * 4)) & 0xF))
                    }
                }
                let array = HeapArray(typeDescriptor: descriptor, words: words)
                pending = .object(allocate(.array(array)))

            case 0x26:
                let array = try arrayObject(at: try regs.word(op.a))
                try fillArray(array, from: op.target, units: units)

            case 0x44...0x4A:
                let array = try arrayObject(at: try regs.word(op.b))
                let index = Int(try regs.int(op.c))
                guard index >= 0, index < array.count else {
                    throw InterpreterError.arrayIndex(index, array.count)
                }
                let position = index * array.wordsPerElement
                let word = array.words[position]
                switch op.opcode {
                case 0x44:
                    try regs.setInt(Int32(bitPattern: word), op.a)
                case 0x45:
                    let high = array.words[position + 1]
                    try regs.setLong(Int64(bitPattern: UInt64(word) | UInt64(high) << 32), op.a)
                case 0x46:
                    try regs.setWord(word, op.a)
                case 0x47:
                    try regs.setInt(Int32(word & 1), op.a)
                case 0x48:
                    try regs.setInt(Int32(Int8(truncatingIfNeeded: word)), op.a)
                case 0x49:
                    try regs.setInt(Int32(UInt16(truncatingIfNeeded: word)), op.a)
                default:
                    try regs.setInt(Int32(Int16(truncatingIfNeeded: word)), op.a)
                }

            case 0x4B...0x51:
                let array = try arrayObject(at: try regs.word(op.b))
                let index = Int(try regs.int(op.c))
                guard index >= 0, index < array.count else {
                    throw InterpreterError.arrayIndex(index, array.count)
                }
                let position = index * array.wordsPerElement
                switch op.opcode {
                case 0x4B:
                    array.words[position] = UInt32(bitPattern: try regs.int(op.a))
                case 0x4C:
                    let bits = UInt64(bitPattern: try regs.long(op.a))
                    array.words[position] = UInt32(bits & 0xFFFF_FFFF)
                    array.words[position + 1] = UInt32(bits >> 32)
                case 0x4D:
                    array.words[position] = try regs.word(op.a)
                case 0x4E:
                    array.words[position] = try regs.word(op.a) & 1
                case 0x4F:
                    array.words[position] = try regs.word(op.a) & 0xFF
                case 0x50, 0x51:
                    array.words[position] = try regs.word(op.a) & 0xFFFF
                default:
                    break
                }

            // MARK: instance fields
            case 0x52...0x58:
                try checkFieldReference(op.reference)
                let instance = try instanceObject(at: try regs.word(op.b))
                let value = instance.fields[op.reference] ?? 0
                try writeField(value, kind: Int(op.opcode - 0x52), to: op.a, in: regs)

            case 0x59...0x5F:
                try checkFieldReference(op.reference)
                let instance = try instanceObject(at: try regs.word(op.b))
                instance.fields[op.reference] = try readField(
                    kind: Int(op.opcode - 0x59),
                    from: op.a,
                    in: regs
                )

            // MARK: static fields
            case 0x60...0x66:
                try checkFieldReference(op.reference)
                let value = staticValue(at: op.reference)
                try writeField(value, kind: Int(op.opcode - 0x60), to: op.a, in: regs)

            case 0x67...0x6D:
                try checkFieldReference(op.reference)
                storeStaticField(
                    try readField(
                        kind: Int(op.opcode - 0x67),
                        from: op.a,
                        in: regs
                    ),
                    at: op.reference
                )

            // MARK: calls
            case 0x6E...0x72, 0x74...0x78:
                pending = try invoke(
                    referenceIndex: op.reference,
                    opcode: op.opcode,
                    argumentWords: try argumentWords(op, in: regs, depth: level),
                    caller: classInfo
                )

            // MARK: unary operations
            case 0x7B...0x8F:
                try unary(op, in: regs)

            // MARK: binary operations
            case 0x90...0x9A:
                let lhs = try regs.int(op.b)
                let rhs = try regs.int(op.c)
                try regs.setInt(binaryInt(Int(op.opcode - 0x90), lhs, rhs), op.a)
            case 0x9B...0xA2:
                let lhs = try regs.long(op.b)
                let rhs = try regs.long(op.c)
                try regs.setLong(binaryLong(Int(op.opcode - 0x9B), lhs, rhs), op.a)
            case 0xA3...0xA5:
                let lhs = try regs.long(op.b)
                let distance = Int(UInt32(bitPattern: try regs.int(op.c)) & 0x3F)
                try regs.setLong(shiftLong(Int(op.opcode - 0xA3), lhs, distance), op.a)
            case 0xA6...0xAA:
                let lhs = try regs.float(op.b)
                let rhs = try regs.float(op.c)
                try regs.setFloat(binaryFloat(Int(op.opcode - 0xA6), lhs, rhs), op.a)
            case 0xAB...0xAF:
                let lhs = try regs.double(op.b)
                let rhs = try regs.double(op.c)
                try regs.setDouble(binaryDouble(Int(op.opcode - 0xAB), lhs, rhs), op.a)

            // MARK: two-address operations
            case 0xB0...0xBA:
                let lhs = try regs.int(op.a)
                let rhs = try regs.int(op.b)
                try regs.setInt(binaryInt(Int(op.opcode - 0xB0), lhs, rhs), op.a)
            case 0xBB...0xC2:
                let lhs = try regs.long(op.a)
                let rhs = try regs.long(op.b)
                try regs.setLong(binaryLong(Int(op.opcode - 0xBB), lhs, rhs), op.a)
            case 0xC3...0xC5:
                let lhs = try regs.long(op.a)
                let distance = Int(UInt32(bitPattern: try regs.int(op.b)) & 0x3F)
                try regs.setLong(shiftLong(Int(op.opcode - 0xC3), lhs, distance), op.a)
            case 0xC6...0xCA:
                let lhs = try regs.float(op.a)
                let rhs = try regs.float(op.b)
                try regs.setFloat(binaryFloat(Int(op.opcode - 0xC6), lhs, rhs), op.a)
            case 0xCB...0xCF:
                let lhs = try regs.double(op.a)
                let rhs = try regs.double(op.b)
                try regs.setDouble(binaryDouble(Int(op.opcode - 0xCB), lhs, rhs), op.a)

            // MARK: literals
            case 0xD0...0xD7:
                let lhs = try regs.int(op.b)
                let literal = Int32(truncatingIfNeeded: op.literal)
                switch op.opcode {
                case 0xD0:
                    try regs.setInt(lhs &+ literal, op.a)
                case 0xD1:
                    try regs.setInt(literal &- lhs, op.a)
                case 0xD2:
                    try regs.setInt(lhs &* literal, op.a)
                case 0xD3:
                    try regs.setInt(divideInt(lhs, literal, "div-int/lit16"), op.a)
                case 0xD4:
                    try regs.setInt(remainderInt(lhs, literal, "rem-int/lit16"), op.a)
                case 0xD5:
                    try regs.setInt(lhs & literal, op.a)
                case 0xD6:
                    try regs.setInt(lhs | literal, op.a)
                default:
                    try regs.setInt(lhs ^ literal, op.a)
                }

            case 0xD8...0xE2:
                let lhs = try regs.int(op.b)
                let literal = Int32(truncatingIfNeeded: op.literal)
                switch op.opcode {
                case 0xD8:
                    try regs.setInt(lhs &+ literal, op.a)
                case 0xD9:
                    try regs.setInt(literal &- lhs, op.a)
                case 0xDA:
                    try regs.setInt(lhs &* literal, op.a)
                case 0xDB:
                    try regs.setInt(divideInt(lhs, literal, "div-int/lit8"), op.a)
                case 0xDC:
                    try regs.setInt(remainderInt(lhs, literal, "rem-int/lit8"), op.a)
                case 0xDD:
                    try regs.setInt(lhs & literal, op.a)
                case 0xDE:
                    try regs.setInt(lhs | literal, op.a)
                case 0xDF:
                    try regs.setInt(lhs ^ literal, op.a)
                case 0xE0:
                    try regs.setInt(lhs << (literal & 31), op.a)
                case 0xE1:
                    try regs.setInt(lhs >> (literal & 31), op.a)
                default:
                    try regs.setInt(
                        Int32(bitPattern: UInt32(bitPattern: lhs) >> (UInt32(bitPattern: literal) & 31)),
                        op.a
                    )
                }

            // MARK: branches
            case 0x28...0x2A:
                next = try jump(op.target, in: units)

            case 0x2B, 0x2C:
                next = try switchTarget(op, at: instructionPC, key: try regs.int(op.a), units: units)

            case 0x2D...0x31:
                try regs.setInt(try compare(op, in: regs), op.a)

            case 0x32...0x3D:
                let lhs = try regs.int(op.a)
                let rhs = op.opcode <= 0x37 ? try regs.int(op.b) : 0
                let taken: Bool
                switch op.opcode {
                case 0x32, 0x38: taken = lhs == rhs
                case 0x33, 0x39: taken = lhs != rhs
                case 0x34, 0x3A: taken = lhs < rhs
                case 0x35, 0x3B: taken = lhs >= rhs
                case 0x36, 0x3C: taken = lhs > rhs
                default: taken = lhs <= rhs
                }
                if taken { next = try jump(op.target, in: units) }

            default:
                throw InterpreterError.unsupportedOpcode(op.name)
            }
            } catch let error as InterpreterError {
                // The extension's own catch: when a handler covers this
                // instruction and takes what was thrown, the code goes there
                // and move-exception holds the exception.
                if let target = handler(for: error, at: instructionPC, in: method) {
                    raised = error
                    next = target
                } else {
                    throw error
                }
            }

            pc = next
        }

        throw InterpreterError.malformed(
            "\(classInfo.name).\(method.name)\(method.descriptor) ran past its last instruction"
        )
    }

    // MARK: - Operand helpers

    private func jump(_ target: Int, in units: [UInt16]) throws -> Int {
        guard target >= 0, target <= units.count else {
            throw InterpreterError.malformed("branch to code unit \(target)")
        }
        return target
    }

    private func switchTarget(
        _ op: Dalvik.Operation,
        at instructionIndex: Int,
        key: Int32,
        units: [UInt16]
    ) throws -> Int {
        let payload = op.target
        guard payload >= 0, payload + 2 <= units.count else {
            throw InterpreterError.malformed("switch payload at \(payload)")
        }

        if op.opcode == 0x2B {
            guard units[payload] == 0x0100, payload + 4 <= units.count else {
                throw InterpreterError.malformed("packed-switch payload")
            }
            let size = Int(units[payload + 1])
            let firstKey = Int32(
                bitPattern: UInt32(units[payload + 2]) | UInt32(units[payload + 3]) << 16
            )
            let delta = Int(key) - Int(firstKey)
            guard delta >= 0, delta < size else { return instructionIndex + op.width }
            let entry = payload + 4 + delta * 2
            guard entry + 1 < units.count else {
                throw InterpreterError.malformed("packed-switch entry")
            }
            let offset = Int32(
                bitPattern: UInt32(units[entry]) | UInt32(units[entry + 1]) << 16
            )
            return try jump(instructionIndex + Int(offset), in: units)
        }

        guard units[payload] == 0x0200 else {
            throw InterpreterError.malformed("sparse-switch payload")
        }
        let size = Int(units[payload + 1])
        let keysStart = payload + 2
        let targetsStart = keysStart + size * 2
        guard targetsStart + size * 2 <= units.count else {
            throw InterpreterError.malformed("sparse-switch size")
        }
        // The keys are sorted by the file format, so a switch with many cases is bisected.
        var low = 0
        var high = size - 1
        while low <= high {
            let middle = (low + high) >> 1
            let entry = keysStart + middle * 2
            let candidate = Int32(
                bitPattern: UInt32(units[entry]) | UInt32(units[entry + 1]) << 16
            )
            if candidate == key {
                let target = targetsStart + middle * 2
                let offset = Int32(
                    bitPattern: UInt32(units[target]) | UInt32(units[target + 1]) << 16
                )
                return try jump(instructionIndex + Int(offset), in: units)
            }
            if candidate < key {
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return instructionIndex + op.width
    }

    /// The handler a thrown instruction goes to in this method, if one of
    /// its own try blocks catches it. Only what Java threw is caught: the
    /// runtime's own gaps still come through as they are.
    private func handler(for error: InterpreterError, at pc: Int, in method: DexMethodInfo) -> Int? {
        guard !method.tries.isEmpty, Self.isJavaThrown(error) else { return nil }
        let thrown = error.thrownType
        for block in method.tries where pc >= block.start && pc < block.start + block.count {
            for entry in block.handlers {
                if let type = entry.type {
                    if Self.catches(handlerType: type, thrown: thrown) { return entry.address }
                } else {
                    return entry.address
                }
            }
        }
        return nil
    }

    private static func isJavaThrown(_ error: InterpreterError) -> Bool {
        switch error {
        case .javaException, .nullReference, .cast, .arrayIndex, .divideByZero: return true
        default: return false
        }
    }

    private static func exceptionName(of error: InterpreterError) -> String {
        error.thrownType
    }

    private static func catches(handlerType: String, thrown: String) -> Bool {
        let target = DexFile.className(from: handlerType)
        if target == "java.lang.Throwable" || target == "java.lang.Exception" { return true }
        if target == thrown { return true }
        var current = superclass(of: thrown)
        var seen = Set<String>()
        while let name = current, seen.insert(name).inserted {
            if name == target { return true }
            current = superclass(of: name)
        }
        return false
    }

    /// The Java class a thrown exception extends, for the catch blocks that take it.
    private static func superclass(of name: String) -> String? {
        switch name {
        case "java.io.FileNotFoundException": return "java.io.IOException"
        case "okhttp3.ProtocolException",
             "java.net.SocketTimeoutException",
             "java.net.UnknownHostException",
             "javax.net.ssl.SSLException",
             "okhttp3.internal.http2.StreamResetException":
            return "java.io.IOException"
        case "java.io.IOException": return "java.lang.Exception"
        case "java.lang.NumberFormatException": return "java.lang.IllegalArgumentException"
        case "java.lang.ArrayIndexOutOfBoundsException": return "java.lang.IndexOutOfBoundsException"
        case "java.lang.IllegalArgumentException",
             "java.lang.IllegalStateException",
             "java.lang.NullPointerException",
             "java.lang.ArithmeticException",
             "java.lang.ClassCastException",
             "java.lang.IndexOutOfBoundsException",
             "java.lang.NoSuchElementException",
             "java.lang.UnsupportedOperationException",
             "eu.kanade.tachiyomi.network.HttpException":
            return "java.lang.RuntimeException"
        case "kotlinx.serialization.MissingFieldException": return "kotlinx.serialization.SerializationException"
        case "kotlinx.serialization.SerializationException": return "java.lang.IllegalArgumentException"
        case "kotlin.NotImplementedError": return "java.lang.Error"
        case "java.lang.RuntimeException": return "java.lang.Exception"
        case "java.lang.Error": return "java.lang.Throwable"
        case "java.lang.Exception": return "java.lang.Throwable"
        default: return nil
        }
    }

    private func compare(_ op: Dalvik.Operation, in regs: Registers) throws -> Int32 {
        switch op.opcode {
        case 0x31:
            let lhs = try regs.long(op.b)
            let rhs = try regs.long(op.c)
            return lhs == rhs ? 0 : (lhs > rhs ? 1 : -1)
        case 0x2D, 0x2E:
            let lhs = try regs.float(op.b)
            let rhs = try regs.float(op.c)
            if lhs.isNaN || rhs.isNaN { return op.opcode == 0x2D ? -1 : 1 }
            return lhs == rhs ? 0 : (lhs > rhs ? 1 : -1)
        default:
            let lhs = try regs.double(op.b)
            let rhs = try regs.double(op.c)
            if lhs.isNaN || rhs.isNaN { return op.opcode == 0x2F ? -1 : 1 }
            return lhs == rhs ? 0 : (lhs > rhs ? 1 : -1)
        }
    }

    private func payloadSize(units: [UInt16], at index: Int) -> Int {
        guard index + 1 < units.count else { return 1 }
        switch units[index] {
        case 0x0100:
            return Int(units[index + 1]) * 2 + 4
        case 0x0200:
            return Int(units[index + 1]) * 4 + 2
        case 0x0300:
            guard index + 3 < units.count else { return units.count - index }
            let width = Int(units[index + 1])
            let size = Int(units[index + 2]) | Int(units[index + 3]) << 16
            return (size * width + 1) / 2 + 4
        default:
            return 1
        }
    }

    private func fillArray(_ array: HeapArray, from payload: Int, units: [UInt16]) throws {
        guard payload >= 0, payload + 4 <= units.count, units[payload] == 0x0300 else {
            throw InterpreterError.malformed("fill-array-data payload")
        }
        let width = Int(units[payload + 1])
        let size = Int(units[payload + 2]) | Int(units[payload + 3]) << 16
        let dataStart = payload + 4
        let dataWords = (size * width + 1) / 2
        guard dataStart + dataWords <= units.count else {
            throw InterpreterError.malformed("fill-array-data size")
        }

        var bytes: [UInt8] = []
        bytes.reserveCapacity(dataWords * 2)
        for offset in 0..<dataWords {
            let word = units[dataStart + offset]
            bytes.append(UInt8(word & 0xFF))
            bytes.append(UInt8(word >> 8))
        }

        let count = min(size, array.count)
        for index in 0..<count {
            var value: UInt64 = 0
            for byteIndex in 0..<min(width, 8) {
                value |= UInt64(bytes[index * width + byteIndex]) << UInt64(byteIndex * 8)
            }
            let position = index * array.wordsPerElement
            array.words[position] = UInt32(value & 0xFFFF_FFFF)
            if array.wordsPerElement == 2 {
                array.words[position + 1] = UInt32(value >> 32)
            }
        }
    }

    // MARK: - Fields

    private func writeField(_ value: UInt64, kind: Int, to register: Int, in regs: Registers) throws {
        switch kind {
        case 0:
            try regs.setInt(Int32(truncatingIfNeeded: value), register)
        case 1:
            try regs.setLong(Int64(bitPattern: value), register)
        case 2:
            try regs.setWord(UInt32(truncatingIfNeeded: value), register)
        case 3:
            try regs.setInt(Int32(value & 1), register)
        case 4:
            try regs.setInt(Int32(Int8(truncatingIfNeeded: value)), register)
        case 5:
            try regs.setInt(Int32(UInt16(truncatingIfNeeded: value)), register)
        default:
            try regs.setInt(Int32(Int16(truncatingIfNeeded: value)), register)
        }
    }

    private func readField(kind: Int, from register: Int, in regs: Registers) throws -> UInt64 {
        switch kind {
        case 0:
            return UInt64(UInt32(bitPattern: try regs.int(register)))
        case 1:
            return UInt64(bitPattern: try regs.long(register))
        case 2:
            return UInt64(try regs.word(register))
        case 3:
            return UInt64(try regs.word(register) & 1)
        case 4:
            return UInt64(try regs.word(register) & 0xFF)
        case 5, 6:
            return UInt64(try regs.word(register) & 0xFFFF)
        default:
            return 0
        }
    }

    // MARK: - Arithmetic

    private func divideInt(_ lhs: Int32, _ rhs: Int32, _ name: String) throws -> Int32 {
        guard rhs != 0 else { throw InterpreterError.divideByZero(name) }
        return Int32(truncatingIfNeeded: Int64(lhs) / Int64(rhs))
    }

    private func remainderInt(_ lhs: Int32, _ rhs: Int32, _ name: String) throws -> Int32 {
        guard rhs != 0 else { throw InterpreterError.divideByZero(name) }
        return Int32(truncatingIfNeeded: Int64(lhs) % Int64(rhs))
    }

    private func binaryInt(_ operation: Int, _ lhs: Int32, _ rhs: Int32) throws -> Int32 {
        switch operation {
        case 0: return lhs &+ rhs
        case 1: return lhs &- rhs
        case 2: return lhs &* rhs
        case 3: return try divideInt(lhs, rhs, "div-int")
        case 4: return try remainderInt(lhs, rhs, "rem-int")
        case 5: return lhs & rhs
        case 6: return lhs | rhs
        case 7: return lhs ^ rhs
        case 8: return lhs << (rhs & 31)
        case 9: return lhs >> (rhs & 31)
        default:
            return Int32(bitPattern: UInt32(bitPattern: lhs) >> (UInt32(bitPattern: rhs) & 31))
        }
    }

    private func binaryLong(_ operation: Int, _ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        switch operation {
        case 0: return lhs &+ rhs
        case 1: return lhs &- rhs
        case 2: return lhs &* rhs
        case 3:
            guard rhs != 0 else { throw InterpreterError.divideByZero("div-long") }
            if lhs == Int64.min && rhs == -1 { return Int64.min }
            return lhs / rhs
        case 4:
            guard rhs != 0 else { throw InterpreterError.divideByZero("rem-long") }
            if lhs == Int64.min && rhs == -1 { return 0 }
            return lhs % rhs
        case 5: return lhs & rhs
        case 6: return lhs | rhs
        default: return lhs ^ rhs
        }
    }

    private func shiftLong(_ operation: Int, _ lhs: Int64, _ distance: Int) -> Int64 {
        switch operation {
        case 0:
            return lhs << Int64(distance)
        case 1:
            return lhs >> Int64(distance)
        default:
            return Int64(bitPattern: UInt64(bitPattern: lhs) >> UInt64(distance))
        }
    }

    private func binaryFloat(_ operation: Int, _ lhs: Float, _ rhs: Float) -> Float {
        switch operation {
        case 0: return lhs + rhs
        case 1: return lhs - rhs
        case 2: return lhs * rhs
        case 3: return lhs / rhs
        default: return lhs.truncatingRemainder(dividingBy: rhs)
        }
    }

    private func binaryDouble(_ operation: Int, _ lhs: Double, _ rhs: Double) -> Double {
        switch operation {
        case 0: return lhs + rhs
        case 1: return lhs - rhs
        case 2: return lhs * rhs
        case 3: return lhs / rhs
        default: return lhs.truncatingRemainder(dividingBy: rhs)
        }
    }

    private func unary(_ op: Dalvik.Operation, in regs: Registers) throws {
        switch op.opcode {
        case 0x7B:
            try regs.setInt(0 &- (try regs.int(op.b)), op.a)
        case 0x7C:
            try regs.setInt(~(try regs.int(op.b)), op.a)
        case 0x7D:
            try regs.setLong(0 &- (try regs.long(op.b)), op.a)
        case 0x7E:
            try regs.setLong(~(try regs.long(op.b)), op.a)
        case 0x7F:
            try regs.setFloat(-(try regs.float(op.b)), op.a)
        case 0x80:
            try regs.setDouble(-(try regs.double(op.b)), op.a)
        case 0x81:
            try regs.setLong(Int64(try regs.int(op.b)), op.a)
        case 0x82:
            try regs.setFloat(Float(try regs.int(op.b)), op.a)
        case 0x83:
            try regs.setDouble(Double(try regs.int(op.b)), op.a)
        case 0x84:
            try regs.setInt(Int32(truncatingIfNeeded: try regs.long(op.b)), op.a)
        case 0x85:
            try regs.setFloat(Float(try regs.long(op.b)), op.a)
        case 0x86:
            try regs.setDouble(Double(try regs.long(op.b)), op.a)
        case 0x87:
            try regs.setInt(intFromDouble(Double(try regs.float(op.b))), op.a)
        case 0x88:
            try regs.setLong(longFromDouble(Double(try regs.float(op.b))), op.a)
        case 0x89:
            try regs.setDouble(Double(try regs.float(op.b)), op.a)
        case 0x8A:
            try regs.setInt(intFromDouble(try regs.double(op.b)), op.a)
        case 0x8B:
            try regs.setLong(longFromDouble(try regs.double(op.b)), op.a)
        case 0x8C:
            try regs.setFloat(Float(try regs.double(op.b)), op.a)
        case 0x8D:
            try regs.setInt(Int32(Int8(truncatingIfNeeded: try regs.int(op.b))), op.a)
        case 0x8E:
            try regs.setInt(Int32(UInt16(truncatingIfNeeded: try regs.int(op.b))), op.a)
        default:
            try regs.setInt(Int32(Int16(truncatingIfNeeded: try regs.int(op.b))), op.a)
        }
    }

    private func intFromDouble(_ value: Double) -> Int32 {
        if value.isNaN { return 0 }
        if value >= 2_147_483_647 { return Int32.max }
        if value <= -2_147_483_648 { return Int32.min }
        return Int32(value)
    }

    private func longFromDouble(_ value: Double) -> Int64 {
        if value.isNaN { return 0 }
        if value >= 9_223_372_036_854_775_808 { return Int64.max }
        if value <= -9_223_372_036_854_775_808 { return Int64.min }
        return Int64(value)
    }

    // MARK: - Native stand-ins

    private func installNatives() {
        natives["java.lang.Object.<init>()V"] = { vm, args in
            guard let receiver = args.first, receiver != 0 else {
                throw InterpreterError.nullReference("java.lang.Object.<init>")
            }
            return .void
        }

        natives["java.lang.String.length()I"] = { vm, args in
            guard let units = vm.utf16(at: args.first ?? 0) else {
                throw InterpreterError.nullReference("java.lang.String.length")
            }
            return .int(Int32(units.count))
        }

        natives["java.lang.String.isEmpty()Z"] = { vm, args in
            guard let text = vm.string(at: args.first ?? 0) else {
                throw InterpreterError.nullReference("java.lang.String.isEmpty")
            }
            return .int(text.isEmpty ? 1 : 0)
        }

        natives["java.lang.String.equals(Ljava/lang/Object;)Z"] = { vm, args in
            guard let text = vm.string(at: args.first ?? 0) else {
                throw InterpreterError.nullReference("java.lang.String.equals")
            }
            let other = args.count > 1 ? vm.string(at: args[1]) : nil
            return .int(text == other ? 1 : 0)
        }

        natives["kotlin.jvm.internal.Intrinsics.checkNotNullParameter(Ljava/lang/Object;Ljava/lang/String;)V"] = { _, args in
            guard args.count >= 2, args[0] != 0 else {
                throw InterpreterError.nullReference("Intrinsics.checkNotNullParameter")
            }
            return .void
        }

        natives["kotlin.jvm.internal.Intrinsics.checkNotNull(Ljava/lang/Object;)V"] = { _, args in
            guard args.first != 0 else {
                throw InterpreterError.nullReference("Intrinsics.checkNotNull")
            }
            return .void
        }

        natives["kotlin.jvm.internal.Intrinsics.areEqual(Ljava/lang/Object;Ljava/lang/Object;)Z"] = { vm, args in
            let lhs = args.count > 0 ? args[0] : 0
            let rhs = args.count > 1 ? args[1] : 0
            if lhs == rhs { return .int(1) }
            guard let left = vm.object(at: lhs), let right = vm.object(at: rhs) else {
                return .int(0)
            }
            switch (left, right) {
            case (.string(let a), .string(let b)):
                return .int(a == b ? 1 : 0)
            case (.instance(let a), .instance(let b)):
                if a === b { return .int(1) }
                return .int(vm.sameInstance(lhs, rhs) ? 1 : 0)
            case (.array(let a), .array(let b)):
                return .int(a === b ? 1 : 0)
            default:
                return .int(0)
            }
        }

        // The class a source extends. Its fields are not modelled, only that
        // it exists, so a source can be created and its own code runs.
        natives["eu.kanade.tachiyomi.source.online.HttpSource.<init>()V"] = { _, args in
            guard let receiver = args.first, receiver != 0 else {
                throw InterpreterError.nullReference("HttpSource.<init>")
            }
            return .void
        }

        natives["java.lang.Object.getClass()Ljava/lang/Class;"] = { vm, args in
            guard let receiver = args.first, let object = vm.object(at: receiver) else {
                throw InterpreterError.nullReference("Object.getClass")
            }
            let name = vm.classDescriptor(of: vm.runtimeClassName(of: object))
            return .object(vm.classHandle(name))
        }

        natives["java.lang.Class.getDeclaredField(Ljava/lang/String;)Ljava/lang/reflect/Field;"] = { vm, args in
            guard args.count >= 2, case .classObject? = vm.object(at: args[0]) else {
                throw InterpreterError.nullReference("Class.getDeclaredField")
            }
            return .object(vm.runtimeInstance("java.lang.reflect.Field"))
        }

        natives["java.lang.reflect.AccessibleObject.setAccessible(Z)V"] = { _, args in
            guard let receiver = args.first, receiver != 0 else {
                throw InterpreterError.nullReference("AccessibleObject.setAccessible")
            }
            return .void
        }

        natives["java.lang.reflect.Field.set(Ljava/lang/Object;Ljava/lang/Object;)V"] = { _, args in
            guard args.count >= 3, args[0] != 0 else {
                throw InterpreterError.nullReference("Field.set")
            }
            return .void
        }

        natives["kotlin.LazyKt.lazy(Lkotlin/jvm/functions/Function0;)Lkotlin/Lazy;"] = { vm, args in
            let handle = vm.runtimeInstance("kotlin.Lazy")
            if let initializer = args.first {
                vm.lazyInitializers[handle] = initializer
            }
            return .object(handle)
        }

        natives["java.util.concurrent.atomic.AtomicBoolean.<init>(Z)V"] = { _, args in
            guard args.count >= 2, args[0] != 0 else {
                throw InterpreterError.nullReference("AtomicBoolean.<init>")
            }
            return .void
        }

        natives["java.util.concurrent.atomic.AtomicInteger.<init>(I)V"] = { _, args in
            guard args.count >= 2, args[0] != 0 else {
                throw InterpreterError.nullReference("AtomicInteger.<init>")
            }
            return .void
        }

        natives["java.util.concurrent.ConcurrentHashMap.<init>()V"] = { _, args in
            guard let receiver = args.first, receiver != 0 else {
                throw InterpreterError.nullReference("ConcurrentHashMap.<init>")
            }
            return .void
        }

        natives["kotlin.text.Regex.<init>(Ljava/lang/String;)V"] = { _, args in
            guard args.count >= 2, args[0] != 0 else {
                throw InterpreterError.nullReference("Regex.<init>")
            }
            return .void
        }

        natives["kotlin.text.Regex.<init>(Ljava/lang/String;Lkotlin/text/RegexOption;)V"] = { _, args in
            guard args.count >= 3, args[0] != 0 else {
                throw InterpreterError.nullReference("Regex.<init>")
            }
            return .void
        }

        natives["kotlin.ResultKt.throwOnFailure(Ljava/lang/Object;)V"] = { _, _ in
            .void
        }

        natives["kotlin.coroutines.jvm.internal.ContinuationImpl.<init>(Lkotlin/coroutines/Continuation;)V"] = { _, args in
            guard args.count >= 2, args[0] != 0 else {
                throw InterpreterError.nullReference("ContinuationImpl.<init>")
            }
            return .void
        }

        natives["kotlin.coroutines.intrinsics.IntrinsicsKt.getCOROUTINE_SUSPENDED()Ljava/lang/Object;"] = { vm, _ in
            if vm.suspendedHandle == 0 {
                vm.suspendedHandle = vm.runtimeInstance("kotlin.coroutines.intrinsics.CoroutineSingletons")
            }
            return .object(vm.suspendedHandle)
        }

        natives["kotlin.collections.CollectionsKt.listOf([Ljava/lang/Object;)Ljava/util/List;"] = { _, args in
            guard let array = args.first, array != 0 else {
                throw InterpreterError.nullReference("CollectionsKt.listOf")
            }
            return .object(array)
        }

        natives["okhttp3.MediaType$Companion.get(Ljava/lang/String;)Lokhttp3/MediaType;"] = { vm, args in
            guard args.count >= 2, args[0] != 0 else {
                throw InterpreterError.nullReference("MediaType.Companion.get")
            }
            return .object(vm.runtimeInstance("okhttp3.MediaType"))
        }

        installStandIns()
    }
}
