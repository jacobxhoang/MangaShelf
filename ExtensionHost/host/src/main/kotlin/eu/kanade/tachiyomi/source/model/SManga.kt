@file:Suppress("PropertyName")

package eu.kanade.tachiyomi.source.model

import kotlinx.serialization.json.JsonObject
import java.io.Serializable

/**
 * The manga entry extensions fill in. The members past [memo] are tachiyomix 1.7's additions
 * (what Keiyoushi's new `KeiSource` reads and writes); the old string fields stay in step with
 * them so sources built against older extension-libs see what they expect.
 */
interface SManga : Serializable {

    var url: String

    var title: String

    var altTitles: List<String>

    var thumbnail_url: String?

    var banner: String?

    var artist: String?

    var author: String?

    var status: Int

    var language: String?

    var originalLanguage: String?

    var contentRating: ContentRating?

    var rating: Rating?

    var description: String?

    var genre: String?

    var genres: List<String>

    var externalLinks: List<ExternalLink>

    var extraInfo: List<ExtraInfo>

    var trackers: Map<Tracker, String>

    var stats: Stats

    var readingMode: ReadingMode?

    var update_strategy: UpdateStrategy

    var memo: JsonObject

    var initialized: Boolean

    fun copy() = create().also {
        it.url = url
        it.title = title
        it.altTitles = altTitles
        it.thumbnail_url = thumbnail_url
        it.banner = banner
        it.artist = artist
        it.author = author
        it.status = status
        it.language = language
        it.originalLanguage = originalLanguage
        it.contentRating = contentRating
        it.rating = rating
        it.description = description
        it.genre = genre
        it.externalLinks = externalLinks
        it.extraInfo = extraInfo
        it.trackers = trackers
        it.stats = stats
        it.readingMode = readingMode
        it.update_strategy = update_strategy
        it.memo = memo
        it.initialized = initialized
    }

    class Rating(
        val score: Int,
        val votes: Int? = null,
    )

    class ExternalLink(
        val label: String,
        val url: String,
        val language: String? = null,
    )

    class ExtraInfo(
        val label: String,
        val value: String,
    )

    enum class Tracker {
        AniList,
        Bangumi,
        Comick,
        Hikka,
        Kitsu,
        MangaBaka,
        MangaUpdates,
        MyAnimeList,
        Shikimori,
        AnimePlanet,
        NovelUpdates,
    }

    data class Stats(
        val views: Long? = null,
        val likes: Long? = null,
        val followers: Long? = null,
    )

    enum class ContentRating {
        Everyone,
        Teen,
        Mature,
        Adults,
    }

    enum class ReadingMode {
        RightToLeft,
        LeftToRight,
        LongStrip,
    }

    companion object {
        const val UNKNOWN = 0
        const val ONGOING = 1
        const val COMPLETED = 2
        const val LICENSED = 3
        const val PUBLISHING_FINISHED = 4
        const val CANCELLED = 5
        const val ON_HIATUS = 6
        const val DROPPED = 7
        const val UPCOMING = 8

        fun create(): SManga = SMangaImpl()
    }
}
