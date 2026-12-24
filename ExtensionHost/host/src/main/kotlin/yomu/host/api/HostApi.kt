package yomu.host.api

import eu.kanade.tachiyomi.animesource.AnimeCatalogueSource
import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.model.AnimeFilter
import eu.kanade.tachiyomi.animesource.model.AnimeFilterList
import eu.kanade.tachiyomi.animesource.model.FetchType
import eu.kanade.tachiyomi.animesource.model.Hoster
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
import yomu.host.RepoIndex
import yomu.host.net.SecureDns
import yomu.host.web.HostWebViews
import eu.kanade.tachiyomi.network.interceptor.CloudflareChallengeException
import eu.kanade.tachiyomi.network.interceptor.CloudflareInterceptor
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
 * Methods: repo, installed, install, uninstall, sources, popular, latest, search, details,
 * chapters, pages, image, cover, text, episodes, seasons, videos, hoster, webUrl, filters,
 * preferences, setPreference, userAgent, setUserAgent, cookies, setCookies, clearCookies, setDns,
 * setNativeTls, certificates, webViewEvent, selfTest.
 */
object HostApi {
    /** Shared with extensions: reads parameters and repo files. */
    private val json by lazy { Injekt.get<Json>() }

    /** Writes results. Every field is written, defaults included, so the app's decoders find them. */
    private val out = Json {
        encodeDefaults = true
        explicitNulls = false
    }
    private val network by lazy { Injekt.get<eu.kanade.tachiyomi.network.NetworkHelper>() }

