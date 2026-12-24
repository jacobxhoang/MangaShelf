@file:Suppress("PropertyName")
@file:OptIn(kotlin.time.ExperimentalTime::class)

package eu.kanade.tachiyomi.source.model

import kotlinx.serialization.json.JsonObject
import java.io.Serializable
import kotlin.time.Instant

/**
 * The chapter entry extensions fill in. The members from [thumbnail] to [hasMusic], the nested
 * types and the string [number] are tachiyomix 1.7's additions, alongside the legacy fields.
 */
interface SChapter : Serializable {

    var url: String

    var name: String

    var thumbnail: Thumbnail?

    var volume: String?

    var chapter_number: Float

    var number: String?

    var scanlator: String?

    var scanlators: List<String>

    var date_upload: Long

    var language: String?

    var contentAccess: ContentAccess

    var note: String?

    var stats: Stats

    var hasMusic: Boolean

    var memo: JsonObject

    fun copyFrom(other: SChapter) {
        name = other.name
        url = other.url
        thumbnail = other.thumbnail
        volume = other.volume
        date_upload = other.date_upload
        chapter_number = other.chapter_number
        number = other.number
        scanlator = other.scanlator
        scanlators = other.scanlators
        language = other.language
        contentAccess = other.contentAccess
        note = other.note
        stats = other.stats
        hasMusic = other.hasMusic
        memo = other.memo
    }

    class Thumbnail(
        val url: String,
        val aspectRatio: Double = 1.0,
    )

    data class Stats(
        val views: Long? = null,
        val likes: Long? = null,
    )

    sealed interface ContentAccess {
        data object Open : ContentAccess

        data object Unlocked : ContentAccess

        data object Locked : ContentAccess

        data class Scheduled(val unlockAt: Instant) : ContentAccess
    }

    companion object {
        fun create(): SChapter = SChapterImpl()
    }
}
