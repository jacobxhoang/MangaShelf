//
//  StandInsCryptoAndroid.swift
//  Tachidoku
//
//  The signing, checksum and Android system constants extensions reach for:
//  MessageDigest, Mac and SecretKeySpec, SecureRandom, CRC32 and Adler32,
//  SystemClock, Build.VERSION_CODES and the Patterns regex constants.
//

import Foundation
import CryptoKit

final class NativeSecretKeySpec {
    let algorithm: String
    let data: Data

    init(_ data: Data, algorithm: String) {
        self.data = data
        self.algorithm = algorithm
    }
}

/// A javax.crypto.Mac: the key, algorithm and data fed to it.
final class NativeMac {
    let algorithm: String
    var key = Data()
    var data = Data()

    init(_ algorithm: String) {
        self.algorithm = algorithm
    }

    func value() -> Data {
        let key = SymmetricKey(data: key)
        switch algorithm.uppercased() {
        case "HMACMD5": return Data(HMAC<Insecure.MD5>.authenticationCode(for: data, using: key))
        case "HMACSHA1": return Data(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: key))
        case "HMACSHA256": return Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
        case "HMACSHA384": return Data(HMAC<SHA384>.authenticationCode(for: data, using: key))
        case "HMACSHA512": return Data(HMAC<SHA512>.authenticationCode(for: data, using: key))
        default: return Data(HMAC<SHA256>.authenticationCode(for: data, using: key))
        }
    }
}

final class NativeCRC32 {
    var value: UInt32 = 0
}

final class NativeAdler32 {
    var value: UInt32 = 1
}

extension VirtualMachine {
    func installCryptoAndroidStandIns() {
        installMessageDigestExtras()
        installHMACStandIns()
        installSecureRandomStandIns()
        installChecksumStandIns()
        installAndroidConstantsStandIns()
        installTimeUnitStandIns()
        installReflectArrayStandIns()
    }

    private func installMessageDigestExtras() {
        let owner = "java.security.MessageDigest"
        register("\(owner).getAlgorithm()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeDigest.self)?.algorithm ?? ""))
        }
        register("\(owner).getDigestLength()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeDigest.self)?.value.count ?? 0))
        }
        register("\(owner).isEqual([B[B)Z") { vm, args in
            let left = vm.byteArrayData(vm.handle(args, 0))
            let right = vm.byteArrayData(vm.handle(args, 1))
            return .int(left == right ? 1 : 0)
        }
        register("\(owner).digest([BII)[B") { vm, args in
            guard let digest = vm.payload(at: vm.handle(args, 0), as: NativeDigest.self) else { return .object(0) }
            let bytes = Array(digest.value)
            let offset = max(Int(vm.int(args, 1)), 0)
            let count = max(Int(vm.int(args, 2)), 0)
            let start = min(offset, bytes.count)
            let end = min(offset + count, bytes.count)
            return .object(vm.byteArray(Data(bytes[start..<end])))
        }
        register("\(owner).getInstance(Ljava/lang/String;Ljava/lang/String;)\(owner);") { vm, args in
            .object(vm.allocateForeign(owner, NativeDigest(vm.text(args, 0))))
        }
        register("\(owner).clone()Ljava/lang/Object;") { vm, args in
            guard let digest = vm.payload(at: vm.handle(args, 0), as: NativeDigest.self) else { return .object(0) }
            let copy = NativeDigest(digest.algorithm)
            copy.data = digest.data
            return .object(vm.allocateForeign(owner, copy))
        }
    }

