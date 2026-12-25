//
//  ExtensionPackage.swift
//  Yomu
//
//  Reads a Mihon/Tachiyomi extension package — an APK or a repackaged JAR — and
//  reports what it declares, the way Mihon's own loader does before it reaches
//  for a class loader.
//

import Foundation

struct ExtensionPackageInfo {
    let packageName: String
    let versionName: String
    let versionCode: Int
    let displayName: String
    let extensionLib: String?
    /// Source classes named in the manifest, e.g. `eu.kanade.tachiyomi.extension.en.mangadex.MangaDex`.
    let sourceClasses: [String]
    let hasDex: Bool
    let isSigned: Bool
    let iconPNG: Data?

    /// What stops this package from running today.
    var blockers: [String] {
        var reasons: [String] = []
        if !hasDex {
            reasons.append("The package contains no classes.dex.")
        }
        reasons.append("The interpreter executes the extension's bytecode through stand-ins for RxJava, OkHttp, jsoup, the Kotlin stdlib and the Android surface; a call outside them is reported by name.")
        return reasons
    }

    var isRunnable: Bool { false }
}

enum ExtensionPackageError: LocalizedError {
    case notAnExtension
    case missingManifest
    case missingName

    var errorDescription: String? {
        switch self {
        case .notAnExtension:
            return "This file doesn’t declare a Tachiyomi/Mihon extension."
        case .missingManifest:
            return "The package has no AndroidManifest.xml."
        case .missingName:
            return "The package doesn’t say what it is called."
        }
    }
}

enum ExtensionPackage {
    static func read(data: Data) throws -> ExtensionPackageInfo {
        let archive = try ZipArchive(data: data)

        let manifestData: Data
        if archive.contains("AndroidManifest.xml") {
            manifestData = try archive.data(forName: "AndroidManifest.xml")
        } else {
            throw ExtensionPackageError.missingManifest
        }

        let manifest: BinaryXMLNode
        do {
            manifest = try BinaryXML.parse(manifestData)
        } catch {
            throw ExtensionPackageError.notAnExtension
        }

        guard manifest.name == "manifest" else {
            throw ExtensionPackageError.notAnExtension
        }

        let packageName = manifest.attribute(named: "package") ?? ""
        guard !packageName.isEmpty else {
            throw ExtensionPackageError.missingName
        }

        let versionName = manifest.value(named: "versionName", resourceID: BinaryXML.androidVersionName) ?? ""
        let versionCode = Int(manifest.value(named: "versionCode", resourceID: BinaryXML.androidVersionCode) ?? "") ?? 0

        let application = manifest.firstChild(named: "application")

        // An extension declares the tachiyomi.extension feature and a class name.
        let features = manifest.children(named: "uses-feature")
            .compactMap { $0.value(named: "name", resourceID: BinaryXML.androidName) }
        let isExtension = features.contains { $0 == "tachiyomi.extension" || $0 == "tachiyomi.animeextension" }
            || packageName.hasPrefix("eu.kanade.tachiyomi.extension")
            || packageName.hasPrefix("eu.kanade.tachiyomi.animeextension")
            || application?.firstChild(named: "meta-data") != nil

        guard isExtension else {
            throw ExtensionPackageError.notAnExtension
        }

        var displayName = packageName
        var extensionLib: String?
        var sourceClasses: [String] = []

        let metaData = application?.children(named: "meta-data") ?? []
        for item in metaData {
            let key = item.value(named: "name", resourceID: BinaryXML.androidName) ?? ""
            let value = item.value(named: "value", resourceID: BinaryXML.androidValue) ?? ""

            switch key {
            case "tachiyomix.name", "tachiyomi.extension.name", "tachiyomi.animeextension.name":
                if !value.isEmpty { displayName = value }
            case "tachiyomix.extensionLib":
                extensionLib = value
            case "tachiyomix.class", "tachiyomi.extension.class", "tachiyomi.animeextension.class":
                sourceClasses = value
                    .split(separator: ";")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                    .map { entry in
                        entry.hasPrefix(".") ? packageName + entry : entry
                    }
            default:
                break
            }
        }

        if displayName == packageName, let label = application?.value(named: "label", resourceID: BinaryXML.androidLabel),
           !label.isEmpty, !label.hasPrefix("@") {
            displayName = label
        }

        return ExtensionPackageInfo(
            packageName: packageName,
            versionName: versionName,
            versionCode: versionCode,
            displayName: displayName,
            extensionLib: extensionLib,
            sourceClasses: sourceClasses,
            hasDex: archive.contains("classes.dex"),
            isSigned: archive.names.contains { $0.uppercased().hasPrefix("META-INF/") && $0.uppercased().hasSuffix(".RSA") },
            iconPNG: readIcon(from: archive)
        )
    }

    /// The largest launcher icon in the package, if there is one. Extension
    /// packages shorten resource file names, so the icon is usually just
    /// `res/<short name>.png` next to a few other images.
    private static func readIcon(from archive: ZipArchive) -> Data? {
        let icons = archive.names.filter {
            $0.lowercased().contains("ic_launcher") || $0.lowercased().contains("launcher")
        }
        let images = archive.names.filter { $0.hasPrefix("res/") && $0.lowercased().hasSuffix(".png") }

        // Prefer a real launcher icon; otherwise the largest of the package's images.
        let candidates = (icons.isEmpty ? images : icons).sorted {
            $0.localizedStandardCompare($1) == .orderedDescending
        }

        var best: Data?
        for name in candidates {
            if let data = try? archive.data(forName: name), !data.isEmpty {
                if icons.isEmpty == false { return data }
                if best == nil || data.count > (best?.count ?? 0) { best = data }
            }
        }

        return best
    }
}
