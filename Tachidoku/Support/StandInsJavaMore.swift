//
//  StandInsJavaMore.swift
//  Tachidoku
//
//  The smaller library corners extensions touch: the functional methods on
//  Map, List and Iterator, Class reflection basics, DecimalFormat, Kotlin's
//  stream and file helpers, and the rest of the sequence operators.
//

import Foundation

/// A java.text.DecimalFormat: the pattern's fraction digits and grouping.
final class NativeDecimalFormat {
    var pattern: String
    var maximumFractionDigits = 2
    var minimumFractionDigits = 0
    var groupingUsed = false

    init(_ pattern: String = "") {
        self.pattern = pattern
        apply(pattern)
    }

    func apply(_ pattern: String) {
        self.pattern = pattern
        groupingUsed = pattern.contains(",")
        guard let dot = pattern.firstIndex(of: ".") else {
            maximumFractionDigits = 0
            minimumFractionDigits = 0
            return
        }
        let fraction = pattern[pattern.index(after: dot)...].prefix(while: { $0 == "0" || $0 == "#" })
        maximumFractionDigits = fraction.filter { $0 == "0" || $0 == "#" }.count
        minimumFractionDigits = fraction.filter { $0 == "0" }.count
    }

    func text(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.numberStyle = groupingUsed ? .decimal : .none
        formatter.usesGroupingSeparator = groupingUsed
        formatter.maximumFractionDigits = maximumFractionDigits
        formatter.minimumFractionDigits = minimumFractionDigits
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
}

/// A java.io.PrintStream: what a source printed while running, kept aside.
final class NativePrintStream {
    var text = ""
}

/// A comparator built from key selectors, as compareBy and Comparator.comparing make.
final class NativeKeyComparator {
    let selectors: [UInt32]
    let descending: Bool
    let base: UInt32

    init(selectors: [UInt32], descending: Bool = false, base: UInt32 = 0) {
        self.selectors = selectors
        self.descending = descending
        self.base = base
    }
}

extension VirtualMachine {
    // MARK: - Installer

    func installJavaMoreStandIns() {
        Self.librarySupertypes["java.util.TreeMap"] = ["java.util.Map", "java.util.SortedMap", "java.io.Serializable"]
        Self.librarySupertypes["java.util.SortedMap"] = ["java.util.Map"]
        Self.librarySupertypes["java.io.ByteArrayOutputStream"] = ["java.io.OutputStream", "java.io.Closeable"]
        Self.librarySupertypes["java.io.FileInputStream"] = ["java.io.InputStream"]
        Self.librarySupertypes["java.util.Optional"] = []
        installMapFunctionalStandIns()
        installListFunctionalStandIns()
        installClassBasicsStandIns()
        installDecimalFormatStandIns()
        installKotlinIOStandIns()
        installKotlinSequenceBroadStandIns()
        installPrintStreamStandIns()
        installComparatorStandIns()
    }

