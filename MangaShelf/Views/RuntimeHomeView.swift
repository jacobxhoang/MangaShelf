//
//  RuntimeHomeView.swift
//  MangaShelf
//
//  The Android runtime as part of the app in its own right: the self-test it
//  runs, what it can execute, and what it makes of each imported package.
//

import SwiftUI

struct RuntimeHomeView: View {
    @Environment(AppStore.self) private var store

    struct PackageRuntime: Identifiable {
        var id: String { item.id }

        let item: InstalledExtension
        let report: RuntimeReport?
        let error: String?
    }

    @State private var selfTest: [InterpreterSelfTest.Check] = []
    @State private var packages: [PackageRuntime] = []

    var body: some View {
        List {
            Section {
                LabeledContent("Checks passed", value: "\(passedCount) of \(selfTest.count)")
                ForEach(selfTest) { check in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(check.name)
                                .font(.caption.monospaced())
                            Text(check.passed
                                 ? "\(check.actual) · \(check.instructions) instructions"
                                 : "expected \(check.expected), got \(check.actual)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Self-test")
            } footer: {
                Text("The interpreter runs a small program written in Dalvik bytecode inside the app: arithmetic, a loop, a call between methods, strings, fields, an object and an array. These are its answers.")
            }

            Section {
                ForEach(AndroidRuntime.capabilities, id: \.self) { capability in
                    Text(capability)
                        .font(.footnote)
                }
            } header: {
                Text("What it runs")
            } footer: {
                Text("The register machine carries out the instructions on this device. Calls are answered by the package’s own code or by a native stand-in; a call to anything else is reported by name.")
            }

            Section {
                if packages.isEmpty {
                    Text("No packages imported yet. Import a Mihon/Tachiyomi extension from Extensions.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(packages) { entry in
                        NavigationLink {
                            RuntimeView(item: entry.item)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.item.displayName)
                                    .lineLimit(1)
                                if let report = entry.report {
                                    if let name = report.sourceProbe?.values.first(where: { $0.label == "Name" })?.value {
                                        Text("Source: \(name)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text("\(String(format: "%.1f%%", report.implementedShare * 100)) of \(report.instructionsDecoded) instructions covered · \(report.classCount) classes")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(entry.error ?? "Could not read the package.")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Imported packages")
            }

            Section {
                ForEach(RuntimeReport.missingPieces, id: \.self) { piece in
                    Text(piece)
                        .font(.footnote)
                }
            } header: {
                Text("What it still needs")
            }
        }
        .navigationTitle("Android runtime")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Run again") {
                    run()
                }
            }
        }
        .task {
            if selfTest.isEmpty { run() }
        }
    }

    private var passedCount: Int {
        selfTest.filter(\.passed).count
    }

    private func run() {
        selfTest = InterpreterSelfTest.run()

        packages = store.extensionStore.extensions.map { item in
            do {
                let report = try AndroidRuntime.inspect(
                    packageURL: store.extensionStore.packageURL(for: item),
                    sourceClass: item.sourceClasses.first
                )
                return PackageRuntime(item: item, report: report, error: nil)
            } catch {
                return PackageRuntime(item: item, report: nil, error: error.localizedDescription)
            }
        }
    }
}
