package yomu.host

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import yomu.host.api.HostApi
import java.io.File
import java.io.FileDescriptor
import java.io.FileOutputStream
import java.io.PrintStream
import kotlin.system.exitProcess

private const val USAGE = """
Yomu extension host (desktop test harness)

Usage: yomu-host [--data <dir>] [--log-web-view] <method> [key=value ...]

Methods and their parameters:
  repo       url=<repo index URL>                   list a repo's extensions
  install    repo=<repo index URL> package=<pkg> [trust=true]
  uninstall  package=<pkg>
  installed                                          list installed extensions
  sources    [package=<pkg>]                         sources and their ids
  popular    source=<id> [page=1]
  latest     source=<id> [page=1]
  search     source=<id> query=<text> [page=1] [filters=<JSON from filters>]
  filters    source=<id>                             the source's search filters
  details    source=<id> url=<entry url> [title=<title>]
  chapters   source=<id> url=<manga url> [title=<title>]   manga only
  pages      source=<id> url=<chapter url>           manga only
  image      source=<id> index=<n> url=<page url> [imageUrl=<page imageUrl>]
                                                     downloads one page image into the cache
  cover      source=<id> url=<thumbnail URL>         downloads a cover through the extension
  episodes   source=<id> url=<anime url>             anime only
  videos     source=<id> url=<episode url>           anime only
  selfTest                                           checks the host without any extension
  tlsTest    urls=<url,url>                          fetches through the app's TLS path, the JDK standing in

Data (installed extensions, emulated app files) goes in ./host-data unless --data is given.
"""

fun main(args: Array<String>) {
    var rest = args.toList()
    var dataDir = File("host-data")
    if (rest.firstOrNull() == "--data") {
        dataDir = File(rest.getOrNull(1) ?: usage())
        rest = rest.drop(2)
    }
    if (rest.firstOrNull() == "--log-web-view") {
        // No browser here: web views get made, and what they'd ask the app is printed.
        NativeServices.webViewForTests = { command, params -> System.err.println("web view: $command ${params.take(2000)}") }
        rest = rest.drop(1)
    }
    val method = rest.firstOrNull() ?: usage()
    if (method == "help" || method == "--help") usage(0)

    val params = rest.drop(1).associate { arg ->
        val key = arg.substringBefore('=', missingDelimiterValue = "")
        if (key.isEmpty()) usage()
        key to JsonPrimitive(arg.substringAfter('='))
    }

    // Only the JSON result goes to stdout. Anything else printed (library banners, extensions'
    // println) is sent to stderr. UTF-8 regardless of the console code page.
    val resultOut = PrintStream(FileOutputStream(FileDescriptor.out), true, Charsets.UTF_8)
    System.setOut(System.err)

    if (method == "tlsTest") {
        // tlsTest urls=<url,url>: fetches through NativeTls, with the JDK standing in for the app's TLS.
        NativeServices.tlsForTests = yomu.host.net.JavaTlsBackend()
        HostRuntime.start(dataDir)
        HostRuntime.awaitReady()
        val urls = params["urls"]?.content?.split(',')?.map { it.trim() } ?: usage()
        resultOut.println(yomu.host.net.JavaTlsBackend.check(urls))
        exitProcess(0)
    }

    HostRuntime.start(dataDir)
    HostRuntime.awaitReady()

    if (method == "sweep") {
        // sweep repos=<url,url> [langs=en,all] [limit=N] [shard=i/n] [threads=8] [timeout=180] [out=sweep.jsonl]
        val p = params.mapValues { it.value.content }
        val out = File(p["out"] ?: "sweep.jsonl")
        val shard = p["shard"]?.let { text ->
            val parts = text.split('/')
            if (parts.size != 2) usage()
            val start = parts[0].toIntOrNull() ?: usage()
            val count = parts[1].toIntOrNull() ?: usage()
            if (count <= 0 || start !in 0 until count) usage()
            start to count
        }
        Sweep.run(
            repoUrls = p["repos"]?.split(',')?.map { it.trim() } ?: usage(),
            langs = p["langs"]?.split(',')?.map { it.trim() }?.toSet(),
            limit = p["limit"]?.toInt(),
            threads = p["threads"]?.toInt() ?: 8,
            timeoutSeconds = p["timeout"]?.toLong() ?: 180,
            out = out,
            packages = p["packages"]?.split(',')?.map { it.trim() }?.toSet(),
            shard = shard,
        )
        val results = out.readLines().filter { it.isNotBlank() }.map { Json.decodeFromString<Sweep.Result>(it) }
        resultOut.println(Sweep.summarize(results))
        exitProcess(0)
    }

    val result = HostApi.call(method, JsonObject(params).toString())

    val pretty = Json { prettyPrint = true }
    val element = Json.parseToJsonElement(result)
    resultOut.println(pretty.encodeToString(JsonElement.serializer(), element))

    val failed = (element as? JsonObject)?.containsKey("error") == true
    // Extensions can leave non-daemon threads running (OkHttp, NanoHTTPD); don't wait for them.
    exitProcess(if (failed) 1 else 0)
}

private fun usage(code: Int = 2): Nothing {
    System.err.println(USAGE.trimIndent())
    exitProcess(code)
}
