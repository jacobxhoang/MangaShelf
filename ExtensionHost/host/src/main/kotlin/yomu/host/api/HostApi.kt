package yomu.host.api

import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.model.AnimeFilter
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.animesource.model.FetchType
import eu.kanade.tachiyomi.animesource.model.Hoster
import eu.kanade.tachiyomi.animesource.model.HttpServer
import eu.kanade.tachiyomi.animesource.model.SAnime
import eu.kanade.tachiyomi.animesource.model.SEpisode
import eu.kanade.tachiyomi.animesource.model.SerializableHoster.Companion.serialize
import eu.kanade.tachiyomi.animesource.model.SerializableHoster.Companion.toHosterList
import eu.kanade.tachiyomi.animesource.model.Video
import eu.kanade.tachiyomi.animesource.online.AnimeHttpSource
import eu.kanade.tachiyomi.animesource.online.ParsedAnimeHttpSource
import android.app.Application
import androidx.preference.CheckBoxPreference
import androidx.preference.EditTextPreference
import androidx.preference.ListPreference
import androidx.preference.MultiSelectListPreference
import androidx.preference.Preference
import androidx.preference.PreferenceScreen
import androidx.preference.TwoStatePreference
import eu.kanade.tachiyomi.animesource.ConfigurableAnimeSource
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.ConfigurableSource
import eu.kanade.tachiyomi.source.model.Filter
import eu.kanade.tachiyomi.source.model.FilterList
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import eu.kanade.tachiyomi.source.online.HttpSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import eu.kanade.tachiyomi.util.chapter.ChapterRecognition
import kotlinx.serialization.json.jsonPrimitive
import yomu.host.ExtensionKind
import yomu.host.ExtensionRegistry
import yomu.host.HostRuntime
import yomu.host.LoadedSource
import yomu.host.NativeServices
import yomu.host.NovelSources
import yomu.host.Repo
import yomu.host.RepoExtension
import yomu.host.RepoIndex
import yomu.host.net.SecureDns
import yomu.host.web.HostWebViews
import eu.kanade.tachiyomi.network.interceptor.CloudflareChallengeException
import okhttp3.Cookie
import okhttp3.Headers
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.security.MessageDigest
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get

/**
 * The host's whole surface, as JSON in and JSON out. The CLI calls it directly; the iOS app will
 * call [call] through JNI (one function, so the native bridge stays tiny).
 *
 * Methods: ready, repo, installed, install, uninstall, sources, popular, latest, search, details,
 * chapters, pages, image, cover, text, episodes, seasons, videos, hoster, webUrl, filters,
 * preferences, setPreference, userAgent, setUserAgent, cookies, setCookies, clearCookies, setDns,
 * setNativeTls, certificates, webViewEvent, selfTest.
 */
object HostApi {
    /** Shared with extensions: reads parameters and repo files. */
    private val json by lazy { Injekt.get<Json>() }

    /** Writes results. Every field is written, defaults included, so the app's decoders find them. */
    private val out by lazy {
        Json {
            encodeDefaults = true
            explicitNulls = false
        }
    }
    private val network by lazy { Injekt.get<eu.kanade.tachiyomi.network.NetworkHelper>() }

    /** Runs [method] with JSON object [params]; returns JSON, or an [ErrorDto] if it failed. */
    fun call(method: String, params: String): String {
        var p: Params? = null
        return try {
            val parsed = Params(
                when {
                    params.isBlank() || params == "{}" -> JsonObject(emptyMap())
                    else -> out.decodeFromString<JsonObject>(params)
                },
            )
            p = parsed
            runBlocking { dispatch(method, parsed) }
        } catch (e: Throwable) {
            // A short trace says where an extension failed, for bug reports from the app.
            val trace = shortTrace(e)
            val challenge = generateSequence(e) { it.cause }.filterIsInstance<CloudflareChallengeException>().firstOrNull()
            val shown = challenge ?: e
            val message = linkageMessage(e, p) ?: shown.message ?: shown.toString()
            out.encodeToString(ErrorDto(message, shown.javaClass.simpleName, trace, challenge?.url))
        }
    }

    /**
     * For an extension that needs a class or method this host doesn't have, which happens with an
     * extension-lib newer or older than the ones it was tested with: says that, and what was missing,
     * instead of the JVM's wording.
     */
    private fun linkageMessage(e: Throwable, p: Params?): String? {
        val causes = generateSequence(e) { it.cause }.toList()
        val missing = causes.lastOrNull { it is LinkageError } ?: return null
        val what = if (missing is ExceptionInInitializerError && missing.cause != null) {
            val cause = missing.cause!!
            cause.message?.substringBefore(" (")?.replace('/', '.')?.takeIf { it.isNotBlank() }
                ?.let { "${cause.javaClass.simpleName}: $it" } ?: cause.javaClass.simpleName
        } else {
            missing.message?.substringBefore(" (")?.replace('/', '.') ?: missing.javaClass.simpleName
        }
        val pkg = p?.stringOrNull("package")
            ?: runCatching { p?.source()?.packageName }.getOrNull()
        val ext = pkg?.let { ExtensionRegistry.installedOrNull(it) }
            ?: return "The extension needs something this version of Tachidoku doesn't have ($what)."
        val tested = if (ext.kind == ExtensionKind.ANIME) ExtensionRegistry.ANIME_LIB_VERSIONS else ExtensionRegistry.MANGA_LIB_VERSIONS
        fun Double.shown() = toString().removeSuffix(".0")
        return if (ExtensionRegistry.untested(ext.kind, ext.libVersion)) {
            "${ext.name} is built for extension-lib ${ext.libVersion.shown()}, and Tachidoku knows " +
                "${tested.start.shown()} to ${tested.endInclusive.shown()}. " +
                "It needs something Tachidoku doesn't have yet ($what)."
        } else {
            "${ext.name} needs something Tachidoku doesn't have yet ($what)."
        }
    }

    /** The error's first frames and, when it wraps another, the innermost cause's: that one says why. */
    fun shortTrace(e: Throwable): String {
        val top = e.stackTraceToString().lines().take(10)
        val root = generateSequence(e) { it.cause }.last()
        if (root === e) return top.joinToString("\n")
        val cause = listOf("Caused by: $root") + root.stackTrace.take(8).map { "\tat $it" }
        return (top + cause).joinToString("\n")
    }

