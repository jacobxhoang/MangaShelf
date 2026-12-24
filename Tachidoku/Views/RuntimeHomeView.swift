//
//  RuntimeHomeView.swift
//  Yomu
//
//  The Android runtime as part of the app in its own right: the self-test it
//  runs, what it can execute, and what it makes of each imported package.
//

import SwiftUI

struct RuntimeHomeView: View {
    @Environment(AppStore.self) private var store

    struct PackageRuntime: Identifiable, Sendable {
        var id: String { item.id }

        let item: InstalledExtension
        let report: RuntimeReport?
        let error: String?
    }

    @State private var selfTest: [InterpreterSelfTest.Check] = []
    @State private var isTestingInterpreter = false
    @State private var packages: [PackageRuntime] = []
    @State private var isLoadingPackages = false
    /// The host's own self-test: JavaScript, HTML, TLS, DNS and HTTPS, run on the JVM.
    /// The last answer this build gave is there from the first frame; this launch's replaces it.
    @State private var hostTest: [HostCheck] = RuntimeHomeView.cachedHostTest()
    @State private var hostError: String?
    @State private var isTestingHost = false

    var body: some View {
        List {
            Section {
                if !ExtensionRuntime.shared.isBundled {
                    Text("The extension runtime is not in this build.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .paperRow()
                } else if isTestingHost && hostTest.isEmpty && hostError == nil {
                    HStack(spacing: Space.snug) {
                        ProgressView()
                            .tint(Palette.accent)
                        Text("Running the host self-test")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    .paperRow()
                } else if let hostError {
                    Text(hostError)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .paperRow()
                } else {
                    ForEach(hostTest) { check in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(check.passed ? Palette.positive : Palette.danger)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.name)
                                    .font(.caption.monospaced())
                                Text(check.value)
                                    .font(.caption2)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        .paperRow()
                    }
                }
            } header: {
                listHeader("Runtime self-test")
            } footer: {
                Text("The extension runtime (the extensions' own code on the JVM) checks the parts extensions stand on: JavaScript, HTML parsing, JSON, TLS, DNS and an HTTPS request.")
            }

            Section {
                if isTestingInterpreter && selfTest.isEmpty {
                    HStack(spacing: Space.snug) {
                        ProgressView()
                            .tint(Palette.accent)
                        Text("Running the interpreter self-test")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    .paperRow()
                } else {
                    LabeledContent("Checks passed", value: "\(passedCount) of \(selfTest.count)")
                        .paperRow()
                    ForEach(selfTest) { check in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(check.passed ? Palette.positive : Palette.danger)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(check.name)
                                    .font(.caption.monospaced())
                                Text(check.passed
                                     ? "\(check.actual) · \(check.instructions) instructions"
                                     : "expected \(check.expected), got \(check.actual)")
                                    .font(.caption2)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        .paperRow()
                    }
                }
            } header: {
                listHeader("Interpreter self-test")
            } footer: {
                Text("The fallback interpreter runs a small program written in Dalvik bytecode inside the app: arithmetic, a loop, a call between methods, strings, fields, an object and an array. These are its answers.")
            }

            Section {
                ForEach(AndroidRuntime.capabilities, id: \.self) { capability in
                    Text(capability)
                        .font(.footnote)
                        .paperRow()
                }
            } header: {
                listHeader("What it runs")
            } footer: {
                Text("The register machine carries out the instructions on this device. Calls are answered by the package’s own code or by a native stand-in; a call to anything else is reported by name.")
            }

            Section {
                if isLoadingPackages && packages.isEmpty {
                    HStack(spacing: Space.snug) {
                        ProgressView()
                            .tint(Palette.accent)
                        Text("Reading the imported packages")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    .paperRow()
                } else if packages.isEmpty {
                    Text("No packages imported yet. Import a Mihon/Tachiyomi extension from Extensions.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .paperRow()
                } else {
                    ForEach(packages) { entry in
                        NavigationLink {
                            RuntimeView(item: entry.item)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.item.displayName)
                                    .font(.system(size: 15.5, weight: .semibold, design: .serif))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                if let report = entry.report {
                                    if let name = report.sourceProbe?.values.first(where: { $0.label == "Name" })?.value {
                                        Text("Source: \(name)")
                                            .font(.caption2)
                                            .foregroundStyle(Palette.muted)
                                    }
                                    Text("\(String(format: "%.1f%%", report.implementedShare * 100)) of \(report.instructionsDecoded) instructions covered · \(report.classCount) classes")
                                        .font(.caption2)
                                        .foregroundStyle(Palette.muted)
                                } else {
                                    Text(entry.error ?? "Could not read the package.")
                                        .font(.caption2)
                                        .foregroundStyle(Palette.muted)
                                }
                            }
                        }
                        .paperRow()
                    }
                }
            } header: {
                listHeader("Imported packages")
            }

            Section {
                ForEach(RuntimeReport.missingPieces, id: \.self) { piece in
                    Text(piece)
                        .font(.footnote)
                        .paperRow()
                }
            } header: {
                listHeader("What it still needs")
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
        .tint(Palette.accent)
        .navigationTitle("Extension runtime")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Run again") {
                    run(refreshHostTest: true)
                }
            }
        }
        .task {
            if selfTest.isEmpty { run() }
        }
    }

    private func listHeader(_ title: String) -> some View {
        Text(title)
            .font(TypeScale.eyebrow)
            .tracking(1.2)
            .foregroundStyle(Palette.muted)
            .textCase(nil)
    }

    private var passedCount: Int {
        selfTest.filter(\.passed).count
    }

    private func run(refreshHostTest: Bool = false) {
        runHostTest(refresh: refreshHostTest)

        let items = store.extensionStore.extensions.map { item in
            (item: item, url: store.extensionStore.packageURL(for: item))
        }
        isLoadingPackages = true
        Task {
            let inspected: [PackageRuntime] = await Task.detached(priority: .utility) {
                items.map { entry in
                    do {
                        let report = try AndroidRuntime.inspect(
                            packageURL: entry.url,
                            sourceClass: entry.item.sourceClasses.first
                        )
                        return PackageRuntime(item: entry.item, report: report, error: nil)
                    } catch {
                        return PackageRuntime(item: entry.item, report: nil, error: error.localizedDescription)
                    }
                }
            }.value
            packages = inspected
            isLoadingPackages = false
        }

        isTestingInterpreter = true
        Task {
            let checks = await Task.detached(priority: .utility) {
                InterpreterSelfTest.run()
            }.value
            selfTest = checks
            isTestingInterpreter = false
        }
    }

    // MARK: - The extension runtime's own self-test

    /// One line of the host's answer: a check's name and what it reported.
    struct HostCheck: Identifiable {
        var id: String { name }

        let name: String
        let value: String
        let passed: Bool
    }

    /// The host's self-test file: the host build it belongs to and the answer it gave.
    private struct CachedHostTest: Decodable {
        let result: [String: HostValue]
    }

    /// Values the host answers with: a check's result can be a string, a flag or a number.
    private enum HostValue: Decodable {
        case text(String)
        case flag(Bool)
        case number(Double)

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .flag(value)
            } else if let value = try? container.decode(Double.self) {
                self = .number(value)
            } else {
                self = .text((try? container.decode(String.self)) ?? "")
            }
        }

