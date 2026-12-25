package yomu.host

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import yomu.host.api.HostApi
import java.io.File
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Runs every extension of one or more repos through the path the app takes (install, browse,
 * details, chapters or episodes, then a page image or the video list) and records where each one
 * stops and why. Goes through HostApi.call with JSON, exactly as the app does.
 */
object Sweep {
    @Serializable
    data class Result(
        val packageName: String,
        val name: String,
        val kind: ExtensionKind,
        val lang: String,
        /** The last stage reached: install, browse, details, items, content, done. */
        val stage: String,
        val ok: Boolean,
        val error: String? = null,
        val errorType: String? = null,
        val millis: Long,
        /** Where the extension failed, as the host reports it. */
        val trace: String? = null,
    )

    private val json = Json { ignoreUnknownKeys = true }

    fun run(
        repoUrls: List<String>,
        langs: Set<String>?,
        limit: Int?,
        threads: Int,
        timeoutSeconds: Long,
        out: File,
        packages: Set<String>? = null,
        shard: Pair<Int, Int>? = null,
    ) {
        // A repository that can't be read is reported and skipped, so one dead address doesn't stop the run.
        // A transient network failure gets a couple more tries before the repository is given up on.
        val repos = repoUrls.mapNotNull { url ->
            var loaded: Pair<String, Repo>? = null
            var lastError: Throwable? = null
            for (attempt in 1..3) {
                runCatching { url to json.decodeFromString<Repo>(call("repo", "url" to url).toString()) }
                    .onSuccess { loaded = it; lastError = null }
                    .onFailure {
                        lastError = it
                        if (attempt < 3) {
                            try {
                                Thread.sleep(1500L * attempt)
                            } catch (_: InterruptedException) {
                                Thread.currentThread().interrupt()
                            }
                        }
                    }
                if (loaded != null) break
            }
            if (loaded == null) System.err.println("Skipping $url: ${lastError?.message}")
            loaded
        }
        val allWork = repos.flatMap { (url, repo) ->
            repo.extensions
                .filter { !it.torrent }
                .filter { packages == null || it.packageName in packages }
                .filter { ext -> langs == null || ext.sources.any { it.lang in langs } }
                .map { url to it }
        }
            // An extension several repos list installs to the same file: test its newest copy once.
            .groupBy { it.second.packageName }
            .map { (_, copies) -> copies.maxBy { it.second.versionCode } }
        // Full sweeps split the work across jobs: shard=i/n keeps entries i, i+n, i+2n and so on.
        val sharded = shard?.let { (part, count) ->
            allWork.filterIndexed { index, _ -> index % count == part }
        } ?: allWork
        val work = if (limit != null) sharded.take(limit) else sharded

        System.err.println("Sweeping ${work.size} extensions with $threads threads")
        // The app runs extension calls on threads with 64 MB stacks; some extensions parse that deeply.
        val counter = java.util.concurrent.atomic.AtomicInteger()
        val pool = Executors.newFixedThreadPool(threads) { task ->
            Thread(null, task, "sweep-${counter.incrementAndGet()}", 64L shl 20)
        }
        val startedAt = java.util.concurrent.atomic.AtomicLongArray(LongArray(work.size) { -1L })
        val futures = work.mapIndexed { index, item ->
            val (repoUrl, ext) = item
            ext to pool.submit(Callable {
                startedAt.set(index, System.nanoTime())
                check(repoUrl, ext, langs)
            })
        }
        // A task's timeout counts from its own start, and the whole run stops after the time all
        // batches could take together: a few hung sites no longer make a sweep wait many times over.
        val batches = maxOf(1, (work.size + threads - 1) / threads)
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(timeoutSeconds * batches)
        out.bufferedWriter().use { writer ->
            for ((index, pair) in futures.withIndex()) {
                val (ext, future) = pair
                val result = try {
                    if (future.isDone) {
                        future.get()
                    } else {
                        val leftNs = deadline - System.nanoTime()
                        val started = startedAt.get(index)
                        val taskLeftNs = if (started < 0) leftNs else started + TimeUnit.SECONDS.toNanos(timeoutSeconds) - System.nanoTime()
                        val waitNs = minOf(leftNs, taskLeftNs)
                        if (waitNs <= 0) {
                            future.cancel(true)
                            Result(ext.packageName, ext.name, ext.kind, langOf(ext, langs), "timeout", false,
                                "No result in $timeoutSeconds s", "Timeout", timeoutSeconds * 1000)
                        } else {
                            future.get(waitNs, TimeUnit.NANOSECONDS)
                        }
                    }
                } catch (e: TimeoutException) {
                    future.cancel(true)
                    Result(ext.packageName, ext.name, ext.kind, langOf(ext, langs), "timeout", false,
                        "No result in $timeoutSeconds s", "Timeout", timeoutSeconds * 1000)
                } catch (e: Exception) {
                    Result(ext.packageName, ext.name, ext.kind, langOf(ext, langs), "crash", false,
                        e.cause?.message ?: e.message, (e.cause ?: e).javaClass.simpleName, 0)
                }
                writer.write(json.encodeToString(result))
                writer.newLine()
                writer.flush()
                System.err.println("${if (result.ok) "ok  " else "FAIL"} ${result.kind} ${result.name}: ${result.stage}${result.error?.let { " - ${it.take(120)}" } ?: ""}")
            }
        }
        pool.shutdownNow()
    }

