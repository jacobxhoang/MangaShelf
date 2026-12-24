//
//  StandInsKotlinExtras.swift
//  Yomu
//
//  The Kotlin standard library calls extensions make most: the compiler's
//  Intrinsics checks, the collection operators that are not plain loops, and
//  the text and StringBuilder helpers that go with them.
//

import Foundation

extension VirtualMachine {
    func installKotlinExtraStandIns() {
        installIntrinsicsStandIns()
        installKotlinCollectionExtras()
        installKotlinTextExtras()
        installJavaCollectionExtras()
    }

    // MARK: - Intrinsics

    private func installIntrinsicsStandIns() {
        let owner = "kotlin.jvm.internal.Intrinsics"

        func nonNull(_ args: [UInt32], _ name: String) throws -> UInt32 {
            let value = args.count > 0 ? args[0] : 0
            guard value != 0 else {
                let message = args.count > 1 ? text(args, 1) : name
                throw InterpreterError.javaException("NullPointerException: Parameter specified as non-null is null: \(message)")
            }
            return value
        }

        for method in [
            "checkNotNullParameter", "checkParameterIsNotNull",
            "checkNotNullExpressionValue", "checkExpressionValueIsNotNull",
            "checkNotNull",
        ] {
            register("\(owner).\(method)(Ljava/lang/Object;Ljava/lang/String;)V") { vm, args in
                _ = try nonNull(args, method)
                return .void
            }
        }
        register("\(owner).checkNotNull(Ljava/lang/Object;)V") { vm, args in
            guard args.first != 0 else {
                throw InterpreterError.javaException("NullPointerException: null")
            }
            return .void
        }
        register("\(owner).checkNotNull(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
            .object(try nonNull(args, "checkNotNull"))
        }
        for method in ["checkFieldIsNotNull", "checkReturnedValueIsNotNull"] {
            register("\(owner).\(method)(Ljava/lang/Object;Ljava/lang/String;)V") { vm, args in
                _ = try nonNull(args, method)
                return .void
            }
            register("\(owner).\(method)(Ljava/lang/Object;Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
                _ = try nonNull(args, method)
                return .void
            }
            register("\(owner).\(method)(Ljava/lang/Object;Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
                .object(try nonNull(args, method))
            }
        }
        register("\(owner).compare(II)I") { vm, args in
            let left = vm.int(args, 0)
            let right = vm.int(args, 1)
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("\(owner).compare(JJ)I") { vm, args in
            let left = vm.long(args, 0)
            let right = vm.long(args, 2)
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("\(owner).stringPlus(Ljava/lang/String;Ljava/lang/Object;)Ljava/lang/String;") { vm, args in
            let prefix = vm.text(args, 0)
            let suffix = vm.handle(args, 1) == 0 ? "null" : vm.stringValue(of: vm.handle(args, 1))
            return .object(vm.stringHandle(prefix + suffix))
        }
        register("\(owner).throwNpe()V") { _, _ in
            throw InterpreterError.javaException("NullPointerException")
        }
        register("\(owner).throwUninitializedPropertyAccessException(Ljava/lang/String;)V") { vm, args in
            throw InterpreterError.javaException(
                "UninitializedPropertyAccessException: lateinit property \(vm.text(args, 0)) has not been initialized"
            )
        }
        register("\(owner).checkNotNullExpressionValue(Ljava/lang/Object;Ljava/lang/String;)V") { vm, args in
            _ = try nonNull(args, "checkNotNullExpressionValue")
            return .void
        }
    }

    // MARK: - Kotlin collections

    private func installKotlinCollectionExtras() {
        let iterable = "Ljava/lang/Iterable;"
        let list = "Ljava/util/List;"
        let map = "Ljava/util/Map;"
        let function1 = "Lkotlin/jvm/functions/Function1;"
        let function2 = "Lkotlin/jvm/functions/Function2;"

        func items(_ args: [UInt32]) -> [UInt32] {
            if let list = try? self.list(args, 0, "collection") { return list.items }
            return (try? sequenceItems(args, 0, "collection")) ?? []
        }

        func transform(_ function: UInt32, _ value: UInt32) throws -> UInt32 {
            runtimeHandle(try callLambda(function, [.object(value)]))
        }

        func predicate(_ function: UInt32, _ args: [RuntimeValue]) throws -> Bool {
            boolOf(runtimeHandle(try callLambda(function, args)))
        }

        register("kotlin.collections.CollectionsKt.map(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            let result = try items(args).map { try transform(vm.handle(args, 1), $0) }
            return .object(vm.listHandle(result))
        }
        for arrayType in ["[Ljava/lang/Object;", "[I", "[J", "[D", "[F", "[B", "[C", "[S", "[Z"] {
            register("kotlin.collections.ArraysKt.map(\(arrayType)\(function1))Ljava/util/List;") { vm, args in
                let values = vm.elements(of: vm.handle(args, 0)) ?? []
                let result = try values.map { try transform(vm.handle(args, 1), $0) }
                return .object(vm.listHandle(result))
            }
        }
        register("kotlin.collections.CollectionsKt.mapIndexed(\(iterable)\(function2))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for (index, value) in items(args).enumerated() {
                let mapped = try vm.callLambda(vm.handle(args, 1), [.object(vm.boxedInt(Int32(index))), .object(value)])
                result.append(vm.runtimeHandle(mapped))
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.mapNotNull(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for value in items(args) {
                let mapped = try transform(vm.handle(args, 1), value)
                if mapped != 0 { result.append(mapped) }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.filter(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for value in items(args) {
                if try predicate(vm.handle(args, 1), [.object(value)]) { result.append(value) }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.filterNot(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for value in items(args) {
                if !(try predicate(vm.handle(args, 1), [.object(value)])) { result.append(value) }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.filterIndexed(\(iterable)\(function2))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for (index, value) in items(args).enumerated() {
                if try predicate(vm.handle(args, 1), [.object(vm.boxedInt(Int32(index))), .object(value)]) {
                    result.append(value)
                }
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.forEach(\(iterable)\(function1))V") { vm, args in
            for value in items(args) {
                _ = try vm.callLambda(vm.handle(args, 1), [.object(value)])
            }
            return .void
        }
        register("kotlin.collections.CollectionsKt.forEachIndexed(\(iterable)\(function2))V") { vm, args in
            for (index, value) in items(args).enumerated() {
                _ = try vm.callLambda(
                    vm.handle(args, 1),
                    [.object(vm.boxedInt(Int32(index))), .object(value)]
                )
            }
            return .void
        }
        register("kotlin.collections.CollectionsKt.onEach(\(iterable)\(function1))Ljava/lang/Iterable;") { vm, args in
            let values = items(args)
            for value in values {
                _ = try vm.callLambda(vm.handle(args, 1), [.object(value)])
            }
            return .object(vm.listHandle(values))
        }
        register("kotlin.collections.CollectionsKt.any(\(iterable)\(function1))Z") { vm, args in
            for value in items(args) where try predicate(vm.handle(args, 1), [.object(value)]) {
                return .int(1)
            }
            return .int(0)
        }
        register("kotlin.collections.CollectionsKt.any(\(iterable))Z") { vm, args in
            .int(items(args).isEmpty ? 0 : 1)
        }
        register("kotlin.collections.CollectionsKt.all(\(iterable)\(function1))Z") { vm, args in
            for value in items(args) where !(try predicate(vm.handle(args, 1), [.object(value)])) {
                return .int(0)
            }
            return .int(1)
        }
        register("kotlin.collections.CollectionsKt.none(\(iterable)\(function1))Z") { vm, args in
            for value in items(args) where try predicate(vm.handle(args, 1), [.object(value)]) {
                return .int(0)
            }
            return .int(1)
        }
        register("kotlin.collections.CollectionsKt.none(\(iterable))Z") { vm, args in
            .int(items(args).isEmpty ? 1 : 0)
        }
        for method in ["first", "last", "firstOrNull", "lastOrNull", "single", "singleOrNull"] {
            register("kotlin.collections.CollectionsKt.\(method)(\(iterable)\(function1))Ljava/lang/Object;") { vm, args in
                let values = items(args)
                var matches: [UInt32] = []
                for value in values where try predicate(vm.handle(args, 1), [.object(value)]) {
                    matches.append(value)
                }
                switch method {
                case "first":
                    guard let match = matches.first else {
                        throw InterpreterError.javaException(
                            "NoSuchElementException: Collection contains no element matching the predicate."
                        )
                    }
                    return .object(match)
                case "last":
                    guard let match = matches.last else {
                        throw InterpreterError.javaException(
                            "NoSuchElementException: Collection contains no element matching the predicate."
                        )
                    }
                    return .object(match)
                case "single":
                    guard matches.count == 1 else {
                        throw InterpreterError.javaException(
                            matches.isEmpty
                                ? "NoSuchElementException: Collection contains no element matching the predicate."
                                : "IllegalArgumentException: Collection has more than one element."
                        )
                    }
                    return .object(matches[0])
                case "singleOrNull":
                    return .object(matches.count == 1 ? matches[0] : 0)
                case "lastOrNull":
                    return .object(matches.last ?? 0)
                default:
                    return .object(matches.first ?? 0)
                }
            }
        }
        register("kotlin.collections.CollectionsKt.find(\(iterable)\(function1))Ljava/lang/Object;") { vm, args in
            for value in items(args) where try predicate(vm.handle(args, 1), [.object(value)]) {
                return .object(value)
            }
            return .object(0)
        }
        register("kotlin.collections.CollectionsKt.firstOrNull(\(iterable))Ljava/lang/Object;") { vm, args in
            .object(items(args).first ?? 0)
        }
        register("kotlin.collections.CollectionsKt.count(\(iterable))I") { vm, args in
            .int(Int32(items(args).count))
        }
        register("kotlin.collections.CollectionsKt.count(\(iterable)\(function1))I") { vm, args in
            var count = 0
            for value in items(args) where try predicate(vm.handle(args, 1), [.object(value)]) {
                count += 1
            }
            return .int(Int32(count))
        }
        register("kotlin.collections.CollectionsKt.indexOfFirst(\(iterable)\(function1))I") { vm, args in
            for (index, value) in items(args).enumerated() where try predicate(vm.handle(args, 1), [.object(value)]) {
                return .int(Int32(index))
            }
            return .int(-1)
        }
        register("kotlin.collections.CollectionsKt.indexOfLast(\(iterable)\(function1))I") { vm, args in
            for (index, value) in items(args).enumerated().reversed()
            where try predicate(vm.handle(args, 1), [.object(value)]) {
                return .int(Int32(index))
            }
            return .int(-1)
        }
        register("kotlin.collections.CollectionsKt.flatMap(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for value in items(args) {
                let mapped = try transform(vm.handle(args, 1), value)
                result.append(contentsOf: (try? vm.list([mapped], 0, "flatMap").items) ?? [])
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.associate(\(iterable)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            for value in items(args) {
                let pair = try transform(vm.handle(args, 1), value)
                if let entry = vm.payload(at: pair, as: NativePair.self) {
                    result.entries[vm.stringValue(of: entry.first)] = entry.second
                }
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.CollectionsKt.associateBy(\(iterable)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            for value in items(args) {
                let key = try transform(vm.handle(args, 1), value)
                result.entries[vm.stringValue(of: key)] = value
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.CollectionsKt.associateWith(\(iterable)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            for value in items(args) {
                let mapped = try transform(vm.handle(args, 1), value)
                result.entries[vm.stringValue(of: value)] = mapped
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        register("kotlin.collections.CollectionsKt.groupBy(\(iterable)\(function1))Ljava/util/Map;") { vm, args in
            let result = NativeMap()
            var groups: [String: NativeList] = [:]
            for value in items(args) {
                let key = vm.stringValue(of: try transform(vm.handle(args, 1), value))
                let group = groups[key] ?? NativeList()
                group.items.append(value)
                groups[key] = group
                result.entries[key] = vm.allocateForeign("java.util.ArrayList", group)
            }
            return .object(vm.allocateForeign("java.util.LinkedHashMap", result))
        }
        for (method, ascending) in [("sortedBy", true), ("sortedByDescending", false)] {
            register("kotlin.collections.CollectionsKt.\(method)(\(iterable)\(function1))Ljava/util/List;") { vm, args in
                let values = items(args)
                let keyed: [(value: UInt32, key: UInt32)] = try values.map { value in
                    (value: value, key: try transform(vm.handle(args, 1), value))
                }
                let sorted = keyed.sorted { left, right in
                    let order = vm.compareValues(left.key, right.key)
                    return ascending ? order < 0 : order > 0
                }.map(\.value)
                return .object(vm.listHandle(sorted))
            }
        }
        register("kotlin.collections.CollectionsKt.partition(\(iterable)\(function1))Lkotlin/Pair;") { vm, args in
            var first: [UInt32] = []
            var second: [UInt32] = []
            for value in items(args) {
                if try predicate(vm.handle(args, 1), [.object(value)]) {
                    first.append(value)
                } else {
                    second.append(value)
                }
            }
            let pair = NativePair(vm.listHandle(first), vm.listHandle(second))
            return .object(vm.allocateForeign("kotlin.Pair", pair))
        }
        register("kotlin.collections.CollectionsKt.fold(\(iterable)Ljava/lang/Object;\(function2))Ljava/lang/Object;") { vm, args in
            var accumulator = vm.handle(args, 1)
            for value in items(args) {
                let outcome = try vm.callLambda(
                    vm.handle(args, 2),
                    [.object(accumulator), .object(value)]
                )
                accumulator = vm.runtimeHandle(outcome)
            }
            return .object(accumulator)
        }
        register("kotlin.collections.CollectionsKt.reduce(\(iterable)\(function2))Ljava/lang/Object;") { vm, args in
            let values = items(args)
            guard var accumulator = values.first else {
                throw InterpreterError.javaException("UnsupportedOperationException: Empty collection can't be reduced.")
            }
            for value in values.dropFirst() {
                let outcome = try vm.callLambda(
                    vm.handle(args, 1),
                    [.object(accumulator), .object(value)]
                )
                accumulator = vm.runtimeHandle(outcome)
            }
            return .object(accumulator)
        }
        register("kotlin.collections.CollectionsKt.sumOfInt(\(iterable)\(function1))I") { vm, args in
            var sum: Int32 = 0
            for value in items(args) {
                sum = sum &+ vm.intOf(try transform(vm.handle(args, 1), value))
            }
            return .int(sum)
        }
        register("kotlin.collections.CollectionsKt.sumOfLong(\(iterable)\(function1))J") { vm, args in
            var sum: Int64 = 0
            for value in items(args) {
                sum = sum &+ vm.longOf(try transform(vm.handle(args, 1), value))
            }
            return .long(sum)
        }
        register("kotlin.collections.CollectionsKt.takeWhile(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            for value in items(args) {
                guard try predicate(vm.handle(args, 1), [.object(value)]) else { break }
                result.append(value)
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.dropWhile(\(iterable)\(function1))Ljava/util/List;") { vm, args in
            var result: [UInt32] = []
            var dropping = true
            for value in items(args) {
                if dropping, try predicate(vm.handle(args, 1), [.object(value)]) { continue }
                dropping = false
                result.append(value)
            }
            return .object(vm.listHandle(result))
        }
        register("kotlin.collections.CollectionsKt.zip(\(iterable)\(iterable))Ljava/util/List;") { vm, args in
            let left = items(args)
            let right = (try? vm.list(args, 1, "zip").items) ?? []
            let pairs = zip(left, right).map { firstValue, secondValue in
                vm.allocateForeign("kotlin.Pair", NativePair(firstValue, secondValue))
            }
            return .object(vm.listHandle(pairs))
        }
    }

    // MARK: - Kotlin text

    private func installKotlinTextExtras() {
        let owner = "kotlin.text.StringsKt"

        register("\(owner).toInt(Ljava/lang/String;)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int32(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .int(value)
        }
        register("\(owner).toInt(Ljava/lang/String;I)I") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int32(text, radix: Int(vm.int(args, 1))) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .int(value)
        }
        register("\(owner).toIntOrNull(Ljava/lang/String;I)Ljava/lang/Integer;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int32(text, radix: Int(vm.int(args, 1))) else { return .object(0) }
            return .object(vm.boxedInt(value))
        }
        register("\(owner).toLong(Ljava/lang/String;)J") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .long(value)
        }
        register("\(owner).toLong(Ljava/lang/String;I)J") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text, radix: Int(vm.int(args, 1))) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .long(value)
        }
        register("\(owner).toLongOrNull(Ljava/lang/String;)Ljava/lang/Long;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Int64(text) else { return .object(0) }
            return .object(vm.boxedLong(value))
        }
        register("\(owner).toDouble(Ljava/lang/String;)D") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Double(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .double(value)
        }
        register("\(owner).toDoubleOrNull(Ljava/lang/String;)Ljava/lang/Double;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Double(text) else { return .object(0) }
            return .object(vm.boxedDouble(value))
        }
        register("\(owner).toFloat(Ljava/lang/String;)F") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Float(text) else {
                throw InterpreterError.javaException("NumberFormatException: For input string: \"\(text)\"")
            }
            return .float(value)
        }
        register("\(owner).toFloatOrNull(Ljava/lang/String;)Ljava/lang/Float;") { vm, args in
            let text = vm.text(args, 0).trimmingCharacters(in: .whitespaces)
            guard let value = Float(text) else { return .object(0) }
            return .object(vm.boxedFloat(value))
        }
        register("\(owner).toBoolean(Ljava/lang/String;)Z") { vm, args in
            .int(vm.text(args, 0).lowercased() == "true" ? 1 : 0)
        }
        register("\(owner).toBooleanStrictOrNull(Ljava/lang/String;)Ljava/lang/Boolean;") { vm, args in
            switch vm.text(args, 0).lowercased() {
            case "true": return .object(vm.boxedBoolean(true))
            case "false": return .object(vm.boxedBoolean(false))
            default: return .object(0)
            }
        }
        for (method, before) in [("substringBefore", true), ("substringAfter", false)] {
            register("\(owner).\(method)(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let source = vm.text(args, 0)
                let delimiter = vm.text(args, 1)
                guard let range = source.range(of: delimiter) else {
                    return .object(vm.stringHandle(before ? source : vm.text(args, 2)))
                }
                let value = before ? String(source[..<range.lowerBound]) : String(source[range.upperBound...])
                return .object(vm.stringHandle(value))
            }
            register("\(owner).\(method)(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let source = vm.text(args, 0)
                let delimiter = vm.text(args, 1)
                guard let range = source.range(of: delimiter) else {
                    return .object(vm.stringHandle(vm.text(args, 2)))
                }
                let value = before ? String(source[..<range.lowerBound]) : String(source[range.upperBound...])
                return .object(vm.stringHandle(value))
            }
            register("\(owner).\(method)(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Ljava/lang/String;") { vm, args in
                let source = vm.text(args, 0)
                let delimiter = vm.text(args, 1)
                guard let range = source.range(of: delimiter) else {
                    return .object(vm.stringHandle(vm.text(args, 2)))
                }
                let value = before ? String(source[..<range.lowerBound]) : String(source[range.upperBound...])
                return .object(vm.stringHandle(value))
            }
        }
        register("\(owner).substringBeforeLast(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let source = vm.text(args, 0)
            let delimiter = vm.text(args, 1)
            guard let range = source.range(of: delimiter, options: .backwards) else {
                return .object(vm.stringHandle(source))
            }
            return .object(vm.stringHandle(String(source[..<range.lowerBound])))
        }
        register("\(owner).substringAfterLast(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let source = vm.text(args, 0)
            let delimiter = vm.text(args, 1)
            guard let range = source.range(of: delimiter, options: .backwards) else {
                return .object(vm.stringHandle(vm.text(args, 2)))
            }
            return .object(vm.stringHandle(String(source[range.upperBound...])))
        }
        register("\(owner).replaceFirst(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Z)Ljava/lang/String;") { vm, args in
            let source = vm.text(args, 0)
            let old = vm.text(args, 1)
            let replacement = vm.text(args, 2)
            let ignoreCase = vm.int(args, 3) != 0
            guard let range = source.range(of: old, options: ignoreCase ? .caseInsensitive : []) else {
                return .object(vm.stringHandle(source))
            }
            return .object(vm.stringHandle(source.replacingCharacters(in: range, with: replacement)))
        }
        register("\(owner).replaceFirst(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let source = vm.text(args, 0)
            let old = vm.text(args, 1)
            let replacement = vm.text(args, 2)
            guard let range = source.range(of: old) else {
                return .object(vm.stringHandle(source))
            }
            return .object(vm.stringHandle(source.replacingCharacters(in: range, with: replacement)))
        }
        register("\(owner).isDigitsOnly(Ljava/lang/CharSequence;)Z") { vm, args in
            let text = vm.text(args, 0)
            return .int(!text.isEmpty && text.allSatisfy { $0.isNumber } ? 1 : 0)
        }
        register("\(owner).trim(Ljava/lang/CharSequence;[C)Ljava/lang/CharSequence;") { vm, args in
            let source = vm.text(args, 0)
            var characters = CharacterSet()
            for word in vm.elements(of: vm.handle(args, 1)) ?? [] {
                if let scalar = Unicode.Scalar(UInt32(bitPattern: vm.int([word], 0))) {
                    characters.insert(scalar)
                }
            }
            let trimmed = source.trimmingCharacters(in: characters)
            return .object(vm.stringHandle(trimmed))
        }
    }

    // MARK: - java.util extras

    private func installJavaCollectionExtras() {
        for owner in ["java.util.ArrayList", "java.util.List", "java.util.Collection", "java.util.AbstractList"] {
            register("\(owner).set(ILjava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let list = try vm.list(args, 0, "set")
                let index = Int(vm.int(args, 1))
                guard list.items.indices.contains(index) else {
                    throw InterpreterError.javaException("IndexOutOfBoundsException: index \(index)")
                }
                let old = list.items[index]
                list.items[index] = vm.handle(args, 2)
                return .object(old)
            }
            register("\(owner).addAll(ILjava/util/Collection;)Z") { vm, args in
                let list = try vm.list(args, 0, "addAll")
                let index = min(max(Int(vm.int(args, 1)), 0), list.items.count)
                let inserted = vm.payload(at: vm.handle(args, 2), as: NativeList.self)?.items ?? []
                list.items.insert(contentsOf: inserted, at: index)
                return .int(inserted.isEmpty ? 0 : 1)
            }
            register("\(owner).removeIf(Ljava/util/function/Predicate;)Z") { vm, args in
                let list = try vm.list(args, 0, "removeIf")
                let predicate = vm.handle(args, 1)
                let before = list.items.count
                var kept: [UInt32] = []
                for item in list.items {
                    let matched = vm.boolOf(
                        vm.runtimeHandle(try vm.callLambda(predicate, [.object(item)]))
                    )
                    if !matched { kept.append(item) }
                }
                list.items = kept
                return .int(before != kept.count ? 1 : 0)
            }
        }
        for owner in ["java.util.HashMap", "java.util.LinkedHashMap", "java.util.Map", "java.util.concurrent.ConcurrentHashMap"] {
            register("\(owner).clear()V") { vm, args in
                try vm.map(args, 0, "clear").entries.removeAll()
                return .void
            }
            register("\(owner).containsValue(Ljava/lang/Object;)Z") { vm, args in
                let map = try vm.map(args, 0, "containsValue")
                return .int(map.entries.values.contains(vm.handle(args, 1)) ? 1 : 0)
            }
            register("\(owner).replace(Ljava/lang/Object;Ljava/lang/Object;)Ljava/lang/Object;") { vm, args in
                let map = try vm.map(args, 0, "replace")
                let key = vm.text(args, 1)
                guard let previous = map.entries[key] else { return .object(0) }
                map.entries[key] = vm.handle(args, 2)
                return .object(previous)
            }
        }
        for owner in ["java.lang.StringBuilder", "java.lang.StringBuffer"] {
            let ownerD = "L" + owner.replacingOccurrences(of: ".", with: "/") + ";"
            register("\(owner).charAt(I)C") { vm, args in
                let builder = try vm.builder(args, 0, "charAt")
                let index = Int(vm.int(args, 1))
                guard index >= 0, index < builder.text.utf16.count else {
                    throw InterpreterError.javaException("StringIndexOutOfBoundsException: \(index)")
                }
                let character = Array(builder.text.utf16)[index]
                return .int(Int32(character))
            }
            register("\(owner).setCharAt(IC)V") { vm, args in
                let builder = try vm.builder(args, 0, "setCharAt")
                let index = Int(vm.int(args, 1))
                let scalar = Unicode.Scalar(UInt32(vm.handle(args, 2))) ?? " "
                var characters = Array(builder.text)
                guard index >= 0, index < characters.count else { return .void }
                characters[index] = Character(scalar)
                builder.text = String(characters)
                return .void
            }
            register("\(owner).insert(ILjava/lang/String;)\(ownerD)") { vm, args in
                let builder = try vm.builder(args, 0, "insert")
                let index = min(max(Int(vm.int(args, 1)), 0), builder.text.count)
                let text = vm.stringValue(of: vm.handle(args, 2))
                builder.text.insert(contentsOf: text, at: builder.text.index(builder.text.startIndex, offsetBy: index))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).insert(ILjava/lang/Object;)\(ownerD)") { vm, args in
                let builder = try vm.builder(args, 0, "insert")
                let index = min(max(Int(vm.int(args, 1)), 0), builder.text.count)
                let text = vm.stringValue(of: vm.handle(args, 2))
                builder.text.insert(contentsOf: text, at: builder.text.index(builder.text.startIndex, offsetBy: index))
                return .object(vm.handle(args, 0))
            }
            for scalar in ["C", "I", "J", "F", "D", "Z"] {
                register("\(owner).insert(I\(scalar))\(ownerD)") { vm, args in
                    let builder = try vm.builder(args, 0, "insert")
                    let index = min(max(Int(vm.int(args, 1)), 0), builder.text.count)
                    let value: String
                    switch scalar {
                    case "C": value = Unicode.Scalar(UInt32(vm.handle(args, 2))).map(String.init) ?? " "
                    case "I", "Z": value = String(vm.int(args, 2))
                    case "J": value = String(vm.long(args, 2))
                    case "F": value = String(vm.float(args, 2))
                    default: value = String(vm.double(args, 2))
                    }
                    builder.text.insert(contentsOf: value, at: builder.text.index(builder.text.startIndex, offsetBy: index))
                    return .object(vm.handle(args, 0))
                }
            }
            register("\(owner).delete(II)\(ownerD)") { vm, args in
                let builder = try vm.builder(args, 0, "delete")
                let start = min(max(Int(vm.int(args, 1)), 0), builder.text.count)
                let end = min(max(Int(vm.int(args, 2)), start), builder.text.count)
                let lower = builder.text.index(builder.text.startIndex, offsetBy: start)
                let upper = builder.text.index(builder.text.startIndex, offsetBy: end)
                builder.text.removeSubrange(lower..<upper)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).deleteCharAt(I)\(ownerD)") { vm, args in
                let builder = try vm.builder(args, 0, "deleteCharAt")
                let index = Int(vm.int(args, 1))
                guard index >= 0, index < builder.text.count else { return .object(vm.handle(args, 0)) }
                let position = builder.text.index(builder.text.startIndex, offsetBy: index)
                builder.text.remove(at: position)
                return .object(vm.handle(args, 0))
            }
            register("\(owner).reverse()\(ownerD)") { vm, args in
                let builder = try vm.builder(args, 0, "reverse")
                builder.text = String(builder.text.reversed())
                return .object(vm.handle(args, 0))
            }
            register("\(owner).replace(IILjava/lang/String;)\(ownerD)") { vm, args in
                let builder = try vm.builder(args, 0, "replace")
                let start = min(max(Int(vm.int(args, 1)), 0), builder.text.count)
                let end = min(max(Int(vm.int(args, 2)), start), builder.text.count)
                let lower = builder.text.index(builder.text.startIndex, offsetBy: start)
                let upper = builder.text.index(builder.text.startIndex, offsetBy: end)
                builder.text.replaceSubrange(lower..<upper, with: vm.text(args, 3))
                return .object(vm.handle(args, 0))
            }
            register("\(owner).setLength(I)V") { vm, args in
                let builder = try vm.builder(args, 0, "setLength")
                let length = max(Int(vm.int(args, 1)), 0)
                if length < builder.text.count {
                    builder.text = String(builder.text.prefix(length))
                } else if length > builder.text.count {
                    builder.text += String(repeating: "\0", count: length - builder.text.count)
                }
                return .void
            }
            register("\(owner).length()I") { vm, args in
                .int(Int32(try vm.builder(args, 0, "length").text.count))
            }
            register("\(owner).substring(I)Ljava/lang/String;") { vm, args in
                let builder = try vm.builder(args, 0, "substring")
                let start = Int(vm.int(args, 1))
                let characters = Array(builder.text)
                guard start >= 0, start <= characters.count else {
                    throw InterpreterError.javaException("StringIndexOutOfBoundsException: \(start)")
                }
                return .object(vm.stringHandle(String(characters[start...])))
            }
            register("\(owner).substring(II)Ljava/lang/String;") { vm, args in
                let builder = try vm.builder(args, 0, "substring")
                let characters = Array(builder.text)
                let start = min(max(Int(vm.int(args, 1)), 0), characters.count)
                let end = min(max(Int(vm.int(args, 2)), start), characters.count)
                return .object(vm.stringHandle(String(characters[start..<end])))
            }
            register("\(owner).indexOf(Ljava/lang/String;)I") { vm, args in
                let builder = try vm.builder(args, 0, "indexOf")
                guard let range = builder.text.range(of: vm.text(args, 1)) else { return .int(-1) }
                return .int(Int32(builder.text.distance(from: builder.text.startIndex, to: range.lowerBound)))
            }
            register("\(owner).lastIndexOf(Ljava/lang/String;)I") { vm, args in
                let builder = try vm.builder(args, 0, "lastIndexOf")
                guard let range = builder.text.range(of: vm.text(args, 1), options: .backwards) else {
                    return .int(-1)
                }
                return .int(Int32(builder.text.distance(from: builder.text.startIndex, to: range.lowerBound)))
            }
            register("\(owner).capacity()I") { vm, args in
                .int(Int32(try vm.builder(args, 0, "capacity").text.count))
            }
            register("\(owner).ensureCapacity(I)V") { _, _ in .void }
            register("\(owner).trimToSize()V") { _, _ in .void }
        }
    }
}
