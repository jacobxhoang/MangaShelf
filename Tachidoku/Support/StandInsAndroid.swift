//
//  StandInsAndroid.swift
//  Yomu
//
//  The Android surface an extension reaches outside its own code: Context and
//  its resources and preferences, android.net.Uri parsing and building,
//  Settings, Intents, and the Build constants extensions check before using a
//  newer API.
//

import Foundation

final class NativeAndroidUri {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var components: URLComponents? {
        URLComponents(string: text)
    }

    var scheme: String? {
        if let scheme = components?.scheme { return scheme }
        guard let colon = text.firstIndex(of: ":") else { return nil }
        return String(text[..<colon])
    }

    var path: String {
        if let path = components?.path { return path }
        guard let colon = text.firstIndex(of: ":") else { return "" }
        let rest = text[text.index(after: colon)...]
        let beforeQuery = rest.split(separator: "?", maxSplits: 1).first ?? ""
        let beforeFragment = beforeQuery.split(separator: "#", maxSplits: 1).first ?? ""
        return beforeFragment.hasPrefix("//") ? "" : String(beforeFragment)
    }

    var query: String? {
        components?.query ?? queryPart
    }

    var fragment: String? {
        components?.fragment ?? fragmentPart
    }

    var queryItems: [(name: String, value: String?)] {
        if let items = components?.queryItems {
            return items.map { ($0.name, $0.value) }
        }
        guard let query = queryPart else { return [] }
        return query.split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            let name = parts.first?.removingPercentEncoding ?? parts.first ?? ""
            let value = parts.count > 1 ? (parts[1].removingPercentEncoding ?? parts[1]) : nil
            return (name, value)
        }
    }

    private var queryPart: String? {
        guard let question = text.firstIndex(of: "?") else { return nil }
        let rest = text[text.index(after: question)...]
        return String(rest.split(separator: "#", maxSplits: 1).first ?? "")
    }

    private var fragmentPart: String? {
        guard let hash = text.firstIndex(of: "#") else { return nil }
        return String(text[text.index(after: hash)...])
    }

    var pathSegments: [String] {
        path.split(separator: "/").map(String.init)
    }

    var lastPathSegment: String? {
        pathSegments.last
    }
}

final class NativeAndroidUriBuilder {
    var scheme: String?
    var authority: String?
    var path = ""
    var query: String?
    var fragment: String?

    init(_ base: String) {
        let uri = NativeAndroidUri(base)
        scheme = uri.scheme
        if let components = uri.components {
            if let host = components.host {
                authority = components.port.map { "\(host):\($0)" } ?? host
            }
            path = components.path
            query = components.query
            fragment = components.fragment
        } else {
            path = uri.path
            query = uri.query
            fragment = uri.fragment
        }
    }

    var text: String {
        var output = ""
        if let scheme { output += "\(scheme):" }
        if let authority { output += "//\(authority)" }
        output += path
        if let query, !query.isEmpty { output += "?\(query)" }
        if let fragment, !fragment.isEmpty { output += "#\(fragment)" }
        return output
    }
}

final class NativeAndroidIntent {
    var action: String?
    var data: String?
    var extras: [String: UInt32] = [:]
    var flags: Int32 = 0
}

extension VirtualMachine {
    func installAndroidSurfaceStandIns() {
        // Constants extensions read before choosing an API.
        Self.librarySupertypes["android.app.Application"] = ["android.content.Context", "android.content.ContextWrapper"]
        Self.librarySupertypes["android.content.ContextWrapper"] = ["android.content.Context"]
        Self.librarySupertypes["android.content.MutableContextWrapper"] = ["android.content.ContextWrapper"]
        libraryStaticFields["android.os.Build$VERSION.SDK_INT"] = 34
        libraryStaticFields["android.os.Build$VERSION.RELEASE"] = UInt64(stringHandle("14"))
        libraryStaticFields["android.os.Build$VERSION.CODENAME"] = UInt64(stringHandle("REL"))
        libraryStaticFields["android.os.Build.MODEL"] = UInt64(stringHandle("Pixel"))
        libraryStaticFields["android.os.Build.MANUFACTURER"] = UInt64(stringHandle("Google"))
        libraryStaticFields["android.os.Build.DEVICE"] = UInt64(stringHandle("yomu"))
        libraryStaticFields["android.provider.Settings$Secure.ANDROID_ID"] = UInt64(stringHandle("yomuandroidid"))

        installContextStandIns()
        installUriStandIns()
        installSettingsStandIns()
        installIntentStandIns()
    }