    private suspend fun dispatch(method: String, p: Params): String {
        // These two answer before the Android environment is up: the app's startup asks for them
        // first, and its self-test runs beside the environment's start.
        if (method != "selfTest" && method != "ready") HostRuntime.awaitReady()
        return when (method) {
            "ready" -> """{"ok":true}"""
            "repo" -> encode(RepoIndex(network.client, json).load(p.string("url")))
            "installed" -> encode(ExtensionRegistry.installed())
            "install" -> {
                val pkg = p.string("package")
                // The app already holds the entry it is installing from the index it read: with
                // its addresses and the repository's key passed along, the host skips fetching
                // and parsing the whole index again just to find them.
                val direct = p.stringOrNull("apkUrl")?.let { apkUrl ->
                    val base = RepoIndex.repoBase(p.string("repo"))
                    Repo(
                        baseUrl = base,
                        name = p.stringOrNull("repoName") ?: base,
                        signingKey = p.stringOrNull("signingKey"),
                        extensions = listOf(
                            RepoExtension(
                                name = p.stringOrNull("name") ?: pkg,
                                packageName = pkg,
                                kind = RepoIndex.kindOf(pkg),
                                versionName = p.stringOrNull("versionName").orEmpty(),
                                versionCode = p.stringOrNull("versionCode")?.toLongOrNull() ?: 0L,
                                libVersion = p.stringOrNull("libVersion")?.toDoubleOrNull() ?: 0.0,
                                nsfw = p.boolean("nsfw"),
                                torrent = false,
                                apkUrl = apkUrl,
                                jarUrl = p.stringOrNull("jarUrl"),
                                iconUrl = p.stringOrNull("iconUrl"),
                                sources = emptyList(),
                            ),
                        ),
                    )
                }
                val repo = direct ?: RepoIndex(network.client, json).load(p.string("repo"))
                val ext = repo.extensions.firstOrNull { it.packageName == pkg }
                    ?: error("$pkg isn't in ${repo.name}.")
                encode(
                    ExtensionRegistry.install(
                        repo,
                        ext,
                        trustUnknownSigner = p.boolean("trust"),
                        forceDex2jar = p.boolean("dex2jar"),
                    ),
                )
            }
            "uninstall" -> {
                ExtensionRegistry.uninstall(p.string("package"))
                encode(true)
            }
            "sources" -> encode(sources(p.stringOrNull("package")))
            // Background warm-up: class-loads one package's extension, builds its sources and
            // their HTTP client, so opening that source does not wait for them after launch.
            "warm" -> {
                val warmed = runCatching {
                    val first = ExtensionRegistry.sources(p.string("package")).firstOrNull()
                    when (first) {
                        is LoadedSource.Manga -> (first.source as? HttpSource)?.client
                        is LoadedSource.Anime -> (first.source as? AnimeHttpSource)?.client
                        null -> null
                    }
                }
                val failure = warmed.exceptionOrNull()
                val root = failure?.let { err -> generateSequence(err) { it.cause }.last() } ?: failure
                encode(
                    WarmDto(
                        ok = failure == null,
                        error = root?.let { err ->
                            if (root !== failure) "${err.javaClass.name}: ${err.message}" else (err.message ?: err.toString())
                        },
                        errorType = root?.javaClass?.simpleName,
                    ),
                )
            }
            // The user agent the app's web view must use: Cloudflare ties its clearance to it.
            "userAgent" -> encode(network.defaultUserAgentProvider())
            "setUserAgent" -> {
                val agent = p.string("userAgent")
                network.setUserAgent(agent)
                yomu.host.web.WebViewGlue.userAgentOverride = agent
                encode(network.defaultUserAgentProvider())
            }
            "setCookies" -> {
                val url = p.string("url").toHttpUrl()
                val cookies = json.decodeFromString<List<CookieDto>>(p.string("cookies")).map { c ->
                    Cookie.Builder()
                        .name(c.name)
                        .value(c.value)
                        .domain(c.domain.trimStart('.'))
                        .path(c.path)
                        .apply {
                            c.expiresAt?.let { expiresAt(it) }
                            if (c.secure) secure()
                            if (c.httpOnly) httpOnly()
                        }
                        .build()
                }
                network.cookieStore.addAll(url, cookies)
                encode(cookies.size)
            }
            // The host's cookies for a site, for the app's web view (a sign-in made by an extension).
            "cookies" -> encode(
                network.cookieStore.get(p.string("url").toHttpUrl()).map { c ->
                    CookieDto(c.name, c.value, c.domain, c.path, c.expiresAt.takeIf { c.persistent }, c.secure, c.httpOnly)
                },
            )
            "clearCookies" -> encode(clearCookies(p.stringOrNull("url")))
            // Whether TLS goes through the app's networking (NativeTls); on unless the person turned it off.
            "setNativeTls" -> {
                yomu.host.net.NativeTls.enabled = p.boolean("enabled")
                encode(true)
            }
            "setDns" -> {
                SecureDns.use(p.stringOrNull("provider").orEmpty())
                encode(true)
            }
            "certificates" -> encode(certificates())
            "popular" -> encode(browse(p.source(), p.page(), BrowseKind.POPULAR))
            "latest" -> encode(browse(p.source(), p.page(), BrowseKind.LATEST))
            "search" -> encode(browse(p.source(), p.page(), BrowseKind.SEARCH, p.stringOrNull("query").orEmpty(), p.filters()))
            "filters" -> encode(filters(p.source()))
            "details" -> encode(
                details(
                    p.source(),
                    p.string("url"),
                    p.stringOrNull("title").orEmpty(),
                    p.stringOrNull("memo"),
                    p.boolean("seasons"),
                ),
            )
            "chapters" -> encode(
                chapters(p.mangaSource(), p.string("url"), p.stringOrNull("title").orEmpty(), p.stringOrNull("memo")),
            )
            "pages" -> encode(pages(p.mangaSource(), p.chapter()))
            "image" -> encode(
                image(
                    p.mangaSource(),
                    Page(p.int("index"), p.stringOrNull("url").orEmpty(), p.stringOrNull("imageUrl")),
                    p.stringOrNull("cachePath"),
                ),
            )
            "cover" -> encode(cover(p.source(), p.string("url"), p.stringOrNull("cachePath")))
            "text" -> encode(text(p.mangaSource(), p.chapter()))
            "episodes" -> encode(
                episodes(
                    p.animeSource(),
                    p.string("url"),
                    p.stringOrNull("title").orEmpty(),
                    p.stringOrNull("memo"),
                    p.boolean("seasons"),
                ),
            )
            "seasons" -> encode(
                seasons(p.animeSource(), p.string("url"), p.stringOrNull("title").orEmpty(), p.stringOrNull("memo")),
            )
            "animeUpdate" -> encode(
                animeUpdate(
                    p.animeSource(),
                    p.string("url"),
                    p.stringOrNull("title").orEmpty(),
                    p.stringOrNull("memo"),
                    p.boolean("seasons"),
                ),
            )
            "titleUpdate" -> encode(
                titleUpdate(
                    p.source(),
                    p.string("url"),
                    p.stringOrNull("title").orEmpty(),
                    p.stringOrNull("memo"),
                    p.boolean("seasons"),
                ),
            )
            "videos" -> encode(videos(p.animeSource(), p.episode()))
            "hoster" -> encode(hosterVideos(p.animeSource(), p.string("hoster").toHosterList().first()))
            "webUrl" -> encode(webUrl(p.source(), p))
            "preferences" -> encode(preferences(p.source()))
            "setPreference" -> encode(setPreference(p.source(), p.string("key"), p.string("value")))
            "webViewEvent" -> out.encodeToString(JsonElement.serializer(), HostWebViews.event(p.string("id"), p.string("type"), json.parseToJsonElement(p.string("data")).jsonObject))
            "selfTest" -> selfTestFor(p)
            else -> error("Unknown method '$method'.")
        }
    }

    private inline fun <reified T> encode(value: T): String = out.encodeToString(value)

    // ---- sources ----

    private fun sources(pkg: String?): List<SourceDto> {
        val list = if (pkg != null) ExtensionRegistry.sources(pkg) else ExtensionRegistry.allSources()
        return list.map { loaded ->
            when (loaded) {
                is LoadedSource.Manga -> SourceDto(
                    id = loaded.id.toString(),
                    name = loaded.name,
                    lang = loaded.lang,
                    kind = yomu.host.ExtensionKind.MANGA,
                    packageName = loaded.packageName,
                    supportsLatest = loaded.source.supportsLatest,
                    baseUrl = (loaded.source as? HttpSource)?.let { runCatching { it.baseUrl }.getOrNull() },
                    headers = imageHeaders(loaded),
                    novel = NovelSources.isNovel(loaded.source),
                )
                is LoadedSource.Anime -> SourceDto(
                    id = loaded.id.toString(),
                    name = loaded.name,
                    lang = loaded.lang,
                    kind = yomu.host.ExtensionKind.ANIME,
                    packageName = loaded.packageName,
                    supportsLatest = (loaded.source as? AnimeCatalogueSource)?.supportsLatest ?: false,
                    baseUrl = (loaded.source as? AnimeHttpSource)?.let { runCatching { it.baseUrl }.getOrNull() },
                    headers = imageHeaders(loaded),
                )
            }
        }
    }

    private enum class BrowseKind { POPULAR, LATEST, SEARCH }

    private suspend fun browse(loaded: LoadedSource, page: Int, kind: BrowseKind, query: String = "", filters: List<FilterDto> = emptyList()): EntriesPageDto =
        when (loaded) {
            is LoadedSource.Manga -> {
                val source = loaded.source as? CatalogueSource ?: error("${loaded.name} can't be browsed.")
                val result = when (kind) {
                    BrowseKind.POPULAR -> source.getPopularManga(page)
                    BrowseKind.LATEST -> source.getLatestUpdates(page)
                    BrowseKind.SEARCH -> source.getSearchManga(page, query, source.getFilterList().also { apply(filters, it) })
                }
                EntriesPageDto(result.mangas.map { it.toDto() }, result.hasNextPage)
            }
            is LoadedSource.Anime -> {
                val source = loaded.source as? AnimeCatalogueSource ?: error("${loaded.name} can't be browsed.")
                val result = when (kind) {
                    BrowseKind.POPULAR -> source.getPopularAnime(page)
                    BrowseKind.LATEST -> source.getLatestUpdates(page)
                    BrowseKind.SEARCH -> source.getSearchAnime(page, query, source.getFilterList().also { applyAnime(filters, it) })
                }
                EntriesPageDto(result.animes.map { it.toDto() }, result.hasNextPage)
            }
        }

    // Extensions expect the entry the app already has, with at least url and title set, and may
    // only fill in what changed (as Mihon and Aniyomi do).
    // Extension-lib 1.6 sources keep data in `memo` (an entry's or chapter's) and expect it back:
    private fun manga(url: String, title: String, memo: String? = null) = SManga.create().also {
        it.url = url
        it.title = title
        if (memo != null) it.memo = parseMemo(memo)
    }

    private fun parseMemo(memo: String): JsonObject = json.decodeFromString(JsonObject.serializer(), memo)

    private fun JsonObject?.asMemo(): String? = this?.takeIf { it.isNotEmpty() }?.toString()

    private fun anime(url: String, title: String, memo: String? = null, seasons: Boolean = false) = SAnime.create().also {
        it.url = url
        it.title = title
        if (memo != null) it.memo = parseMemo(memo)
        it.fetch_type = if (seasons) FetchType.Seasons else FetchType.Episodes
    }

    /** One title's last combined update, and the lock that keeps its calls one at a time. */
    private class MangaUpdateSlot {
        val lock = Mutex()
        var update: SMangaUpdate? = null
        var at = 0L
    }

    private val mangaUpdates = java.util.concurrent.ConcurrentHashMap<String, MangaUpdateSlot>()

