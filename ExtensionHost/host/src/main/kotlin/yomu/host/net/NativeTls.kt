package yomu.host.net

import yomu.host.NativeServices
import java.io.ByteArrayInputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.net.InetAddress
import java.net.Socket
import java.net.SocketAddress
import java.net.SocketException
import java.net.SocketTimeoutException
import java.security.Principal
import java.security.Provider
import java.security.SecureRandom
import java.security.Security
import java.security.cert.Certificate
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Base64
import javax.net.ssl.HandshakeCompletedListener
import javax.net.ssl.KeyManager
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLContextSpi
import javax.net.ssl.SSLEngine
import javax.net.ssl.SSLParameters
import javax.net.ssl.SSLPeerUnverifiedException
import javax.net.ssl.SSLServerSocketFactory
import javax.net.ssl.SSLSession
import javax.net.ssl.SSLSessionContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.TrustManager

/**
 * TLS through the app's networking (Apple's Network framework) instead of Java's, on iOS. Sites behind
 * Cloudflare often refuse or challenge Java's TLS, which no browser sends, and accept Apple's, which
 * Safari and every app send. OkHttp still does the HTTP over these sockets, so extensions' clients,
 * interceptors and cookies work as before.
 *
 * It takes over `SSLContext.getInstance("TLS")`, which OkHttp asks for when a client doesn't bring its
 * own socket factory, so extensions' own clients use it too. A context set up with a trust manager of
 * an extension's own (one that accepts any certificate, say) stays Java's.
 */
object NativeTls {
    /** Off when the person turned it off in the app. Read at every connection. */
    @Volatile
    var enabled = true

    /** Installs the provider, once the app registered its natives. */
    fun install() {
        if (!NativeServices.hasTlsBackend || Security.getProvider(PROVIDER) != null) return
        Security.insertProviderAt(NativeTlsProvider(), 1)
    }

    internal const val PROVIDER = "YomuNativeTls"

    /** The JDK's own TLS, for what isn't a plain client connection and when Apple's handshake fails. */
    internal fun jdkContext(): SSLContext =
        Security.getProviders()
            .filter { it.name != PROVIDER && it.getService("SSLContext", "TLS") != null }
            .firstNotNullOf { runCatching { SSLContext.getInstance("TLS", it) }.getOrNull() }

    /** Names a connection's TLS version, from its number in the handshake. */
    internal fun versionName(number: Int): String =
        when (number) {
            0x0304 -> "TLSv1.3"
            0x0303 -> "TLSv1.2"
            0x0302 -> "TLSv1.1"
            0x0301 -> "TLSv1"
            else -> "TLSv1.2"
        }

    /** Names a cipher suite as Java does, from its number; OkHttp accepts names it doesn't know. */
    internal fun suiteName(number: Int): String =
        SUITES[number] ?: "TLS_UNKNOWN_0x%04X".format(number)

    private val SUITES = mapOf(
        0x1301 to "TLS_AES_128_GCM_SHA256",
        0x1302 to "TLS_AES_256_GCM_SHA384",
        0x1303 to "TLS_CHACHA20_POLY1305_SHA256",
        0xC02B to "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256",
        0xC02C to "TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384",
        0xC02F to "TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256",
        0xC030 to "TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384",
        0xCCA9 to "TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256",
        0xCCA8 to "TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256",
        0xC009 to "TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA",
        0xC00A to "TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA",
        0xC013 to "TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA",
        0xC014 to "TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA",
        0x009C to "TLS_RSA_WITH_AES_128_GCM_SHA256",
        0x009D to "TLS_RSA_WITH_AES_256_GCM_SHA384",
        0x002F to "TLS_RSA_WITH_AES_128_CBC_SHA",
        0x0035 to "TLS_RSA_WITH_AES_256_CBC_SHA",
    )
}

class NativeTlsProvider : Provider(NativeTls.PROVIDER, "1.0", "TLS through the app's networking") {
    init {
        put("SSLContext.TLS", NativeTlsContext::class.java.name)
    }
}

/** The "TLS" context: client sockets from Apple's TLS; everything else is the JDK's. */
class NativeTlsContext : SSLContextSpi() {
    private val jdk = NativeTls.jdkContext()
    private var platformTrust = true

    override fun engineInit(keys: Array<out KeyManager>?, trust: Array<out TrustManager>?, random: SecureRandom?) {
        jdk.init(keys, trust, random)
        // Apple checks certificates against the system's roots, like the JDK's default trust manager.
        // Client certificates or a trust manager of the extension's own need Java's TLS.
        platformTrust = keys.isNullOrEmpty() && (trust == null || trust.all { it.javaClass.name.startsWith("sun.security.") })
    }