    private func installComparatorStandIns() {
        let compareBy = "kotlin.comparisons.CompareBy"
        register("\(compareBy).compare(Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
            guard let comparator = vm.payload(at: vm.handle(args, 0), as: NativeKeyComparator.self) else {
                return .int(0)
            }
            let left = vm.handle(args, 1)
            let right = vm.handle(args, 2)
            for selector in comparator.selectors {
                let leftKey = vm.comparatorKey(selector, left)
                let rightKey = vm.comparatorKey(selector, right)
                var order = comparator.base != 0
                    ? vm.javaCompareHandles(leftKey, rightKey, comparator: comparator.base)
                    : vm.javaDefaultCompare(leftKey, rightKey)
                if comparator.descending { order = -order }
                if order != 0 { return .int(order) }
            }
            return .int(0)
        }
        let kotlinComparisons = "kotlin.comparisons.ComparisonsKt"
        register("\(kotlinComparisons).compareBy(Lkotlin/jvm/functions/Function1;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign(compareBy, NativeKeyComparator(selectors: [vm.handle(args, 0)])))
        }
        register("\(kotlinComparisons).compareBy([Lkotlin/jvm/functions/Function1;)Ljava/util/Comparator;") { vm, args in
            var selectors: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { selectors = array.words }
            return .object(vm.allocateForeign(compareBy, NativeKeyComparator(selectors: selectors)))
        }
        register("\(kotlinComparisons).compareByDescending(Lkotlin/jvm/functions/Function1;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign(
                compareBy,
                NativeKeyComparator(selectors: [vm.handle(args, 0)], descending: true)
            ))
        }
        register("\(kotlinComparisons).compareByDescending([Lkotlin/jvm/functions/Function1;)Ljava/util/Comparator;") { vm, args in
            var selectors: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 0)) { selectors = array.words }
            return .object(vm.allocateForeign(
                compareBy,
                NativeKeyComparator(selectors: selectors, descending: true)
            ))
        }
        for owner in ["kotlin.comparisons.NaturalOrderComparator", "kotlin.comparisons.ReverseOrderComparator"] {
            register("\(owner).compare(Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
                let receiver = vm.handle(args, 0)
                let order = vm.javaDefaultCompare(vm.handle(args, 1), vm.handle(args, 2))
                if let box = vm.payload(at: receiver, as: NativeComparatorBox.self) {
                    return .int(box.reverse ? -order : order)
                }
                if case .instance(let instance)? = vm.object(at: receiver),
                   instance.className == "kotlin.comparisons.ReverseOrderComparator" {
                    return .int(-order)
                }
                return .int(order)
            }
        }
        register("\(kotlinComparisons).naturalOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign(
                "kotlin.comparisons.NaturalOrderComparator",
                NativeComparatorBox(reverse: false)
            ))
        }
        register("\(kotlinComparisons).reverseOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign(
                "kotlin.comparisons.ReverseOrderComparator",
                NativeComparatorBox(reverse: true)
            ))
        }
        register("\(kotlinComparisons).reverseOrder(Ljava/util/Comparator;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign(
                "kotlin.comparisons.ReverseOrderComparator",
                NativeComparatorBox(reverse: true, base: vm.handle(args, 0))
            ))
        }
        let comparator = "java.util.Comparator"
        register("\(comparator).naturalOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign(compareBy, NativeKeyComparator(selectors: [])))
        }
        register("\(comparator).reverseOrder()Ljava/util/Comparator;") { vm, _ in
            .object(vm.allocateForeign("java.util.Collections$ReverseComparator", NativeComparatorBox(reverse: true)))
        }
        register("\(comparator).comparing(Ljava/util/function/Function;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign(compareBy, NativeKeyComparator(selectors: [vm.handle(args, 0)])))
        }
        register("\(comparator).comparing(Ljava/util/function/Function;Ljava/util/Comparator;)Ljava/util/Comparator;") { vm, args in
            .object(vm.allocateForeign(
                compareBy,
                NativeKeyComparator(selectors: [vm.handle(args, 0)], base: vm.handle(args, 1))
            ))
        }
        for (name, kind) in [("comparingInt", "int"), ("comparingLong", "long"), ("comparingDouble", "double")] {
            _ = kind
            register("\(comparator).\(name)(Ljava/util/function/Function;)Ljava/util/Comparator;") { vm, args in
                .object(vm.allocateForeign(compareBy, NativeKeyComparator(selectors: [vm.handle(args, 0)])))
            }
        }
        register("\(comparator).compare(Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
            .int(vm.javaCompareHandles(vm.handle(args, 1), vm.handle(args, 2), comparator: vm.handle(args, 0)))
        }
    }

    private func comparatorKey(_ selector: UInt32, _ value: UInt32) -> UInt32 {
        if let outcome = try? call(
            method: "applyAsInt",
            descriptor: "(Ljava/lang/Object;)I",
            on: selector,
            arguments: [.object(value)]
        ), case .int(let result) = outcome.value {
            return boxedInt(result)
        }
        if let outcome = try? call(
            method: "applyAsLong",
            descriptor: "(Ljava/lang/Object;)J",
            on: selector,
            arguments: [.object(value)]
        ), case .long(let result) = outcome.value {
            return boxedLong(result)
        }
        if let outcome = try? call(
            method: "applyAsDouble",
            descriptor: "(Ljava/lang/Object;)D",
            on: selector,
            arguments: [.object(value)]
        ), case .double(let result) = outcome.value {
            return boxedDouble(result)
        }
        return broadMapValue(selector, value)
    }

    private func installPrintStreamStandIns() {
        let outHandle = allocateForeign("java.io.PrintStream", NativePrintStream())
        let errHandle = allocateForeign("java.io.PrintStream", NativePrintStream())
        libraryStaticFields["java.lang.System.out"] = UInt64(outHandle)
        libraryStaticFields["java.lang.System.err"] = UInt64(errHandle)
        let owner = "java.io.PrintStream"
        func append(_ vm: VirtualMachine, _ args: [UInt32], _ text: String, newline: Bool) -> RuntimeValue {
            if let stream = vm.payload(at: vm.handle(args, 0), as: NativePrintStream.self) {
                stream.text += text
                if newline { stream.text += "\n" }
            }
            return .void
        }
        register("\(owner).println()V") { vm, args in
            append(vm, args, "", newline: true)
        }
        for (descriptor, isObject) in [
            ("(Ljava/lang/String;)V", true), ("(Ljava/lang/Object;)V", true),
            ("(I)V", false), ("(J)V", false), ("(D)V", false), ("(F)V", false),
            ("(Z)V", false), ("(C)V", false), ("([C)V", false),
        ] {
            register("\(owner).println\(descriptor)") { vm, args in
                let text: String
                if isObject {
                    text = descriptor.contains("String") && vm.string(at: vm.handle(args, 1)) != nil
                        ? vm.text(args, 1)
                        : vm.stringValue(of: vm.handle(args, 1))
                } else if descriptor == "(I)V" || descriptor == "(Z)V" {
                    text = String(vm.int(args, 1))
                } else if descriptor == "(J)V" {
                    text = String(vm.long(args, 1))
                } else if descriptor == "(D)V" {
                    text = String(vm.double(args, 1))
                } else if descriptor == "(F)V" {
                    text = String(vm.float(args, 1))
                } else if descriptor == "(C)V" {
                    text = Unicode.Scalar(UInt32(vm.handle(args, 1))).map(String.init) ?? ""
                } else {
                    text = vm.javaCharArray(vm.handle(args, 1))
                }
                return append(vm, args, text, newline: true)
            }
            register("\(owner).print\(descriptor)") { vm, args in
                let text: String
                if isObject {
                    text = descriptor.contains("String") && vm.string(at: vm.handle(args, 1)) != nil
                        ? vm.text(args, 1)
                        : vm.stringValue(of: vm.handle(args, 1))
                } else if descriptor == "(I)V" || descriptor == "(Z)V" {
                    text = String(vm.int(args, 1))
                } else if descriptor == "(J)V" {
                    text = String(vm.long(args, 1))
                } else if descriptor == "(D)V" {
                    text = String(vm.double(args, 1))
                } else if descriptor == "(F)V" {
                    text = String(vm.float(args, 1))
                } else if descriptor == "(C)V" {
                    text = Unicode.Scalar(UInt32(vm.handle(args, 1))).map(String.init) ?? ""
                } else {
                    text = vm.javaCharArray(vm.handle(args, 1))
                }
                return append(vm, args, text, newline: false)
            }
        }
        register("\(owner).printf(Ljava/lang/String;[Ljava/lang/Object;)Ljava/io/PrintStream;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 2)) { items = array.words }
            _ = append(vm, args, vm.formatted(vm.text(args, 1), items: items), newline: false)
            return .object(vm.handle(args, 0))
        }
        register("\(owner).format(Ljava/lang/String;[Ljava/lang/Object;)Ljava/io/PrintStream;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 2)) { items = array.words }
            _ = append(vm, args, vm.formatted(vm.text(args, 1), items: items), newline: false)
            return .object(vm.handle(args, 0))
        }
        register("\(owner).flush()V") { _, _ in .void }
        register("\(owner).close()V") { _, _ in .void }
        register("\(owner).checkError()Z") { _, _ in .int(0) }
        register("kotlin.io.ConsoleKt.println(Ljava/lang/Object;)V") { vm, args in
            if let stream = vm.payload(at: UInt32(truncatingIfNeeded: vm.libraryStaticFields["java.lang.System.out"] ?? 0), as: NativePrintStream.self) {
                stream.text += vm.stringValue(of: vm.handle(args, 0)) + "\n"
            }
            return .void
        }
        register("kotlin.io.ConsoleKt.println()V") { vm, _ in
            if let stream = vm.payload(at: UInt32(truncatingIfNeeded: vm.libraryStaticFields["java.lang.System.out"] ?? 0), as: NativePrintStream.self) {
                stream.text += "\n"
            }
            return .void
        }
        register("kotlin.io.ConsoleKt.print(Ljava/lang/Object;)V") { vm, args in
            if let stream = vm.payload(at: UInt32(truncatingIfNeeded: vm.libraryStaticFields["java.lang.System.out"] ?? 0), as: NativePrintStream.self) {
                stream.text += vm.stringValue(of: vm.handle(args, 0))
            }
            return .void
        }
        register("kotlin.io.ConsoleKt.readLine()Ljava/lang/String;") { _, _ in .object(0) }
    }

    // MARK: - Map, List and Iterator functional methods

    private func installMapFunctionalStandIns() {
        let owners = [
            "java.util.Map", "java.util.HashMap", "java.util.LinkedHashMap",
            "java.util.TreeMap", "java.util.SortedMap", "java.util.concurrent.ConcurrentHashMap",
            "kotlin.collections.MutableMap", "kotlin.collections.Map",
        ]
        for owner in owners {
            register("\(owner).forEach(Ljava/util/function/BiConsumer;)V") { vm, args in
                let map = try vm.map(args, 0, "\(owner).forEach")
                let action = vm.handle(args, 1)
                for (key, value) in map.entries {
                    let keyHandle = map.keyHandles[key] ?? vm.stringHandle(key)
                    _ = try? vm.callLambda(action, [.object(keyHandle), .object(value)])
                }
                return .void
            }
            register("\(owner).replaceAll(Ljava/util/function/BiFunction;)V") { vm, args in
                let map = try vm.map(args, 0, "\(owner).replaceAll")
                let function = vm.handle(args, 1)
                for (key, value) in map.entries {
                    let keyHandle = map.keyHandles[key] ?? vm.stringHandle(key)
                    if let outcome = try? vm.callLambda(function, [.object(keyHandle), .object(value)]),
                       case .object(let result) = outcome {
                        map.entries[key] = result
                    }
                }
                return .void
            }
            register("\(owner).compute(Ljava/lang/Object;Ljava/util/function/BiFunction;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).compute")
                let keyHandle = vm.handle(args, 1)
                let key = vm.mapKey(keyHandle)
                let current = map.entries[key] ?? 0
                let function = vm.handle(args, 2)
                guard let outcome = try? vm.callLambda(function, [.object(keyHandle), .object(current)]),
                      case .object(let result) = outcome else { return .object(current) }
                if result == 0 {
                    map.entries[key] = nil
                } else {
                    map.entries[key] = result
                }
                return .object(result)
            }
            register("\(owner).computeIfAbsent(Ljava/lang/Object;Ljava/util/function/Function;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).computeIfAbsent")
                let keyHandle = vm.handle(args, 1)
                let key = vm.mapKey(keyHandle)
                if let existing = map.entries[key] { return .object(existing) }
                let function = vm.handle(args, 2)
                guard let outcome = try? vm.callLambda(function, [.object(keyHandle)]),
                      case .object(let result) = outcome, result != 0 else { return .object(0) }
                map.entries[key] = result
                return .object(result)
            }
            register("\(owner).computeIfPresent(Ljava/lang/Object;Ljava/util/function/BiFunction;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).computeIfPresent")
                let keyHandle = vm.handle(args, 1)
                let key = vm.mapKey(keyHandle)
                guard let current = map.entries[key] else { return .object(0) }
                let function = vm.handle(args, 2)
                guard let outcome = try? vm.callLambda(function, [.object(keyHandle), .object(current)]),
                      case .object(let result) = outcome else { return .object(current) }
                if result == 0 {
                    map.entries[key] = nil
                } else {
                    map.entries[key] = result
                }
                return .object(result)
            }
            register("\(owner).merge(Ljava/lang/Object;Ljava/lang/Object;Ljava/util/function/BiFunction;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "\(owner).merge")
                let keyHandle = vm.handle(args, 1)
                let key = vm.mapKey(keyHandle)
                let incoming = vm.handle(args, 2)
                guard let current = map.entries[key] else {
                    if incoming != 0 { map.entries[key] = incoming }
                    return .object(incoming)
                }
                let function = vm.handle(args, 3)
                guard let outcome = try? vm.callLambda(function, [.object(current), .object(incoming)]),
                      case .object(let result) = outcome else { return .object(current) }
                if result == 0 {
                    map.entries[key] = nil
                } else {
                    map.entries[key] = result
                }
                return .object(result)
            }
            register("\(owner).putAll(Ljava/util/Map;)V") { vm, args in
                let map = try vm.map(args, 0, "\(owner).putAll")
                if let source = vm.payload(at: vm.handle(args, 1), as: NativeMap.self) {
                    for (key, value) in source.entries { map.entries[key] = value }
                }
                return .void
            }
            register("\(owner).clone()Ljava/lang/Object;") { vm, args in
                let source = try vm.map(args, 0, "\(owner).clone")
                let copy = NativeMap()
                copy.entries = source.entries
                copy.keyHandles = source.keyHandles
                return .object(vm.allocateForeign(owner, copy))
            }
        }
        for constructor in ["()V", "(I)V", "(Ljava/util/Map;)V"] {
            register("java.util.TreeMap.<init>\(constructor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("TreeMap.<init>") }
                let map = NativeMap()
                if constructor == "(Ljava/util/Map;)V",
                   let source = vm.payload(at: vm.handle(args, 1), as: NativeMap.self) {
                    map.entries = source.entries
                }
                vm.foreign[vm.handle(args, 0)] = map
                return .void
            }
        }
        register("java.util.TreeMap.<init>(Ljava/util/Comparator;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("TreeMap.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMap()
            return .void
        }
    }

    private func installListFunctionalStandIns() {
        let listOwners = [
            "java.util.List", "java.util.ArrayList", "java.util.LinkedList",
            "java.util.Collection", "java.util.concurrent.CopyOnWriteArrayList",
            "kotlin.collections.MutableList", "kotlin.collections.List",
        ]
        for owner in listOwners {
            register("\(owner).sort(Ljava/util/Comparator;)V") { vm, args in
                let list = try vm.list(args, 0, "\(owner).sort")
                let comparator = vm.handle(args, 1)
                list.items.sort { vm.javaCompareHandles($0, $1, comparator: comparator) < 0 }
                return .void
            }
            register("\(owner).replaceAll(Ljava/util/function/UnaryOperator;)V") { vm, args in
                let list = try vm.list(args, 0, "\(owner).replaceAll")
                let function = vm.handle(args, 1)
                for index in list.items.indices {
                    if let outcome = try? vm.callLambda(function, [.object(list.items[index])]),
                       case .object(let result) = outcome {
                        list.items[index] = result
                    }
                }
                return .void
            }
            register("\(owner).forEach(Ljava/util/function/Consumer;)V") { vm, args in
                let list = try vm.list(args, 0, "\(owner).forEach")
                let action = vm.handle(args, 1)
                for item in list.items {
                    _ = try? vm.callLambda(action, [.object(item)])
                }
                return .void
            }
            register("\(owner).removeIf(Ljava/util/function/Predicate;)Z") { vm, args in
                let list = try vm.list(args, 0, "\(owner).removeIf")
                let predicate = vm.handle(args, 1)
                let before = list.items.count
                list.items.removeAll { item in
                    guard let outcome = try? vm.callLambda(predicate, [.object(item)]) else { return false }
                    return vm.boolOf(vm.runtimeHandle(outcome))
                }
                return .int(before != list.items.count ? 1 : 0)
            }
            register("\(owner).remove(Ljava/lang/Object;)Z") { vm, args in
                let list = try vm.list(args, 0, "\(owner).remove")
                let target = vm.handle(args, 1)
                if let index = list.items.firstIndex(where: { vm.javaObjectsEqual($0, target) }) {
                    list.items.remove(at: index)
                    return .int(1)
                }
                return .int(0)
            }
        }
        register("java.util.Iterator.remove()V") { _, _ in .void }
        register("java.util.Iterator.forEachRemaining(Ljava/util/function/Consumer;)V") { vm, args in
            guard let iterator = vm.payload(at: vm.handle(args, 0), as: NativeIterator.self) else { return .void }
            let action = vm.handle(args, 1)
            while iterator.position < iterator.items.count {
                let item = iterator.items[iterator.position]
                iterator.position += 1
                _ = try? vm.callLambda(action, [.object(item)])
            }
            return .void
        }
    }

    // MARK: - Class basics

    private func installClassBasicsStandIns() {
        let owner = "java.lang.Class"
        func descriptor(_ vm: VirtualMachine, _ args: [UInt32], _ index: Int = 0) -> String? {
            guard case .classObject(let descriptor)? = vm.object(at: vm.handle(args, index)) else { return nil }
            return descriptor
        }
        register("\(owner).getSuperclass()Ljava/lang/Class;") { vm, args in
            guard let value = descriptor(vm, args) else { return .object(0) }
            let name = DexFile.className(from: value)
            if let superName = vm.classSuperName(name), !superName.isEmpty {
                return .object(vm.classHandle(vm.classDescriptor(of: superName)))
            }
            if let library = Self.librarySupertypes[name], let first = library.first {
                return .object(vm.classHandle(vm.classDescriptor(of: first)))
            }
            if name == "java.lang.Object" { return .object(0) }
            return .object(vm.classHandle("Ljava/lang/Object;"))
        }
        register("\(owner).getInterfaces()[Ljava/lang/Class;") { vm, args in
            var words: [UInt32] = []
            if let value = descriptor(vm, args) {
                let name = DexFile.className(from: value)
                for interfaceName in vm.classInterfaceNames(name) {
                    words.append(vm.classHandle(vm.classDescriptor(of: interfaceName)))
                }
                for supertype in Self.librarySupertypes[name] ?? [] where
                    ["Runnable", "Comparable", "Iterable", "Serializable", "Closeable"].contains(where: {
                        supertype.hasSuffix("." + $0)
                    }) {
                    words.append(vm.classHandle(vm.classDescriptor(of: supertype)))
                }
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Class;", words: words))))
        }
        register("\(owner).getPackageName()Ljava/lang/String;") { vm, args in
            guard let value = descriptor(vm, args) else { return .object(vm.stringHandle("")) }
            let name = DexFile.className(from: value)
            guard let dot = name.lastIndex(of: ".") else { return .object(vm.stringHandle("")) }
            return .object(vm.stringHandle(String(name[..<dot])))
        }
        register("\(owner).getCanonicalName()Ljava/lang/String;") { vm, args in
            guard let value = descriptor(vm, args) else { return .object(0) }
            let name = DexFile.className(from: value)
            if name.hasPrefix("[") { return .object(vm.stringHandle(name)) }
            return .object(vm.stringHandle(name.replacingOccurrences(of: "$", with: ".")))
        }
        register("\(owner).isArray()Z") { vm, args in
            guard let value = descriptor(vm, args) else { return .int(0) }
            return .int(value.hasPrefix("[") ? 1 : 0)
        }
        register("\(owner).getComponentType()Ljava/lang/Class;") { vm, args in
            guard let value = descriptor(vm, args), value.hasPrefix("["), value.count > 1 else { return .object(0) }
            return .object(vm.classHandle(String(value.dropFirst())))
        }
        register("\(owner).isInterface()Z") { vm, args in
            guard let value = descriptor(vm, args) else { return .int(0) }
            let name = DexFile.className(from: value)
            if ["java.lang.Runnable", "java.lang.Comparable", "java.lang.Iterable",
                "java.io.Serializable", "java.io.Closeable", "java.util.List", "java.util.Set",
                "java.util.Map", "java.util.Collection", "java.lang.CharSequence",
                "java.util.Comparator"].contains(name) {
                return .int(1)
            }
            return .int(0)
        }
        register("\(owner).isEnum()Z") { vm, args in
            guard let value = descriptor(vm, args) else { return .int(0) }
            let name = DexFile.className(from: value)
            let chain = vm.supertypeChain(of: name)
            return .int(chain.contains("java.lang.Enum") ? 1 : 0)
        }
        register("\(owner).isInstance(Ljava/lang/Object;)Z") { vm, args in
            guard let value = descriptor(vm, args) else { return .int(0) }
            let targetDescriptor = value
            let candidate = vm.handle(args, 1)
            guard candidate != 0, let object = vm.object(at: candidate) else { return .int(0) }
            if targetDescriptor == "Ljava/lang/Object;" { return .int(1) }
            switch object {
            case .string:
                return .int(
                    ["Ljava/lang/String;", "Ljava/lang/CharSequence;", "Ljava/lang/Comparable;", "Ljava/io/Serializable;"]
                        .contains(targetDescriptor) ? 1 : 0
                )
            case .array:
                return .int(targetDescriptor.hasPrefix("[") || targetDescriptor == "Ljava/lang/Object;" ? 1 : 0)
            case .classObject:
                return .int(targetDescriptor == "Ljava/lang/Class;" ? 1 : 0)
            case .instance(let instance):
                let targetName = DexFile.className(from: targetDescriptor)
                if instance.className == targetName { return .int(1) }
                return .int(vm.supertypeChain(of: instance.className).contains(targetName) ? 1 : 0)
            }
        }
        register("\(owner).isAssignableFrom(Ljava/lang/Class;)Z") { vm, args in
            guard let target = descriptor(vm, args), let source = descriptor(vm, args, 1) else {
                return .int(0)
            }
            if target == "Ljava/lang/Object;" || target == source { return .int(1) }
            let targetName = DexFile.className(from: target)
            let sourceName = DexFile.className(from: source)
            return .int(vm.supertypeChain(of: sourceName).contains(targetName) ? 1 : 0)
        }
        register("\(owner).cast(Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
            .object(vm.handle(args, 1))
        }
        register("\(owner).getField(Ljava/lang/String;)Ljava/lang/reflect/Field;") { vm, _ in
            .object(vm.runtimeInstance("java.lang.reflect.Field"))
        }
        register("\(owner).getDeclaredField(Ljava/lang/String;)Ljava/lang/reflect/Field;") { vm, _ in
            .object(vm.runtimeInstance("java.lang.reflect.Field"))
        }
        for (name, descriptor) in [
            ("getFields()[Ljava/lang/reflect/Field;", "[Ljava/lang/reflect/Field;"),
            ("getDeclaredFields()[Ljava/lang/reflect/Field;", "[Ljava/lang/reflect/Field;"),
            ("getMethods()[Ljava/lang/reflect/Method;", "[Ljava/lang/reflect/Method;"),
            ("getDeclaredMethods()[Ljava/lang/reflect/Method;", "[Ljava/lang/reflect/Method;"),
            ("getConstructors()[Ljava/lang/reflect/Constructor;", "[Ljava/lang/reflect/Constructor;"),
            ("getDeclaredConstructors()[Ljava/lang/reflect/Constructor;", "[Ljava/lang/reflect/Constructor;"),
        ] {
            register("\(owner).\(name)") { vm, _ in
                .object(vm.allocate(.array(HeapArray(typeDescriptor: descriptor, words: []))))
            }
        }
        register("\(owner).getEnumConstants()[Ljava/lang/Object;") { vm, _ in
            .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: []))))
        }
    }

    // MARK: - DecimalFormat

    private func installDecimalFormatStandIns() {
        let owner = "java.text.DecimalFormat"
        for constructor in [
            "()V", "(Ljava/lang/String;)V", "(Ljava/lang/String;Ljava/text/DecimalFormatSymbols;)V",
        ] {
            register("\(owner).<init>\(constructor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("DecimalFormat.<init>") }
                let pattern = constructor == "()V" ? "0" : vm.text(args, 1)
                vm.foreign[vm.handle(args, 0)] = NativeDecimalFormat(pattern)
                return .void
            }
        }
        for descriptor in ["(D)Ljava/lang/String;", "(J)Ljava/lang/String;", "(Ljava/lang/Object;)Ljava/lang/String;"] {
            register("\(owner).format\(descriptor)") { vm, args in
                let formatter = vm.payload(at: vm.handle(args, 0), as: NativeDecimalFormat.self) ?? NativeDecimalFormat("0")
                let value: Double
                if descriptor == "(D)Ljava/lang/String;" {
                    value = vm.double(args, 1)
                } else if descriptor == "(J)Ljava/lang/String;" {
                    value = Double(vm.long(args, 1))
                } else {
                    value = vm.doubleOf(vm.handle(args, 1))
                }
                return .object(vm.stringHandle(formatter.text(value)))
            }
        }
        register("\(owner).setMaximumFractionDigits(I)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDecimalFormat.self)?.maximumFractionDigits = Int(vm.int(args, 1))
            return .void
        }
        register("\(owner).setMinimumFractionDigits(I)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDecimalFormat.self)?.minimumFractionDigits = Int(vm.int(args, 1))
            return .void
        }
        register("\(owner).setGroupingUsed(Z)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDecimalFormat.self)?.groupingUsed = vm.int(args, 1) != 0
            return .void
        }
        register("\(owner).applyPattern(Ljava/lang/String;)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeDecimalFormat.self)?.apply(vm.text(args, 1))
            return .void
        }
        register("\(owner).parse(Ljava/lang/String;)Ljava/lang/Number;") { vm, args in
            let text = vm.text(args, 1).replacingOccurrences(of: ",", with: "")
            guard let value = Double(text) else {
                throw InterpreterError.javaException("ParseException: Unparseable number: \"\(vm.text(args, 1))\"")
            }
            return .object(vm.boxedDouble(value))
        }
        register("java.text.NumberFormat.getNumberInstance()Ljava/text/NumberFormat;") { vm, _ in
            .object(vm.allocateForeign("java.text.NumberFormat", NativeNumberFormat()))
        }
        register("java.text.NumberFormat.getNumberInstance(Ljava/util/Locale;)Ljava/text/NumberFormat;") { vm, _ in
            .object(vm.allocateForeign("java.text.NumberFormat", NativeNumberFormat()))
        }
        register("java.text.MessageFormat.format(Ljava/lang/String;[Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) { items = array.words }
            return .object(vm.stringHandle(vm.formatted(vm.text(args, 0), items: items)))
        }
    }

    // MARK: - Kotlin IO

    private func installKotlinIOStandIns() {
        let streams = ["kotlin.io.TextStreamsKt", "kotlin.io.ByteStreamsKt"]
        for owner in streams {
            register("\(owner).readBytes(Ljava/io/InputStream;)[B") { vm, args in
                let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)
                let data = source?.remaining ?? Data()
                source?.offset = source?.data.count ?? 0
                return .object(vm.byteArray(data))
            }
            register("\(owner).readBytes(Ljava/net/URL;)[B") { vm, args in
                let handle = vm.handle(args, 0)
                if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                    return .object(vm.byteArray(vm.packageResources(resource.name) ?? Data()))
                }
                if let url = vm.payload(at: handle, as: NativeURL.self) {
                    return .object(vm.byteArray(vm.fetchURLData(url.text) ?? Data()))
                }
                return .object(vm.byteArray(Data()))
            }
            register("\(owner).readText(Ljava/io/InputStream;)Ljava/lang/String;") { vm, args in
                let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)
                let data = source?.remaining ?? Data()
                source?.offset = source?.data.count ?? 0
                return .object(vm.stringHandle(vm.broadDecode(data, charset: "UTF-8")))
            }
            register("\(owner).readText(Ljava/io/InputStream;Ljava/nio/charset/Charset;)Ljava/lang/String;") { vm, args in
                let source = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)
                let data = source?.remaining ?? Data()
                source?.offset = source?.data.count ?? 0
                return .object(vm.stringHandle(vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))))
            }
            register("\(owner).readText(Ljava/net/URL;)Ljava/lang/String;") { vm, args in
                let handle = vm.handle(args, 0)
                if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                    return .object(vm.stringHandle(vm.broadDecode(vm.packageResources(resource.name) ?? Data(), charset: "UTF-8")))
                }
                if let url = vm.payload(at: handle, as: NativeURL.self) {
                    return .object(vm.stringHandle(vm.broadDecode(vm.fetchURLData(url.text) ?? Data(), charset: "UTF-8")))
                }
                return .object(vm.stringHandle(""))
            }
            register("\(owner).readLines(Ljava/io/InputStream;)Ljava/util/List;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let text = vm.broadDecode(data, charset: "UTF-8")
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map {
                    $0.last == "\r" ? String($0.dropLast()) : String($0)
                }
                return .object(vm.listHandle(lines.map { vm.stringHandle($0) }))
            }
            register("\(owner).readLines(Ljava/io/InputStream;Ljava/nio/charset/Charset;)Ljava/util/List;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let text = vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) }
                return .object(vm.listHandle(lines.map { vm.stringHandle($0) }))
            }
            register("\(owner).bufferedReader(Ljava/io/InputStream;)Ljava/io/BufferedReader;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(vm.broadDecode(data, charset: "UTF-8"))))
            }
            register("\(owner).bufferedReader(Ljava/io/InputStream;Ljava/nio/charset/Charset;)Ljava/io/BufferedReader;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let text = vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))
                return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(text)))
            }
            register("\(owner).lineSequence(Ljava/io/BufferedReader;)Lkotlin/sequences/Sequence;") { vm, args in
                let text = vm.payload(at: vm.handle(args, 0), as: NativeReader.self)?.text ?? ""
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { vm.stringHandle(String($0)) }
                return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(lines)))
            }
            register("\(owner).forEachLine(Ljava/io/BufferedReader;Lkotlin/jvm/functions/Function1;)V") { vm, args in
                let text = vm.payload(at: vm.handle(args, 0), as: NativeReader.self)?.text ?? ""
                let action = vm.handle(args, 1)
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    _ = try? vm.callLambda(action, [.object(vm.stringHandle(String(line)))])
                }
                return .void
            }
            register("\(owner).copyTo(Ljava/io/InputStream;Ljava/io/OutputStream;I)J") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let target = vm.handle(args, 1)
                if let sink = vm.payload(at: target, as: NativeByteArrayOutputStream.self) {
                    sink.data.append(data)
                } else if let sink = vm.payload(at: target, as: NativeSource.self) {
                    sink.data.append(data)
                }
                return .long(Int64(data.count))
            }
        }

        // Files: read and write text and bytes.
        let files = "kotlin.io.FilesKt"
        for descriptor in ["(Ljava/io/File;)Ljava/lang/String;", "(Ljava/io/File;Ljava/nio/charset/Charset;)Ljava/lang/String;"] {
            register("\(files).readText\(descriptor)") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                guard let data = FileManager.default.contents(atPath: path) else {
                    throw InterpreterError.javaException("FileNotFoundException: \(path)")
                }
                let charset = descriptor == "(Ljava/io/File;)Ljava/lang/String;"
                    ? "UTF-8"
                    : vm.broadCharsetName(vm.handle(args, 1))
                return .object(vm.stringHandle(vm.broadDecode(data, charset: charset)))
            }
        }
        register("\(files).readBytes(Ljava/io/File;)[B") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            guard let data = FileManager.default.contents(atPath: path) else {
                throw InterpreterError.javaException("FileNotFoundException: \(path)")
            }
            return .object(vm.byteArray(data))
        }
        register("\(files).readLines(Ljava/io/File;)Ljava/util/List;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let text = FileManager.default.contents(atPath: path).map { vm.broadDecode($0, charset: "UTF-8") } ?? ""
            return .object(vm.listHandle(text.split(separator: "\n", omittingEmptySubsequences: false).map {
                vm.stringHandle(String($0))
            }))
        }
        register("\(files).readLines(Ljava/io/File;Ljava/nio/charset/Charset;)Ljava/util/List;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let charset = vm.broadCharsetName(vm.handle(args, 1))
            let text = FileManager.default.contents(atPath: path).map { vm.broadDecode($0, charset: charset) } ?? ""
            return .object(vm.listHandle(text.split(separator: "\n", omittingEmptySubsequences: false).map {
                vm.stringHandle(String($0))
            }))
        }
        register("\(files).writeText(Ljava/io/File;Ljava/lang/String;)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            try? Data(vm.text(args, 1).utf8).write(to: URL(fileURLWithPath: file.path), options: .atomic)
            return .void
        }
        register("\(files).writeText(Ljava/io/File;Ljava/lang/String;Ljava/nio/charset/Charset;)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            let data = vm.broadEncode(vm.text(args, 1), charset: vm.broadCharsetName(vm.handle(args, 2)))
            try? data.write(to: URL(fileURLWithPath: file.path), options: .atomic)
            return .void
        }
        register("\(files).writeBytes(Ljava/io/File;[B)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            try? vm.byteArrayData(vm.handle(args, 1)).write(to: URL(fileURLWithPath: file.path), options: .atomic)
            return .void
        }
        register("\(files).appendText(Ljava/io/File;Ljava/lang/String;)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            let url = URL(fileURLWithPath: file.path)
            let existing = (try? Data(contentsOf: url)) ?? Data()
            try? (existing + Data(vm.text(args, 1).utf8)).write(to: url, options: .atomic)
            return .void
        }
        register("\(files).appendBytes(Ljava/io/File;[B)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            let url = URL(fileURLWithPath: file.path)
            let existing = (try? Data(contentsOf: url)) ?? Data()
            try? (existing + vm.byteArrayData(vm.handle(args, 1))).write(to: url, options: .atomic)
            return .void
        }
        register("\(files).forEachLine(Ljava/io/File;Ljava/nio/charset/Charset;Lkotlin/jvm/functions/Function1;)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self),
                  let data = FileManager.default.contents(atPath: file.path) else { return .void }
            let text = vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))
            let action = vm.handle(args, 2)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                _ = try? vm.callLambda(action, [.object(vm.stringHandle(String(line)))])
            }
            return .void
        }
        register("\(files).bufferedReader(Ljava/io/File;Ljava/nio/charset/Charset;)Ljava/io/BufferedReader;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let charset = vm.broadCharsetName(vm.handle(args, 1))
            let text = FileManager.default.contents(atPath: path).map { vm.broadDecode($0, charset: charset) } ?? ""
            return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(text)))
        }
        register("java.io.File.createNewFile()Z") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            if FileManager.default.fileExists(atPath: path) { return .int(0) }
            let parent = (path as NSString).deletingLastPathComponent
            if !parent.isEmpty { try? FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true) }
            return .int(FileManager.default.createFile(atPath: path, contents: Data()) ? 1 : 0)
        }
        register("java.io.File.canRead()Z") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            return .int(FileManager.default.isReadableFile(atPath: path) ? 1 : 0)
        }
        register("java.io.File.canWrite()Z") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            return .int(FileManager.default.isWritableFile(atPath: path) ? 1 : 0)
        }
        register("java.io.File.isAbsolute()Z") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            return .int(path.hasPrefix("/") ? 1 : 0)
        }
        register("java.io.File.listFiles()[Ljava/io/File;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let children = (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
            let files = children.map { vm.allocateForeign("java.io.File", NativeFile((path as NSString).appendingPathComponent($0))) }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/io/File;", words: files))))
        }
        register("java.io.File.getFreeSpace()J") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? NSTemporaryDirectory()
            let attributes = try? FileManager.default.attributesOfFileSystem(forPath: path)
            return .long((attributes?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0)
        }
        // Byte stream extras.
        register("java.io.InputStream.readNBytes(I)[B") { vm, args in
            let source = vm.stream(args, 0, "InputStream.readNBytes")
            let count = max(Int(vm.int(args, 1)), 0)
            let data = Data(source.remaining.prefix(count))
            source.offset = min(source.offset + data.count, source.data.count)
            return .object(vm.byteArray(data))
        }
        register("java.io.InputStream.readNBytes([BII)I") { vm, args in
            let source = vm.stream(args, 0, "InputStream.readNBytes")
            guard case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .int(0) }
            return vm.readInto(
                source,
                array,
                at: Int(vm.int(args, 2)),
                upTo: Int(vm.int(args, 3))
            )
        }
        register("java.io.InputStream.transferTo(Ljava/io/OutputStream;)J") { vm, args in
            let source = vm.stream(args, 0, "InputStream.transferTo")
            let data = source.remaining
            source.offset = source.data.count
            let target = vm.handle(args, 1)
            if let sink = vm.payload(at: target, as: NativeByteArrayOutputStream.self) {
                sink.data.append(data)
            } else if let sink = vm.payload(at: target, as: NativeSource.self) {
                sink.data.append(data)
            }
            return .long(Int64(data.count))
        }
        for owner in ["java.io.Reader", "java.io.BufferedReader", "java.io.InputStreamReader", "java.io.StringReader"] {
            register("\(owner).readLine()Ljava/lang/String;") { vm, args in
                guard let reader = vm.reader(args, 0, "readLine") else { return .object(0) }
                let text = reader.text as NSString
                if reader.offset >= text.length { return .object(0) }
                let start = reader.offset
                var cursor = start
                while cursor < text.length {
                    let unit = text.character(at: cursor)
                    if unit == 10 || unit == 13 { break }
                    cursor += 1
                }
                let line = text.substring(with: NSRange(location: start, length: cursor - start))
                if cursor < text.length {
                    let unit = text.character(at: cursor)
                    cursor += 1
                    if unit == 13, cursor < text.length, text.character(at: cursor) == 10 { cursor += 1 }
                }
                reader.offset = cursor
                return .object(vm.stringHandle(line))
            }
            register("\(owner).read([C)I") { vm, args in
                guard let reader = vm.reader(args, 0, "read"),
                      case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .int(-1) }
                let text = reader.text as NSString
                guard reader.offset < text.length else { return .int(-1) }
                let count = min(array.words.count, text.length - reader.offset)
                for index in 0..<count {
                    array.words[index] = UInt32(text.character(at: reader.offset + index))
                }
                reader.offset += count
                return .int(Int32(count))
            }
            register("\(owner).read([CII)I") { vm, args in
                guard let reader = vm.reader(args, 0, "read"),
                      case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .int(-1) }
                let text = reader.text as NSString
                let offset = max(Int(vm.int(args, 2)), 0)
                let count = max(Int(vm.int(args, 3)), 0)
                guard reader.offset < text.length, offset < array.words.count else { return .int(-1) }
                let taken = min(min(count, array.words.count - offset), text.length - reader.offset)
                for index in 0..<taken {
                    array.words[offset + index] = UInt32(text.character(at: reader.offset + index))
                }
                reader.offset += taken
                return .int(Int32(taken))
            }
            register("\(owner).skip(J)J") { vm, args in
                guard let reader = vm.reader(args, 0, "skip") else { return .long(0) }
                let length = (reader.text as NSString).length
                let wanted = max(Int(vm.long(args, 1)), 0)
                let taken = min(wanted, max(length - reader.offset, 0))
                reader.offset += taken
                return .long(Int64(taken))
            }
            register("\(owner).lines()Ljava/util/stream/Stream;") { vm, args in
                let text = vm.reader(args, 0, "lines")?.text ?? ""
                let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { vm.stringHandle(String($0)) }
                return .object(vm.listHandle(lines))
            }
        }
        // Default-argument bridges the Kotlin compiler emits for the IO helpers.
        register("kotlin.io.FilesKt.readLines$default(Ljava/io/File;Ljava/nio/charset/Charset;ILjava/lang/Object;)Ljava/util/List;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let charset = (vm.int(args, 2) & 1) != 0 || vm.handle(args, 1) == 0
                ? "UTF-8"
                : vm.broadCharsetName(vm.handle(args, 1))
            let text = FileManager.default.contents(atPath: path).map { vm.broadDecode($0, charset: charset) } ?? ""
            return .object(vm.listHandle(text.split(separator: "\n", omittingEmptySubsequences: false).map {
                vm.stringHandle(String($0))
            }))
        }
        register("kotlin.io.FilesKt.forEachLine$default(Ljava/io/File;Ljava/nio/charset/Charset;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)V") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let charset = (vm.int(args, 3) & 1) != 0 || vm.handle(args, 1) == 0
                ? "UTF-8"
                : vm.broadCharsetName(vm.handle(args, 1))
            let data = FileManager.default.contents(atPath: path) ?? Data()
            let text = vm.broadDecode(data, charset: charset)
            let action = vm.handle(args, 2)
            for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                _ = try? vm.callLambda(action, [.object(vm.stringHandle(String(line)))])
            }
            return .void
        }
        register("kotlin.io.FilesKt.bufferedReader(Ljava/io/File;Ljava/nio/charset/Charset;I)Ljava/io/BufferedReader;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let charset = vm.broadCharsetName(vm.handle(args, 1))
            let text = FileManager.default.contents(atPath: path).map { vm.broadDecode($0, charset: charset) } ?? ""
            return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(text)))
        }
        register("kotlin.io.FilesKt.bufferedReader$default(Ljava/io/File;Ljava/nio/charset/Charset;IILjava/lang/Object;)Ljava/io/BufferedReader;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let charset = (vm.int(args, 3) & 1) != 0 || vm.handle(args, 1) == 0
                ? "UTF-8"
                : vm.broadCharsetName(vm.handle(args, 1))
            let text = FileManager.default.contents(atPath: path).map { vm.broadDecode($0, charset: charset) } ?? ""
            return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(text)))
        }
        register("kotlin.io.FilesKt.writeText$default(Ljava/io/File;Ljava/lang/String;Ljava/nio/charset/Charset;ILjava/lang/Object;)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            let charset = (vm.int(args, 3) & 2) != 0 || vm.handle(args, 2) == 0
                ? "UTF-8"
                : vm.broadCharsetName(vm.handle(args, 2))
            let data = vm.broadEncode(vm.text(args, 1), charset: charset)
            try? data.write(to: URL(fileURLWithPath: file.path), options: .atomic)
            return .void
        }
        register("kotlin.io.FilesKt.appendText$default(Ljava/io/File;Ljava/lang/String;Ljava/nio/charset/Charset;ILjava/lang/Object;)V") { vm, args in
            guard let file = vm.payload(at: vm.handle(args, 0), as: NativeFile.self) else { return .void }
            let charset = (vm.int(args, 3) & 2) != 0 || vm.handle(args, 2) == 0
                ? "UTF-8"
                : vm.broadCharsetName(vm.handle(args, 2))
            let url = URL(fileURLWithPath: file.path)
            let existing = (try? Data(contentsOf: url)) ?? Data()
            try? (existing + vm.broadEncode(vm.text(args, 1), charset: charset)).write(to: url, options: .atomic)
            return .void
        }
        register("kotlin.io.FilesKt.inputStream(Ljava/io/File;)Ljava/io/FileInputStream;") { vm, args in
            let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let data = FileManager.default.contents(atPath: path) ?? Data()
            return .object(vm.allocateForeign("java.io.FileInputStream", NativeSource(data)))
        }
        for owner in streams {
            for (name, returnType) in [("readText", "Ljava/lang/String;"), ("readLines", "Ljava/util/List;")] {
                for argument in ["Ljava/io/InputStream;", "Ljava/net/URL;"] {
                    let descriptor = "(\(argument)Ljava/nio/charset/Charset;ILjava/lang/Object;)\(returnType)"
                    register("\(owner).\(name)$default\(descriptor)") { vm, args in
                        let defaultCharset = (vm.int(args, 2) & 1) != 0 || vm.handle(args, 1) == 0
                        let charset = defaultCharset ? "UTF-8" : vm.broadCharsetName(vm.handle(args, 1))
                        let data: Data
                        let handle = vm.handle(args, 0)
                        if let source = vm.payload(at: handle, as: NativeSource.self) {
                            data = source.remaining
                        } else if let url = vm.payload(at: handle, as: NativeURL.self) {
                            data = vm.fetchURLData(url.text) ?? Data()
                        } else if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                            data = vm.packageResources(resource.name) ?? Data()
                        } else {
                            data = Data()
                        }
                        let text = vm.broadDecode(data, charset: charset)
                        if name == "readText" {
                            return .object(vm.stringHandle(text))
                        }
                        return .object(vm.listHandle(text.split(separator: "\n", omittingEmptySubsequences: false).map {
                            vm.stringHandle(String($0))
                        }))
                    }
                }
            }
            register("\(owner).forEachLine$default(Ljava/io/InputStream;Ljava/nio/charset/Charset;Lkotlin/jvm/functions/Function1;ILjava/lang/Object;)V") { vm, args in
                let charset = (vm.int(args, 3) & 1) != 0 || vm.handle(args, 1) == 0
                    ? "UTF-8"
                    : vm.broadCharsetName(vm.handle(args, 1))
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let text = vm.broadDecode(data, charset: charset)
                let action = vm.handle(args, 2)
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    _ = try? vm.callLambda(action, [.object(vm.stringHandle(String(line)))])
                }
                return .void
            }
            register("\(owner).copyTo$default(Ljava/io/InputStream;Ljava/io/OutputStream;IILjava/lang/Object;)J") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let target = vm.handle(args, 1)
                if let sink = vm.payload(at: target, as: NativeByteArrayOutputStream.self) {
                    sink.data.append(data)
                } else if let sink = vm.payload(at: target, as: NativeSource.self) {
                    sink.data.append(data)
                }
                return .long(Int64(data.count))
            }
            register("\(owner).bufferedReader(Ljava/io/InputStream;Ljava/nio/charset/Charset;I)Ljava/io/BufferedReader;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let charset = vm.broadCharsetName(vm.handle(args, 1))
                return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(vm.broadDecode(data, charset: charset))))
            }
            register("\(owner).bufferedReader$default(Ljava/io/InputStream;Ljava/nio/charset/Charset;IILjava/lang/Object;)Ljava/io/BufferedReader;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let charset = (vm.int(args, 3) & 1) != 0 || vm.handle(args, 1) == 0
                    ? "UTF-8"
                    : vm.broadCharsetName(vm.handle(args, 1))
                return .object(vm.allocateForeign("java.io.BufferedReader", NativeReader(vm.broadDecode(data, charset: charset))))
            }
            register("\(owner).forEachLine(Ljava/io/InputStream;Ljava/nio/charset/Charset;Lkotlin/jvm/functions/Function1;)V") { vm, args in
                let data = vm.payload(at: vm.handle(args, 0), as: NativeSource.self)?.remaining ?? Data()
                let text = vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))
                let action = vm.handle(args, 2)
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    _ = try? vm.callLambda(action, [.object(vm.stringHandle(String(line)))])
                }
                return .void
            }
            register("\(owner).readText(Ljava/net/URL;Ljava/nio/charset/Charset;)Ljava/lang/String;") { vm, args in
                let handle = vm.handle(args, 0)
                let data: Data
                if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                    data = vm.packageResources(resource.name) ?? Data()
                } else if let url = vm.payload(at: handle, as: NativeURL.self) {
                    data = vm.fetchURLData(url.text) ?? Data()
                } else { data = Data() }
                return .object(vm.stringHandle(vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))))
            }
            register("\(owner).readLines(Ljava/net/URL;Ljava/nio/charset/Charset;)Ljava/util/List;") { vm, args in
                let handle = vm.handle(args, 0)
                let data: Data
                if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                    data = vm.packageResources(resource.name) ?? Data()
                } else if let url = vm.payload(at: handle, as: NativeURL.self) {
                    data = vm.fetchURLData(url.text) ?? Data()
                } else { data = Data() }
                let text = vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))
                return .object(vm.listHandle(text.split(separator: "\n", omittingEmptySubsequences: false).map {
                    vm.stringHandle(String($0))
                }))
            }
            register("\(owner).forEachLine(Ljava/net/URL;Ljava/nio/charset/Charset;Lkotlin/jvm/functions/Function1;)V") { vm, args in
                let handle = vm.handle(args, 0)
                let data: Data
                if let resource = vm.payload(at: handle, as: NativeResourceURL.self) {
                    data = vm.packageResources(resource.name) ?? Data()
                } else if let url = vm.payload(at: handle, as: NativeURL.self) {
                    data = vm.fetchURLData(url.text) ?? Data()
                } else { data = Data() }
                let text = vm.broadDecode(data, charset: vm.broadCharsetName(vm.handle(args, 1)))
                let action = vm.handle(args, 2)
                for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
                    _ = try? vm.callLambda(action, [.object(vm.stringHandle(String(line)))])
                }
                return .void
            }
        }

        register("java.io.FileInputStream.<init>(Ljava/io/File;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("FileInputStream.<init>") }
            let path = vm.payload(at: vm.handle(args, 1), as: NativeFile.self)?.path ?? ""
            let data = FileManager.default.contents(atPath: path) ?? Data()
            vm.foreign[vm.handle(args, 0)] = NativeSource(data)
            return .void
        }
        register("java.io.FileInputStream.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("FileInputStream.<init>") }
            let data = FileManager.default.contents(atPath: vm.text(args, 1)) ?? Data()
            vm.foreign[vm.handle(args, 0)] = NativeSource(data)
            return .void
        }
    }

    private func fetchURLData(_ text: String) -> Data? {
        guard let url = URL(string: text) else { return nil }
        let semaphore = DispatchSemaphore(value: 0)
        var data: Data?
        var request = URLRequest(url: url)
        request.setValue(browserUserAgent, forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.dataTask(with: request) { body, _, _ in
            data = body
            semaphore.signal()
        }
        task.resume()
        _ = semaphore.wait(timeout: .now() + 30)
        return data
    }

    // MARK: - Kotlin sequences

    private func installKotlinSequenceBroadStandIns() {
        let sequence = "Lkotlin/sequences/Sequence;"
        let function1 = "Lkotlin/jvm/functions/Function1;"
        let function2 = "Lkotlin/jvm/functions/Function2;"

        register("kotlin.sequences.SequencesKt.flatMap(\(sequence)\(function1))\(sequence)") { vm, args in
            var result: [UInt32] = []
            let transform = vm.handle(args, 1)
            for item in vm.broadItems(args, 0) {
                let mapped = vm.broadMapValue(transform, item)
                result.append(contentsOf: vm.broadItems([mapped], 0))
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(result)))
        }
        register("kotlin.sequences.SequencesKt.filterNotNull(\(sequence))\(sequence)") { vm, args in
            let items = vm.broadItems(args, 0).filter { $0 != 0 }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.takeWhile(\(sequence)\(function1))\(sequence)") { vm, args in
            let predicate = vm.handle(args, 1)
            var result: [UInt32] = []
            for item in vm.broadItems(args, 0) {
                guard vm.broadPredicate(predicate, item) else { break }
                result.append(item)
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(result)))
        }
        register("kotlin.sequences.SequencesKt.dropWhile(\(sequence)\(function1))\(sequence)") { vm, args in
            let predicate = vm.handle(args, 1)
            var result: [UInt32] = []
            var dropping = true
            for item in vm.broadItems(args, 0) {
                if dropping, vm.broadPredicate(predicate, item) { continue }
                dropping = false
                result.append(item)
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(result)))
        }
        for method in ["last", "lastOrNull"] {
            register("kotlin.sequences.SequencesKt.\(method)(\(sequence))Ljava/lang/Object;") { vm, args in
                let items = vm.broadItems(args, 0)
                if method == "last" {
                    guard let last = items.last else {
                        throw InterpreterError.javaException("NoSuchElementException: Sequence is empty.")
                    }
                    return .object(last)
                }
                return .object(items.last ?? 0)
            }
        }
        for method in ["single", "singleOrNull"] {
            register("kotlin.sequences.SequencesKt.\(method)(\(sequence))Ljava/lang/Object;") { vm, args in
                let items = vm.broadItems(args, 0)
                if method == "single" {
                    guard items.count == 1, let item = items.first else {
                        throw InterpreterError.javaException("IllegalArgumentException: Sequence has more than one element.")
                    }
                    return .object(item)
                }
                return .object(items.count == 1 ? items[0] : 0)
            }
        }
        register("kotlin.sequences.SequencesKt.indexOf(\(sequence)Ljava/lang/Object;)I") { vm, args in
            let items = vm.broadItems(args, 0)
            let target = vm.handle(args, 1)
            for (index, item) in items.enumerated() where vm.javaObjectsEqual(item, target) {
                return .int(Int32(index))
            }
            return .int(-1)
        }
        register("kotlin.sequences.SequencesKt.elementAtOrNull(\(sequence)I)Ljava/lang/Object;") { vm, args in
            let items = vm.broadItems(args, 0)
            let index = Int(vm.int(args, 1))
            return .object(items.indices.contains(index) ? items[index] : 0)
        }
        register("kotlin.sequences.SequencesKt.sorted(\(sequence))\(sequence)") { vm, args in
            let items = vm.broadItems(args, 0).sorted { vm.javaDefaultCompare($0, $1) < 0 }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.sortedDescending(\(sequence))\(sequence)") { vm, args in
            let items = vm.broadItems(args, 0).sorted { vm.javaDefaultCompare($0, $1) > 0 }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.sortedWith(\(sequence)Ljava/util/Comparator;)\(sequence)") { vm, args in
            let comparator = vm.handle(args, 1)
            let items = vm.broadItems(args, 0).sorted {
                vm.javaCompareHandles($0, $1, comparator: comparator) < 0
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        for method in ["sortedBy", "sortedByDescending"] {
            let ascending = method == "sortedBy"
            register("kotlin.sequences.SequencesKt.\(method)(\(sequence)\(function1))\(sequence)") { vm, args in
                let selector = vm.handle(args, 1)
                let items = vm.broadItems(args, 0).sorted { left, right in
                    let order = vm.javaDefaultCompare(vm.broadMapValue(selector, left), vm.broadMapValue(selector, right))
                    return ascending ? order < 0 : order > 0
                }
                return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
            }
        }
        register("kotlin.sequences.SequencesKt.zip(\(sequence)\(sequence))\(sequence)") { vm, args in
            let left = vm.broadItems(args, 0)
            let right = vm.broadItems(args, 1)
            let pairs = zip(left, right).map { vm.allocateForeign("kotlin.Pair", NativePair($0, $1)) }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(pairs)))
        }
        register("kotlin.sequences.SequencesKt.associate(\(sequence)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            let selector = vm.handle(args, 1)
            for item in vm.broadItems(args, 0) {
                let pairHandle = vm.broadMapValue(selector, item)
                if let pair = vm.payload(at: pairHandle, as: NativePair.self) {
                    result.entries[vm.stringValue(of: pair.first)] = pair.second
                }
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        for method in ["associateBy", "associateWith"] {
            register("kotlin.sequences.SequencesKt.\(method)(\(sequence)\(function1))Ljava/util/Map;") { vm, args in
                let result = NativeMap()
                let selector = vm.handle(args, 1)
                for item in vm.broadItems(args, 0) {
                    let mapped = vm.broadMapValue(selector, item)
                    if method == "associateBy" {
                        result.entries[vm.stringValue(of: mapped)] = item
                    } else {
                        result.entries[vm.stringValue(of: item)] = mapped
                    }
                }
                return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
            }
        }
        register("kotlin.sequences.SequencesKt.groupBy(\(sequence)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            var groups: [String: NativeList] = [:]
            let selector = vm.handle(args, 1)
            for item in vm.broadItems(args, 0) {
                let key = vm.stringValue(of: vm.broadMapValue(selector, item))
                let group = groups[key] ?? NativeList()
                group.items.append(item)
                groups[key] = group
                result.entries[key] = vm.allocateForeign("java.util.ArrayList", group)
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.sequences.SequencesKt.chunked(\(sequence)I)\(sequence)") { vm, args in
            let items = vm.broadItems(args, 0)
            let size = Int(vm.int(args, 1))
            guard size > 0 else { return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence([]))) }
            var chunks: [UInt32] = []
            var index = 0
            while index < items.count {
                let end = min(index + size, items.count)
                chunks.append(vm.listHandle(Array(items[index..<end])))
                index = end
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(chunks)))
        }
        register("kotlin.sequences.SequencesKt.mapIndexedNotNull(\(sequence)\(function2))\(sequence)") { vm, args in
            let transform = vm.handle(args, 1)
            var result: [UInt32] = []
            for (index, item) in vm.broadItems(args, 0).enumerated() {
                if let outcome = try? vm.callLambda(transform, [.int(Int32(index)), .object(item)]) {
                    let value = vm.runtimeHandle(outcome)
                    if value != 0 { result.append(value) }
                }
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(result)))
        }
        register("kotlin.sequences.SequencesKt.plus(\(sequence)\(sequence))\(sequence)") { vm, args in
            let items = vm.broadItems(args, 0) + vm.broadItems(args, 1)
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.plus(\(sequence)Ljava/lang/Object;)\(sequence)") { vm, args in
            var items = vm.broadItems(args, 0)
            items.append(vm.handle(args, 1))
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.minus(\(sequence)Ljava/lang/Object;)\(sequence)") { vm, args in
            let target = vm.handle(args, 1)
            let items = vm.broadItems(args, 0).filter { !vm.javaObjectsEqual($0, target) }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(items)))
        }
        register("kotlin.sequences.SequencesKt.count(\(sequence)\(function1))I") { vm, args in
            let predicate = vm.handle(args, 1)
            let count = vm.broadItems(args, 0).filter { vm.broadPredicate(predicate, $0) }.count
            return .int(Int32(count))
        }
        for (method, expected) in [("any", true), ("all", true), ("none", false)] {
            register("kotlin.sequences.SequencesKt.\(method)(\(sequence)\(function1))Z") { vm, args in
                let predicate = vm.handle(args, 1)
                let items = vm.broadItems(args, 0)
                switch method {
                case "any":
                    return .int(items.contains { vm.broadPredicate(predicate, $0) } ? 1 : 0)
                case "all":
                    return .int(items.allSatisfy { vm.broadPredicate(predicate, $0) } ? 1 : 0)
                default:
                    return .int(items.contains { vm.broadPredicate(predicate, $0) } ? 0 : 1)
                }
            }
        }
        register("kotlin.sequences.SequencesKt.firstOrNull(\(sequence)\(function1))Ljava/lang/Object;") { vm, args in
            let predicate = vm.handle(args, 1)
            for item in vm.broadItems(args, 0) where vm.broadPredicate(predicate, item) { return .object(item) }
            return .object(0)
        }
        register("kotlin.sequences.SequencesKt.first(\(sequence)\(function1))Ljava/lang/Object;") { vm, args in
            let predicate = vm.handle(args, 1)
            for item in vm.broadItems(args, 0) where vm.broadPredicate(predicate, item) { return .object(item) }
            throw InterpreterError.javaException("NoSuchElementException: Sequence contains no element matching the predicate.")
        }
        register("kotlin.sequences.SequencesKt.distinctBy(\(sequence)\(function1))\(sequence)") { vm, args in
            let selector = vm.handle(args, 1)
            var seen: [UInt32] = []
            var result: [UInt32] = []
            for item in vm.broadItems(args, 0) {
                let key = vm.broadMapValue(selector, item)
                if !seen.contains(where: { vm.javaObjectsEqual($0, key) }) {
                    seen.append(key)
                    result.append(item)
                }
            }
            return .object(vm.allocateForeign("kotlin.sequences.Sequence", NativeSequence(result)))
        }
    }
}
