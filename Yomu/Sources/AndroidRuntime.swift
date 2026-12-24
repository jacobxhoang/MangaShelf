//
//  AndroidRuntime.swift
//  Yomu
//
//  What the on-device Android runtime knows how to do with an installed
//  extension, and what it still does not: the bytecode is read, and the
//  interpreter runs it, with stand-ins for the first few library calls.
//

import Foundation

struct RuntimeClassSummary: Identifiable, Sendable {
    var id: String { name }

    let name: String
    let superName: String?
    let methodCount: Int
    let codeUnits: Int
}

/// What a source class answered when the interpreter created it and asked it
/// what it is: the extension's own code, run on this device.
struct SourceProbe: Sendable {
    struct Value: Identifiable, Sendable {
        var id: String { label }

        let label: String
        let value: String
    }

    let className: String
    let values: [Value]
    /// The first call that could not be answered, if one could not.
    let error: String?
}

struct RuntimeReport: Sendable {
    let dexFileName: String
    let classCount: Int
    let methodCount: Int
    let codeUnitCount: Int
    let stringCount: Int
    let typeCount: Int
    let instructionsDecoded: Int
    let instructionsImplemented: Int
    let methodsWithPayloads: Int
    let classes: [RuntimeClassSummary]
    /// What the interpreter returns for the program it builds and runs itself.
    let selfTest: [InterpreterSelfTest.Check]
    /// What the package's source class says it is, when its code can run.
    let sourceProbe: SourceProbe?

    var implementedShare: Double {
        instructionsDecoded > 0 ? Double(instructionsImplemented) / Double(instructionsDecoded) : 0
    }

    var selfTestPassed: Int {
        selfTest.filter(\.passed).count
    }

    /// What a full runtime still needs before every extension can be read with.
    static let missingPieces: [String] = [
        "The rest of the Android view system: layouts, activities and the app's own resources",
        "The remaining third-party libraries: only the calls extensions make are answered",
        "Real background threads: work runs in order when it is subscribed",
    ]
}

enum AndroidRuntime {
    /// What the interpreter executes today, in plain terms.
    static let capabilities: [String] = [
        "Constants, moves, branches, switches and returns",
        "Arithmetic: int, long, float and double; unary, binary, two-address and literals",
        "Fields: instance and static, every width",
        "Objects, arrays, type checks and string constants",
        "Calls between the package’s own methods: static, direct, virtual, super and interface",
        "Try/catch blocks, move-exception and throw, with typed handlers",
        "RxJava 2 and 3 chains, subjects, disposables and schedulers",
        "OkHttp requests and jsoup selectors against real HTML",
        "Kotlin stdlib, java.lang/java.util and Android Context, Uri, Settings, Intent and resources",
        "Creates a source class and asks it its name, language and base URL",
        "Stand-ins: Object, String, Intrinsics, Lazy, atomics, collections, Regex, kotlin.Result, ContinuationImpl",
    ]