    // MARK: - Context and resources

    private func installContextStandIns() {
        let context = "android.content.Context"
        register("\(context).getPackageName()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(Bundle.main.bundleIdentifier ?? "app.yomu"))
        }
        register("\(context).getApplicationContext()Landroid/content/Context;") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("\(context).getResources()Landroid/content/res/Resources;") { vm, _ in
            .object(vm.runtimeInstance("android.content.res.Resources"))
        }
        register("\(context).getString(I)Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(""))
        }
        register("\(context).getString(I[Ljava/lang/Object;)Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(""))
        }
        register("\(context).getSystemService(Ljava/lang/String;)Ljava/lang/Object;") { vm, _ in
            .object(vm.runtimeInstance("android.content.Context"))
        }
        register("\(context).getContentResolver()Landroid/content/ContentResolver;") { vm, _ in
            .object(vm.runtimeInstance("android.content.ContentResolver"))
        }
        register("\(context).getFilesDir()Ljava/io/File;") { vm, _ in
            let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("YomuFiles")
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            return .object(vm.allocateForeign("java.io.File", NativeFile(path)))
        }
        register("\(context).getCacheDir()Ljava/io/File;") { vm, _ in
            let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("YomuCache")
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            return .object(vm.allocateForeign("java.io.File", NativeFile(path)))
        }
        register("\(context).getExternalFilesDir(Ljava/lang/String;)Ljava/io/File;") { vm, args in
            var path = (NSTemporaryDirectory() as NSString).appendingPathComponent("YomuExternal")
            let type = vm.text(args, 1)
            if !type.isEmpty { path = (path as NSString).appendingPathComponent(type) }
            try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
            return .object(vm.allocateForeign("java.io.File", NativeFile(path)))
        }
        register("\(context).startActivity(Landroid/content/Intent;)V") { _, _ in .void }
        register("\(context).startActivity(Landroid/content/Intent;Landroid/os/Bundle;)V") { _, _ in .void }
        register("\(context).getPackageManager()Landroid/content/pm/PackageManager;") { vm, _ in
            .object(vm.runtimeInstance("android.content.pm.PackageManager"))
        }
        register("\(context).getMainLooper()Landroid/os/Looper;") { vm, _ in
            .object(vm.runtimeInstance("android.os.Looper"))
        }

        let resources = "android.content.res.Resources"
        register("\(resources).getIdentifier(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)I") { _, _ in
            .int(0)
        }
        register("\(resources).getString(I)Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(""))
        }
        register("\(resources).getString(I[Ljava/lang/Object;)Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle(""))
        }
        register("\(resources).getStringArray(I)[Ljava/lang/String;") { vm, _ in
            .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/String;", words: []))))
        }
        register("\(resources).getColor(I)I") { _, _ in .int(-16777216) }
        register("\(resources).getColor(ILandroid/content/res/Theme;)I") { _, _ in .int(-16777216) }
        register("\(resources).getDimensionPixelSize(I)I") { _, _ in .int(0) }
        register("\(resources).getDimensionPixelOffset(I)I") { _, _ in .int(0) }
        register("\(resources).getDimension(I)F") { _, _ in .float(0) }
        register("\(resources).getConfiguration()Landroid/content/res/Configuration;") { vm, _ in
            .object(vm.runtimeInstance("android.content.res.Configuration"))
        }
        register("\(resources).getAssets()Landroid/content/res/AssetManager;") { vm, _ in
            .object(vm.runtimeInstance("android.content.res.AssetManager"))
        }
        register("android.content.res.Configuration.getLocales()Landroid/os/LocaleList;") { vm, _ in
            .object(vm.runtimeInstance("android.os.LocaleList"))
        }
    }

    // MARK: - android.net.Uri