    override fun engineGetSocketFactory(): SSLSocketFactory =
        if (platformTrust) NativeTlsSocketFactory(jdk.socketFactory) else jdk.socketFactory

    override fun engineGetServerSocketFactory(): SSLServerSocketFactory = jdk.serverSocketFactory

    override fun engineCreateSSLEngine(): SSLEngine = jdk.createSSLEngine()

    override fun engineCreateSSLEngine(host: String?, port: Int): SSLEngine = jdk.createSSLEngine(host, port)

    override fun engineGetServerSessionContext(): SSLSessionContext = jdk.serverSessionContext

    override fun engineGetClientSessionContext(): SSLSessionContext = jdk.clientSessionContext
}

/** Wraps sockets OkHttp already connected to the site; anything else goes to the JDK's factory. */
class NativeTlsSocketFactory(private val jdk: SSLSocketFactory) : SSLSocketFactory() {
    override fun getDefaultCipherSuites(): Array<String> = jdk.defaultCipherSuites

    override fun getSupportedCipherSuites(): Array<String> = jdk.supportedCipherSuites

    override fun createSocket(socket: Socket, host: String, port: Int, autoClose: Boolean): Socket =
        // A different port means a proxy in between, which Apple's connection wouldn't go through.
        if (NativeTls.enabled && NativeServices.hasTlsBackend && socket.isConnected && socket.port == port) {
            NativeTlsSocket(socket, host, port, autoClose, jdk)
        } else {
            jdk.createSocket(socket, host, port, autoClose)
        }

    override fun createSocket(host: String, port: Int): Socket = jdk.createSocket(host, port)

    override fun createSocket(host: String, port: Int, localHost: InetAddress, localPort: Int): Socket =
        jdk.createSocket(host, port, localHost, localPort)

    override fun createSocket(host: InetAddress, port: Int): Socket = jdk.createSocket(host, port)

    override fun createSocket(address: InetAddress, port: Int, localAddress: InetAddress, localPort: Int): Socket =
        jdk.createSocket(address, port, localAddress, localPort)
}

/**
 * A TLS connection the app made with Apple's Network framework, to the address OkHttp connected [raw]
 * to (so DNS over HTTPS still decides where), with [host] as the server name. [raw] isn't used for the
 * data: it is kept for OkHttp's bookkeeping and closed with this socket. When Apple's handshake fails,
 * Java's TLS runs over [raw] instead and this socket passes everything to it.
 */