    /** Runs [method] with JSON object [params]; returns JSON, or an [ErrorDto] if it failed. */
    fun call(method: String, params: String): String {
        var p: Params? = null
        return try {
            val parsed = Params(if (params.isBlank()) JsonObject(emptyMap()) else json.decodeFromString<JsonObject>(params))
            p = parsed
            out.encodeToString(JsonElement.serializer(), runBlocking { dispatch(method, parsed) })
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
        val missing = generateSequence(e) { it.cause }.filterIsInstance<LinkageError>().firstOrNull() ?: return null
        val what = missing.message?.substringBefore(" (")?.replace('/', '.') ?: missing.javaClass.simpleName
        val pkg = p?.stringOrNull("package")
            ?: runCatching { p?.source()?.packageName }.getOrNull()
        val ext = pkg?.let { ExtensionRegistry.installedOrNull(it) }
            ?: return "The extension needs something this version of Yomu doesn't have ($what)."
        val tested = if (ext.kind == ExtensionKind.ANIME) ExtensionRegistry.ANIME_LIB_VERSIONS else ExtensionRegistry.MANGA_LIB_VERSIONS
        fun Double.shown() = toString().removeSuffix(".0")
        return if (ExtensionRegistry.untested(ext.kind, ext.libVersion)) {
            "${ext.name} is built for extension-lib ${ext.libVersion.shown()}, and Yomu knows " +
                "${tested.start.shown()} to ${tested.endInclusive.shown()}. " +
                "It needs something Yomu doesn't have yet ($what)."
        } else {
            "${ext.name} needs something Yomu doesn't have yet ($what)."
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

    private suspend fun dispatch(method: String, p: Params): JsonElement =
        when (method) {
            "repo" -> encode(RepoIndex(network.client, json).load(p.string("url")))
            "installed" -> encode(ExtensionRegistry.installed())
            "install" -> {
                val repo = RepoIndex(network.client, json).load(p.string("repo"))
                val pkg = p.string("package")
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
            // The user agent the app's web view must use: Cloudflare ties its clearance to it.
            "userAgent" -> encode(network.defaultUserAgentProvider())
            "setUserAgent" -> {
                network.client // builds the client, and with it the interceptor that changes the user agent
                val setter = CloudflareInterceptor.userAgentSetter ?: error("The network client isn't ready.")
                setter(p.string("userAgent"))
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
            "details" -> encode(details(p.source(), p.string("url"), p.stringOrNull("title").orEmpty(), p.stringOrNull("memo")))
            "chapters" -> encode(
                chapters(p.mangaSource(), p.string("url"), p.stringOrNull("title").orEmpty(), p.stringOrNull("memo")),
            )
            "pages" -> encode(pages(p.mangaSource(), p.chapter()))
            "image" -> encode(
                image(
                    p.mangaSource(),
                    Page(p.int("index"), p.stringOrNull("url").orEmpty(), p.stringOrNull("imageUrl")),
                ),
            )
            "cover" -> encode(cover(p.source(), p.string("url")))
            "text" -> encode(text(p.mangaSource(), p.chapter()))
            "episodes" -> encode(episodes(p.animeSource(), p.string("url"), p.stringOrNull("title").orEmpty()))
            "seasons" -> encode(seasons(p.animeSource(), p.string("url"), p.stringOrNull("title").orEmpty()))
            "videos" -> encode(videos(p.animeSource(), p.episode()))
            "hoster" -> encode(hosterVideos(p.animeSource(), p.string("hoster").toHosterList().first()))
            "webUrl" -> encode(webUrl(p.source(), p))
            "preferences" -> encode(preferences(p.source()))
            "setPreference" -> encode(setPreference(p.source(), p.string("key"), p.string("value")))
            "webViewEvent" -> HostWebViews.event(p.string("id"), p.string("type"), json.parseToJsonElement(p.string("data")).jsonObject)
            "selfTest" -> selfTest()
            else -> error("Unknown method '$method'.")
        }

    private inline fun <reified T> encode(value: T): JsonElement = out.encodeToJsonElement(value)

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

    private fun JsonObject.asMemo(): String? = takeIf { it.isNotEmpty() }?.toString()

    private fun anime(url: String, title: String) = SAnime.create().also {
        it.url = url
        it.title = title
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

    private suspend fun details(loaded: LoadedSource, url: String, title: String, memo: String?): EntryDto =
        when (loaded) {
            is LoadedSource.Manga -> mangaUpdate(loaded, url, title, memo, details = true)
                .manga.also {
                    it.url = url
                    // Some sources return only what changed, without the title (Mihon keeps the old one).
                    if (runCatching { it.title }.isFailure) it.title = title
                }.toDto()
            is LoadedSource.Anime -> loaded.source.getAnimeDetails(anime(url, title)).also {
                it.url = url
                if (runCatching { it.title }.isFailure) it.title = title
            }.toDto()
        }

    // ---- manga ----

    private suspend fun chapters(loaded: LoadedSource.Manga, url: String, title: String, memo: String?): List<ItemDto> =
        mangaUpdate(loaded, url, title, memo, details = false)
            .chapters.map { chapter ->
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
    private suspend fun image(loaded: LoadedSource.Manga, page: Page): ImageDto {
        val source = loaded.source as? HttpSource ?: error("${loaded.name} doesn't serve images over HTTP.")
        if (page.imageUrl.isNullOrEmpty()) page.imageUrl = source.getImageUrl(page)

        val dir = File(HostRuntime.dataDir, "cache/images").also { it.mkdirs() }
        source.getImage(page).use { response ->
            val type = response.body.contentType()
            val file = File(dir, "${sha1(source.id.toString() + page.imageUrl)}.${type?.subtype ?: "img"}")
            file.outputStream().use { response.body.byteStream().copyTo(it) }
            return ImageDto(file.absolutePath, type?.toString(), file.length())
        }
    }

    /** A novel chapter's text, as HTML. */
    private suspend fun text(loaded: LoadedSource.Manga, chapter: SChapter): String =
        loaded.source.getPageList(chapter).map { NovelSources.text(loaded.source, it) }.joinToString("\n")

    private fun sha1(s: String) = MessageDigest.getInstance("SHA-1").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }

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
    private fun cover(loaded: LoadedSource, url: String): ImageDto {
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
        client.newCall(Request.Builder().url(address).headers(headers).build()).execute().use { response ->
            if (!response.isSuccessful) error("The cover returned HTTP ${response.code}.")
            val type = response.body.contentType()
            val file = File(dir, "cover-${sha1(loaded.id.toString() + url)}.${type?.subtype ?: "img"}")
            file.outputStream().use { response.body.byteStream().copyTo(it) }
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
        val file = File(HostRuntime.dataDir, "cacert.pem")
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

    /**
     * Checks the parts extensions stand on, without an extension: JavaScript, HTML parsing, JSON and
     * an HTTPS request. Fails with every check that didn't pass.
     */
    private fun selfTest(): JsonElement {
        val failures = mutableListOf<String>()
        val results = buildJsonObject {
            fun check(name: String, expected: Any?, value: () -> Any?) {
                val actual = runCatching { value() }.getOrElse { "${it.javaClass.simpleName}: ${it.message}" }
                val ok = actual == expected
                put(name, if (ok) "ok" else "got $actual")
                if (!ok) failures += "$name: got $actual, expected $expected"
            }
            fun js(script: String): Any? = app.cash.quickjs.QuickJs.create().use { it.evaluate(script) }

            put("javaScript", if (NativeServices.hasJavaScript) "JavaScriptCore" else "Rhino")
            put("webView", NativeServices.hasWebView)
            put("tls", if (NativeServices.hasTls && yomu.host.net.NativeTls.enabled) "Apple" else "Java")
            check("js string", "a\u00e9\u6f22\ud83d\ude00") { js("'a\\u00e9\\u6f22\\ud83d\\ude00'") }
            check("js int", 42) { js("40 + 2") }
            check("js double", 0.25) { js("1 / 4") }
            check("js bool", true) { js("1 < 2") }
            check("js undefined", null) { js("undefined") }
            check("js arrow", "v3") { js("const f = (x) => `v\${x}`; f(3)") }
            check("js array", listOf("x", "y")) { (js("['x','y']") as Array<*>).toList() }
            check("js error", true) { runCatching { js("throw new Error('no')") }.isFailure }
            check("js binding", "HELLO 3") {
                app.cash.quickjs.QuickJs.create().use {
                    it.set("host", SelfTestApi::class.java, object : SelfTestApi {
                        override fun shout(text: String, times: Int) = text.uppercase() + " " + times
                    })
                    it.evaluate("host.shout('hello', 3)")
                }
            }
            if (NativeServices.hasJavaScript) {
                check("js class", 7) { js("class A { #v = 7; get v() { return this.#v } } new A().v") }
                check("js spread", 9) { js("Math.max(...[1, 9, 4])") }
                check("js async", "function") { js("async function h() { return 1 } typeof h") }
            }
            check("certificates", true) { File(certificates()).readText().contains("BEGIN CERTIFICATE") }
            check("dns message", listOf("192.0.2.7")) { SecureDns.selfTest() }
            check("html", "two") { org.jsoup.Jsoup.parse("<p>one<p class=a>two").selectFirst("p.a")?.text() }
            // Android's WebView support library, which extensions bring along, finds the host's glue.
            check("webview library", emptyList<String>()) { yomu.host.web.WebViewGlue.selfTest() }
            // The network may be unavailable where this runs, so it is reported but doesn't fail the test.
            put(
                "https",
                runCatching {
                    network.client.newCall(Request.Builder().url("https://example.com/").build()).execute().use { it.code.toString() }
                }.getOrElse { "failed: ${it.message}" },
            )
        }
        if (failures.isNotEmpty()) error("Self-test failed: " + failures.joinToString("; "))
        return results
    }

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

    // ---- anime ----

    private suspend fun episodes(loaded: LoadedSource.Anime, url: String, title: String): List<ItemDto> =
        loaded.source.getEpisodeList(anime(url, title)).map { episode ->
            // Sources may leave the number unset (-1); work it out from the name as Aniyomi does.
            val dto = episode.toDto()
            if (dto.number >= 0) {
                dto
            } else {
                dto.copy(number = ChapterRecognition.parseChapterNumber(title, dto.name, dto.number.toDouble()).toFloat())
            }
        }

    /** The seasons of an anime that lists those instead of episodes (extension-lib 16). */
    private suspend fun seasons(loaded: LoadedSource.Anime, url: String, title: String): List<EntryDto> =
        loaded.source.getSeasonList(anime(url, title).also { it.fetch_type = FetchType.Seasons }).map { it.toDto() }

    /** Mirrors Nekoyomi's EpisodeLoader: hosters when the extension implements them, plain videos otherwise. */
    private suspend fun videos(loaded: LoadedSource.Anime, episode: SEpisode): List<HosterDto> {
        val source = loaded.source
        val http = source as? AnimeHttpSource
        val hosters: List<Hoster> =
            if (http != null && hasHosters(http)) {
                with(http) { getHosterList(episode).sortHosters() }
            } else {
                listOf(Hoster(hosterName = Hoster.NO_HOSTER_LIST, videoList = source.getVideoList(episode)))
            }

        // Servers are asked side by side, and one that fails doesn't take the others down with it.
        val (later, now) = hosters.partition { it.lazy && it.videoList == null }
        val found = load(loaded, now)
        if (found.any { it.videos.isNotEmpty() }) {
            return found + later.map { HosterDto(it.hosterName, it.hosterUrl, emptyList(), lazyKey = listOf(it).serialize()) }
        }
        val all = found + load(loaded, later)
        if (all.all { it.videos.isEmpty() }) all.firstNotNullOfOrNull { it.error }?.let { error(it) }
        return all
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
        return HosterDto(hoster.hosterName, hoster.hosterUrl, resolved.map { it.toDto(http.headers) })
    }

    /** The video with its address: extensions may leave finding it until the video is chosen. */
    private suspend fun resolve(source: AnimeHttpSource, video: Video): Video? {
        // "null" marks the extension-lib 14 way, where the address comes from a page of its own.
        val addressed = if (video.videoUrl == "null") video.copy(videoUrl = source.getVideoUrl(video)) else video
        // A failure keeps the original; null is a video the extension rejects.
        val resolved = if (addressed.initialized) addressed else runCatching { source.resolveVideo(addressed) }.getOrElse { addressed }
        return resolved?.takeIf { it.videoUrl.isNotBlank() && it.videoUrl != "null" }
    }

    private const val MAX_PARALLEL = 4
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

    private val HOSTER_METHODS = setOf("getHosterList", "hosterListRequest", "hosterListParse")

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
        hasSeasons = fetch_type == FetchType.Seasons,
        seasonNumber = season_number.takeIf { it >= 0 },
    )

    private fun String?.splitGenres() = orEmpty().split(',').map { it.trim() }.filter { it.isNotEmpty() }

    private fun SChapter.toDto() = ItemDto(url, name, chapter_number, date_upload, scanlator, memo = memo.asMemo())

    private fun SEpisode.toDto() = ItemDto(url, name, episode_number, date_upload, scanlator, summary, preview_url, fillermark)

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
        fun source(): LoadedSource = ExtensionRegistry.source(string("source").toLong())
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
        }

        fun animeSource(): LoadedSource.Anime = source() as? LoadedSource.Anime ?: error("Not an anime source.")
    }
}
