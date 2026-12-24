//
//  RuntimeView.swift
//  Yomu
//
//  What the in-app Android runtime can do with one imported extension today.
//

import SwiftUI

struct RuntimeView: View {
    let item: InstalledExtension

    @Environment(AppStore.self) private var store

    @State private var report: RuntimeReport?
    @State private var errorMessage: String?

    var body: some View {
        List {
            if let report {
                Section {
                    LabeledContent("DEX", value: report.dexFileName)
                        .paperRow()
                    LabeledContent("Classes", value: "\(report.classCount)")
                        .paperRow()
                    LabeledContent("Methods", value: "\(report.methodCount)")
                        .paperRow()
                    LabeledContent("Code units", value: "\(report.codeUnitCount)")
                        .paperRow()
                    LabeledContent("Strings", value: "\(report.stringCount)")
                        .paperRow()
                    LabeledContent("Types", value: "\(report.typeCount)")
                        .paperRow()
                } header: {
                    listHeader("Parsed from the package")
                } footer: {
                    Text("The bytecode is read out of the extension inside the app. These numbers are its real classes and methods, not an estimate.")
                }

                Section {
                    LabeledContent("Instructions decoded", value: "\(report.instructionsDecoded)")
                        .paperRow()
                    LabeledContent("Opcodes implemented", value: String(format: "%.1f%%", report.implementedShare * 100))
                        .paperRow()
                    if report.methodsWithPayloads > 0 {
                        LabeledContent("Methods with data payloads", value: "\(report.methodsWithPayloads)")
                            .paperRow()
                    }
                } header: {
                    listHeader("Instruction decoder")
                } footer: {
                    Text("Every instruction in the package is decoded, checked against its declared size. The percentage is how much of that code the interpreter’s opcode set covers.")
                }

                if let probe = report.sourceProbe {
                    Section {
                        LabeledContent("Class", value: probe.className)
                            .paperRow()
                        ForEach(probe.values) { value in
                            LabeledContent(value.label, value: value.value)
                                .paperRow()
                        }
                        if let error = probe.error {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(Palette.muted)
                                .paperRow()
                        }
                    } header: {
                        listHeader("Source, run by the interpreter")
                    } footer: {
                        Text("The interpreter created this package’s source class and asked it what it is. These answers are the extension’s own code running on this device — the name, language and base URL come from its methods, not from the manifest.")
                    }
                }

                Section {
                    LabeledContent("Checks passed", value: "\(report.selfTestPassed) of \(report.selfTest.count)")
                        .paperRow()
                    ForEach(report.selfTest) { check in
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
                } header: {
                    listHeader("Interpreter self-test")
                } footer: {
                    Text("The interpreter runs a small program written in Dalvik bytecode inside the app: arithmetic, a loop, a call between methods, strings, fields, an object and an array. These are its answers.")
                }

                Section {
                    Label("Interpreter runs the package’s own code", systemImage: "cpu")
                        .foregroundStyle(Palette.positive)
                        .paperRow()
                    Text("The register machine executes Dalvik bytecode on its own register file and heap, and it created the source class above and called its methods. Library calls — RxJava, OkHttp, jsoup, the Kotlin stdlib and the Android surface — are answered by stand-ins, and each source, chapter and page request goes through them.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                        .paperRow()
                } header: {
                    listHeader("Status")
                }

                Section {
                    ForEach(RuntimeReport.missingPieces, id: \.self) { piece in
                        Text(piece)
                            .font(.footnote)
                            .paperRow()
                    }
                } header: {
                    listHeader("What the runtime still needs")
                }

                Section {
                    ForEach(report.classes) { summary in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.name)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Text("\(summary.methodCount) methods · \(summary.codeUnits) code units")
                                .font(.caption2)
                                .foregroundStyle(Palette.muted)
                        }
                        .paperRow()
                    }
                } header: {
                    listHeader("Classes")
                }
            } else if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                        .paperRow()
                }
            } else {
                Section {
                    ProgressView()
                        .tint(Palette.accent)
                        .paperRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
        .tint(Palette.accent)
        .navigationTitle("Extension runtime")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard report == nil else { return }
            let url = store.extensionStore.packageURL(for: item)
            let sourceClass = item.sourceClasses.first
            do {
                report = try await Task.detached(priority: .userInitiated) {
                    try AndroidRuntime.inspect(packageURL: url, sourceClass: sourceClass)
                }.value
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func listHeader(_ title: String) -> some View {
        Text(title)
            .font(TypeScale.eyebrow)
            .tracking(1.2)
            .foregroundStyle(Palette.muted)
            .textCase(nil)
    }
}