internal class NativeTlsSocket(
    private val raw: Socket,
    private val host: String,
    private val port: Int,
    private val autoClose: Boolean,
    private val jdk: SSLSocketFactory,
) : SSLSocket() {
    @Volatile private var handle = 0L
    @Volatile private var closed = false
    @Volatile private var inputShut = false
    @Volatile private var outputShut = false
    @Volatile private var timeout = 0
    @Volatile private var fallback: SSLSocket? = null
    private var parameters = SSLParameters(SUPPORTED_SUITES, SUPPORTED_PROTOCOLS)
    private var session: NativeTlsSession? = null
    private var protocol: String? = null

    @Synchronized
    override fun startHandshake() {
        fallback?.let { return it.startHandshake() }
        if (handle != 0L) return
        if (closed) throw SocketException("Socket is closed")
        val alpn = parameters.applicationProtocols.orEmpty().joinToString(",")
        val address = raw.inetAddress?.hostAddress?.substringBefore('%') ?: host
        val answer = NativeServices.openTls(address, port, host, alpn, HANDSHAKE_TIMEOUT_MS)
        if (answer.startsWith("!")) {
            useJavaTls(answer.substring(1))
            return
        }
        val parts = answer.split('\t')
        val certificates = parts.getOrNull(4).orEmpty().split(',').filter { it.isNotEmpty() }.map {
            CERTIFICATES.generateCertificate(ByteArrayInputStream(Base64.getDecoder().decode(it))) as X509Certificate
        }
        handle = parts[0].toLong()
        protocol = parts.getOrNull(3).orEmpty()
        session = NativeTlsSession(
            host = host,
            port = port,
            protocol = NativeTls.versionName(parts.getOrNull(1)?.toIntOrNull() ?: 0),
            cipherSuite = NativeTls.suiteName(parts.getOrNull(2)?.toIntOrNull() ?: 0),
            peerCertificates = certificates.toTypedArray(),
        )
    }

    /** Apple's handshake failed ([reason]): Java's TLS gets a go on the same connection. */
    private fun useJavaTls(reason: String) {
        val socket = try {
            jdk.createSocket(raw, host, port, autoClose) as SSLSocket
        } catch (e: IOException) {
            throw SocketException("TLS failed: $reason").apply { addSuppressed(e) }
        }
        socket.sslParameters = parameters
        socket.soTimeout = timeout
        fallback = socket
        socket.startHandshake()
    }

    private fun openHandle(): Long {
        if (closed) throw SocketException("Socket closed")
        if (handle == 0L) startHandshake()
        return handle
    }

    private val input = object : InputStream() {
        override fun read(): Int {
            val one = ByteArray(1)
            return if (read(one, 0, 1) <= 0) -1 else one[0].toInt() and 0xff
        }

        override fun read(buffer: ByteArray, offset: Int, length: Int): Int {
            if (length == 0) return 0
            if (inputShut) return -1
            val handle = openHandle()
            val count = NativeServices.readTls(handle, buffer, offset, length, timeout)
            return when {
                count > 0 -> count
                closed -> throw SocketException("Socket closed")
                count == READ_TIMED_OUT -> throw SocketTimeoutException("Read timed out")
                count == READ_ENDED -> -1
                else -> throw SocketException("Connection reset")
            }
        }

        override fun close() = this@NativeTlsSocket.close()
    }

    private val output = object : OutputStream() {
        override fun write(byte: Int) = write(byteArrayOf(byte.toByte()), 0, 1)

        override fun write(buffer: ByteArray, offset: Int, length: Int) {
            if (length == 0) return
            if (outputShut) throw SocketException("Socket output is shut down")
            if (NativeServices.writeTls(openHandle(), buffer, offset, length) != 0) {
                throw SocketException(if (closed) "Socket closed" else "Connection reset")
            }
        }

        override fun close() = this@NativeTlsSocket.close()
    }

    override fun getInputStream(): InputStream = fallback?.inputStream ?: input

    override fun getOutputStream(): OutputStream = fallback?.outputStream ?: output

    override fun close() {
        if (closed) return
        closed = true
        fallback?.close()
        val open = handle
        if (open != 0L) NativeServices.closeTls(open)
        if (autoClose) raw.close()
    }

    override fun isClosed(): Boolean = closed

    override fun isConnected(): Boolean = raw.isConnected

    override fun isBound(): Boolean = raw.isBound

    override fun isInputShutdown(): Boolean = fallback?.isInputShutdown ?: inputShut

    override fun isOutputShutdown(): Boolean = fallback?.isOutputShutdown ?: outputShut

    override fun shutdownInput() {
        fallback?.let { return it.shutdownInput() }
        inputShut = true
    }

    override fun shutdownOutput() {
        fallback?.let { return it.shutdownOutput() }
        outputShut = true
    }

    override fun setSoTimeout(timeout: Int) {
        this.timeout = timeout
        fallback?.soTimeout = timeout
    }

    override fun getSoTimeout(): Int = timeout

    override fun getInetAddress(): InetAddress? = raw.inetAddress

    override fun getPort(): Int = raw.port

    override fun getLocalAddress(): InetAddress = raw.localAddress

    override fun getLocalPort(): Int = raw.localPort

    override fun getRemoteSocketAddress(): SocketAddress? = raw.remoteSocketAddress

    override fun getLocalSocketAddress(): SocketAddress? = raw.localSocketAddress

    override fun setTcpNoDelay(on: Boolean) = raw.setTcpNoDelay(on)

    override fun getTcpNoDelay(): Boolean = raw.tcpNoDelay

    override fun setKeepAlive(on: Boolean) = raw.setKeepAlive(on)

    override fun getKeepAlive(): Boolean = raw.keepAlive

    // ---- SSLSocket ----

    override fun getSupportedCipherSuites(): Array<String> = SUPPORTED_SUITES.clone()

    override fun getEnabledCipherSuites(): Array<String> = parameters.cipherSuites ?: SUPPORTED_SUITES.clone()

    override fun setEnabledCipherSuites(suites: Array<String>) {
        parameters.cipherSuites = suites
    }

    override fun getSupportedProtocols(): Array<String> = SUPPORTED_PROTOCOLS.clone()

    override fun getEnabledProtocols(): Array<String> = parameters.protocols ?: SUPPORTED_PROTOCOLS.clone()

    override fun setEnabledProtocols(protocols: Array<String>) {
        parameters.protocols = protocols
    }

    override fun getSSLParameters(): SSLParameters = fallback?.sslParameters ?: parameters

    override fun setSSLParameters(parameters: SSLParameters) {
        this.parameters = parameters
        fallback?.sslParameters = parameters
    }

    override fun getSession(): SSLSession {
        fallback?.let { return it.session }
        if (handle == 0L && !closed) runCatching { startHandshake() }
        fallback?.let { return it.session }
        return session ?: NativeTlsSession.FAILED
    }

    override fun getHandshakeSession(): SSLSession? = fallback?.handshakeSession ?: session

    /** The protocol agreed in the handshake (ALPN): "" for none, null before the handshake. */
    override fun getApplicationProtocol(): String? = fallback?.applicationProtocol ?: protocol

    override fun getHandshakeApplicationProtocol(): String? = fallback?.handshakeApplicationProtocol ?: protocol

    override fun addHandshakeCompletedListener(listener: HandshakeCompletedListener) {}

    override fun removeHandshakeCompletedListener(listener: HandshakeCompletedListener) {}

    override fun setUseClientMode(mode: Boolean) {
        if (!mode) throw IllegalArgumentException("Only client mode is supported.")
    }

    override fun getUseClientMode(): Boolean = true

    override fun setNeedClientAuth(need: Boolean) {}

    override fun getNeedClientAuth(): Boolean = false

    override fun setWantClientAuth(want: Boolean) {}

    override fun getWantClientAuth(): Boolean = false

    override fun setEnableSessionCreation(flag: Boolean) {}

    override fun getEnableSessionCreation(): Boolean = true

    override fun toString(): String = "NativeTlsSocket[$host:$port${if (fallback != null) ", Java TLS" else ""}]"

    companion object {
        private const val HANDSHAKE_TIMEOUT_MS = 30_000
        private const val READ_ENDED = -1
        private const val READ_TIMED_OUT = -2

        private val CERTIFICATES = CertificateFactory.getInstance("X.509")

        /** What Apple's TLS can agree on; OkHttp checks its connection specs against these. */
        private val SUPPORTED_PROTOCOLS = arrayOf("TLSv1.3", "TLSv1.2")
        private val SUPPORTED_SUITES = arrayOf(
            "TLS_AES_128_GCM_SHA256",
            "TLS_AES_256_GCM_SHA384",
            "TLS_CHACHA20_POLY1305_SHA256",
            "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256",
            "TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256",
            "TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384",
            "TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384",
            "TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256",
            "TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256",
            "TLS_ECDHE_ECDSA_WITH_AES_128_CBC_SHA",
            "TLS_ECDHE_ECDSA_WITH_AES_256_CBC_SHA",
            "TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA",
            "TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA",
            "TLS_RSA_WITH_AES_128_GCM_SHA256",
            "TLS_RSA_WITH_AES_256_GCM_SHA384",
            "TLS_RSA_WITH_AES_128_CBC_SHA",
            "TLS_RSA_WITH_AES_256_CBC_SHA",
        )
    }
}

