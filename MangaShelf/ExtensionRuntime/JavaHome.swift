import AppleArchive
import Foundation
import System

/// The Java runtime's java.home: its class library (about 12,000 files), config and data.
///
/// It ships in the app as one Apple Archive, because on-device signers such as LiveContainer sign
/// every file in an app and fail on that many. It is unpacked into Application Support once per
/// app build; later launches reuse it.
nonisolated enum JavaHome {
    nonisolated enum UnpackError: LocalizedError {
        case missingArchive
        case unreadableArchive

        var errorDescription: String? {
            switch self {
            case .missingArchive:
                return String(localized: "This build's Java runtime archive is missing.")
            case .unreadableArchive:
                return String(localized: "The Java runtime archive couldn't be read.")
            }
        }
    }

    /// Unpacks `archive` under `root` unless this build's copy is already there; returns java.home.
    static func unpack(_ archive: URL, into root: URL) throws -> URL {
        let fileManager = FileManager.default
        guard let size = try? fileManager.attributesOfItem(atPath: archive.path)[.size] as? NSNumber else {
            throw UnpackError.missingArchive
        }
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let javaHome = root.appendingPathComponent("java-home-\(build)-\(size.int64Value)", isDirectory: true)
        let marker = javaHome.appendingPathComponent(".unpacked")
        if fileManager.fileExists(atPath: marker.path) {
            return javaHome
        }

        // Another build's copy, or an unpacking that was interrupted.
        try? fileManager.removeItem(at: root)
        try fileManager.createDirectory(at: javaHome, withIntermediateDirectories: true)
        try extract(archive, to: javaHome)
        try Data().write(to: marker)

        // Rebuilt from the app on demand, so it doesn't belong in backups.
        var excluded = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        return javaHome
    }

    private static func extract(_ archive: URL, to destination: URL) throws {
        guard let file = ArchiveByteStream.fileStream(
            path: FilePath(archive.path),
            mode: .readOnly,
            options: [],
            permissions: FilePermissions(rawValue: 0o644)
        ) else { throw UnpackError.unreadableArchive }
        defer { try? file.close() }

        guard let decompressed = ArchiveByteStream.decompressionStream(readingFrom: file) else {
            throw UnpackError.unreadableArchive
        }
        defer { try? decompressed.close() }

        guard let decoded = ArchiveStream.decodeStream(readingFrom: decompressed) else {
            throw UnpackError.unreadableArchive
        }
        defer { try? decoded.close() }

        guard let extractor = ArchiveStream.extractStream(
            extractingTo: FilePath(destination.path),
            flags: [.ignoreOperationNotPermitted]
        ) else { throw UnpackError.unreadableArchive }
        defer { try? extractor.close() }

        _ = try ArchiveStream.process(readingFrom: decoded, writingTo: extractor)
    }
}