    /** How long a combined update can answer the title page's other request. */
    private const val MANGA_UPDATE_REUSE_MS = 20_000L

    /**
     * A manga's details or chapters. The app asks for both at once when a title opens, but some
     * extension-lib 1.6 sources refuse a second call for the same title while one runs, and some
     * can't list chapters without the details (Mihon gives them its stored copy). So a title's calls
     * run one at a time, and one that fails is tried once more as the single call for both that Mihon
     * makes when a title opens; the other request then takes that result instead of asking again.
     */
    private suspend fun mangaUpdate(
        loaded: LoadedSource.Manga,
        url: String,
        title: String,
        memo: String?,
        details: Boolean,
    ): SMangaUpdate {
        val slot = mangaUpdates.computeIfAbsent("${loaded.source.id}|$url") { MangaUpdateSlot() }
        return slot.lock.withLock {
            slot.update?.takeIf { System.currentTimeMillis() - slot.at < MANGA_UPDATE_REUSE_MS }?.let {
                slot.update = null // Used once: a later refresh asks the site again.
                return@withLock it
            }
            try {
                loaded.source.getMangaUpdate(manga(url, title, memo), emptyList(), fetchDetails = details, fetchChapters = !details)
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: java.io.IOException) {
                // The site or the connection failed (Cloudflare checks too): asking for both won't help.
                throw e
            } catch (e: Exception) {
                val update = runCatching {
                    loaded.source.getMangaUpdate(manga(url, title, memo), emptyList(), fetchDetails = true, fetchChapters = true)
                }.getOrElse { throw e }
                slot.update = update
                slot.at = System.currentTimeMillis()
                update
            }
        }
    }

    private suspend fun details(
        loaded: LoadedSource,
        url: String,
        title: String,
        memo: String?,
        seasons: Boolean = false,
    ): EntryDto =
        when (loaded) {
            is LoadedSource.Manga -> mangaUpdate(loaded, url, title, memo, details = true)
                .manga.invoke().also {
                    it.url = url
                    // Some sources return only what changed, without the title (Mihon keeps the old one).
                    if (runCatching { it.title }.isFailure) it.title = title
                }.toDto()
            is LoadedSource.Anime -> {
                val input = anime(url, title, memo, seasons)
                val key = "${loaded.source.id}|$url"
                val fresh: SAnime = if (seasons) {
                    val update = try {
                        loaded.source.getAnimeSeasonUpdate(input, emptyList(), fetchDetails = true, fetchSeasons = false)
                    } catch (_: UnsupportedOperationException) {
                        null
                    } catch (_: AbstractMethodError) {
                        null
                    } catch (_: NoSuchMethodError) {
                        null
                    }
                    if (update != null) {
                        if (update.seasons.isNotEmpty()) sharedSeasons[key] = System.currentTimeMillis() to update.seasons
                        update.anime
                    } else {
                        loaded.source.getAnimeDetails(input)
                    }
                } else {
                    val update = try {
                        loaded.source.getAnimeEpisodeUpdate(input, emptyList(), fetchDetails = true, fetchEpisodes = false)
                    } catch (_: UnsupportedOperationException) {
                        null
                    } catch (_: AbstractMethodError) {
                        null
                    } catch (_: NoSuchMethodError) {
                        null
                    }
                    if (update != null) {
                        if (update.episodes.isNotEmpty()) sharedEpisodes[key] = System.currentTimeMillis() to update.episodes
                        update.anime
                    } else {
                        loaded.source.getAnimeDetails(input)
                    }
                }
                fresh.also {
                    it.url = url
                    if (runCatching { it.title }.isFailure) it.title = title
                    // Some details parsers return a fresh SAnime without the listing's fetch type.
                    if (seasons) it.fetch_type = FetchType.Seasons
                }.toDto()
            }
        }

    // ---- manga ----

    private suspend fun chapters(loaded: LoadedSource.Manga, url: String, title: String, memo: String?): List<ItemDto> =
        mangaUpdate(loaded, url, title, memo, details = false)
            .chapters.invoke().map { chapter ->
                // Sources may leave the number unset (-1); work it out from the name as Mihon does.
                val number = ChapterRecognition.parseChapterNumber(title, chapter.name, chapter.chapter_number.toDouble())
                chapter.toDto().copy(number = number.toFloat())
            }

    /**
     * The chapter's pages. `url` and `imageUrl` are opaque: pass them back to [image] unchanged.
     * Some sources leave `imageUrl` empty until the page is opened; [image] resolves it then.
     */
    private suspend fun pages(loaded: LoadedSource.Manga, chapter: SChapter): List<PageDto> {
        val headers = (loaded.source as? HttpSource)?.headers?.toMap().orEmpty()
        return loaded.source.getPageList(chapter).map { page ->
            PageDto(page.index, page.url, page.imageUrl, headers)
        }
    }

    /**
     * Downloads one page image through the extension (its client, interceptors and image request),
     * which many sources require: some pick a server and report back, others decrypt or
     * unscramble images in an interceptor. Writes it to the image cache and returns the file.
     */
    private suspend fun image(loaded: LoadedSource.Manga, page: Page, cachePath: String? = null): ImageDto {
        val source = loaded.source as? HttpSource ?: error("${loaded.name} doesn't serve images over HTTP.")
        if (page.imageUrl.isNullOrEmpty()) page.imageUrl = source.getImageUrl(page)

        val dir = File(HostRuntime.dataDir, "cache/images")
        source.getImage(page).use { response ->
            val type = response.body.contentType()
            val file = cachePath?.takeIf { it.isNotEmpty() }?.let(::File)
                ?: File(dir, "${sha1(source.id.toString() + page.imageUrl)}.${type?.subtype ?: "img"}").also { it.parentFile?.mkdirs() }
            file.parentFile?.mkdirs()
            file.outputStream().buffered(COPY_BUFFER).use { out ->
                response.body.byteStream().use { input -> input.copyTo(out, COPY_BUFFER) }
            }
            return ImageDto(file.absolutePath, type?.toString(), file.length())
        }
    }

    /** A novel chapter's text, as HTML. */
    private suspend fun text(loaded: LoadedSource.Manga, chapter: SChapter): String =
        loaded.source.getPageList(chapter).map { NovelSources.text(loaded.source, it) }.joinToString("\n")

    private fun sha1(s: String): String {
        val bytes = MessageDigest.getInstance("SHA-1").digest(s.toByteArray())
        val chars = CharArray(bytes.size * 2)
        for (i in bytes.indices) {
            val value = bytes[i].toInt() and 0xFF
            chars[i * 2] = HEX[value ushr 4]
            chars[i * 2 + 1] = HEX[value and 0x0F]
        }
        return chars.concatToString()
    }

    private const val COPY_BUFFER = 64 * 1024
    private val HEX = "0123456789abcdef".toCharArray()

    /**
     * Headers a cover request needs (Referer, user agent), so the app can load covers itself. Sites
     * that still refuse (hotlink checks, cookies) are loaded through the extension with [cover].
     */
    private fun imageHeaders(loaded: LoadedSource): Map<String, String> =
        runCatching {
            when (loaded) {
                is LoadedSource.Manga -> (loaded.source as? HttpSource)?.headers
                is LoadedSource.Anime -> (loaded.source as? AnimeHttpSource)?.headers
            }?.toMap()
        }.getOrNull().orEmpty()

    /** Downloads a cover with the extension's client and headers, as Mihon does. */
    private fun cover(loaded: LoadedSource, url: String, cachePath: String? = null): ImageDto {
        val client: OkHttpClient
        val headers: Headers
        val base: String
        when (loaded) {
            is LoadedSource.Manga -> {
                val source = loaded.source as? HttpSource ?: error("${loaded.name} has no covers.")
                client = source.client
                headers = source.headers
                base = source.baseUrl
            }
            is LoadedSource.Anime -> {
                val source = loaded.source as? AnimeHttpSource ?: error("${loaded.name} has no covers.")
                client = source.client
                headers = source.headers
                base = source.baseUrl
            }
        }
        val address = url.toHttpUrlOrNull() ?: base.toHttpUrl().resolve(url) ?: error("Not an address: $url")
        val dir = File(HostRuntime.dataDir, "cache/images").also { it.mkdirs() }
        // no-store marks a cover request, as the apps make them: Keiyoushi's KeiSource sends its
        // image request headers for it.
        val coverRequest = Request.Builder()
            .url(address)
            .headers(headers)
            .cacheControl(okhttp3.CacheControl.Builder().noStore().build())
            .build()
        client.newCall(coverRequest).execute().use { response ->
            if (!response.isSuccessful) error("The cover returned HTTP ${response.code}.")
            val type = response.body.contentType()
            val file = cachePath?.takeIf { it.isNotEmpty() }?.let(::File)
                ?: File(dir, "cover-${sha1(loaded.id.toString() + url)}.${type?.subtype ?: "img"}")
            file.parentFile?.mkdirs()
            file.outputStream().buffered(COPY_BUFFER).use { out ->
                response.body.byteStream().use { input -> input.copyTo(out, COPY_BUFFER) }
            }
            return ImageDto(file.absolutePath, type?.toString(), file.length())
        }
    }

