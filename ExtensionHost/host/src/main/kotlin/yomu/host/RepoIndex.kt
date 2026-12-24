package yomu.host

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request

/** One extension listed by a repo, normalized across index formats. */
@Serializable
data class RepoExtension(
    val name: String,
    val packageName: String,
    val kind: ExtensionKind,
    val versionName: String,
    val versionCode: Long,
    val libVersion: Double,
    val nsfw: Boolean,
    val torrent: Boolean,
    val apkUrl: String,
    /** Pre-converted JAR some repos publish next to the APK. */
    val jarUrl: String? = null,
    val iconUrl: String? = null,
    val sources: List<RepoSource>,
)

@Serializable
data class RepoSource(val id: String, val name: String, val lang: String, val baseUrl: String? = null)

@Serializable
data class Repo(
    val baseUrl: String,
    val name: String,
    /** SHA-256 of the certificate the repo's APKs must be signed with, when the repo publishes it. */
    val signingKey: String? = null,
    val extensions: List<RepoExtension>,
)

/**
 * Reads extension repo indexes. Accepts any of a repo's index URLs (index.min.json, index.json,
 * index.pb or repo.json) and reads from the repo folder, preferring Mihon's newer `index.json`
 * and falling back to the classic `index.min.json` (the format Aniyomi repos use).
 *
 * The protobuf `index.pb` (`index_v2`) isn't parsed: repos that publish it also
 * publish the same data as `index.json`, which is what Nekoyomi reads too.
 */
class RepoIndex(private val client: OkHttpClient, private val json: Json) {

    fun load(anyIndexUrl: String): Repo {
        val base = repoBase(anyIndexUrl)
        val meta = runCatching { json.decodeFromString<RepoJson>(fetch("$base/repo.json")) }.getOrNull()

        val v2 = runCatching { json.decodeFromString<IndexV2>(fetch("$base/index.json")) }.getOrNull()
        if (v2 != null && v2.extensionList.extensions.isNotEmpty()) {
            return Repo(
                baseUrl = base,
                name = v2.name ?: meta?.meta?.name ?: base,
                signingKey = (v2.signingKey ?: meta?.meta?.signingKeyFingerprint)?.lowercase(),
                extensions = v2.extensionList.extensions.mapNotNull { it.toRepoExtension() },
            )
        }

        val classic = json.decodeFromString<List<ClassicExtension>>(fetch("$base/index.min.json"))
        return Repo(
            baseUrl = base,
            name = meta?.meta?.name ?: base,
            signingKey = meta?.meta?.signingKeyFingerprint?.lowercase(),
            extensions = classic.map { it.toRepoExtension(base) },
        )
    }

    private fun fetch(url: String): String =
        client.newCall(Request.Builder().url(url).build()).execute().use { response ->
            if (response.code == 404) throw IllegalStateException("There's no extension index at $url (HTTP 404). Check the repository's address.")
            check(response.isSuccessful) { "HTTP ${response.code} for $url" }
            response.body.string()
        }

    companion object {
        private val INDEX_FILES = listOf("index.min.json", "index.json", "index.pb", "repo.json")

        fun repoBase(url: String): String {
            var base = url.trim().trimEnd('/')
            INDEX_FILES.forEach { base = base.removeSuffix("/$it") }
            return base
        }

        fun kindOf(packageName: String): ExtensionKind =
            if (".animeextension." in packageName) ExtensionKind.ANIME else ExtensionKind.MANGA
    }
}

// ---- index.json (Mihon 0.20+ / "tachiyomix 1.6") ----

@Serializable
private data class IndexV2(
    val name: String? = null,
    val signingKey: String? = null,
    val extensionList: ExtensionListV2,
)

@Serializable
private data class ExtensionListV2(val extensions: List<ExtensionV2>)

@Serializable
private data class ExtensionV2(
    val name: String,
    val packageName: String,
    val resources: ResourcesV2,
    val extensionLib: String,
    val versionCode: String,
    val versionName: String,
    val contentWarning: String? = null,
    val sources: List<SourceV2>? = null,
) {
    fun toRepoExtension(): RepoExtension? {
        // An entry whose version can't be read is still listed: the APK says what it is when installed.
        val lib = extensionLib.toDoubleOrNull() ?: 0.0
        return RepoExtension(
            name = name.substringAfter("Tachiyomi: ").substringAfter("Aniyomi: "),
            packageName = packageName,
            kind = RepoIndex.kindOf(packageName),
            versionName = versionName,
            versionCode = versionCode.toLongOrNull() ?: 0,
            libVersion = lib,
            nsfw = contentWarning != null && !contentWarning.equals("CONTENT_WARNING_SAFE", ignoreCase = true),
            torrent = false,
            apkUrl = resources.apkUrl,
            jarUrl = resources.jarUrl,
            iconUrl = resources.iconUrl,
            sources = sources.orEmpty().map { RepoSource(it.id, it.name, it.language, it.homeUrl) },
        )
    }
}

@Serializable
private data class ResourcesV2(val apkUrl: String, val iconUrl: String? = null, val jarUrl: String? = null)

@Serializable
private data class SourceV2(val id: String, val name: String, val language: String, val homeUrl: String? = null)

// ---- index.min.json (classic Tachiyomi/Aniyomi) ----

@Serializable
private data class ClassicExtension(
    val name: String,
    val pkg: String,
    val apk: String,
    val lang: String,
    val code: Long,
    val version: String,
    val nsfw: Int = 0,
    val torrent: Int = 0,
    val sources: List<ClassicSource>? = null,
) {
    fun toRepoExtension(base: String) = RepoExtension(
        name = name.substringAfter("Tachiyomi: ").substringAfter("Aniyomi: "),
        packageName = pkg,
        kind = RepoIndex.kindOf(pkg),
        versionName = version,
        versionCode = code,
        libVersion = version.substringBeforeLast('.').toDoubleOrNull() ?: 0.0,
        nsfw = nsfw == 1,
        torrent = torrent == 1,
        apkUrl = "$base/apk/$apk",
        iconUrl = "$base/icon/$pkg.png",
        sources = sources.orEmpty().map { RepoSource(it.id, it.name, it.lang, it.baseUrl) },
    )
}

@Serializable
private data class ClassicSource(val id: String, val name: String, val lang: String, val baseUrl: String? = null)

// ---- repo.json ----

@Serializable
private data class RepoJson(val meta: RepoMeta? = null)

@Serializable
private data class RepoMeta(val name: String? = null, val signingKeyFingerprint: String? = null)