    private func installUriStandIns() {
        let uri = "android.net.Uri"
        let uriD = "Landroid/net/Uri;"
        let builder = "android.net.Uri$Builder"
        let builderD = "Landroid/net/Uri$Builder;"

        register("\(uri).parse(Ljava/lang/String;)\(uriD)") { vm, args in
            let text = vm.text(args, 0)
            if text.isEmpty { return .object(0) }
            return .object(vm.allocateForeign(uri, NativeAndroidUri(text)))
        }
        register("\(uri).fromParts(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)\(uriD)") { vm, args in
            let scheme = vm.text(args, 0)
            let ssp = vm.text(args, 1)
            let fragment = vm.string(at: vm.handle(args, 2))
            var text = "\(scheme):\(ssp)"
            if let fragment, !fragment.isEmpty { text += "#\(fragment)" }
            return .object(vm.allocateForeign(uri, NativeAndroidUri(text)))
        }
        register("\(uri).encode(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            var allowed = CharacterSet.urlQueryAllowed
            allowed.remove(charactersIn: "&=+?#")
            let text = vm.text(args, 0)
            return .object(vm.stringHandle(text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text))
        }
        register("\(uri).decode(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            let text = vm.text(args, 0)
            return .object(vm.stringHandle(text.removingPercentEncoding ?? text))
        }
        register("\(uri).withAppendedPath(\(uriD)Ljava/lang/String;)\(uriD)") { vm, args in
            let base = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.text ?? ""
            let appended = vm.text(args, 1)
            let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
            return .object(vm.allocateForeign(uri, NativeAndroidUri("\(trimmed)/\(appended)")))
        }
        register("\(uri).buildUpon()\(builderD)") { vm, args in
            let base = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.text ?? ""
            return .object(vm.allocateForeign(builder, NativeAndroidUriBuilder(base)))
        }
        register("\(uri).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.text ?? ""))
        }
        register("\(uri).getScheme()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.scheme else {
                return .object(0)
            }
            return .object(vm.stringHandle(value))
        }
        register("\(uri).getHost()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.components?.host else {
                return .object(0)
            }
            return .object(vm.stringHandle(value))
        }
        register("\(uri).getAuthority()Ljava/lang/String;") { vm, args in
            guard let components = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.components,
                  let host = components.host
            else { return .object(0) }
            if let port = components.port { return .object(vm.stringHandle("\(host):\(port)")) }
            return .object(vm.stringHandle(host))
        }
        register("\(uri).getPort()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.components?.port ?? -1))
        }
        register("\(uri).getPath()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.path ?? ""))
        }
        register("\(uri).getEncodedPath()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.path ?? ""))
        }
        register("\(uri).getPathSegments()Ljava/util/List;") { vm, args in
            let segments = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.pathSegments ?? []
            return .object(vm.listHandle(segments.map { vm.stringHandle($0) }))
        }
        register("\(uri).getLastPathSegment()Ljava/lang/String;") { vm, args in
            guard let segment = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.lastPathSegment else {
                return .object(0)
            }
            return .object(vm.stringHandle(segment))
        }
        register("\(uri).getQuery()Ljava/lang/String;") { vm, args in
            guard let query = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.query else {
                return .object(0)
            }
            return .object(vm.stringHandle(query))
        }
        register("\(uri).getEncodedQuery()Ljava/lang/String;") { vm, args in
            guard let query = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.query else {
                return .object(0)
            }
            return .object(vm.stringHandle(query))
        }
        register("\(uri).getFragment()Ljava/lang/String;") { vm, args in
            guard let fragment = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.fragment else {
                return .object(0)
            }
            return .object(vm.stringHandle(fragment))
        }
        register("\(uri).isHierarchical()Z") { _, _ in .int(1) }
        register("\(uri).getQueryParameter(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let items = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.queryItems else {
                return .object(0)
            }
            let wanted = vm.text(args, 1)
            guard let match = items.first(where: { $0.name == wanted }) else { return .object(0) }
            guard let value = match.value else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("\(uri).getQueryParameterNames()Ljava/util/Set;") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.queryItems ?? []
            var seen = Set<String>()
            var names: [UInt32] = []
            for item in items where seen.insert(item.name).inserted {
                names.append(vm.stringHandle(item.name))
            }
            return .object(vm.listHandle(names, className: "java.util.LinkedHashSet"))
        }
        register("\(uri).getQueryParameters(Ljava/lang/String;)Ljava/util/List;") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUri.self)?.queryItems ?? []
            let wanted = vm.text(args, 1)
            let values = items.filter { $0.name == wanted }.compactMap(\.value).map { vm.stringHandle($0) }
            return .object(vm.listHandle(values))
        }

        // Uri.Builder
        register("\(builder).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Uri.Builder.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeAndroidUriBuilder("")
            return .void
        }
        register("\(builder).scheme(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, scheme: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).authority(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, authority: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).encodedAuthority(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, authority: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).path(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, path: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).encodedPath(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, path: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).appendPath(Ljava/lang/String;)\(builderD)") { vm, args in
            guard let builderState = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUriBuilder.self) else {
                return .object(vm.handle(args, 0))
            }
            let segment = vm.text(args, 1)
            let current = builderState.path
            builderState.path = current.isEmpty ? "/\(segment)" : "\(current.hasSuffix("/") ? String(current.dropLast()) : current)/\(segment)"
            return .object(vm.handle(args, 0))
        }
        register("\(builder).appendEncodedPath(Ljava/lang/String;)\(builderD)") { vm, args in
            guard let builderState = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUriBuilder.self) else {
                return .object(vm.handle(args, 0))
            }
            let segment = vm.text(args, 1)
            let current = builderState.path
            builderState.path = current.isEmpty ? "/\(segment)" : "\(current.hasSuffix("/") ? String(current.dropLast()) : current)/\(segment)"
            return .object(vm.handle(args, 0))
        }
        register("\(builder).query(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, query: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).encodedQuery(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, query: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).appendQueryParameter(Ljava/lang/String;Ljava/lang/String;)\(builderD)") { vm, args in
            guard let builderState = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUriBuilder.self) else {
                return .object(vm.handle(args, 0))
            }
            let name = vm.text(args, 1)
            let value = vm.text(args, 2)
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            let encodedName = name.addingPercentEncoding(withAllowedCharacters: allowed) ?? name
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            let pair = "\(encodedName)=\(encodedValue)"
            let existing = builderState.query ?? ""
            builderState.query = existing.isEmpty ? pair : "\(existing)&\(pair)"
            return .object(vm.handle(args, 0))
        }
        register("\(builder).fragment(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, fragment: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).encodedFragment(Ljava/lang/String;)\(builderD)") { vm, args in
            vm.updateUriBuilder(args, fragment: vm.text(args, 1))
            return .object(vm.handle(args, 0))
        }
        register("\(builder).clearQuery()\(builderD)") { vm, args in
            vm.updateUriBuilder(args, query: "")
            return .object(vm.handle(args, 0))
        }
        register("\(builder).build()\(uriD)") { vm, args in
            let text = vm.payload(at: vm.handle(args, 0), as: NativeAndroidUriBuilder.self)?.text ?? ""
            return .object(vm.allocateForeign(uri, NativeAndroidUri(text)))
        }
        register("\(builder).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeAndroidUriBuilder.self)?.text ?? ""))
        }
    }

    private func updateUriBuilder(
        _ args: [UInt32],
        scheme: String? = nil,
        authority: String? = nil,
        path: String? = nil,
        query: String? = nil,
        fragment: String? = nil
    ) {
        guard let builder = payload(at: handle(args, 0), as: NativeAndroidUriBuilder.self) else { return }
        if let scheme { builder.scheme = scheme }
        if let authority { builder.authority = authority }
        if let path { builder.path = path }
        if let query { builder.query = query }
        if let fragment { builder.fragment = fragment }
    }

    // MARK: - Settings

    private func installSettingsStandIns() {
        for owner in [
            "android.provider.Settings$Secure",
            "android.provider.Settings$System",
            "android.provider.Settings$Global",
        ] {
            register("\(owner).getString(Landroid/content/ContentResolver;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let key = vm.text(args, 2)
                if key == "android_id" { return .object(vm.stringHandle("yomuandroidid")) }
                return .object(vm.stringHandle(""))
            }
            register("\(owner).getInt(Landroid/content/ContentResolver;Ljava/lang/String;I)I") { vm, args in
                .int(vm.int(args, 3))
            }
            register("\(owner).getLong(Landroid/content/ContentResolver;Ljava/lang/String;J)J") { vm, args in
                .long(vm.long(args, 3))
            }
            register("\(owner).getFloat(Landroid/content/ContentResolver;Ljava/lang/String;F)F") { vm, args in
                .float(vm.float(args, 3))
            }
        }
    }

    // MARK: - Intent

    private func installIntentStandIns() {
        let intent = "android.content.Intent"
        let intentD = "Landroid/content/Intent;"
        let uriD = "Landroid/net/Uri;"

        register("\(intent).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Intent.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeAndroidIntent()
            return .void
        }
        register("\(intent).<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Intent.<init>") }
            let payload = NativeAndroidIntent()
            payload.action = vm.text(args, 1)
            vm.foreign[vm.handle(args, 0)] = payload
            return .void
        }
        register("\(intent).<init>(Ljava/lang/String;\(uriD))V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Intent.<init>") }
            let payload = NativeAndroidIntent()
            payload.action = vm.text(args, 1)
            payload.data = vm.payload(at: vm.handle(args, 2), as: NativeAndroidUri.self)?.text
            vm.foreign[vm.handle(args, 0)] = payload
            return .void
        }
        register("\(intent).<init>(Landroid/content/Context;Ljava/lang/Class;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Intent.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeAndroidIntent()
            return .void
        }
        register("\(intent).parseUri(Ljava/lang/String;I)\(intentD)") { vm, args in
            let payload = NativeAndroidIntent()
            payload.data = vm.text(args, 0)
            return .object(vm.allocateForeign(intent, payload))
        }
        register("\(intent).getData()\(uriD)") { vm, args in
            guard let text = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.data else {
                return .object(0)
            }
            return .object(vm.allocateForeign("android.net.Uri", NativeAndroidUri(text)))
        }
        register("\(intent).getDataString()Ljava/lang/String;") { vm, args in
            guard let text = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.data else {
                return .object(0)
            }
            return .object(vm.stringHandle(text))
        }
        register("\(intent).setData(\(uriD))\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.data = vm.payload(at: vm.handle(args, 1), as: NativeAndroidUri.self)?.text
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).setAction(Ljava/lang/String;)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.action = vm.text(args, 1)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).getAction()Ljava/lang/String;") { vm, args in
            guard let action = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.action else {
                return .object(0)
            }
            return .object(vm.stringHandle(action))
        }
        register("\(intent).addFlags(I)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.flags |= vm.int(args, 1)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).setFlags(I)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.flags = vm.int(args, 1)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).getFlags()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.flags ?? 0)
        }
        register("\(intent).putExtra(Ljava/lang/String;Ljava/lang/String;)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.extras[vm.text(args, 1)] = vm.handle(args, 2)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).putExtra(Ljava/lang/String;I)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.extras[vm.text(args, 1)] = vm.boxedInt(vm.int(args, 2))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).putExtra(Ljava/lang/String;Z)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.extras[vm.text(args, 1)] = vm.boxedBoolean(vm.int(args, 2) != 0)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).putExtra(Ljava/lang/String;J)\(intentD)") { vm, args in
            if let payload = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self) {
                payload.extras[vm.text(args, 1)] = vm.boxedLong(vm.long(args, 2))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(intent).getStringExtra(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.extras[vm.text(args, 1)]
            else { return .object(0) }
            return .object(value)
        }
        register("\(intent).getIntExtra(Ljava/lang/String;I)I") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.extras[vm.text(args, 1)]
            else { return .int(vm.int(args, 2)) }
            return .int(vm.intOf(value))
        }
        register("\(intent).getBooleanExtra(Ljava/lang/String;Z)Z") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.extras[vm.text(args, 1)]
            else { return .int(vm.int(args, 2)) }
            return .int(vm.boolOf(value) ? 1 : 0)
        }
        register("\(intent).getLongExtra(Ljava/lang/String;J)J") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeAndroidIntent.self)?.extras[vm.text(args, 1)]
            else { return .long(vm.long(args, 2)) }
            return .long(vm.longOf(value))
        }
        register("\(intent).createChooser(\(intentD)Ljava/lang/CharSequence;)\(intentD)") { vm, args in
            .object(vm.handle(args, 0))
        }
    }
}
