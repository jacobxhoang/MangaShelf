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
                    LabeledContent("Classes", value: "\(report.classCount)")
                    LabeledContent("Methods", value: "\(report.methodCount)")
                    LabeledContent("Code units", value: "\(report.codeUnitCount)")
                    LabeledContent("Strings", value: "\(report.stringCount)")
                    LabeledContent("Types", value: "\(report.typeCount)")
                } header: {
                    Text("Parsed from the package")
                } footer: {
                    Text("The bytecode is read out of the extension inside the app. These numbers are its real classes and methods, not an estimate.")
                }

                Section {
                    LabeledContent("Instructions decoded", value: "\(report.instructionsDecoded)")
                    LabeledContent(
                        "Opcodes implemented",
                        value: report.implementedShare.formatted(.percent.precision(.fractionLength(1)))
                    )
                    if report.methodsWithPayloads > 0 {
                        LabeledContent("Methods with data payloads", value: "\(report.methodsWithPayloads)")
                    }
                } header: {
                    Text("Instruction decoder")
                } footer: {
                    Text("Every instruction in the package is decoded, checked against its declared size. The percentage is how much of that code the interpreter’s opcode set covers.")
                }

                if let probe = report.sourceProbe {
                    Section {
                        LabeledContent("Class", value: probe.className)
                        ForEach(probe.values) { value in
                            LabeledContent(value.label, value: value.value)
                        }
                        if let error = probe.error {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    } header: {
                        Text("Source, run by the interpreter")
                    } footer: {
                        Text("The interpreter created this package’s source class and asked it what it is. These answers are the extension’s own code running on this device — the name, language and base URL come from its methods, not from the manifest.")
                    }
                }

                Section {
                    LabeledContent("Checks passed", value: "\(report.selfTestPassed) of \(report.selfTest.count)")
                    ForEach(report.selfTest) { check in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(check.passed ? Color.primary : Color.red)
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
                    Text("Interpreter self-test")
                } footer: {
                    Text("The interpreter runs a small program written in Dalvik bytecode inside the app: arithmetic, a loop, a call between methods, strings, fields, an object and an array. These are its answers.")
                }

                Section {
                    Label("Interpreter runs the package’s own code", systemImage: "cpu")
                        .foregroundStyle(.primary)
                    Text("The register machine executes Dalvik bytecode on its own register file and heap, and it created the source class above and called its methods. Library calls — RxJava, OkHttp, jsoup, the Kotlin stdlib and the Android surface — are answered by stand-ins, and each source, chapter and page request goes through them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Status")
                }

                Section {
                    ForEach(RuntimeReport.missingPieces, id: \.self) { piece in
                        Text(piece)
                            .font(.footnote)
                    }
                } header: {
                    Text("What the runtime still needs")
                }

                Section {
                    ForEach(report.classes) { summary in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(summary.name)
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Text("\(summary.methodCount) methods · \(summary.codeUnits) code units")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Classes")
                }
            } else if let errorMessage {
                Section {
                    Text(errorMessage)
                        .font(.footnote)
                }
            } else {
                Section {
                    ProgressView()
                }
            }
        }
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
                errorMessage = UserFacingError.message(
                    for: error,
                    fallback: "The self-test could not finish. Try again."
                )
            }
        }
    }
}