    /// Reads an extension's bytecode and, when a source class is given, runs
    /// that class's own code to see what it says it is.
    static func inspect(packageURL: URL, sourceClass: String? = nil) throws -> RuntimeReport {
        let data = try Data(contentsOf: packageURL)
        let archive = try ZipArchive(data: data)

        let dexNames = archive.names
            .filter { $0.hasPrefix("classes") && $0.hasSuffix(".dex") }
            .sorted()

        guard !dexNames.isEmpty else {
            throw DexError.notDex
        }

        var classCount = 0
        var methodCount = 0
        var codeUnitCount = 0
        var stringCount = 0
        var typeCount = 0
        var instructionsDecoded = 0
        var instructionsImplemented = 0
        var methodsWithPayloads = 0
        var classes: [RuntimeClassSummary] = []

        for name in dexNames {
            let dex = try DexFile(data: archive.data(forName: name))
            classCount += dex.classes.count
            methodCount += dex.methodCount
            codeUnitCount += dex.codeUnitCount
            stringCount += dex.stringCount
            typeCount += dex.typeCount

            for dexClass in dex.classes {
                for method in dexClass.methods where method.codeUnits > 0 {
                    let units = dex.codeUnits(at: method.codeOffset, count: method.codeUnits)
                    let decoded = Dalvik.decode(units: units)

                    instructionsDecoded += decoded.instructions.count
                    instructionsImplemented += decoded.instructions.filter {
                        Dalvik.isImplemented($0.opcode)
                    }.count

                    if decoded.stoppedAtPayload {
                        methodsWithPayloads += 1
                    }
                }
            }

            classes += dex.classes.map { dexClass in
                RuntimeClassSummary(
                    name: dexClass.name,
                    superName: dexClass.superName,
                    methodCount: dexClass.methods.count,
                    codeUnits: dexClass.methods.reduce(0) { $0 + $1.codeUnits }
                )
            }
        }

        // The biggest classes are the interesting ones to look at.
        let sorted = classes.sorted { left, right in
            if left.codeUnits == right.codeUnits {
                return left.methodCount > right.methodCount
            }
            return left.codeUnits > right.codeUnits
        }

        return RuntimeReport(
            dexFileName: dexNames.joined(separator: ", "),
            classCount: classCount,
            methodCount: methodCount,
            codeUnitCount: codeUnitCount,
            stringCount: stringCount,
            typeCount: typeCount,
            instructionsDecoded: instructionsDecoded,
            instructionsImplemented: instructionsImplemented,
            methodsWithPayloads: methodsWithPayloads,
            classes: sorted,
            selfTest: InterpreterSelfTest.run(),
            sourceProbe: sourceClass.map { probeSource(packageURL: packageURL, sourceClass: $0) }
        )
    }

    /// Creates a package's source class with the interpreter and asks it what
    /// it is. Only the calls the class answers are asked.
    static func probeSource(packageURL: URL, sourceClass: String) -> SourceProbe {
        let vm: VirtualMachine
        var receiver: UInt32

        do {
            let data = try Data(contentsOf: packageURL)
            let archive = try ZipArchive(data: data)
            guard let dexName = archive.names
                .filter({ $0.hasPrefix("classes") && $0.hasSuffix(".dex") })
                .sorted()
                .first
            else { throw DexError.notDex }

            let dex = try DexFile(data: archive.data(forName: dexName))
            vm = VirtualMachine(dex: dex)
            receiver = try vm.instantiate(className: sourceClass)

            // Older packages hand their sources out from a factory method.
            if !vm.responds(to: "getName", descriptor: "()Ljava/lang/String;", on: receiver),
               vm.responds(to: "createSources", descriptor: "()Ljava/util/List;", on: receiver) {
                let outcome = try vm.call(
                    method: "createSources",
                    descriptor: "()Ljava/util/List;",
                    on: receiver
                )
                guard case .object(let list) = outcome.value,
                      let first = vm.elements(of: list)?.first
                else {
                    throw InterpreterError.missingMethod(
                        "\(sourceClass).createSources()Ljava/util/List;"
                    )
                }
                receiver = first
            }
        } catch {
            return SourceProbe(className: sourceClass, values: [], error: error.localizedDescription)
        }

        var values: [SourceProbe.Value] = []
        var failure: String?

        func ask(_ label: String, _ method: String, _ descriptor: String) {
            do {
                let outcome = try vm.call(method: method, descriptor: descriptor, on: receiver)
                values.append(SourceProbe.Value(label: label, value: outcome.text))
            } catch {
                failure = failure ?? error.localizedDescription
                values.append(SourceProbe.Value(label: label, value: "not answered"))
            }
        }

        func askFlag(_ label: String, _ method: String) {
            guard vm.responds(to: method, descriptor: "()Z", on: receiver) else { return }
            do {
                let outcome = try vm.call(method: method, descriptor: "()Z", on: receiver)
                if case .int(let value) = outcome.value {
                    values.append(SourceProbe.Value(label: label, value: value != 0 ? "Yes" : "No"))
                }
            } catch {
                failure = failure ?? error.localizedDescription
            }
        }

        ask("Name", "getName", "()Ljava/lang/String;")
        ask("Language", "getLang", "()Ljava/lang/String;")
        ask("Base URL", "getBaseUrl", "()Ljava/lang/String;")
        ask("ID", "getId", "()J")
        askFlag("Supports latest", "getSupportsLatest")
        askFlag("Supports related", "getSupportsRelatedMangas")

        return SourceProbe(className: sourceClass, values: values, error: failure)
    }
}