    private func installHMACStandIns() {
        let keySpec = "javax.crypto.spec.SecretKeySpec"
        register("\(keySpec).<init>([BLjava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SecretKeySpec.<init>") }
            let data = vm.byteArrayData(vm.handle(args, 1))
            vm.foreign[vm.handle(args, 0)] = NativeSecretKeySpec(data, algorithm: vm.text(args, 2))
            return .void
        }
        register("\(keySpec).<init>([BIILjava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SecretKeySpec.<init>") }
            let all = Array(vm.byteArrayData(vm.handle(args, 1)))
            let offset = max(Int(vm.int(args, 2)), 0)
            let count = max(Int(vm.int(args, 3)), 0)
            let start = min(offset, all.count)
            let end = min(offset + count, all.count)
            vm.foreign[vm.handle(args, 0)] = NativeSecretKeySpec(Data(all[start..<end]), algorithm: vm.text(args, 4))
            return .void
        }
        register("\(keySpec).getEncoded()[B") { vm, args in
            let data = vm.payload(at: vm.handle(args, 0), as: NativeSecretKeySpec.self)?.data ?? Data()
            return .object(vm.byteArray(data))
        }
        register("\(keySpec).getAlgorithm()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeSecretKeySpec.self)?.algorithm ?? ""))
        }
        register("\(keySpec).getFormat()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("RAW"))
        }

        let owner = "javax.crypto.Mac"
        register("\(owner).getInstance(Ljava/lang/String;)\(owner);") { vm, args in
            .object(vm.allocateForeign(owner, NativeMac(vm.text(args, 0))))
        }
        register("\(owner).getInstance(Ljava/lang/String;Ljava/lang/String;)\(owner);") { vm, args in
            .object(vm.allocateForeign(owner, NativeMac(vm.text(args, 0))))
        }
        for descriptor in ["(Ljava/security/Key;)V", "(Ljava/security/Key;Ljava/security/spec/AlgorithmParameterSpec;)V"] {
            register("\(owner).init\(descriptor)") { vm, args in
                guard let mac = vm.payload(at: vm.handle(args, 0), as: NativeMac.self) else { return .void }
                if let key = vm.payload(at: vm.handle(args, 1), as: NativeSecretKeySpec.self) {
                    mac.key = key.data
                } else if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    mac.key = Data(array.words.map { UInt8(truncatingIfNeeded: $0) })
                }
                mac.data = Data()
                return .void
            }
        }
        register("\(owner).update(B)V") { vm, args in
            if let mac = vm.payload(at: vm.handle(args, 0), as: NativeMac.self) {
                mac.data.append(UInt8(truncatingIfNeeded: vm.int(args, 1)))
            }
            return .void
        }
        register("\(owner).update([B)V") { vm, args in
            if let mac = vm.payload(at: vm.handle(args, 0), as: NativeMac.self) {
                mac.data.append(vm.byteArrayData(vm.handle(args, 1)))
            }
            return .void
        }
        register("\(owner).update([BII)V") { vm, args in
            if let mac = vm.payload(at: vm.handle(args, 0), as: NativeMac.self) {
                let bytes = Array(vm.byteArrayData(vm.handle(args, 1)))
                let offset = max(Int(vm.int(args, 2)), 0)
                let count = max(Int(vm.int(args, 3)), 0)
                let start = min(offset, bytes.count)
                let end = min(offset + count, bytes.count)
                mac.data.append(contentsOf: bytes[start..<end])
            }
            return .void
        }
        register("\(owner).doFinal()[B") { vm, args in
            guard let mac = vm.payload(at: vm.handle(args, 0), as: NativeMac.self) else { return .object(0) }
            let result = mac.value()
            mac.data = Data()
            return .object(vm.byteArray(result))
        }
        register("\(owner).doFinal([B)[B") { vm, args in
            guard let mac = vm.payload(at: vm.handle(args, 0), as: NativeMac.self) else { return .object(0) }
            mac.data.append(vm.byteArrayData(vm.handle(args, 1)))
            let result = mac.value()
            mac.data = Data()
            return .object(vm.byteArray(result))
        }
        register("\(owner).reset()V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeMac.self)?.data = Data()
            return .void
        }
        register("\(owner).getMacLength()I") { vm, _ in .int(32) }
        register("\(owner).getAlgorithm()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeMac.self)?.algorithm ?? ""))
        }
    }

    private func installSecureRandomStandIns() {
        let owner = "java.security.SecureRandom"
        register("\(owner).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SecureRandom.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: Int64(Date().timeIntervalSince1970 * 1000))
            return .void
        }
        register("\(owner).<init>([B)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SecureRandom.<init>") }
            let bytes = vm.byteArrayData(vm.handle(args, 1))
            let seed = bytes.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: Int64(bitPattern: seed))
            return .void
        }
        register("\(owner).nextBytes([B)V") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .void }
            let random = vm.random(at: vm.handle(args, 0))
            for index in 0..<array.words.count {
                array.words[index] = UInt32(random.next() & 0xFF)
            }
            return .void
        }
        register("\(owner).nextInt()I") { vm, args in
            .int(Int32(truncatingIfNeeded: vm.random(at: vm.handle(args, 0)).next()))
        }
        register("\(owner).nextInt(I)I") { vm, args in
            let bound = Int(vm.int(args, 1))
            guard bound > 0 else {
                throw InterpreterError.javaException("IllegalArgumentException: bound must be positive")
            }
            return .int(Int32(vm.random(at: vm.handle(args, 0)).next() % UInt64(bound)))
        }
        register("\(owner).nextLong()J") { vm, args in
            .long(Int64(bitPattern: vm.random(at: vm.handle(args, 0)).next()))
        }
        register("\(owner).generateSeed(I)[B") { vm, args in
            let count = max(Int(vm.int(args, 1)), 0)
            let random = vm.random(at: vm.handle(args, 0))
            let bytes = (0..<count).map { _ in UInt8(random.next() & 0xFF) }
            return .object(vm.byteArray(Data(bytes)))
        }
        register("\(owner).setSeed(J)V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: vm.long(args, 1))
            return .void
        }
        register("\(owner).setSeed([B)V") { vm, args in
            let bytes = vm.byteArrayData(vm.handle(args, 1))
            let seed = bytes.prefix(8).reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            vm.foreign[vm.handle(args, 0)] = NativeRandom(seed: Int64(bitPattern: seed))
            return .void
        }
    }

    private func installChecksumStandIns() {
        let table: [UInt32] = {
            var table = [UInt32](repeating: 0, count: 256)
            for index in 0..<256 {
                var value = UInt32(index)
                for _ in 0..<8 {
                    value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
                }
                table[index] = value
            }
            return table
        }()
        let crc = "java.util.zip.CRC32"
        register("\(crc).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("CRC32.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeCRC32()
            return .void
        }
        register("\(crc).update(I)V") { vm, args in
            guard let checksum = vm.payload(at: vm.handle(args, 0), as: NativeCRC32.self) else { return .void }
            var value = checksum.value ^ 0xFFFF_FFFF
            value = table[Int((value ^ UInt32(vm.int(args, 1) & 0xFF)) & 0xFF)] ^ (value >> 8)
            checksum.value = value ^ 0xFFFF_FFFF
            return .void
        }
        register("\(crc).update([B)V") { vm, args in
            guard let checksum = vm.payload(at: vm.handle(args, 0), as: NativeCRC32.self) else { return .void }
            var value = checksum.value ^ 0xFFFF_FFFF
            for byte in vm.byteArrayData(vm.handle(args, 1)) {
                value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
            }
            checksum.value = value ^ 0xFFFF_FFFF
            return .void
        }
        register("\(crc).update([BII)V") { vm, args in
            guard let checksum = vm.payload(at: vm.handle(args, 0), as: NativeCRC32.self) else { return .void }
            let bytes = Array(vm.byteArrayData(vm.handle(args, 1)))
            let offset = max(Int(vm.int(args, 2)), 0)
            let count = max(Int(vm.int(args, 3)), 0)
            let start = min(offset, bytes.count)
            let end = min(offset + count, bytes.count)
            var value = checksum.value ^ 0xFFFF_FFFF
            for byte in bytes[start..<end] {
                value = table[Int((value ^ UInt32(byte)) & 0xFF)] ^ (value >> 8)
            }
            checksum.value = value ^ 0xFFFF_FFFF
            return .void
        }
        register("\(crc).getValue()J") { vm, args in
            .long(Int64(vm.payload(at: vm.handle(args, 0), as: NativeCRC32.self)?.value ?? 0))
        }
        register("\(crc).reset()V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeCRC32.self)?.value = 0
            return .void
        }
        let adler = "java.util.zip.Adler32"
        register("\(adler).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Adler32.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeAdler32()
            return .void
        }
        register("\(adler).update(I)V") { vm, args in
            guard let checksum = vm.payload(at: vm.handle(args, 0), as: NativeAdler32.self) else { return .void }
            let s1 = (checksum.value & 0xFFFF) + UInt32(vm.int(args, 1) & 0xFF)
            let s2 = ((checksum.value >> 16) & 0xFFFF) + s1
            checksum.value = ((s2 % 65521) << 16) | (s1 % 65521)
            return .void
        }
        register("\(adler).update([B)V") { vm, args in
            guard let checksum = vm.payload(at: vm.handle(args, 0), as: NativeAdler32.self) else { return .void }
            var s1 = checksum.value & 0xFFFF
            var s2 = (checksum.value >> 16) & 0xFFFF
            for byte in vm.byteArrayData(vm.handle(args, 1)) {
                s1 = (s1 + UInt32(byte)) % 65521
                s2 = (s2 + s1) % 65521
            }
            checksum.value = (s2 << 16) | s1
            return .void
        }
        register("\(adler).update([BII)V") { vm, args in
            guard let checksum = vm.payload(at: vm.handle(args, 0), as: NativeAdler32.self) else { return .void }
            let bytes = Array(vm.byteArrayData(vm.handle(args, 1)))
            let offset = max(Int(vm.int(args, 2)), 0)
            let count = max(Int(vm.int(args, 3)), 0)
            let start = min(offset, bytes.count)
            let end = min(offset + count, bytes.count)
            var s1 = checksum.value & 0xFFFF
            var s2 = (checksum.value >> 16) & 0xFFFF
            for byte in bytes[start..<end] {
                s1 = (s1 + UInt32(byte)) % 65521
                s2 = (s2 + s1) % 65521
            }
            checksum.value = (s2 << 16) | s1
            return .void
        }
        register("\(adler).getValue()J") { vm, args in
            .long(Int64(vm.payload(at: vm.handle(args, 0), as: NativeAdler32.self)?.value ?? 0))
        }
        register("\(adler).reset()V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeAdler32.self)?.value = 1
            return .void
        }
    }

    private func installAndroidConstantsStandIns() {
        let codes: [(String, Int)] = [
            ("BASE", 1), ("BASE_1_1", 2), ("CUPCAKE", 3), ("DONUT", 4), ("ECLAIR", 5),
            ("ECLAIR_0_1", 6), ("ECLAIR_MR1", 7), ("FROYO", 8), ("GINGERBREAD", 9),
            ("GINGERBREAD_MR1", 10), ("HONEYCOMB", 11), ("HONEYCOMB_MR1", 12),
            ("HONEYCOMB_MR2", 13), ("ICE_CREAM_SANDWICH", 14), ("ICE_CREAM_SANDWICH_MR1", 15),
            ("JELLY_BEAN", 16), ("JELLY_BEAN_MR1", 17), ("JELLY_BEAN_MR2", 18), ("KITKAT", 19),
            ("KITKAT_WATCH", 20), ("LOLLIPOP", 21), ("LOLLIPOP_MR1", 22), ("M", 23), ("N", 24),
            ("N_MR1", 25), ("O", 26), ("O_MR1", 27), ("P", 28), ("Q", 29), ("R", 30),
            ("S", 31), ("S_V2", 32), ("TIRAMISU", 33), ("UPSIDE_DOWN_CAKE", 34),
            ("VANILLA_ICE_CREAM", 35), ("BAKLAVA", 36),
        ]
        for (name, value) in codes {
            libraryStaticFields["android.os.Build$VERSION_CODES.\(name)"] = UInt64(value)
        }
        for (name, value) in [
            ("BRAND", "google"), ("PRODUCT", "sdk_gphone64_arm64"), ("BOARD", "goldfish_arm64"),
            ("HARDWARE", "ranchu"), ("TYPE", "user"), ("TAGS", "release-keys"),
            ("ID", "TQ3A.230805.001"), ("DISPLAY", "TQ3A.230805.001"),
        ] {
            libraryStaticFields["android.os.Build.\(name)"] = UInt64(stringHandle(value))
        }
        register("android.os.SystemClock.elapsedRealtimeNanos()J") { _, _ in
            .long(Int64(DispatchTime.now().uptimeNanoseconds))
        }
        register("android.os.SystemClock.currentThreadTimeMillis()J") { _, _ in
            .long(Int64(ProcessInfo.processInfo.systemUptime * 1000))
        }
        register("android.os.SystemClock.sleep(J)V") { vm, args in
            let millis = vm.long(args, 0)
            if millis > 0, millis < 5_000 {
                Thread.sleep(forTimeInterval: Double(millis) / 1000)
            }
            return .void
        }
        let patterns: [(String, String)] = [
            ("EMAIL_ADDRESS", "[a-zA-Z0-9+._%\\-]+@[a-zA-Z0-9.\\-]+\\.[a-zA-Z]{2,}"),
            ("WEB_URL", "https?://[^\\s]+"),
            ("IP_ADDRESS", "(\\d{1,3}\\.){3}\\d{1,3}"),
            ("DOMAIN_NAME", "([a-zA-Z0-9][a-zA-Z0-9\\-]*\\.)+[a-zA-Z]{2,}"),
            ("PHONE", "[+]?[0-9().\\- ]{7,}"),
        ]
        for (name, expression) in patterns {
            let handle = allocateForeign("java.util.regex.Pattern", NativePattern(expression))
            libraryStaticFields["android.util.Patterns.\(name)"] = UInt64(handle)
        }
    }

    private func timeUnitNanos(_ handle: UInt32) -> Int64 {
        switch payload(at: handle, as: NativeEnum.self)?.name.uppercased() ?? "MILLISECONDS" {
        case "NANOSECONDS": return 1
        case "MICROSECONDS": return 1_000
        case "MILLISECONDS": return 1_000_000
        case "SECONDS": return 1_000_000_000
        case "MINUTES": return 60_000_000_000
        case "HOURS": return 3_600_000_000_000
        case "DAYS": return 86_400_000_000_000
        default: return 1_000_000
        }
    }

    private func installTimeUnitStandIns() {
        let owner = "java.util.concurrent.TimeUnit"
        let names = ["NANOSECONDS", "MICROSECONDS", "MILLISECONDS", "SECONDS", "MINUTES", "HOURS", "DAYS"]
        for (index, name) in names.enumerated() {
            let handle = allocateForeign(owner, NativeEnum(name, Int32(index)))
            libraryStaticFields["\(owner).\(name)"] = UInt64(handle)
        }
        register("\(owner).values()[Ljava/util/concurrent/TimeUnit;") { vm, _ in
            let words = names.enumerated().map { index, name in
                vm.allocateForeign(owner, NativeEnum(name, Int32(index)))
            }
            return .object(vm.allocate(.array(HeapArray(
                typeDescriptor: "[Ljava/util/concurrent/TimeUnit;",
                words: words
            ))))
        }
        register("\(owner).valueOf(Ljava/lang/String;)Ljava/util/concurrent/TimeUnit;") { vm, args in
            let wanted = vm.text(args, 0)
            guard let index = names.firstIndex(of: wanted) else {
                throw InterpreterError.javaException("IllegalArgumentException: No enum constant java.util.concurrent.TimeUnit.\(wanted)")
            }
            return .object(vm.allocateForeign(owner, NativeEnum(wanted, Int32(index))))
        }
        for (method, divisor) in [
            ("toNanos", Int64(1)), ("toMicros", Int64(1_000)),
            ("toMillis", Int64(1_000_000)), ("toSeconds", Int64(1_000_000_000)),
        ] {
            register("\(owner).\(method)(J)J") { vm, args in
                let factor = vm.timeUnitNanos(vm.handle(args, 0))
                let duration = vm.long(args, 1)
                if factor >= divisor {
                    return .long(duration &* (factor / divisor))
                }
                return .long(duration / (divisor / factor))
            }
        }
        register("\(owner).convert(JLjava/util/concurrent/TimeUnit;)J") { vm, args in
            let source = vm.timeUnitNanos(vm.handle(args, 0))
            let target = vm.timeUnitNanos(vm.handle(args, 2))
            let duration = vm.long(args, 1)
            if source >= target { return .long(duration &* (source / target)) }
            return .long(duration / (target / source))
        }
        register("\(owner).sleep(J)V") { vm, args in
            let nanos = vm.long(args, 1) &* vm.timeUnitNanos(vm.handle(args, 0))
            let seconds = min(max(Double(nanos) / 1_000_000_000, 0), 5)
            if seconds > 0.001 { Thread.sleep(forTimeInterval: seconds) }
            return .void
        }
        register("\(owner).timedWait(Ljava/lang/Object;J)V") { _, _ in .void }
        register("\(owner).timedJoin(Ljava/lang/Thread;J)V") { _, _ in .void }
        register("\(owner).name()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeEnum.self)?.name ?? ""))
        }
        register("\(owner).ordinal()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeEnum.self)?.ordinal ?? 0)
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeEnum.self)?.name ?? ""))
        }
    }

    private func installReflectArrayStandIns() {
        let owner = "java.lang.reflect.Array"
        register("\(owner).newInstance(Ljava/lang/Class;I)Ljava/lang/Object;") { vm, args in
            guard case .classObject(let descriptor)? = vm.object(at: vm.handle(args, 0)) else {
                throw InterpreterError.javaException("IllegalArgumentException: not a class")
            }
            let length = max(Int(vm.int(args, 1)), 0)
            let element: String
            if descriptor.hasPrefix("[") || descriptor.hasPrefix("L") || descriptor.count == 1 {
                element = descriptor
            } else {
                element = "L" + descriptor.replacingOccurrences(of: ".", with: "/") + ";"
            }
            let arrayDescriptor = "[" + element
            let width = HeapArray.wordsPerElement(of: arrayDescriptor)
            let array = HeapArray(
                typeDescriptor: arrayDescriptor,
                words: [UInt32](repeating: 0, count: length * width)
            )
            return .object(vm.allocate(.array(array)))
        }
        register("\(owner).getLength(Ljava/lang/Object;)I") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .int(0) }
            return .int(Int32(array.count))
        }
        register("\(owner).get(Ljava/lang/Object;I)Ljava/lang/Object;") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .object(0) }
            let index = Int(vm.int(args, 1))
            guard index >= 0, index < array.count else { return .object(0) }
            let position = index * array.wordsPerElement
            switch array.typeDescriptor {
            case "[Z": return .object(vm.boxedBoolean(array.words[position] & 1 != 0))
            case "[B": return .object(vm.boxedInt(Int32(Int8(truncatingIfNeeded: array.words[position]))))
            case "[C": return .object(vm.allocateForeign("java.lang.Character", NativeBox(array.words[position])))
            case "[S": return .object(vm.boxedInt(Int32(Int16(truncatingIfNeeded: array.words[position]))))
            case "[I": return .object(vm.boxedInt(Int32(bitPattern: array.words[position])))
            case "[J":
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                return .object(vm.boxedLong(Int64(bitPattern: bits)))
            case "[F": return .object(vm.boxedFloat(Float(bitPattern: array.words[position])))
            case "[D":
                let bits = UInt64(array.words[position]) | UInt64(array.words[position + 1]) << 32
                return .object(vm.boxedDouble(Double(bitPattern: bits)))
            default: return .object(array.words[position])
            }
        }
        register("\(owner).set(Ljava/lang/Object;ILjava/lang/Object;)V") { vm, args in
            guard case .array(let array)? = vm.object(at: vm.handle(args, 0)) else { return .void }
            let index = Int(vm.int(args, 1))
            guard index >= 0, index < array.count else { return .void }
            let position = index * array.wordsPerElement
            let value = vm.handle(args, 2)
            switch array.typeDescriptor {
            case "[Z": array.words[position] = vm.boolOf(value) ? 1 : 0
            case "[B": array.words[position] = UInt32(truncatingIfNeeded: vm.intOf(value)) & 0xFF
            case "[C": array.words[position] = UInt32(truncatingIfNeeded: vm.intOf(value)) & 0xFFFF
            case "[S": array.words[position] = UInt32(truncatingIfNeeded: vm.intOf(value)) & 0xFFFF
            case "[I": array.words[position] = UInt32(bitPattern: vm.intOf(value))
            case "[J":
                let bits = UInt64(bitPattern: vm.longOf(value))
                array.words[position] = UInt32(bits & 0xFFFF_FFFF)
                if array.wordsPerElement == 2, position + 1 < array.words.count {
                    array.words[position + 1] = UInt32(bits >> 32)
                }
            case "[F":
                let bits = vm.broadFloatValue(value).bitPattern
                array.words[position] = UInt32(bits)
            case "[D":
                let bits = vm.doubleOf(value).bitPattern
                array.words[position] = UInt32(bits & 0xFFFF_FFFF)
                if array.wordsPerElement == 2, position + 1 < array.words.count {
                    array.words[position + 1] = UInt32(bits >> 32)
                }
            default: array.words[position] = value
            }
            return .void
        }
    }
}