/** What OkHttp reads after the handshake: the version, the cipher suite and the site's certificates. */
internal class NativeTlsSession(
    private val host: String,
    private val port: Int,
    private val protocol: String,
    private val cipherSuite: String,
    private val peerCertificates: Array<Certificate>,
) : SSLSession {
    private val created = System.currentTimeMillis()
    private val values = HashMap<String, Any>()

    override fun getId(): ByteArray = ByteArray(0)

    override fun getSessionContext(): SSLSessionContext? = null

    override fun getCreationTime(): Long = created

    override fun getLastAccessedTime(): Long = created

    override fun invalidate() {}

    override fun isValid(): Boolean = peerCertificates.isNotEmpty()

    override fun putValue(name: String, value: Any) {
        values[name] = value
    }

    override fun getValue(name: String): Any? = values[name]

    override fun removeValue(name: String) {
        values.remove(name)
    }

    override fun getValueNames(): Array<String> = values.keys.toTypedArray()

    override fun getPeerCertificates(): Array<Certificate> {
        if (peerCertificates.isEmpty()) throw SSLPeerUnverifiedException("No certificates from $host.")
        return peerCertificates.clone()
    }

    override fun getLocalCertificates(): Array<Certificate>? = null

    override fun getPeerPrincipal(): Principal = (getPeerCertificates()[0] as X509Certificate).subjectX500Principal

    override fun getLocalPrincipal(): Principal? = null

    override fun getCipherSuite(): String = cipherSuite

    override fun getProtocol(): String = protocol

    override fun getPeerHost(): String = host

    override fun getPeerPort(): Int = port

    override fun getPacketBufferSize(): Int = 16_709

    override fun getApplicationBufferSize(): Int = 16_384

    companion object {
        val FAILED = NativeTlsSession("", 0, "NONE", "SSL_NULL_WITH_NULL_NULL", emptyArray())
    }
}
