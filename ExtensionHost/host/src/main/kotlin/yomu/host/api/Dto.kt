package yomu.host.api

import kotlinx.serialization.Serializable
import yomu.host.ExtensionKind

// The JSON shapes the host returns. These are the contract with the Swift app: keep them stable
// and additive (new optional fields only), and mirror them as Codable structs on the iOS side.

@Serializable
data class SourceDto(
    val id: String,
    val name: String,
    val lang: String,
    val kind: ExtensionKind,
    val packageName: String,
    val supportsLatest: Boolean,
    val baseUrl: String? = null,
    /** Headers for loading covers (Referer, user agent). */
    val headers: Map<String, String> = emptyMap(),
    /** Its chapters are text ([HostApi]'s `text`), not images. */
    val novel: Boolean = false,
)

/** A manga or anime as listed in browse/search. `url` is the source-relative key used in later calls. */
@Serializable
data class EntryDto(
    val url: String,
    val title: String,
    val thumbnailUrl: String? = null,
    val author: String? = null,
    val artist: String? = null,
    val description: String? = null,
    val genres: List<String> = emptyList(),
    val status: Int = 0,
    val initialized: Boolean = false,
    /** Data the extension keeps with the entry (extension-lib 1.6). Pass it back unchanged. */
    val memo: String? = null,
    /** The anime has seasons, each an entry of its own with the episodes (extension-lib 16). */
    val hasSeasons: Boolean = false,
    /** Which season this is, when the source says. */
    val seasonNumber: Double? = null,
)

@Serializable
data class EntriesPageDto(val entries: List<EntryDto>, val hasNextPage: Boolean)

/** One title update: its details and the chapter or episode list it uses, in one call. */
@Serializable
data class TitleUpdateDto(
    val details: EntryDto? = null,
    val detailsError: String? = null,
    val items: List<ItemDto> = emptyList(),
    val itemsError: String? = null,
    val seasons: List<EntryDto> = emptyList(),
    val seasonsError: String? = null,
)

/** A manga chapter or anime episode. */
@Serializable
data class ItemDto(
    val url: String,
    val name: String,
    val number: Float,
    val dateUpload: Long,
    val scanlator: String? = null,
    val summary: String? = null,
    val previewUrl: String? = null,
    val filler: Boolean = false,
    /** Data the extension keeps with the chapter (extension-lib 1.6). Pass it back unchanged. */
    val memo: String? = null,
)

@Serializable
data class PageDto(
    val index: Int,
    val url: String,
    val imageUrl: String?,
    /** Headers the image request needs (Referer, cookies, user agent). */
    val headers: Map<String, String>,
)

/** The answer of a background warm-up that built a package's sources ahead of its first use. */
@Serializable
data class WarmDto(
    val ok: Boolean = true,
    val error: String? = null,
    val errorType: String? = null,
)

/** A page image the host downloaded into its cache. The app reads the file directly. */
@Serializable
data class ImageDto(val path: String, val contentType: String?, val size: Long)

@Serializable
data class TrackDto(val url: String, val lang: String)

@Serializable
data class VideoDto(
    val url: String,
    val quality: String,
    val resolution: Int? = null,
    val headers: Map<String, String>,
    val subtitles: List<TrackDto> = emptyList(),
    val audio: List<TrackDto> = emptyList(),
    val preferred: Boolean = false,
    val timestamps: List<TimestampDto> = emptyList(),
    /** Player options the extension asks for (mpv's names), e.g. to read a server's odd streams. */
    val playerOptions: Map<String, String> = emptyMap(),
)

/** A part of an episode, in seconds. `type` is Opening, Ending, Recap, MixedOp or Other. */
@Serializable
data class TimestampDto(val start: Double, val end: Double, val name: String, val type: String)

@Serializable
data class HosterDto(
    val name: String,
    val url: String,
    val videos: List<VideoDto>,
    /** Why this server gave no videos. */
    val error: String? = null,
    /** A server that is only asked when chosen: pass this to `hoster` to get its videos. */
    val lazyKey: String? = null,
)

@Serializable
data class ErrorDto(
    val error: String,
    val type: String,
    val trace: String? = null,
    /** For a Cloudflare challenge, the page to open in a web view. */
    val url: String? = null,
)

/** A cookie the app's web view got (Cloudflare clearance), for the host's requests. */
@Serializable
data class CookieDto(
    val name: String,
    val value: String,
    val domain: String,
    val path: String = "/",
    /** Milliseconds since 1970; null for a session cookie. */
    val expiresAt: Long? = null,
    val secure: Boolean = false,
    val httpOnly: Boolean = false,
)

/**
 * One of a source's settings (Mihon's ConfigurableSource preferences). `type` is "list", "multiSelect",
 * "switch", "checkbox" or "text"; the value is in `value` (list, text), `checked` (switch, checkbox)
 * or `values` (multiSelect).
 */
@Serializable
data class PreferenceDto(
    val key: String,
    val type: String,
    val title: String,
    val summary: String? = null,
    val enabled: Boolean = true,
    val entries: List<String> = emptyList(),
    val entryValues: List<String> = emptyList(),
    val value: String? = null,
    val checked: Boolean? = null,
    val values: List<String> = emptyList(),
)

/**
 * One of a source's search filters (Mihon's Filter). `type` is "header", "separator", "select", "text",
 * "checkbox", "tristate", "sort" or "group"; the value is in `index` (select, sort; tristate as 0
 * ignored, 1 included, 2 excluded), `text`, `checked` (checkbox; for a sort, ascending) or `children`.
 * The app sends the list back with the chosen values.
 */
@Serializable
data class FilterDto(
    val type: String,
    val name: String,
    val values: List<String> = emptyList(),
    val index: Int? = null,
    val text: String? = null,
    val checked: Boolean? = null,
    val children: List<FilterDto> = emptyList(),
)
