package yomu.host.net

import yomu.host.NativeServices
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import java.net.InetSocketAddress
import java.net.SocketTimeoutException
import java.util.Base64
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SNIHostName
import javax.net.ssl.SSLSocket

/**
 * Stands in for the app's TLS calls on a desktop, with the JDK's own sockets, so [NativeTls] can be
 * tried here: `yomu-host tlsTest urls=<url,url>`. It answers the calls as the app does.
 */
class JavaTlsBackend : NativeServices.TlsBackend {
    private val jdk = NativeTls.jdkContext().apply { init(null, null, null) }.socketFactory
    private val sockets = ConcurrentHashMap<Long, SSLSocket>()
    private val next = AtomicLong(1)

    override fun open(address: String, port: Int, serverName: String, alpn: String, timeoutMillis: Int): String =
        try {
            val raw = java.net.Socket().apply { connect(InetSocketAddress(address, port), timeoutMillis) }
            val socket = jdk.createSocket(raw, serverName, port, true) as SSLSocket
            socket.sslParameters = socket.sslParameters.apply {
                serverNames = listOf(SNIHostName(serverName))
                applicationProtocols = alpn.split(',').filter { it.isNotEmpty() }.toTypedArray()
                endpointIdentificationAlgorithm = "HTTPS"
            }
            socket.startHandshake()
            val session = socket.session
            val certificates = session.peerCertificates.joinToString(",") { Base64.getEncoder().encodeToString(it.encoded) }
            val version = mapOf("TLSv1.3" to 0x0304, "TLSv1.2" to 0x0303)[session.protocol] ?: 0
            val suite = mapOf("TLS_AES_128_GCM_SHA256" to 0x1301, "TLS_AES_256_GCM_SHA384" to 0x1302)[session.cipherSuite] ?: 0xC02F
            val handle = next.getAndIncrement()
            opened.incrementAndGet()
            sockets[handle] = socket
            "$handle\t$version\t$suite\t${socket.applicationProtocol.orEmpty()}\t$certificates"
        } catch (e: Exception) {
            "!${e.message ?: e.javaClass.simpleName}"
        }

    override fun read(handle: Long, buffer: ByteArray, offset: Int, length: Int, timeoutMillis: Int): Int {
        val socket = sockets[handle] ?: return -1
        return try {
            socket.soTimeout = timeoutMillis
            val count = socket.inputStream.read(buffer, offset, length)
            if (count < 0) -1 else count
        } catch (_: SocketTimeoutException) {
            -2
        } catch (_: Exception) {
            if (socket.isClosed) -1 else -3
        }
    }

    override fun write(handle: Long, buffer: ByteArray, offset: Int, length: Int): Int {
        val socket = sockets[handle] ?: return -1
        return try {
            socket.outputStream.write(buffer, offset, length)
            socket.outputStream.flush()
            0
        } catch (_: Exception) {
            -1
        }
    }

    override fun close(handle: Long) {
        sockets.remove(handle)?.close()
    }

    companion object {
        /** Connections opened through the stand-in: shows the requests went through [NativeTls]. */
        val opened = AtomicLong()

        /** Fetches [urls] through [NativeTls] over HTTP/2 and HTTP/1.1; returns a line for each. */
        fun check(urls: List<String>): String {
            val lines = mutableListOf<String>()
            for (protocols in listOf(listOf(Protocol.HTTP_2, Protocol.HTTP_1_1), listOf(Protocol.HTTP_1_1))) {
                val client = OkHttpClient.Builder()
                    .protocols(protocols)
                    .readTimeout(20, TimeUnit.SECONDS)
                    .build()
                for (url in urls) {
                    val line = runCatching {
                        // Twice: the second request reuses the pooled connection.
                        (1..2).joinToString(" ") {
                            client.newCall(Request.Builder().url(url).build()).execute().use { response ->
                                val body = response.body.bytes()
                                "${response.code} ${response.protocol} ${body.size}B"
                            }
                        }
                    }.getOrElse { "failed: $it" }
                    lines += "$url [${protocols.joinToString("+")}] $line"
                }
                client.connectionPool.evictAll()
            }
            lines += "TLS connections opened through NativeTls: ${opened.get()}"
            return lines.joinToString("\n")
        }
    }
}
