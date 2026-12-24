//
//  ExtensionStore.swift
//  Yomu
//
//  Imported extension packages, kept in the app's container next to their
//  parsed metadata.
//

import Foundation
import Observation
import UIKit
import WebKit

/// The browser user agent the app's web views and bot checks wear.
let yomuBrowserUserAgent =
    "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

struct InstalledExtension: Identifiable, Hashable, Codable, Sendable {
    var id: String { packageName }

    let packageName: String
    let displayName: String
    let versionName: String
    let versionCode: Int
    let extensionLib: String?
    let sourceClasses: [String]
    let hasDex: Bool
    let isSigned: Bool
    let fileName: String
    let importedAt: Date

    var fileNameOnDisk: String { fileName }
}

@Observable
final class ExtensionStore {
    /// The one the app's web views and the extension runtime share: the cookies a
    /// Cloudflare check sets live here, apart from the list of imported packages.
    static let shared: ExtensionStore = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return ExtensionStore(
            root: base.appendingPathComponent("Tachidoku", isDirectory: true)
                .appendingPathComponent("Extensions", isDirectory: true)
        )
    }()

    let userAgent = yomuBrowserUserAgent

    private(set) var extensions: [InstalledExtension] = []
    private(set) var lastError: String?
    /// Bumped whenever the installed list changes, so the app store rebuilds its source lookup
    /// only when there is something new to put in it.
    private(set) var revision = 0

    private let root: URL
    private let metadataURL: URL
    private var didLoad = false

    /// What the lists show of an installed package, read once and kept for
    /// the redraws: a long list asks for the same row again as it scrolls.
    private let iconCache = NSCache<NSString, UIImage>()
    private var sizeCache: [String: String] = [:]

    init(root: URL) {
        self.root = root
        metadataURL = root.appendingPathComponent("extensions.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Reads the imported packages off the main thread: the first screen does not wait for
    /// the disk, and the list fills in when the file is read.
    @MainActor
    func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true

        let metadataURL = self.metadataURL
        let root = self.root
        let loaded = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: metadataURL),
                  let payload = try? JSONDecoder().decode(Payload.self, from: data)
            else { return [InstalledExtension]() }

            // Drop entries whose file went away.
            return payload.extensions.filter {
                FileManager.default.fileExists(atPath: root.appendingPathComponent($0.fileName).path)
            }
        }.value

        // An extension installed while the list was being read stays in the list.
        let known = Set(extensions.map(\.packageName))
        extensions = loaded.filter { !known.contains($0.packageName) } + extensions
        extensions.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        revision += 1
    }

    /// The package file for an extension, for reading its icon or size.
    func packageURL(for `extension`: InstalledExtension) -> URL {
        root.appendingPathComponent(`extension`.fileName)
    }

    func iconData(for `extension`: InstalledExtension) -> Data? {
        try? Data(contentsOf: iconURL(for: `extension`))
    }

    /// The installed package's icon, decoded once and kept in memory: reading
    /// the PNG and decoding it again for every redraw made the list stutter.
    func iconImage(for `extension`: InstalledExtension) -> UIImage? {
        let key = `extension`.packageName as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        guard let data = iconData(for: `extension`), let image = UIImage(data: data) else { return nil }
        iconCache.setObject(image, forKey: key)
        return image
    }

    /// The icon read and decoded on a thread of its own, so a list of imported packages never
    /// reads PNGs on the main thread while it scrolls.
    func iconImageAsync(for `extension`: InstalledExtension) async -> UIImage? {
        let key = `extension`.packageName as NSString
        if let cached = iconCache.object(forKey: key) { return cached }
        let url = iconURL(for: `extension`)
        let loaded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            let image = UIImage(data: data)
            return image?.preparingForDisplay() ?? image
        }.value
        if let loaded {
            iconCache.setObject(loaded, forKey: key)
        }
        return loaded
    }

    private func iconURL(for `extension`: InstalledExtension) -> URL {
        root.appendingPathComponent(`extension`.fileName).appendingPathExtension("png")
    }

    func sizeDescription(for `extension`: InstalledExtension) -> String {
        if let cached = sizeCache[`extension`.packageName] { return cached }
        let url = packageURL(for: `extension`)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let description = ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        sizeCache[`extension`.packageName] = description
        return description
    }

    /// Installs a package picked from the Files app. The file is read and parsed off the
    /// main thread, so a large package does not freeze the list it was picked from.
    @MainActor
    func install(fileURL: URL) async throws -> InstalledExtension {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }

        let fileExtension = fileURL.pathExtension.isEmpty ? "apk" : fileURL.pathExtension.lowercased()
        let data = try await Task.detached(priority: .userInitiated) {
            try Data(contentsOf: fileURL)
        }.value
        return try await install(data: data, fileExtension: fileExtension)
    }

    /// Installs a package already in memory — a download, or a file picked earlier. The
    /// manifest, the ZIP directory and the icon are read and written on a thread of
    /// their own; only the list itself changes here, on the main thread.
    @MainActor
    func install(data: Data, fileExtension: String = "apk") async throws -> InstalledExtension {
        let root = self.root
        let fileExtension = fileExtension.isEmpty ? "apk" : fileExtension
        let installed = try await Task.detached(priority: .userInitiated) {
            try Self.write(data: data, fileExtension: fileExtension, root: root)
        }.value

        extensions.removeAll { $0.packageName == installed.packageName }
        extensions.insert(installed, at: 0)
        extensions.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        lastError = nil
        iconCache.removeObject(forKey: installed.packageName as NSString)
        sizeCache[installed.packageName] = nil
        revision += 1

        save()

        return installed
    }

    /// Reads a package and writes it, and its icon, beside the app's other extensions.
    /// Runs away from the main thread: it touches only the files, not the store's state.
    private static func write(data: Data, fileExtension: String, root: URL) throws -> InstalledExtension {
        let info = try ExtensionPackage.read(data: data)

        let fileName = "\(info.packageName).\(fileExtension)"
        let target = root.appendingPathComponent(fileName)
        try? FileManager.default.removeItem(at: target)
        try data.write(to: target, options: .atomic)

        // The icon is written out once, so listing does not re-read a whole package.
        let iconTarget = target.appendingPathExtension("png")
        if let icon = info.iconPNG {
            try? icon.write(to: iconTarget, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: iconTarget)
        }

        return InstalledExtension(
            packageName: info.packageName,
            displayName: info.displayName,
            versionName: info.versionName,
            versionCode: info.versionCode,
            extensionLib: info.extensionLib,
            sourceClasses: info.sourceClasses,
            hasDex: info.hasDex,
            isSigned: info.isSigned,
            fileName: fileName,
            importedAt: Date()
        )
    }

    func remove(_ `extension`: InstalledExtension) {
        try? FileManager.default.removeItem(at: packageURL(for: `extension`))
        try? FileManager.default.removeItem(at: iconURL(for: `extension`))
        extensions.removeAll { $0.packageName == `extension`.packageName }
        iconCache.removeObject(forKey: `extension`.packageName as NSString)
        sizeCache[`extension`.packageName] = nil
        revision += 1
        save()
    }

    func removeAll() {
        for item in extensions {
            try? FileManager.default.removeItem(at: packageURL(for: item))
            try? FileManager.default.removeItem(at: iconURL(for: item))
        }
        extensions.removeAll()
        iconCache.removeAllObjects()
        sizeCache.removeAll()
        revision += 1
        save()
    }

    // MARK: - Cookies

    /// The cookies the app's web views hold for a URL.
    func webViewCookies(for url: URL) async -> [HTTPCookie] {
        let all: [HTTPCookie] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        guard let host = url.host?.lowercased() else { return [] }
        let path = url.path.isEmpty ? "/" : url.path
        return all.filter { cookie in
            let domain = cookie.domain.lowercased()
            let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            let hostMatches = bare.isEmpty || host == bare || host.hasSuffix("." + bare)
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            let pathMatches = cookiePath == "/" || path.hasPrefix(cookiePath)
            return hostMatches && pathMatches
        }
    }

    /// The cookies the app's own requests hold for a URL.
    func hostCookies(for url: URL) async -> [HTTPCookie] {
        HTTPCookieStorage.shared.cookies(for: url) ?? []
    }

    /// Hands the cookies a web view got to the app's own requests and to the Yomu host's
    /// extensions, which need a site's clearance (Cloudflare's) for their own requests.
    func passCookiesToHost(_ cookies: [HTTPCookie], for url: URL) async throws {
        if ExtensionRuntime.shared.isBundled {
            let payload = cookies.map(Self.json(for:))
            let data = try JSONSerialization.data(withJSONObject: payload)
            let list = String(bytes: data, encoding: .utf8) ?? "[]"
            let _: Int = try await ExtensionRuntime.shared.call(
                "setCookies",
                ["url": url.absoluteString, "cookies": list]
            )
        }
        for cookie in cookies {
            HTTPCookieStorage.shared.setCookie(cookie)
        }
    }

    /// Takes a site's old clearance away, so a web view's check gets a new one.
    func removeClearance(for url: URL) async {
        for cookie in await webViewCookies(for: url) where cookie.isSiteClearance {
            await withCheckedContinuation { continuation in
                WKWebsiteDataStore.default().httpCookieStore.delete(cookie) { continuation.resume() }
            }
        }
    }

    /// A cookie as the extension host's web view takes it.
    static func json(for cookie: HTTPCookie) -> [String: Any] {
        var json: [String: Any] = [
            "name": cookie.name,
            "value": cookie.value,
            "domain": cookie.domain,
            "path": cookie.path.isEmpty ? "/" : cookie.path,
            "secure": cookie.isSecure,
            "httpOnly": cookie.isHTTPOnly,
        ]
        if let expires = cookie.expiresDate {
            json["expiresAt"] = Int64(expires.timeIntervalSince1970 * 1000)
        }
        return json
    }

    // MARK: - Persistence

    private struct Payload: Codable {
        var extensions: [InstalledExtension]
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(Payload(extensions: extensions)) else { return }
        try? data.write(to: metadataURL, options: .atomic)
    }
}
