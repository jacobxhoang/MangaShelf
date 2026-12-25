//
//  StandInsResources.swift
//  Yomu
//
//  Stand-ins for what a source reads outside its code: the assets its package
//  carries, reached through its class loader, and the readers, bundles and
//  files that take them.
//

import Foundation

final class NativeReader {
    var text: String
    var offset = 0

    init(_ text: String) {
        self.text = text
    }
}

final class NativeBundle {
    let title: String
    var entries: [String: String]

    init(title: String = "", entries: [String: String] = [:]) {
        self.title = title
        self.entries = entries
    }
}

final class NativeFile {
    let path: String

    init(_ path: String) {
        self.path = path
    }
}

/// A file the package carries, handed to an extension as a URL: opening it reads the copy in
/// the package, as the class loader's own URL would.
final class NativeResourceURL {
    let name: String

    init(name: String) {
        self.name = name
    }
}

extension VirtualMachine {
    /// The bytes of a `[B`: how a byte array is handed to an extension.
    func byteArray(_ data: Data) -> UInt32 {
        allocate(.array(HeapArray(typeDescriptor: "[B", words: data.map { UInt32($0) })))
    }
}

/// What an injekt reference asks for, kept by the class that made it.
final class NativeInjektReference {
    let name: String

    init(_ name: String) {
        self.name = name
    }
}

extension VirtualMachine {
    /// The files the package carries, found by the name that was asked for.
    func packageResources(_ name: String) -> Data? {
        guard let resources else { return nil }
        let cleaned = name.hasPrefix("/") ? String(name.dropFirst()) : name
        let file = (cleaned as NSString).lastPathComponent
        let lowered = file.lowercased().replacingOccurrences(of: "-", with: "_")
        var candidates: [String] = []
        candidates.append(cleaned)
        candidates.append("assets/" + cleaned)
        for folder in ["assets/", "assets/i18n/", "i18n/", ""] {
            candidates.append(folder + file)
            candidates.append(folder + lowered)
        }
        for candidate in candidates {
            if let data = resources(candidate) { return data }
        }
        return nil
    }

    func stream(_ arguments: [UInt32], _ index: Int, _ name: String) -> NativeSource {
        let handle = handle(arguments, index)
        if let source = payload(at: handle, as: NativeSource.self) { return source }
        if let data = payload(at: handle, as: Data.self) {
            let source = NativeSource(data)
            foreign[handle] = source
            return source
        }
        let source = NativeSource(Data())
        foreign[handle] = source
        return source
    }

    func reader(_ arguments: [UInt32], _ index: Int, _ name: String) -> NativeReader? {
        payload(at: handle(arguments, index), as: NativeReader.self)
    }

    /// The properties a .properties text carries: key=value, one to a line.
    static func properties(from text: String) -> [String: String] {
        var entries: [String: String] = [:]
        var lines: [String] = []
        var current = ""
        for character in text {
            if character == "\n" {
                lines.append(current)
                current = ""
            } else if character != "\r" {
                current.append(character)
            }
        }
        if !current.isEmpty { lines.append(current) }

        var pending = ""
        for raw in lines {
            var line = raw + pending
            pending = ""
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("!") {
                continue
            }
            if line.hasSuffix("\\"), !line.hasSuffix("\\\\") {
                pending = String(line.dropLast())
                continue
            }
            line = trimmed
            var key = line
            var value = ""
            if let index = line.firstIndex(where: { $0 == "=" || $0 == ":" || $0 == " " || $0 == "\t" }) {
                key = String(line[..<index]).trimmingCharacters(in: .whitespaces)
                value = String(line[line.index(after: index)...]).trimmingCharacters(in: .whitespaces)
            }
            entries[key] = value
        }
        return entries
    }