        var text: String {
            switch self {
            case .text(let value): return value
            case .flag(let value): return value ? "yes" : "no"
            case .number(let value): return value == value.rounded() ? String(Int(value)) : String(value)
            }
        }

        var passed: Bool {
            switch self {
            case .flag(let value): return value
            case .text(let value): return value != "false" && !value.hasPrefix("got")
            case .number: return true
            }
        }
    }

    private func runHostTest(refresh: Bool = false) {
        guard ExtensionRuntime.shared.isBundled else { return }

        isTestingHost = true
        hostError = nil

        Task {
            do {
                // The host runs these checks at startup and keeps the answer, so without a
                // refresh this returns it at once; the call has a thread of its own so it never
                // waits behind extensions loading.
                let params = refresh ? ["refresh": "true"] : [:]
                let result: [String: HostValue] = try await ExtensionRuntime.shared.call(
                    "selfTest",
                    params,
                    priority: true
                )
                hostTest = result
                    .map { HostCheck(name: $0.key, value: $0.value.text, passed: $0.value.passed) }
                    .sorted { $0.name < $1.name }
            } catch {
                hostTest = []
                hostError = error.localizedDescription
            }
            isTestingHost = false
        }
    }

    /// The host's last answer for this build, shown at once while this launch's answer comes in.
    private static func cachedHostTest() -> [HostCheck] {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ExtensionHost", isDirectory: true)
            .appendingPathComponent("selftest.json")
        guard let url,
              let data = try? Data(contentsOf: url),
              let cached = try? JSONDecoder().decode(CachedHostTest.self, from: data)
        else { return [] }
        return cached.result
            .map { HostCheck(name: $0.key, value: $0.value.text, passed: $0.value.passed) }
            .sorted { $0.name < $1.name }
    }
}