    private fun langOf(ext: RepoExtension, langs: Set<String>?) =
        ext.sources.firstOrNull { langs == null || it.lang in langs }?.lang ?: ext.sources.firstOrNull()?.lang ?: "?"

    private class StageFailure(val stage: String, val error: String, val type: String, val trace: String? = null) : Exception(error)

    private fun check(repoUrl: String, ext: RepoExtension, langs: Set<String>?): Result {
        val start = System.currentTimeMillis()
        val lang = langOf(ext, langs)
        var stage = "install"
        fun fail(e: StageFailure) = Result(ext.packageName, ext.name, ext.kind, lang, e.stage, false, e.error, e.type,
            System.currentTimeMillis() - start, e.trace)

        return try {
            stage("install") { call("install", "repo" to repoUrl, "package" to ext.packageName, "trust" to "true") }

            stage = "warm"
            val warm = stage(stage) { call("warm", "package" to ext.packageName) }.jsonObject
            if (warm.str("ok") != "true") {
                val detail = listOfNotNull(warm.str("errorType"), warm.str("error")).joinToString(": ")
                throw StageFailure(
                    stage,
                    "Warm-up failed" + if (detail.isEmpty()) "" else " ($detail)",
                    warm.str("errorType") ?: "Warm",
                )
            }
            stage = "browse"
            val sources = stage(stage) { call("sources", "package" to ext.packageName) }.jsonArray
            val source = sources.map { it.jsonObject }.firstOrNull { it.str("lang") == lang } ?: sources.first().jsonObject
            val sourceId = source.str("id")!!
            val pkg = ext.packageName
            stage = "filters"
            stage(stage) { call("filters", "source" to sourceId, "package" to pkg) }
            if (source.str("supportsLatest") == "true") {
                stage = "latest"
                val latest = stage(stage) { call("latest", "source" to sourceId, "package" to pkg, "page" to "1") }.jsonObject["entries"]
                if (latest == null) throw StageFailure(stage, "No latest list", "Empty")
            }
            stage = "browse"
            val entries = stage(stage) { call("popular", "source" to sourceId, "package" to pkg) }.jsonObject["entries"]!!.jsonArray
            if (entries.isEmpty()) throw StageFailure(stage, "The popular list is empty", "Empty")
            val entry = entries.first().jsonObject
            val entryParams = listOfNotNull(
                "source" to sourceId,
                "package" to pkg,
                "url" to entry.str("url")!!,
                "title" to entry.str("title")!!,
                entry.str("memo")?.let { "memo" to it },
            )

            val isManga = ext.kind == ExtensionKind.MANGA
            // The title page asks for details and the chapter or episode list together, the way
            // the app does, through the combined update.
            stage = "update"
            val wantsSeasons = !isManga && entry.str("hasSeasons") == "true"
            val updateParams = entryParams + listOfNotNull(
                if (!isManga) "seasons" to wantsSeasons.toString() else null,
            )
            val update = stage(stage) { call("titleUpdate", *updateParams.toTypedArray()) }.jsonObject
            update.str("detailsError")?.let { throw StageFailure(stage, it, "DetailsError") }
            update.str("itemsError")?.let { throw StageFailure(stage, it, "ItemsError") }
            update.str("seasonsError")?.let { throw StageFailure(stage, it, "SeasonsError") }
            if (update["details"] == null) throw StageFailure(stage, "No details", "Empty")
            var items = update["items"]?.jsonArray?.map { it.jsonObject }.orEmpty()
            if (items.isEmpty()) {
                // A title that lists seasons holds its episodes on each season's own page.
                val seasons = update["seasons"]?.jsonArray?.map { it.jsonObject }.orEmpty()
                if (seasons.isNotEmpty()) {
                    val season = seasons.first()
                    val seasonParams = listOfNotNull(
                        "source" to sourceId,
                        "package" to pkg,
                        "url" to season.str("url")!!,
                        "title" to season.str("title")!!,
                        season.str("memo")?.let { "memo" to it },
                    )
                    val seasonUpdate = stage(stage) { call("titleUpdate", *seasonParams.toTypedArray()) }.jsonObject
                    seasonUpdate.str("detailsError")?.let { throw StageFailure(stage, it, "DetailsError") }
                    seasonUpdate.str("itemsError")?.let { throw StageFailure(stage, it, "ItemsError") }
                    items = seasonUpdate["items"]?.jsonArray?.map { it.jsonObject }.orEmpty()
                }
            }
            if (items.isEmpty()) {
                stage = "items"
                items = stage(stage) {
                    call(if (isManga) "chapters" else "episodes", *entryParams.toTypedArray())
                }.jsonArray.map { it.jsonObject }
            }
            if (items.isEmpty()) throw StageFailure("items", "No ${if (isManga) "chapters" else "episodes"}", "Empty")
            val item = items.first()

            stage = "content"
            if (isManga) {
                val pages = stage(stage) {
                    call("pages", *listOfNotNull("source" to sourceId, "package" to pkg, "url" to item.str("url")!!, "name" to item.str("name").orEmpty(),
                        item.str("scanlator")?.let { "scanlator" to it }, item.str("number")?.let { "number" to it },
                        item.str("dateUpload")?.let { "dateUpload" to it },
                        item.str("memo")?.let { "memo" to it }).toTypedArray())
                }.jsonArray
                if (pages.isEmpty()) throw StageFailure(stage, "No pages", "Empty")
                val page = pages.first().jsonObject
                stage(stage) {
                    call("image", *listOfNotNull("source" to sourceId, "package" to pkg, "index" to page.str("index")!!,
                        "url" to page.str("url").orEmpty(), page.str("imageUrl")?.let { "imageUrl" to it }).toTypedArray())
                }
            } else {
                val hosters = stage(stage) { call("videos", "source" to sourceId, "package" to pkg, "url" to item.str("url")!!, "name" to item.str("name").orEmpty()) }.jsonArray
                var videos = hosters.sumOf { it.jsonObject["videos"]!!.jsonArray.size }
                val errors = hosters.mapNotNull { hoster -> hoster.jsonObject.str("error")?.let { "${hoster.jsonObject.str("name")}: $it" } }.toMutableList()
                // Servers that are only asked when chosen (extension-lib 16) list no videos until then, as in the app.
                for (hoster in hosters.filter { it.jsonObject.str("lazyKey") != null }.take(3)) {
                    if (videos > 0) break
                    val answer = runCatching {
                        stage(stage) { call("hoster", "source" to sourceId, "package" to pkg, "hoster" to hoster.jsonObject.str("lazyKey")!!) }.jsonObject
                    }
                    answer.onSuccess { videos += it["videos"]!!.jsonArray.size; it.str("error")?.let { e -> errors += "${it.str("name")}: $e" } }
                    answer.onFailure { errors += "${hoster.jsonObject.str("name")}: ${it.message}" }
                }
                if (videos == 0) {
                    val detail = if (hosters.isEmpty()) "no servers" else errors.take(3).joinToString("; ").ifEmpty { "${hosters.size} servers, none with videos" }
                    throw StageFailure(stage, "No videos ($detail)", "Empty")
                }
            }
            Result(ext.packageName, ext.name, ext.kind, lang, "done", true, millis = System.currentTimeMillis() - start)
        } catch (e: StageFailure) {
            fail(e)
        } catch (e: Throwable) {
            fail(StageFailure(stage, e.message ?: e.toString(), e.javaClass.simpleName,
                e.stackTraceToString().lines().take(14).joinToString("\n")))
        } finally {
            runCatching { ExtensionRegistry.uninstall(ext.packageName) }
        }
    }