    func installResourceStandIns() {
        register("java.lang.ClassLoader.getResourceAsStream(Ljava/lang/String;)Ljava/io/InputStream;") { vm, args in
            let name = vm.text(args, 1)
            guard let data = vm.packageResources(name) else { return .object(0) }
            return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
        }
        register("java.lang.Class.getResourceAsStream(Ljava/lang/String;)Ljava/io/InputStream;") { vm, args in
            let name = vm.text(args, 1)
            guard let data = vm.packageResources(name) else { return .object(0) }
            return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
        }
        // A packaged file asked for as a URL, as `readText(getResource(...).readText())` does:
        // the URL carries the resource's name, and opening it reads the package's own copy.
        for owner in ["java.lang.Class", "java.lang.ClassLoader"] {
            register("\(owner).getResource(Ljava/lang/String;)Ljava/net/URL;") { vm, args in
                let name = vm.text(args, 1)
                guard vm.packageResources(name) != nil else { return .object(0) }
                return .object(vm.allocateForeign("java.net.URL", NativeResourceURL(name: name)))
            }
        }
        register("java.net.URL.openStream()Ljava/io/InputStream;") { vm, args in
            guard let resource = vm.payload(at: vm.handle(args, 0), as: NativeResourceURL.self),
                  let data = vm.packageResources(resource.name)
            else { return .object(0) }
            return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
        }
        for owner in ["java.net.URL"] {
            register("\(owner).readText()Ljava/lang/String;") { vm, args in
                guard let resource = vm.payload(at: vm.handle(args, 0), as: NativeResourceURL.self),
                      let data = vm.packageResources(resource.name)
                else { return .object(vm.stringHandle("")) }
                return .object(vm.stringHandle(String(decoding: data, as: UTF8.self)))
            }
            register("\(owner).openConnection()Ljava/net/URLConnection;") { vm, args in
                guard let resource = vm.payload(at: vm.handle(args, 0), as: NativeResourceURL.self) else {
                    return .object(0)
                }
                return .object(vm.allocateForeign("java.net.URLConnection", resource))
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                let name = vm.payload(at: vm.handle(args, 0), as: NativeResourceURL.self)?.name ?? ""
                return .object(vm.stringHandle("jar:file:///app.apk!/assets/\(name)"))
            }
        }
        register("java.net.URLConnection.getInputStream()Ljava/io/InputStream;") { vm, args in
            guard let resource = vm.payload(at: vm.handle(args, 0), as: NativeResourceURL.self),
                  let data = vm.packageResources(resource.name)
            else { return .object(0) }
            return .object(vm.allocateForeign("java.io.InputStream", NativeSource(data)))
        }
        // The byte reads kotlin.io offers a URL and an InputStream.
        for owner in ["kotlin.io.TextStreamsKt", "kotlin.io.ByteStreamsKt"] {
            register("\(owner).readBytes(Ljava/net/URL;)[B") { vm, args in
                let data = vm.payload(at: vm.handle(args, 1), as: NativeResourceURL.self)
                    .flatMap { vm.packageResources($0.name) } ?? Data()
                return .object(vm.byteArray(data))
            }
            register("\(owner).readBytes(Ljava/io/InputStream;)[B") { vm, args in
                let data = vm.payload(at: vm.handle(args, 1), as: NativeSource.self)?.remaining ?? Data()
                return .object(vm.byteArray(data))
            }
            register("\(owner).readText(Ljava/net/URL;)Ljava/lang/String;") { vm, args in
                let data = vm.payload(at: vm.handle(args, 1), as: NativeResourceURL.self)
                    .flatMap { vm.packageResources($0.name) } ?? Data()
                return .object(vm.stringHandle(String(decoding: data, as: UTF8.self)))
            }
        }
        installInputStreamStandIns()
        installReaderStandIns()
        installBundleStandIns()
        installFileStandIns()
    }

    // MARK: Streams

