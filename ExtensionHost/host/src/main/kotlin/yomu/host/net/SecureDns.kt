package yomu.host.net

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.URI
import java.net.UnknownHostException
import java.net.spi.InetAddressResolver
import java.net.spi.InetAddressResolver.LookupPolicy
import java.net.spi.InetAddressResolverProvider
import java.util.concurrent.ConcurrentHashMap
import java.util.stream.Stream

/**
 * DNS over HTTPS for everything the host loads, when the person chose a provider: names are then looked
 * up with it instead of the network's DNS, which some networks use to block sites. Java calls the
 * resolver for every name (META-INF/services), so extensions' own clients use it too.
 */
object SecureDns {
    /** Providers by address, so that finding the provider needs no DNS itself. */
    private val endpoints = mapOf(
        "cloudflare" to "https://1.1.1.1/dns-query",
        "google" to "https://8.8.8.8/dns-query",
        "adguard" to "https://94.140.14.140/dns-query",
    )

    private class Answer(val addresses: List<InetAddress>, val expires: Long)

    private val cache = ConcurrentHashMap<String, Answer>()

    @Volatile
    private var endpoint: String? = null

    fun use(provider: String) {
        require(provider.isEmpty() || provider in endpoints) { "Unknown DNS provider '$provider'." }
        endpoint = endpoints[provider]
        cache.clear()
    }

    /** The name's addresses, or null to look it up the usual way. */
    fun lookup(host: String): List<InetAddress>? {
        val endpoint = endpoint ?: return null
        val name = host.trimEnd('.').lowercase()
        if ('.' !in name || name.endsWith(".local") || name.endsWith(".localhost")) return null
        cache[name]?.takeIf { it.expires > System.currentTimeMillis() }?.let { return it.addresses }
        val records = try {
            query(endpoint, name, TYPE_A).ifEmpty { query(endpoint, name, TYPE_AAAA) }
        } catch (_: Exception) {
            return null // the provider can't be reached
        }
        if (records.isEmpty()) throw UnknownHostException(host)
        val addresses = records.map { InetAddress.getByAddress(host, it.data) }
        val seconds = records.minOf { it.ttl }.coerceIn(30, 3600)
        cache[name] = Answer(addresses, System.currentTimeMillis() + seconds * 1000)
        return addresses
    }

    private class Record(val data: ByteArray, val ttl: Long)

    private const val TYPE_A = 1
    private const val TYPE_AAAA = 28

    private fun query(endpoint: String, name: String, type: Int): List<Record> {
        val connection = URI(endpoint).toURL().openConnection() as HttpURLConnection
        connection.connectTimeout = 5000
        connection.readTimeout = 5000
        connection.requestMethod = "POST"
        connection.doOutput = true
        connection.setRequestProperty("Content-Type", "application/dns-message")
        connection.setRequestProperty("Accept", "application/dns-message")
        connection.outputStream.use { it.write(message(name, type)) }
        if (connection.responseCode != 200) error("HTTP ${connection.responseCode}")
        return parse(connection.inputStream.use { it.readBytes() }, type)
    }

    /** A DNS question (RFC 1035) for one name. */
    private fun message(name: String, type: Int): ByteArray {
        val out = ByteArrayOutputStream()
        // No ID (answers stay cacheable), recursion desired, one question.
        out.write(byteArrayOf(0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0))
        for (label in java.net.IDN.toASCII(name).split('.')) {
            val bytes = label.toByteArray(Charsets.US_ASCII)
            require(bytes.size in 1..63) { "Not a host name: $name" }
            out.write(bytes.size)
            out.write(bytes)
        }
        out.write(byteArrayOf(0, 0, type.toByte(), 0, 1))
        return out.toByteArray()
    }

    private fun parse(reply: ByteArray, type: Int): List<Record> {
        fun u16(at: Int) = ((reply[at].toInt() and 0xff) shl 8) or (reply[at + 1].toInt() and 0xff)
        fun skipName(from: Int): Int {
            var at = from
            while (true) {
                val length = reply[at].toInt() and 0xff
                if (length == 0) return at + 1
                if (length >= 0xc0) return at + 2
                at += length + 1
            }
        }
        // 3 is "no such name": an empty answer.
        if (reply[3].toInt() and 0x0f !in setOf(0, 3)) error("DNS error")
        var at = 12
        repeat(u16(4)) { at = skipName(at) + 4 }
        val records = mutableListOf<Record>()
        repeat(u16(6)) {
            at = skipName(at)
            val recordType = u16(at)
            val ttl = (u16(at + 4).toLong() shl 16) or u16(at + 6).toLong()
            val length = u16(at + 8)
            at += 10
            if (recordType == type) records += Record(reply.copyOfRange(at, at + length), ttl)
            at += length
        }
        return records
    }

    /** Reads a fixed reply: an alias, then its address. */
    fun selfTest(): List<String> {
        val question = message("a.example", TYPE_A)
        val header = byteArrayOf(0, 0, 0x81.toByte(), 0x80.toByte(), 0, 1, 0, 2, 0, 0, 0, 0)
        val alias = byteArrayOf(0xc0.toByte(), 12, 0, 5, 0, 1, 0, 0, 0, 60, 0, 4, 1, 'b'.code.toByte(), 0xc0.toByte(), 14)
        val address = byteArrayOf(0xc0.toByte(), 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192.toByte(), 0, 2, 7)
        return parse(header + question.copyOfRange(12, question.size) + alias + address, TYPE_A)
            .map { InetAddress.getByAddress(it.data).hostAddress }
    }
}

/** Makes [SecureDns] Java's resolver; with no provider chosen, names are looked up as always. */
class SecureDnsProvider : InetAddressResolverProvider() {
    override fun name() = "Yomu"

    override fun get(configuration: Configuration): InetAddressResolver {
        val usual = configuration.builtinResolver()
        return object : InetAddressResolver {
            override fun lookupByName(host: String, policy: LookupPolicy): Stream<InetAddress> =
                SecureDns.lookup(host)?.stream() ?: usual.lookupByName(host, policy)

            override fun lookupByAddress(address: ByteArray): String = usual.lookupByAddress(address)
        }
    }
}
