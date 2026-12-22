import Foundation
import Network
import Security

/// TLS for the extension host (nobuyomi.host.net.NativeTls), on Apple's Network framework: the
/// handshake, certificate checks and protocol choice are iOS's own, the ones Safari's requests show,
/// instead of Java's, which sites behind bot checks tell apart. The host still picks the address
/// (its DNS settings keep working); the app only makes the encrypted connection to it.
nonisolated enum HostTls {
    /// Lets the host use these connections. Call before the runtime starts.
    static func install() {
        nobu_set_tls_handlers(hostTlsOpen, hostTlsRead, hostTlsWrite, hostTlsClose)
    }
}

// The handlers, called on Java threads (NobuHostServices.c). Each may block that thread.

nonisolated private func hostTlsOpen(
    _ address: UnsafePointer<CChar>?,
    _ port: Int32,
    _ serverName: UnsafePointer<CChar>?,
    _ alpn: UnsafePointer<CChar>?,
    _ timeoutMillis: Int32
) -> UnsafeMutablePointer<CChar>? {
    guard let address, let serverName else { return strdup("!no address") }
    let protocols = alpn.map { String(cString: $0).split(separator: ",").map(String.init) } ?? []
    let answer = TlsConnection.open(
        address: String(cString: address),
        port: Int(port),
        serverName: String(cString: serverName),
        protocols: protocols,
        timeoutMillis: Int(timeoutMillis)
    )
    return strdup(answer)
}

nonisolated private func hostTlsRead(
    _ handle: Int64,
    _ buffer: UnsafeMutableRawPointer?,
    _ length: Int32,
    _ timeoutMillis: Int32
) -> Int32 {
    guard let buffer, let connection = TlsConnection.find(handle) else { return TlsConnection.failedRead }
    return Int32(connection.read(into: buffer, length: Int(length), timeoutMillis: Int(timeoutMillis)))
}

nonisolated private func hostTlsWrite(_ handle: Int64, _ buffer: UnsafeRawPointer?, _ length: Int32) -> Int32 {
    guard let buffer, let connection = TlsConnection.find(handle) else { return -1 }
    return connection.write(buffer, length: Int(length)) ? 0 : -1
}

nonisolated private func hostTlsClose(_ handle: Int64) {
    TlsConnection.close(handle)
}