    private func installInputStreamStandIns() {
        for owner in ["java.io.InputStream", "java.io.ByteArrayInputStream"] {
            register("\(owner).<init>([B)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("InputStream.<init>") }
                var data = Data()
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    data = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
                }
                vm.foreign[vm.handle(args, 0)] = NativeSource(data)
                return .void
            }
            register("\(owner).read()[I") { vm, args in
                let source = vm.stream(args, 0, "read")
                guard source.offset < source.data.count else { return .int(-1) }
                let byte = source.data[source.offset]
                source.offset += 1
                return .int(Int32(byte))
            }
            register("\(owner).read([B)I") { vm, args in
                let source = vm.stream(args, 0, "read")
                guard case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .int(-1) }
                return vm.readInto(source, array, at: 0, upTo: array.words.count)
            }
            register("\(owner).read([BII)I") { vm, args in
                let source = vm.stream(args, 0, "read")
                guard case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .int(-1) }
                let offset = Int(vm.int(args, 2))
                let count = Int(vm.int(args, 3))
                return vm.readInto(source, array, at: offset, upTo: count)
            }
            register("\(owner).available()I") { vm, args in
                let source = vm.stream(args, 0, "available")
                return .int(Int32(max(source.data.count - source.offset, 0)))
            }
            register("\(owner).skip(J)J") { vm, args in
                let source = vm.stream(args, 0, "skip")
                let wanted = Int(vm.long(args, 1))
                let taken = min(wanted, max(source.data.count - source.offset, 0))
                source.offset += taken
                return .long(Int64(taken))
            }
            register("\(owner).readAllBytes()[B") { vm, args in
                let source = vm.stream(args, 0, "readAllBytes")
                let words = source.remaining.map { UInt32($0) }
                source.offset = source.data.count
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: words))))
            }
            register("\(owner).close()V") { _, _ in .void }
        }

        // java.lang.String made of bytes, and the bytes it is made of.
        for constructor in [
            "java.lang.String.<init>([B)V",
            "java.lang.String.<init>([BLjava/lang/String;)V",
            "java.lang.String.<init>([BLjava/nio/charset/Charset;)V",
            "java.lang.String.<init>([BLjava/nio/charset/Charset;II)V",
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("String.<init>") }
                var data = Data()
                if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    let words = array.words
                    if constructor.hasSuffix("Charset;II)V") {
                        let offset = Int(vm.int(args, 3))
                        let count = Int(vm.int(args, 4))
                        let start = min(max(offset, 0), words.count)
                        let end = min(start + max(count, 0), words.count)
                        data = Data(words[start..<end].map { UInt8(truncatingIfNeeded: $0) })
                    } else {
                        data = Data(words.map { UInt8(truncatingIfNeeded: $0) })
                    }
                }
                let text = String(decoding: data, as: UTF8.self)
                vm.replace(vm.handle(args, 0), with: .string(text))
                return .void
            }
        }
        register("java.lang.String.getBytes()[B") { vm, args in
            let data = Data(vm.text(args, 0).utf8)
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: data.map { UInt32($0) }))))
        }
        register("java.lang.String.getBytes(Ljava/nio/charset/Charset;)[B") { vm, args in
            let data = Data(vm.text(args, 0).utf8)
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: data.map { UInt32($0) }))))
        }
        register("java.lang.String.getBytes(Ljava/lang/String;)[B") { vm, args in
            let data = Data(vm.text(args, 0).utf8)
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: data.map { UInt32($0) }))))
        }
    }

    func readInto(_ source: NativeSource, _ array: HeapArray, at offset: Int, upTo count: Int) -> RuntimeValue {
        let available = max(source.data.count - source.offset, 0)
        if available == 0 { return .int(-1) }
        let room = max(array.words.count - max(offset, 0), 0)
        let taken = min(min(count, room), available)
        if taken <= 0 { return .int(0) }
        let bytes = source.data[source.offset..<(source.offset + taken)]
        for (position, byte) in bytes.enumerated() {
            array.words[offset + position] = UInt32(byte)
        }
        source.offset += taken
        return .int(Int32(taken))
    }

    // MARK: Readers

    private func installReaderStandIns() {
        for constructor in [
            "java.io.InputStreamReader.<init>(Ljava/io/InputStream;)V",
            "java.io.InputStreamReader.<init>(Ljava/io/InputStream;Ljava/lang/String;)V",
            "java.io.InputStreamReader.<init>(Ljava/io/InputStream;Ljava/nio/charset/Charset;)V",
            "java.io.InputStreamReader.<init>(Ljava/io/InputStream;Ljava/nio/charset/CharsetDecoder;)V",
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("InputStreamReader.<init>") }
                let source = vm.stream(args, 1, "InputStreamReader.<init>")
                let text = String(decoding: source.remaining, as: UTF8.self)
                source.offset = source.data.count
                vm.foreign[vm.handle(args, 0)] = NativeReader(text)
                return .void
            }
        }
        for constructor in [
            "java.io.StringReader.<init>(Ljava/lang/String;)V",
            "java.io.BufferedReader.<init>(Ljava/io/Reader;)V",
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Reader.<init>") }
                if let text = vm.string(at: vm.handle(args, 1)) {
                    vm.foreign[vm.handle(args, 0)] = NativeReader(text)
                } else if let reader = vm.payload(at: vm.handle(args, 1), as: NativeReader.self) {
                    vm.foreign[vm.handle(args, 0)] = NativeReader(reader.text)
                }
                return .void
            }
        }
        for owner in ["java.io.Reader", "java.io.BufferedReader", "java.io.InputStreamReader", "java.io.StringReader"] {
            register("\(owner).read()I") { vm, args in
                guard let reader = vm.reader(args, 0, "read"), reader.offset < reader.text.utf16.count else {
                    return .int(-1)
                }
                let unit = (reader.text as NSString).character(at: reader.offset)
                reader.offset += 1
                return .int(Int32(unit))
            }
            register("\(owner).close()V") { _, _ in .void }
            register("\(owner).ready()Z") { vm, args in
                guard let reader = vm.reader(args, 0, "ready") else { return .int(0) }
                return .int(reader.offset < reader.text.count ? 1 : 0)
            }
        }
    }

    // MARK: Bundles and properties

    private func installBundleStandIns() {
        for owner in ["java.util.PropertyResourceBundle", "java.util.ResourceBundle"] {
            register("\(owner).<init>(Ljava/io/Reader;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("PropertyResourceBundle.<init>") }
                let readerHandle = vm.handle(args, 1)
                let text = vm.payload(at: readerHandle, as: NativeReader.self)?.text
                    ?? vm.string(at: readerHandle)
                    ?? ""
                vm.foreign[vm.handle(args, 0)] = NativeBundle(entries: Self.properties(from: text))
                return .void
            }
            register("\(owner).<init>(Ljava/io/InputStream;)V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("PropertyResourceBundle.<init>") }
                let source = vm.stream(args, 1, "PropertyResourceBundle.<init>")
                let text = String(decoding: source.remaining, as: UTF8.self)
                source.offset = source.data.count
                vm.foreign[vm.handle(args, 0)] = NativeBundle(entries: Self.properties(from: text))
                return .void
            }
            register("\(owner).getString(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                let key = vm.text(args, 1)
                guard let bundle = vm.payload(at: vm.handle(args, 0), as: NativeBundle.self),
                      let value = bundle.entries[key]
                else {
                    throw InterpreterError.javaException("MissingResourceException: Can't find resource for bundle key \(key)")
                }
                return .object(vm.stringHandle(value))
            }
            register("\(owner).handleGetObject(Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
                let key = vm.text(args, 1)
                guard let bundle = vm.payload(at: vm.handle(args, 0), as: NativeBundle.self),
                      let value = bundle.entries[key]
                else { return .object(0) }
                return .object(vm.stringHandle(value))
            }
            register("\(owner).containsKey(Ljava/lang/String;)Z") { vm, args in
                let key = vm.text(args, 1)
                guard let bundle = vm.payload(at: vm.handle(args, 0), as: NativeBundle.self) else { return .int(0) }
                return .int(bundle.entries[key] != nil ? 1 : 0)
            }
            register("\(owner).keySet()Ljava/util/Set;") { vm, args in
                guard let bundle = vm.payload(at: vm.handle(args, 0), as: NativeBundle.self) else {
                    return .object(vm.listHandle([]))
                }
                return .object(vm.listHandle(bundle.entries.keys.map { vm.stringHandle($0) }))
            }
        }

        for owner in ["java.util.Properties", "java.util.Hashtable"] {
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Properties.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeMap()
                return .void
            }
            register("\(owner).load(Ljava/io/InputStream;)V") { vm, args in
                let source = vm.stream(args, 1, "Properties.load")
                let text = String(decoding: source.remaining, as: UTF8.self)
                source.offset = source.data.count
                if let map = vm.payload(at: vm.handle(args, 0), as: NativeMap.self) {
                    for (key, value) in Self.properties(from: text) {
                        map.entries[key] = vm.stringHandle(value)
                    }
                }
                return .void
            }
            register("\(owner).getProperty(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                guard let map = vm.payload(at: vm.handle(args, 0), as: NativeMap.self),
                      let value = map.entries[vm.text(args, 1)]
                else { return .object(0) }
                return .object(value)
            }
            register("\(owner).getProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
                guard let map = vm.payload(at: vm.handle(args, 0), as: NativeMap.self),
                      let value = map.entries[vm.text(args, 1)]
                else { return .object(vm.handle(args, 2)) }
                return .object(value)
            }
            register("\(owner).setProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/Object;") { vm, args in
                if let map = vm.payload(at: vm.handle(args, 0), as: NativeMap.self) {
                    map.entries[vm.text(args, 1)] = vm.stringHandle(vm.text(args, 2))
                }
                return .object(0)
            }
        }
    }

    // MARK: Files

    private func installFileStandIns() {
        register("java.io.File.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("File.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeFile(vm.text(args, 1))
            return .void
        }
        register("java.io.File.<init>(Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("File.<init>") }
            let joined = (vm.text(args, 1) as NSString).appendingPathComponent(vm.text(args, 2))
            vm.foreign[vm.handle(args, 0)] = NativeFile(joined)
            return .void
        }
        register("java.io.File.<init>(Ljava/io/File;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("File.<init>") }
            let parent = vm.payload(at: vm.handle(args, 1), as: NativeFile.self)?.path ?? ""
            let joined = (parent as NSString).appendingPathComponent(vm.text(args, 2))
            vm.foreign[vm.handle(args, 0)] = NativeFile(joined)
            return .void
        }
        register("kotlin.io.FilesKt.resolve(Ljava/io/File;Ljava/lang/String;)Ljava/io/File;") { vm, args in
            let parent = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
            let child = vm.text(args, 1)
            let joined = (parent as NSString).appendingPathComponent(child)
            return .object(vm.allocateForeign("java.io.File", NativeFile(joined)))
        }
        for owner in ["java.io.File"] {
            register("\(owner).getPath()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""))
            }
            register("\(owner).getAbsolutePath()Ljava/lang/String;") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                let absolute = path.hasPrefix("/") ? path : (NSTemporaryDirectory() as NSString).appendingPathComponent(path)
                return .object(vm.stringHandle(absolute))
            }
            register("\(owner).getName()Ljava/lang/String;") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                return .object(vm.stringHandle((path as NSString).lastPathComponent))
            }
            register("\(owner).getParent()Ljava/lang/String;") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                return .object(vm.stringHandle((path as NSString).deletingLastPathComponent))
            }
            register("\(owner).getParentFile()Ljava/io/File;") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                let parent = (path as NSString).deletingLastPathComponent
                guard !parent.isEmpty, parent != path else { return .object(0) }
                return .object(vm.allocateForeign("java.io.File", NativeFile(parent)))
            }
            register("\(owner).exists()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                return .int(FileManager.default.fileExists(atPath: path) ? 1 : 0)
            }
            register("\(owner).isDirectory()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                var isDirectory: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                return .int(exists && isDirectory.boolValue ? 1 : 0)
            }
            register("\(owner).isFile()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                var isDirectory: ObjCBool = false
                let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
                return .int(exists && !isDirectory.boolValue ? 1 : 0)
            }
            register("\(owner).length()J") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                let attributes = try? FileManager.default.attributesOfItem(atPath: path)
                return .long((attributes?[.size] as? NSNumber)?.int64Value ?? 0)
            }
            register("\(owner).lastModified()J") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                let attributes = try? FileManager.default.attributesOfItem(atPath: path)
                let date = attributes?[.modificationDate] as? Date
                return .long(date.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0)
            }
            register("\(owner).mkdirs()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                do {
                    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
                    return .int(1)
                } catch {
                    return .int(0)
                }
            }
            register("\(owner).mkdir()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                do {
                    try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
                    return .int(1)
                } catch {
                    return .int(0)
                }
            }
            register("\(owner).delete()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                guard FileManager.default.fileExists(atPath: path) else { return .int(0) }
                return .int((try? FileManager.default.removeItem(atPath: path)) != nil ? 1 : 0)
            }
            register("\(owner).deleteRecursively()Z") { vm, args in
                let path = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                guard FileManager.default.fileExists(atPath: path) else { return .int(1) }
                return .int((try? FileManager.default.removeItem(atPath: path)) != nil ? 1 : 0)
            }
            register("\(owner).createTempFile(Ljava/lang/String;Ljava/lang/String;Ljava/io/File;)Ljava/io/File;") { vm, args in
                let prefix = vm.text(args, 0)
                let suffix = vm.text(args, 1)
                let directory = vm.payload(at: vm.handle(args, 2), as: NativeFile.self)?.path ?? NSTemporaryDirectory()
                try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                let name = "\(prefix)\(UUID().uuidString.lowercased())\(suffix)"
                let path = (directory as NSString).appendingPathComponent(name)
                FileManager.default.createFile(atPath: path, contents: Data())
                return .object(vm.allocateForeign("java.io.File", NativeFile(path)))
            }
            register("\(owner).renameTo(Ljava/io/File;)Z") { vm, args in
                let from = vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""
                let to = vm.payload(at: vm.handle(args, 1), as: NativeFile.self)?.path ?? ""
                guard !from.isEmpty, !to.isEmpty else { return .int(0) }
                if FileManager.default.fileExists(atPath: to) {
                    try? FileManager.default.removeItem(atPath: to)
                }
                return .int((try? FileManager.default.moveItem(atPath: from, toPath: to)) != nil ? 1 : 0)
            }
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeFile.self)?.path ?? ""))
            }
        }
    }
}