    // ---- site pages, cookies, certificates ----

    /** The page of an entry (or, with `item`, of a chapter or episode) on the source's site. */
    private fun webUrl(loaded: LoadedSource, p: Params): String {
        val isItem = p.boolean("item")
        fun title() = p.stringOrNull("title").orEmpty()
        val (found, base) = when (loaded) {
            is LoadedSource.Manga -> {
                val source = loaded.source as? HttpSource ?: error("${loaded.name} has no site.")
                val url = if (isItem) source.getChapterUrl(p.chapter()) else source.getMangaUrl(manga(p.string("url"), title(), p.stringOrNull("memo")))
                url to source.baseUrl
            }
            is LoadedSource.Anime -> {
                val source = loaded.source as? AnimeHttpSource ?: error("${loaded.name} has no site.")
                val url = if (isItem) source.getEpisodeUrl(p.episode()) else source.getAnimeUrl(anime(p.string("url"), title()))
                url to source.baseUrl
            }
        }
        // Many sources return the path alone.
        return found.toHttpUrlOrNull()?.toString() ?: base.toHttpUrl().resolve(found)?.toString() ?: error("Not an address: $found")
    }

    /** Forgets a site's cookies (its parent domains' too), or every cookie. Returns how many. */
    private fun clearCookies(url: String?): Int {
        val store = network.cookieStore
        if (url == null) {
            val count = store.cookies.size
            store.removeAll()
            return count
        }
        val address = url.toHttpUrl()
        // An expired cookie takes the place of each.
        val found = store.get(address)
        store.addAll(address, found.map { it.newBuilder().expiresAt(0).build() })
        return found.size
    }

    /** The certificate authorities Java trusts, as a PEM file the app's video engine reads. */
    private fun certificates(): String {
        certificatesPath?.let { return it }
        return synchronized(this) {
            certificatesPath ?: buildCertificates().also { certificatesPath = it }
        }
    }

    /** The last PEM written; the trust store doesn't change while the app runs. */
    @Volatile
    private var certificatesPath: String? = null

    private fun buildCertificates(): String {
        val file = File(HostRuntime.dataDir, "cacert.pem")
        // Reuse the PEM from an earlier run: walking the JVM's trust store and encoding
        // every root is slow on the interpreter-only JVM, and the roots don't change.
        if (file.isFile && file.length() > 0L) return file.absolutePath
        val factory = javax.net.ssl.TrustManagerFactory.getInstance(javax.net.ssl.TrustManagerFactory.getDefaultAlgorithm())
        factory.init(null as java.security.KeyStore?)
        val encoder = java.util.Base64.getMimeEncoder(64, "\n".toByteArray())
        val text = factory.trustManagers.filterIsInstance<javax.net.ssl.X509TrustManager>()
            .flatMap { it.acceptedIssuers.toList() }
            .joinToString("") { "-----BEGIN CERTIFICATE-----\n${encoder.encodeToString(it.encoded)}\n-----END CERTIFICATE-----\n" }
        file.writeText(text)
        return file.absolutePath
    }

    // ---- search filters ----

    private fun filters(loaded: LoadedSource): List<FilterDto> =
        when (loaded) {
            is LoadedSource.Manga -> (loaded.source as? CatalogueSource)?.getFilterList().orEmpty().map { it.toDto() }
            is LoadedSource.Anime -> (loaded.source as? AnimeCatalogueSource)?.getFilterList().orEmpty().map { it.toDto() }
        }

    private fun Filter<*>.toDto(): FilterDto =
        when (this) {
            is Filter.Header -> FilterDto("header", name)
            is Filter.Separator -> FilterDto("separator", name)
            is Filter.Select<*> -> FilterDto("select", name, values = values.map { it.toString() }, index = state)
            is Filter.Text -> FilterDto("text", name, text = state)
            is Filter.CheckBox -> FilterDto("checkbox", name, checked = state)
            is Filter.TriState -> FilterDto("tristate", name, index = state)
            is Filter.Sort -> FilterDto("sort", name, values = values.toList(), index = state?.index, checked = state?.ascending)
            is Filter.Group<*> -> FilterDto("group", name, children = state.filterIsInstance<Filter<*>>().map { it.toDto() })
            else -> FilterDto("header", name)
        }

    private fun AnimeFilter<*>.toDto(): FilterDto =
        when (this) {
            is AnimeFilter.Header -> FilterDto("header", name)
            is AnimeFilter.Separator -> FilterDto("separator", name)
            is AnimeFilter.Select<*> -> FilterDto("select", name, values = values.map { it.toString() }, index = state)
            is AnimeFilter.Text -> FilterDto("text", name, text = state)
            is AnimeFilter.CheckBox -> FilterDto("checkbox", name, checked = state)
            is AnimeFilter.TriState -> FilterDto("tristate", name, index = state)
            is AnimeFilter.Sort -> FilterDto("sort", name, values = values.toList(), index = state?.index, checked = state?.ascending)
            is AnimeFilter.Group<*> -> FilterDto("group", name, children = state.filterIsInstance<AnimeFilter<*>>().map { it.toDto() })
        }

    /**
     * Puts the chosen values into a fresh filter list. Sources build the list themselves, and some
     * load parts of it later, so a value is only used where the same filter is still in its place.
     */
    private fun apply(chosen: List<FilterDto>, filters: List<*>) {
        chosen.zip(filters.filterIsInstance<Filter<*>>()).forEach { (dto, filter) ->
            if (dto.name != filter.name) return@forEach
            when (filter) {
                is Filter.Select<*> -> dto.index?.let { if (it in filter.values.indices) filter.state = it }
                is Filter.Text -> dto.text?.let { filter.state = it }
                is Filter.CheckBox -> dto.checked?.let { filter.state = it }
                is Filter.TriState -> dto.index?.let { if (it in 0..2) filter.state = it }
                is Filter.Sort -> filter.state =
                    dto.index?.takeIf { it in filter.values.indices }?.let { Filter.Sort.Selection(it, dto.checked ?: false) }
                is Filter.Group<*> -> apply(dto.children, filter.state)
            }
        }
    }

    private fun applyAnime(chosen: List<FilterDto>, filters: List<*>) {
        chosen.zip(filters.filterIsInstance<AnimeFilter<*>>()).forEach { (dto, filter) ->
            if (dto.name != filter.name) return@forEach
            when (filter) {
                is AnimeFilter.Select<*> -> dto.index?.let { if (it in filter.values.indices) filter.state = it }
                is AnimeFilter.Text -> dto.text?.let { filter.state = it }
                is AnimeFilter.CheckBox -> dto.checked?.let { filter.state = it }
                is AnimeFilter.TriState -> dto.index?.let { if (it in 0..2) filter.state = it }
                is AnimeFilter.Sort -> filter.state =
                    dto.index?.takeIf { it in filter.values.indices }?.let { AnimeFilter.Sort.Selection(it, dto.checked ?: false) }
                is AnimeFilter.Group<*> -> applyAnime(dto.children, filter.state)
                else -> Unit
            }
        }
    }

    // ---- self-test ----

    /** The last successful self-test's JSON, kept so asking again costs nothing. */
    @Volatile
    private var selfTestJson: String? = null
    private var selfTestInFlight: java.util.concurrent.CompletableFuture<String>? = null
    private val selfTestLock = Any()

    /** One run's checks at a time, on threads kept for later runs and gone with the host. */
    private val selfTestPool: java.util.concurrent.ExecutorService by lazy {
        java.util.concurrent.Executors.newFixedThreadPool(5) { task ->
            Thread(task, "self-test").apply { isDaemon = true }
        }
    }

    /** The host build a stored answer belongs to: a new build runs the checks again. */
    private val hostFingerprint: String by lazy {
        runCatching {
            val location = HostApi::class.java.protectionDomain?.codeSource?.location?.toURI() ?: return@runCatching "dev"
            val file = File(location)
            if (file.isFile) "${file.name}:${file.length()}:${file.lastModified()}" else "dev"
        }.getOrDefault("dev")
    }

    /**
     * Checks the parts extensions stand on, without an extension: JavaScript, HTML parsing, JSON and
     * an HTTPS request. Fails with every check that didn't pass.
     *
     * The answer is kept in memory and in `selftest.json` for the same host build. The checks run
     * side by side (and the JavaScript ones on a single engine), so a run takes as long as its
     * slowest check instead of the sum of them all; without `refresh` a kept answer comes straight
     * back, and a build without one computes its answer when the runtime screen first asks
     * instead of taking the interpreter at startup. The HTTPS probe is reported last and never
     * holds the answer longer than HTTPS_WAIT_NS.
     */
    private fun selfTestFor(p: Params): String = selfTestFor(p.boolean("refresh"))