    /** Runs one call; an error result becomes a StageFailure for [stage]. */
    private inline fun stage(stage: String, block: () -> JsonElement): JsonElement {
        val result = block()
        val error = (result as? JsonObject)?.get("error")
        if (error != null) {
            throw StageFailure(stage, error.jsonPrimitive.content, (result["type"]?.jsonPrimitive?.content ?: "Error"),
                (result["trace"] as? kotlinx.serialization.json.JsonPrimitive)?.content)
        }
        return result
    }

    private fun call(method: String, vararg params: Pair<String, String>): JsonElement {
        val body = buildJsonObject { params.forEach { (k, v) -> put(k, v) } }
        return json.parseToJsonElement(HostApi.call(method, body.toString()))
    }

    private fun JsonObject.str(key: String): String? = (this[key] as? kotlinx.serialization.json.JsonPrimitive)?.content

    /** Prints counts and the most common failures, grouped by stage and cause. */
    fun summarize(results: List<Result>): String = buildString {
        for (kind in ExtensionKind.entries) {
            val ofKind = results.filter { it.kind == kind }
            if (ofKind.isEmpty()) continue
            appendLine("$kind: ${ofKind.count { it.ok }} of ${ofKind.size} work end to end")
            ofKind.groupingBy { it.stage }.eachCount().toSortedMap().forEach { (stage, n) -> appendLine("  stopped at $stage: $n") }
        }
        appendLine("Most common failures:")
        results.filter { !it.ok }
            .groupBy { "${it.stage} | ${it.errorType} | ${signature(it.error)}" }
            .entries.sortedByDescending { it.value.size }
            .take(25)
            .forEach { (key, items) -> appendLine("  ${items.size} × $key (e.g. ${items.take(3).joinToString { it.name }})") }
    }

    /** An error message with the variable parts (numbers, URLs, quoted names) blurred, for grouping. */
    private fun signature(error: String?): String =
        (error ?: "").replace(Regex("https?://\\S+"), "<url>").replace(Regex("\\d+"), "#")
            .replace(Regex("'[^']*'"), "'…'").take(110)
}