/// One connection. Bytes are received ahead of the reader, up to `readAhead`, and handed over as
/// Java reads them; reads and writes wait on Java's threads, never on the connection's queue.
nonisolated private final class TlsConnection: @unchecked Sendable {
    static let failedRead: Int32 = -3
    private static let endedRead = -1
    private static let timedOutRead = -2

    private static let readAhead = 512 * 1024
    private static let receiveSize = 64 * 1024
    /// How long a write may wait for the connection to take the bytes.
    private static let writeTimeoutMillis = 120_000

    private static let registryLock = NSLock()
    nonisolated(unsafe) private static var registry: [Int64: TlsConnection] = [:]
    nonisolated(unsafe) private static var lastHandle: Int64 = 0

    private let connection: NWConnection
    private let queue: DispatchQueue
    /// Guards everything below and wakes waiting readers.
    private let condition = NSCondition()
    private var received: [Data] = []
    private var offset = 0
    private var buffered = 0
    private var receiving = false
    private var ended = false
    private var failed = false
    private var closed = false

    private init(connection: NWConnection, queue: DispatchQueue) {
        self.connection = connection
        self.queue = queue
    }

    // MARK: Handles

    /// Connects and returns the handle and what was agreed, or "!" and why it failed.
    static func open(address: String, port: Int, serverName: String, protocols: [String], timeoutMillis: Int) -> String {
        guard (1...Int(UInt16.max)).contains(port), let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return "!bad port \(port)"
        }
        let queue = DispatchQueue(label: "nobuyomi.host-tls")
        let connection = NWConnection(
            host: NWEndpoint.Host(address),
            port: endpointPort,
            using: parameters(serverName: serverName, protocols: protocols, timeoutMillis: timeoutMillis, queue: queue)
        )
        let tls = TlsConnection(connection: connection, queue: queue)
        if let reason = tls.start(timeoutMillis: timeoutMillis) {
            return "!" + reason
        }
        let details = tls.agreed()
        registryLock.lock()
        lastHandle += 1
        let handle = lastHandle
        registry[handle] = tls
        registryLock.unlock()
        return "\(handle)\t\(details)"
    }

    static func find(_ handle: Int64) -> TlsConnection? {
        registryLock.lock()
        defer { registryLock.unlock() }
        return registry[handle]
    }

    static func close(_ handle: Int64) {
        registryLock.lock()
        let tls = registry.removeValue(forKey: handle)
        registryLock.unlock()
        tls?.close()
    }

    /// TLS for `serverName` (its name is sent and its certificate checked against it, whatever the
    /// address), over TCP that gives up after `timeoutMillis`.
    private static func parameters(serverName: String, protocols: [String], timeoutMillis: Int, queue: DispatchQueue) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_tls_server_name(options, serverName)
        for name in protocols {
            sec_protocol_options_add_tls_application_protocol(options, name)
        }
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, serverName as CFString))
            complete(SecTrustEvaluateWithError(trust, nil))
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = max(1, (timeoutMillis + 999) / 1000)
        return NWParameters(tls: tls, tcp: tcp)
    }

    // MARK: Connecting

    /// Starts the connection and waits for the handshake; returns why it failed, or nil.
    private func start(timeoutMillis: Int) -> String? {
        let outcome = TlsOutcome()
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                outcome.finish(nil)
            case let .waiting(error):
                // Couldn't connect: Java's TLS gets its go rather than waiting for a better network.
                outcome.finish(Self.describe(error))
            case let .failed(error):
                outcome.finish(Self.describe(error))
                self?.lost()
            case .cancelled:
                outcome.finish("cancelled")
                self?.lost()
            default:
                break
            }
        }
        connection.start(queue: queue)
        guard outcome.wait(milliseconds: max(timeoutMillis, 1)) else {
            connection.cancel()
            return "timed out"
        }
        if let reason = outcome.reason {
            connection.cancel()
            return reason
        }
        condition.lock()
        receiveMore()
        condition.unlock()
        return nil
    }

    /// "version<TAB>cipher suite<TAB>agreed protocol<TAB>certificates", as NativeTls.kt reads it.
    private func agreed() -> String {
        queue.sync {
            guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else {
                return "0\t0\t\t"
            }
            let security = metadata.securityProtocolMetadata
            let version = sec_protocol_metadata_get_negotiated_tls_protocol_version(security).rawValue
            let suite = sec_protocol_metadata_get_negotiated_tls_ciphersuite(security).rawValue
            let agreed = sec_protocol_metadata_get_negotiated_protocol(security).map { String(cString: $0) } ?? ""
            let chain = PeerCertificates()
            _ = sec_protocol_metadata_access_peer_certificate_chain(security) { certificate in
                let reference = sec_certificate_copy_ref(certificate).takeRetainedValue()
                chain.add((SecCertificateCopyData(reference) as Data).base64EncodedString())
            }
            return "\(version)\t\(suite)\t\(agreed)\t\(chain.joined)"
        }
    }

    // MARK: Reading and writing

    /// Asks for more bytes unless a receive is out, the stream is over or the reader is far behind.
    /// Call with `condition` locked.
    private func receiveMore() {
        guard !receiving, !ended, !failed, !closed, buffered < Self.readAhead else { return }
        receiving = true
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.receiveSize) { [self] data, _, isComplete, error in
            condition.lock()
            receiving = false
            if let data, !data.isEmpty {
                received.append(data)
                buffered += data.count
            }
            if isComplete { ended = true }
            if error != nil { failed = true }
            receiveMore()
            condition.broadcast()
            condition.unlock()
        }
    }

    /// Copies up to `length` received bytes: the count, or `endedRead`, `timedOutRead`, `failedRead`.
    func read(into buffer: UnsafeMutableRawPointer, length: Int, timeoutMillis: Int) -> Int {
        guard length > 0 else { return 0 }
        let deadline = timeoutMillis > 0 ? Date(timeIntervalSinceNow: Double(timeoutMillis) / 1000) : nil
        condition.lock()
        defer { condition.unlock() }
        while buffered == 0 {
            if closed || failed { return Int(Self.failedRead) }
            if ended { return Self.endedRead }
            receiveMore()
            if let deadline {
                if !condition.wait(until: deadline), buffered == 0 { return Self.timedOutRead }
            } else {
                condition.wait()
            }
        }
        var copied = 0
        while copied < length, let first = received.first {
            let count = min(length - copied, first.count - offset)
            first.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress {
                    (buffer + copied).copyMemory(from: base + offset, byteCount: count)
                }
            }
            copied += count
            offset += count
            if offset == first.count {
                received.removeFirst()
                offset = 0
            }
        }
        buffered -= copied
        receiveMore()
        return copied
    }

    /// Sends `length` bytes and waits until the connection has taken them.
    func write(_ bytes: UnsafeRawPointer, length: Int) -> Bool {
        guard length > 0 else { return true }
        condition.lock()
        let usable = !closed && !failed
        condition.unlock()
        guard usable else { return false }
        let outcome = TlsOutcome()
        connection.send(content: Data(bytes: bytes, count: length), completion: .contentProcessed { error in
            outcome.finish(error.map(Self.describe))
        })
        return outcome.wait(milliseconds: Self.writeTimeoutMillis) && outcome.reason == nil
    }

    private func close() {
        condition.lock()
        closed = true
        condition.broadcast()
        condition.unlock()
        connection.cancel()
    }

    /// The connection failed or was cancelled: waiting readers return.
    private func lost() {
        condition.lock()
        failed = true
        condition.broadcast()
        condition.unlock()
    }

    /// An error as plain ASCII, for the Java side's message.
    private static func describe(_ error: NWError) -> String {
        String(String(describing: error).unicodeScalars.filter(\.isASCII))
    }
}

/// The first answer to a wait: nil when it worked, else why not.
nonisolated private final class TlsOutcome: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var finished = false
    private var failure: String?

    var reason: String? {
        lock.lock()
        defer { lock.unlock() }
        return failure
    }

    func finish(_ reason: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        failure = reason
        done.signal()
    }

    /// Whether an answer came within `milliseconds`.
    func wait(milliseconds: Int) -> Bool {
        done.wait(timeout: .now() + .milliseconds(milliseconds)) == .success
    }
}

/// A server's certificates, base64 DER, in order.
nonisolated private final class PeerCertificates: @unchecked Sendable {
    private var items: [String] = []

    func add(_ certificate: String) {
        items.append(certificate)
    }

    var joined: String {
        items.joined(separator: ",")
    }
}