    private fun selfTestFor(refresh: Boolean): String {
        if (!refresh) {
            selfTestJson?.let { return it }
            readStoredSelfTest()?.let { stored ->
                selfTestJson = stored
                return stored
            }
        }
        var start: java.util.concurrent.CompletableFuture<String>? = null
        var waitFor: java.util.concurrent.CompletableFuture<String>? = null
        synchronized(selfTestLock) {
            if (!refresh) selfTestJson?.let { return it }
            val active = selfTestInFlight
            if (active != null) {
                waitFor = active
            } else {
                val future = java.util.concurrent.CompletableFuture<String>()
                selfTestInFlight = future
                start = future
            }
        }
        val waiting = waitFor
        if (waiting != null) {
            return try {
                waiting.get()
            } catch (e: java.util.concurrent.ExecutionException) {
                throw e.cause ?: e
            }
        }
        val started = start!!
        return try {
            val result = computeSelfTest()
            selfTestJson = result
            storeSelfTest(result)
            started.complete(result)
            result
        } catch (t: Throwable) {
            started.completeExceptionally(t)
            throw t
        } finally {
            synchronized(selfTestLock) {
                if (selfTestInFlight === started) selfTestInFlight = null
            }
        }
    }

    private fun computeSelfTest(): String {
        val started = System.nanoTime()
        val results = java.util.concurrent.ConcurrentHashMap<String, String>()
        val failures = java.util.concurrent.ConcurrentLinkedQueue<String>()
        fun check(name: String, expected: Any?, value: () -> Any?) {
            val actual = runCatching { value() }.getOrElse { "${it.javaClass.simpleName}: ${it.message}" }
            val ok = actual == expected
            results[name] = if (ok) "ok" else "got $actual"
            if (!ok) failures += "$name: got $actual, expected $expected"
        }

        results["javaScript"] = if (NativeServices.hasJavaScript) "JavaScriptCore" else "Rhino"
        results["tls"] = if (NativeServices.hasTls && yomu.host.net.NativeTls.enabled) "Apple" else "Java"

        val httpsResult = java.util.concurrent.CompletableFuture<String>()
        val pending = ArrayList<java.util.concurrent.Future<*>>()
        fun local(block: () -> Unit) {
            pending += selfTestPool.submit(block)
        }
        local { selfTestJavaScript { name, expected, value -> check(name, expected, value) } }
        local {
            check("certificates", "ok") {
                val file = File(certificates())
                when {
                    !file.isFile || file.length() == 0L -> "empty"
                    file.bufferedReader().use { it.readLine().orEmpty() }.contains("BEGIN CERTIFICATE") -> "ok"
                    else -> "no certificate"
                }
            }
        }
        local { check("html", "two") { org.jsoup.Jsoup.parse("<p>one<p class=a>two").selectFirst("p.a")?.text() } }
        // Android's WebView support library, which extensions bring along, finds the host's glue.
        local { check("webview library", emptyList<String>()) { yomu.host.web.WebViewGlue.selfTest() } }
        check("dns message", listOf("192.0.2.7")) { SecureDns.selfTest() }
        selfTestPool.execute {
            httpsResult.complete(runCatching { httpsProbe() }.getOrElse { "failed: ${it.message}" })
        }

        // The network may be unavailable where this runs, so it is reported but doesn't fail the test.
        val remaining = HTTPS_WAIT_NS - (System.nanoTime() - started)
        results["https"] = when {
            httpsResult.isDone -> runCatching { httpsResult.get() }.getOrElse { "failed: ${it.message}" }
            remaining <= 0L -> "slow: still checking"
            else -> runCatching { httpsResult.get(remaining, java.util.concurrent.TimeUnit.NANOSECONDS) }
                .getOrElse { "slow: still checking" }
        }
        for (task in pending) runCatching { task.get() }
        val answer = buildJsonObject {
            for (name in SELF_TEST_NAMES) {
                when (name) {
                    "webView" -> put(name, NativeServices.hasWebView)
                    else -> results[name]?.let { put(name, it) }
                }
            }
        }.toString()
        if (failures.isNotEmpty()) error("Self-test failed: " + failures.joinToString("; "))
        return answer
    }

    /** The JavaScript checks on one engine, the way an extension uses it. */
    private fun selfTestJavaScript(check: (String, Any?, () -> Any?) -> Unit) {
        val created = runCatching { app.cash.quickjs.QuickJs.create() }
        val quickJs = created.getOrNull()
        fun js(script: String): Any? {
            val engine = quickJs ?: throw created.exceptionOrNull() ?: IllegalStateException("No JavaScript engine")
            return engine.evaluate(script)
        }
        try {
            check("js string", "a\u00e9\u6f22\ud83d\ude00") { js("'a\\u00e9\\u6f22\\ud83d\\ude00'") }
            check("js int", 42) { js("40 + 2") }
            check("js double", 0.25) { js("1 / 4") }
            check("js bool", true) { js("1 < 2") }
            check("js undefined", null) { js("undefined") }
            check("js arrow", "v3") { js("const f = (x) => `v\${x}`; f(3)") }
            check("js array", listOf("x", "y")) { (js("['x','y']") as Array<*>).toList() }
            check("js error", true) { runCatching { js("throw new Error('no')") }.isFailure }
            check("js binding", "HELLO 3") {
                val engine = quickJs ?: throw created.exceptionOrNull() ?: IllegalStateException("No JavaScript engine")
                engine.set("host", SelfTestApi::class.java, object : SelfTestApi {
                    override fun shout(text: String, times: Int) = text.uppercase() + " " + times
                })
                engine.evaluate("host.shout('hello', 3)")
            }
            if (NativeServices.hasJavaScript) {
                check("js class", 7) { js("class A { #v = 7; get v() { return this.#v } } new A().v") }
                check("js spread", 9) { js("Math.max(...[1, 9, 4])") }
                check("js async", "function") { js("async function h() { return 1 } typeof h") }
            }
        } finally {
            quickJs?.close()
        }
    }

    /** One HTTPS request, with the app's TLS when it has one and the JVM's otherwise. */
    private fun httpsProbe(timeoutMs: Int = HTTPS_TIMEOUT_MS): String {
        val host = "example.com"
        if (NativeServices.hasTlsBackend && yomu.host.net.NativeTls.enabled) {
            val address = java.net.InetAddress.getByName(host).hostAddress
            val answer = NativeServices.openTls(address, 443, host, "http/1.1", timeoutMs)
            if (answer.startsWith("!")) return "failed: ${answer.substring(1)}"
            val handle = answer.substringBefore('\t').toLongOrNull() ?: return "failed: no connection"
            try {
                val request = "HEAD / HTTP/1.1\r\nHost: $host\r\nConnection: close\r\n\r\n".toByteArray()
                if (NativeServices.writeTls(handle, request, 0, request.size) != 0) return "failed: write"
                val buffer = ByteArray(512)
                val count = NativeServices.readTls(handle, buffer, 0, buffer.size, timeoutMs)
                if (count <= 0) return "failed: no answer"
                val line = String(buffer, 0, count, Charsets.UTF_8).lineSequence().firstOrNull().orEmpty()
                return line.split(' ').getOrNull(1) ?: line.ifEmpty { "no answer" }
            } finally {
                NativeServices.closeTls(handle)
            }
        }
        val connection = java.net.URL("https://$host/").openConnection() as java.net.HttpURLConnection
        connection.connectTimeout = timeoutMs
        connection.readTimeout = timeoutMs
        connection.requestMethod = "HEAD"
        return try {
            connection.responseCode.toString()
        } finally {
            connection.disconnect()
        }
    }

    /** Every field the self-test reports, in the order it is written. */
    private val SELF_TEST_NAMES = listOf(
        "javaScript", "webView", "tls",
        "js string", "js int", "js double", "js bool", "js undefined", "js arrow", "js array",
        "js error", "js binding", "js class", "js spread", "js async",
        "certificates", "dns message", "html", "webview library", "https",
    )

    private fun storedSelfTestFile() = File(HostRuntime.dataDir, "selftest.json")

    /**
     * The kept answer for this host build, from an earlier call or an earlier launch. Read as
     * plain text: the startup gate asks for it before the JSON library has to be loaded.
     */
    private fun readStoredSelfTest(): String? = runCatching {
        val file = storedSelfTestFile()
        if (!file.isFile || file.length() == 0L) return@runCatching null
        val text = file.readText()
        val fingerprintKey = "\"fingerprint\":\""
        val fingerprintAt = text.indexOf(fingerprintKey)
        if (fingerprintAt < 0) return@runCatching null
        val fingerprintStart = fingerprintAt + fingerprintKey.length
        val fingerprintEnd = text.indexOf('"', fingerprintStart)
        if (fingerprintEnd < 0 || text.substring(fingerprintStart, fingerprintEnd) != hostFingerprint) {
            return@runCatching null
        }
        val resultKey = "\"result\":"
        val resultAt = text.indexOf(resultKey, fingerprintEnd)
        if (resultAt < 0) return@runCatching null
        val resultStart = resultAt + resultKey.length
        val end = text.lastIndexOf('}')
        if (end <= resultStart) return@runCatching null
        text.substring(resultStart, end)
    }.getOrNull()

    private fun storeSelfTest(result: String) {
        runCatching {
            val file = storedSelfTestFile()
            val temp = File(HostRuntime.dataDir, "selftest.json.tmp")
            // Written as text around the result so reading it back needs no parse; the app reads
            // the same file as {"fingerprint", "result"}.
            temp.writeText("{\"fingerprint\":\"$hostFingerprint\",\"result\":$result}")
            try {
                java.nio.file.Files.move(
                    temp.toPath(),
                    file.toPath(),
                    java.nio.file.StandardCopyOption.REPLACE_EXISTING,
                    java.nio.file.StandardCopyOption.ATOMIC_MOVE,
                )
            } catch (_: Exception) {
                java.nio.file.Files.move(temp.toPath(), file.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
            }
        }
    }

    private const val HTTPS_TIMEOUT_MS = 1200
    private const val HTTPS_WAIT_NS = 1_500_000_000L

    /** What the self-test binds into JavaScript. */
    interface SelfTestApi {
        fun shout(text: String, times: Int): String
    }

    // ---- settings ----

    /** The source's settings screen, built as Mihon builds it, over the source's own SharedPreferences. */
    private fun preferenceScreen(loaded: LoadedSource): PreferenceScreen? {
        val screen = PreferenceScreen(Injekt.get<Application>())
        when (loaded) {
            is LoadedSource.Manga -> {
                val source = loaded.source as? ConfigurableSource ?: return null
                screen.sharedPreferences = source.getSourcePreferences()
                source.setupPreferenceScreen(screen)
            }
            is LoadedSource.Anime -> {
                val source = loaded.source as? ConfigurableAnimeSource ?: return null
                screen.sharedPreferences = source.getSourcePreferences()
                source.setupPreferenceScreen(screen)
            }
        }
        return screen
    }

    private fun preferences(loaded: LoadedSource): List<PreferenceDto> =
        preferenceScreen(loaded)?.preferences.orEmpty()
            .filter { it.visible && !it.key.isNullOrEmpty() }
            .mapNotNull { runCatching { it.toDto() }.getOrNull() }

    /**
     * Saves one setting the way Android does: the source's change listener first, then the value if it
     * accepted it. The extension's sources are then rebuilt, since many read settings once (base URL,
     * headers, quality).
     */
    private fun setPreference(loaded: LoadedSource, key: String, value: String): List<PreferenceDto> {
        val screen = preferenceScreen(loaded) ?: error("${loaded.name} has no settings.")
        val pref = screen.preferences.firstOrNull { it.key == key } ?: error("${loaded.name} has no setting '$key'.")
        if (pref.isEnabled) {
            val newValue: Any = when (pref) {
                is TwoStatePreference -> value.toBooleanStrict()
                is MultiSelectListPreference -> json.decodeFromString<List<String>>(value).toSet()
                else -> value
            }
            val accepted = runCatching { pref.callChangeListener(newValue) }.getOrDefault(true)
            if (accepted) {
                val editor = pref.sharedPreferences.edit()
                @Suppress("UNCHECKED_CAST")
                when (newValue) {
                    is Boolean -> editor.putBoolean(key, newValue)
                    is Set<*> -> editor.putStringSet(key, newValue as Set<String>)
                    else -> editor.putString(key, newValue.toString())
                }
                editor.commit()
            }
            ExtensionRegistry.reload(loaded.packageName)
        }
        return preferences(ExtensionRegistry.source(loaded.id))
    }

    /** The setting's current value, without relying on a default value being set (some extensions leave it out). */
    private fun Preference.value(): Any? = runCatching { currentValue }.getOrElse {
        val prefs = sharedPreferences ?: return null
        when (this) {
            is TwoStatePreference -> prefs.getBoolean(key, false)
            is MultiSelectListPreference -> prefs.getStringSet(key, emptySet())
            else -> prefs.getString(key, null)
        }
    }

    private fun Preference.toDto(): PreferenceDto {
        val current = value()
        val title = title?.toString().orEmpty().ifEmpty { key }
        return when (this) {
            is ListPreference -> {
                val labels = entries.orEmpty().map { it.toString() }
                val values = entryValues.orEmpty().map { it.toString() }
                val selected = current as? String
                val label = selected?.let { values.indexOf(it) }?.takeIf { it >= 0 }?.let { labels.getOrNull(it) }
                PreferenceDto(
                    key = key, type = "list", title = title,
                    // Android fills "%s" with the chosen entry.
                    summary = summary?.toString()?.replace("%s", label ?: selected.orEmpty()),
                    enabled = isEnabled, entries = labels, entryValues = values, value = selected,
                )
            }
            is MultiSelectListPreference -> PreferenceDto(
                key = key, type = "multiSelect", title = title, summary = summary?.toString(), enabled = isEnabled,
                entries = entries.orEmpty().map { it.toString() },
                entryValues = entryValues.orEmpty().map { it.toString() },
                values = (current as? Set<*>)?.map { it.toString() }.orEmpty(),
            )
            is TwoStatePreference -> PreferenceDto(
                key = key, type = if (this is CheckBoxPreference) "checkbox" else "switch", title = title,
                summary = summary?.toString(), enabled = isEnabled, checked = current as? Boolean ?: false,
            )
            is EditTextPreference -> PreferenceDto(
                key = key, type = "text", title = title, summary = summary?.toString(), enabled = isEnabled,
                value = current as? String,
            )
            else -> error("Unsupported setting type ${javaClass.simpleName}")
        }
    }

    // ---- combined updates ----

    private fun chapterItems(title: String, chapters: List<SChapter>): List<ItemDto> = chapters.map { chapter ->
        // Sources may leave the number unset (-1); work it out from the name as Mihon does.
        val number = ChapterRecognition.parseChapterNumber(title, chapter.name, chapter.chapter_number.toDouble())
        chapter.toDto().copy(number = number.toFloat())
    }

    /** A title's details and chapter (or episode/season) list, each half with its own error. */
    private suspend fun titleUpdate(
        loaded: LoadedSource,
        url: String,
        title: String,
        memo: String?,
        seasons: Boolean,
    ): TitleUpdateDto = when (loaded) {
        is LoadedSource.Manga -> mangaTitleUpdate(loaded, url, title, memo)
        is LoadedSource.Anime -> animeUpdate(loaded, url, title, memo, seasons)
    }

    private suspend fun mangaTitleUpdate(loaded: LoadedSource.Manga, url: String, title: String, memo: String?): TitleUpdateDto {
        val input = manga(url, title, memo)
        fun finish(fresh: SManga): EntryDto = fresh.also {
            it.url = url
            if (runCatching { it.title }.isFailure) it.title = title
        }.toDto()
        fun message(e: Throwable): String = e.message ?: e.toString()

        val slot = mangaUpdates.computeIfAbsent("${loaded.source.id}|$url") { MangaUpdateSlot() }
        return slot.lock.withLock {
            slot.update?.takeIf { System.currentTimeMillis() - slot.at < MANGA_UPDATE_REUSE_MS }?.let { reused ->
                slot.update = null // Used once: a later refresh asks the site again.
                return@withLock fromMangaUpdate(reused, url, title, null)
            }
            var combinedError: Throwable? = null
            val combined = try {
                loaded.source.getMangaUpdate(input, emptyList(), fetchDetails = true, fetchChapters = true)
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (isCloudflare(e)) throw e
                combinedError = e
                null
            }
            if (combined != null) {
                return@withLock fromMangaUpdate(combined, url, title, combinedError)
            }
            var details: EntryDto? = null
            var detailsError: String? = null
            var chapters: List<ItemDto> = emptyList()
            var chaptersError: String? = null
            try {
                details = finish(loaded.source.getMangaUpdate(input, emptyList(), fetchDetails = true, fetchChapters = false).manga.invoke())
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: Throwable) {
                detailsError = message(e)
            }
            try {
                chapters = chapterItems(title, loaded.source.getMangaUpdate(input, emptyList(), fetchDetails = false, fetchChapters = true).chapters.invoke())
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: Throwable) {
                chaptersError = message(e)
            }
            if (detailsError != null && chaptersError != null) combinedError?.let { throw it }
            TitleUpdateDto(
                details = details,
                detailsError = detailsError,
                items = chapters,
                itemsError = chaptersError,
            )
        }
    }

    /**
     * Runs both halves of a combined update. Newer (tachiyomix 1.7) updates hand back suspend
     * callbacks; the details and the chapter list run alongside each other, each with its own error.
     */
    private suspend fun fromMangaUpdate(
        update: SMangaUpdate,
        url: String,
        title: String,
        combinedError: Throwable?,
    ): TitleUpdateDto {
        fun finish(fresh: SManga): EntryDto = fresh.also {
            it.url = url
            if (runCatching { it.title }.isFailure) it.title = title
        }.toDto()
        fun message(e: Throwable): String = e.message ?: e.toString()
        val (detailsResult, chaptersResult) = kotlinx.coroutines.supervisorScope {
            val detailJob = async<Result<EntryDto>>(Dispatchers.IO) {
                try {
                    Result.success(finish(update.manga.invoke()))
                } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    Result.failure(e)
                }
            }
            val chapterJob = async<Result<List<ItemDto>>>(Dispatchers.IO) {
                try {
                    Result.success(chapterItems(title, update.chapters.invoke()))
                } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    Result.failure(e)
                }
            }
            detailJob.await() to chapterJob.await()
        }
        if (detailsResult.isSuccess && chaptersResult.isSuccess) {
            return TitleUpdateDto(details = detailsResult.getOrThrow(), items = chaptersResult.getOrThrow())
        }
        if (detailsResult.isFailure && chaptersResult.isFailure) {
            throw detailsResult.exceptionOrNull() ?: combinedError ?: chaptersResult.exceptionOrNull()!!
        }
        return TitleUpdateDto(
            details = detailsResult.getOrNull(),
            detailsError = detailsResult.exceptionOrNull()?.let { message(it) },
            items = chaptersResult.getOrDefault(emptyList()),
            itemsError = chaptersResult.exceptionOrNull()?.let { message(it) },
        )
    }

    private fun isCloudflare(e: Throwable): Boolean =
        generateSequence(e) { it.cause }.any { it is CloudflareChallengeException }

    // ---- anime ----

    /**
     * The title's details and its episode or season list in one call (extension-lib 17's combined
     * update). A source that answers both from one page does that work once; when the combined
     * call fails, each half is asked on its own so one failure does not take the other down.
     */
    private suspend fun animeUpdate(
        loaded: LoadedSource.Anime,
        url: String,
        title: String,
        memo: String?,
        seasons: Boolean,
    ): TitleUpdateDto {
        val input = anime(url, title, memo, seasons)
        fun finish(fresh: SAnime): EntryDto = fresh.also {
            it.url = url
            if (runCatching { it.title }.isFailure) it.title = title
            if (seasons) it.fetch_type = FetchType.Seasons
        }.toDto()
        fun message(e: Throwable): String = e.message ?: e.toString()

        if (seasons) {
            var combinedError: Throwable? = null
            val combined = try {
                loaded.source.getAnimeSeasonUpdate(input, emptyList(), fetchDetails = true, fetchSeasons = true)
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (isCloudflare(e)) throw e
                combinedError = e
                null
            }
            if (combined != null) {
                return TitleUpdateDto(details = finish(combined.anime), seasons = combined.seasons.map { it.toDto() })
            }
            var details: EntryDto? = null
            var detailsError: String? = null
            var seasonList: List<EntryDto> = emptyList()
            var seasonsError: String? = null
            try {
                details = finish(loaded.source.getAnimeDetails(input))
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: Throwable) {
                detailsError = message(e)
            }
            try {
                seasonList = loaded.source.getSeasonList(input).map { it.toDto() }
            } catch (e: kotlin.coroutines.cancellation.CancellationException) {
                throw e
            } catch (e: Throwable) {
                seasonsError = message(e)
            }
            if (detailsError != null && seasonsError != null) combinedError?.let { throw it }
            return TitleUpdateDto(
                details = details,
                detailsError = detailsError,
                seasons = seasonList,
                seasonsError = seasonsError,
            )
        }

        var combinedError: Throwable? = null
        val combined = try {
            loaded.source.getAnimeEpisodeUpdate(input, emptyList(), fetchDetails = true, fetchEpisodes = true)
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Throwable) {
            if (isCloudflare(e)) throw e
            combinedError = e
            null
        }
        if (combined != null) {
            return TitleUpdateDto(details = finish(combined.anime), items = episodeItems(title, combined.episodes))
        }
        var details: EntryDto? = null
        var detailsError: String? = null
        var episodeList: List<ItemDto> = emptyList()
        var episodesError: String? = null
        try {
            details = finish(loaded.source.getAnimeDetails(input))
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Throwable) {
            detailsError = message(e)
        }
        try {
            episodeList = episodeItems(title, loaded.source.getEpisodeList(input))
        } catch (e: kotlin.coroutines.cancellation.CancellationException) {
            throw e
        } catch (e: Throwable) {
            episodesError = message(e)
        }
        if (detailsError != null && episodesError != null) combinedError?.let { throw it }
        return TitleUpdateDto(
            details = details,
            detailsError = detailsError,
            items = episodeList,
            itemsError = episodesError,
        )
    }

    /** What a combined details call returned for the list call that follows it, for a moment. */
    private val sharedEpisodes = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, List<SEpisode>>>()
    private val sharedSeasons = java.util.concurrent.ConcurrentHashMap<String, Pair<Long, List<SAnime>>>()
    private const val SHARED_UPDATE_MS = 20_000L

    private fun sharedListEpisodes(key: String): List<SEpisode>? {
        val (at, list) = sharedEpisodes.remove(key) ?: return null
        return list.takeIf { list.isNotEmpty() && System.currentTimeMillis() - at < SHARED_UPDATE_MS }
    }

    private fun sharedListSeasons(key: String): List<SAnime>? {
        val (at, list) = sharedSeasons.remove(key) ?: return null
        return list.takeIf { list.isNotEmpty() && System.currentTimeMillis() - at < SHARED_UPDATE_MS }
    }

    private fun episodeItems(title: String, list: List<SEpisode>): List<ItemDto> = list.map { episode ->
        // Sources may leave the number unset (-1); work it out from the name as Aniyomi does.
        val dto = episode.toDto()
        if (dto.number >= 0) {
            dto
        } else {
            dto.copy(number = ChapterRecognition.parseChapterNumber(title, dto.name, dto.number.toDouble()).toFloat())
        }
    }

    private suspend fun episodes(
        loaded: LoadedSource.Anime,
        url: String,
        title: String,
        memo: String?,
        seasons: Boolean,
    ): List<ItemDto> {
        sharedListEpisodes("${loaded.source.id}|$url")?.let { return episodeItems(title, it) }
        val input = anime(url, title, memo, seasons)
        val list = try {
            loaded.source.getAnimeEpisodeUpdate(input, emptyList(), fetchDetails = false, fetchEpisodes = true).episodes
        } catch (_: UnsupportedOperationException) {
            loaded.source.getEpisodeList(input)
        } catch (_: AbstractMethodError) {
            loaded.source.getEpisodeList(input)
        } catch (_: NoSuchMethodError) {
            loaded.source.getEpisodeList(input)
        }
        return episodeItems(title, list)
    }

    /** The seasons of an anime that lists those instead of episodes (extension-lib 16/17). */
    private suspend fun seasons(loaded: LoadedSource.Anime, url: String, title: String, memo: String?): List<EntryDto> {
        sharedListSeasons("${loaded.source.id}|$url")?.let { return it.map { season -> season.toDto() } }
        val input = anime(url, title, memo, seasons = true)
        val list = try {
            loaded.source.getAnimeSeasonUpdate(input, emptyList(), fetchDetails = false, fetchSeasons = true).seasons
        } catch (_: UnsupportedOperationException) {
            loaded.source.getSeasonList(input)
        } catch (_: AbstractMethodError) {
            loaded.source.getSeasonList(input)
        } catch (_: NoSuchMethodError) {
            loaded.source.getSeasonList(input)
        }
        return list.map { it.toDto() }
    }

    /** Mirrors Nekoyomi's EpisodeLoader: hosters when the extension implements them, plain videos otherwise. */
    private suspend fun videos(loaded: LoadedSource.Anime, episode: SEpisode): List<HosterDto> {
        val source = loaded.source
        val http = source as? AnimeHttpSource
        if (http == null || !hasHosters(http)) {
            val hoster = Hoster(hosterName = Hoster.NO_HOSTER_LIST, videoList = source.getVideoList(episode))
            val found = load(loaded, listOf(hoster))
            if (found.all { it.videos.isEmpty() }) {
                found.firstNotNullOfOrNull { it.error }?.let { error(it) }
            }
            return found
        }

        val hosters = with(http) { source.getHosterList(episode).sortHosters() }
        if (hosters.isEmpty()) error("The extension found no servers for this episode")
        // Hosters that already carry a video list are resolved now; the rest are handed over as
        // lazy choices so the first playable server answers at once instead of every server's
        // streams being resolved (and awaited) before playback can begin.
        val embedded = hosters.filter { it.videoList != null }
        val deferred = hosters.filter { it.videoList == null }
        val found = if (embedded.isEmpty()) emptyList() else load(loaded, embedded)
        val lazyDtos = deferred.map { HosterDto(it.hosterName, it.hosterUrl, emptyList(), lazyKey = listOf(it).serialize()) }
        if (found.any { it.videos.isNotEmpty() } || lazyDtos.isNotEmpty()) return found + lazyDtos
        found.firstNotNullOfOrNull { it.error }?.let { error(it) }
        return found
    }

    private suspend fun load(loaded: LoadedSource.Anime, hosters: List<Hoster>): List<HosterDto> = coroutineScope {
        val gate = Semaphore(MAX_PARALLEL)
        hosters.map { hoster ->
            async(Dispatchers.IO) {
                gate.withPermit {
                    runCatching { hosterVideos(loaded, hoster) }.getOrElse {
                        HosterDto(hoster.hosterName, hoster.hosterUrl, emptyList(), error = it.message ?: it.toString())
                    }
                }
            }
        }.awaitAll()
    }

    private suspend fun hosterVideos(loaded: LoadedSource.Anime, hoster: Hoster): HosterDto {
        val source = loaded.source
        val http = source as? AnimeHttpSource
        val listed = hoster.videoList ?: source.getVideoList(hoster)
        // An empty answer says why, so "no videos" can be told apart from a server that failed.
        if (listed.isEmpty()) return HosterDto(hoster.hosterName, hoster.hosterUrl, emptyList(), error = "The extension found no videos on this server")
        if (http == null) return HosterDto(hoster.hosterName, hoster.hosterUrl, listed.map { it.toDto(null) })

        val sorted = with(http) { listed.sortVideos() }
        val gate = Semaphore(MAX_PARALLEL)
        val results = coroutineScope {
            sorted.map { video ->
                async(Dispatchers.IO) {
                    gate.withPermit {
                        runCatching { withTimeoutOrNull(RESOLVE_TIMEOUT) { Resolved(resolve(http, video)) } ?: throw ResolveTimeout() }
                    }
                }
            }.awaitAll()
        }
        val resolved = results.mapNotNull { it.getOrNull()?.video }
        if (resolved.isEmpty()) {
            results.firstNotNullOfOrNull { it.exceptionOrNull()?.takeIf { e -> e !is ResolveTimeout } }?.let { throw it }
            val error = if (results.any { it.exceptionOrNull() is ResolveTimeout }) {
                "Finding the video address took too long"
            } else {
                "The extension turned down all ${listed.size} videos it found"
            }
            return HosterDto(hoster.hosterName, hoster.hosterUrl, emptyList(), error = error)
        }
        return HosterDto(hoster.hosterName, hoster.hosterUrl, resolved.map { prepare(loaded, it).toDto(http.headers) })
    }

    /** Local HTTP servers a source keeps for streams that use `http://localhost:1` placeholders. */
    private val animeServers = java.util.Collections.synchronizedMap(java.util.WeakHashMap<Any, HttpServer>())

    /**
     * Extensions that serve streams through their own local HttpServer return placeholder URLs;
     * Aniyomi points them at the server's real port before playing. The server starts on first use
     * and is kept for as long as its source lives.
     */
    private fun serverFor(loaded: LoadedSource.Anime): HttpServer? {
        val source = loaded.source
        val http = source as? AnimeHttpSource ?: return null
        synchronized(animeServers) { animeServers[source] }?.let { server ->
            runCatching { if (!server.isRunning()) server.start() }
            return server
        }
        val server = runCatching { http.createHttpServer() }.getOrNull()
            ?: runCatching { http.server }.getOrNull()
            ?: return null
        runCatching { if (!server.isRunning()) server.start() }
        synchronized(animeServers) { animeServers[source] = server }
        return server
    }

    private fun prepare(loaded: LoadedSource.Anime, video: Video): Video {
        if (!video.usesHttpServer()) return video
        val server = serverFor(loaded) ?: return video
        val port = runCatching { server.listeningPort }.getOrNull() ?: return video
        if (port <= 0) return video
        return runCatching { video.copyHttpServer(port) }.getOrDefault(video)
    }

    /** The video with its address: extensions may leave finding it until the video is chosen. */
    private suspend fun resolve(source: AnimeHttpSource, video: Video): Video? {
        // "null" marks the extension-lib 14 way, where the address comes from a page of its own.
        val addressed = if (video.videoUrl == "null") {
            runCatching { video.copy(videoUrl = source.getVideoUrl(video)) }.getOrElse { video }
        } else {
            video
        }
        // A failure keeps the original; null is a video the extension rejects.
        val resolved = if (addressed.initialized) addressed else runCatching { source.resolveVideo(addressed) }.getOrElse { addressed }
        return resolved?.takeIf { it.videoUrl.isNotBlank() && it.videoUrl != "null" }
    }

    private const val MAX_PARALLEL = 6
    private const val RESOLVE_TIMEOUT = 40_000L

    /** A resolve that finished, holding null when the extension turned the video down. */
    private class Resolved(val video: Video?)

    private class ResolveTimeout : Exception("Finding the video address took too long")

    private fun hasHosters(source: AnimeHttpSource): Boolean {
        var current: Class<*> = source.javaClass
        while (current != ParsedAnimeHttpSource::class.java && current != AnimeHttpSource::class.java && current != AnimeSource::class.java) {
            if (current.declaredMethods.any { it.name in HOSTER_METHODS }) return true
            current = current.superclass ?: return false
        }
        return false
    }

    private val HOSTER_METHODS = setOf(
        "getHosterList",
        "hosterListRequest",
        "hosterListParse",
        "hosterListSelector",
        "hosterFromElement",
    )

    // ---- mapping ----

    private fun SManga.toDto() = EntryDto(
        url = url,
        title = title,
        thumbnailUrl = thumbnail_url,
        author = author,
        artist = artist,
        description = description,
        genres = genre.splitGenres(),
        status = status,
        initialized = initialized,
        memo = memo.asMemo(),
    )

    private fun SAnime.toDto() = EntryDto(
        url = url,
        title = title,
        thumbnailUrl = thumbnail_url,
        author = author,
        artist = artist,
        description = description,
        genres = genre.splitGenres(),
        status = status,
        initialized = initialized,
        memo = runCatching { memo }.getOrNull().asMemo(),
        hasSeasons = fetch_type == FetchType.Seasons,
        seasonNumber = season_number.takeIf { it >= 0 },
    )

    private fun String?.splitGenres() = orEmpty().split(',').map { it.trim() }.filter { it.isNotEmpty() }

    private fun SChapter.toDto() = ItemDto(url, name, chapter_number, date_upload, scanlator, memo = memo.asMemo())

    private fun SEpisode.toDto() = ItemDto(
        url, name, episode_number, date_upload, scanlator, summary, preview_url, fillermark,
        memo = runCatching { memo }.getOrNull().asMemo(),
    )

    private fun Video.toDto(sourceHeaders: Headers?) = VideoDto(
        url = videoUrl,
        quality = videoTitle,
        resolution = resolution,
        headers = (headers ?: sourceHeaders)?.toMap().orEmpty(),
        subtitles = subtitleTracks.map { TrackDto(it.url, it.lang) },
        audio = audioTracks.map { TrackDto(it.url, it.lang) },
        preferred = preferred,
        timestamps = timestamps.map { TimestampDto(it.start, it.end, it.name, it.type.name) },
        playerOptions = mpvArgs.toMap(),
    )

    private fun Headers.toMap(): Map<String, String> = names().associateWith { get(it).orEmpty() }

    // ---- params ----

    private class Params(private val obj: JsonObject) {
        fun stringOrNull(key: String): String? = obj[key]?.jsonPrimitive?.content
        fun string(key: String): String = stringOrNull(key) ?: error("Missing parameter '$key'.")
        fun boolean(key: String): Boolean = stringOrNull(key)?.toBooleanStrictOrNull() ?: false
        fun int(key: String): Int = string(key).toInt()
        fun page(): Int = stringOrNull("page")?.toInt() ?: 1
        fun filters(): List<FilterDto> =
            stringOrNull("filters")?.let { json.decodeFromString<List<FilterDto>>(it) }.orEmpty()
        fun source(): LoadedSource {
            val id = string("source").toLong()
            // The app names the package it got the source from: load only that extension's
            // classes instead of every installed extension's the first time a source is used.
            stringOrNull("package")?.let { pkg ->
                runCatching { ExtensionRegistry.sources(pkg) }.getOrNull()
                    ?.firstOrNull { it.id == id }?.let { return it }
            }
            return ExtensionRegistry.source(id)
        }
        fun mangaSource(): LoadedSource.Manga = source() as? LoadedSource.Manga ?: error("Not a manga source.")
        /**
         * The chapter as the app stored it. Mihon passes the whole stored chapter, and sources read more
         * than its URL: the name, the scanlator (Guya-based sites pick the group's pages by it), the memo.
         */
        fun chapter(): SChapter = SChapter.create().also {
            it.url = string("url")
            it.name = stringOrNull("name").orEmpty()
            it.scanlator = stringOrNull("scanlator")
            it.chapter_number = stringOrNull("number")?.toFloatOrNull() ?: -1f
            it.date_upload = stringOrNull("dateUpload")?.toLongOrNull() ?: 0L
            stringOrNull("memo")?.let { memo -> it.memo = parseMemo(memo) }
        }

        /** The episode as the app stored it: extensions read its name and number too. */
        fun episode(): SEpisode = SEpisode.create().also {
            it.url = string("url")
            it.name = stringOrNull("name").orEmpty()
            it.scanlator = stringOrNull("scanlator")
            it.episode_number = stringOrNull("number")?.toFloatOrNull() ?: -1f
            it.date_upload = stringOrNull("dateUpload")?.toLongOrNull() ?: 0L
            it.summary = stringOrNull("summary")
            it.preview_url = stringOrNull("previewUrl")
            it.fillermark = boolean("filler")
            stringOrNull("memo")?.let { memo -> it.memo = parseMemo(memo) }
        }

        fun animeSource(): LoadedSource.Anime = source() as? LoadedSource.Anime ?: error("Not an anime source.")
    }
}
