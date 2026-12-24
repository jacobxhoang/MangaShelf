@file:Suppress("PropertyName")

package eu.kanade.tachiyomi.source.model

import kotlinx.serialization.json.JsonObject

class SChapterImpl : SChapter {
    override lateinit var url: String

    override lateinit var name: String

    override var thumbnail: SChapter.Thumbnail? = null

    override var volume: String? = null

    override var chapter_number: Float = -1f

    private var explicitNumber: String? = null

    override var number: String?
        get() = explicitNumber ?: chapter_number.takeIf { it.isFinite() && it >= 0f }?.let { value ->
            if (value == value.toLong().toFloat()) value.toLong().toString() else value.toString()
        }
        set(value) {
            explicitNumber = value
            value?.trimEnd { it.isLetter() }?.toDoubleOrNull()?.let { chapter_number = it.toFloat() }
        }

    override var scanlator: String? = null

    override var scanlators: List<String>
        get() = scanlator?.split(", ")
            ?.map { it.trim() }
            ?.filterNot { it.isBlank() }
            ?.distinct()
            .orEmpty()
        set(value) {
            scanlator = value.map { it.trim() }.filter { it.isNotEmpty() }.joinToString(", ").ifEmpty { null }
        }

    override var date_upload: Long = 0

    override var language: String? = null

    override var contentAccess: SChapter.ContentAccess = SChapter.ContentAccess.Open

    override var note: String? = null

    override var stats: SChapter.Stats = SChapter.Stats()

    override var hasMusic: Boolean = false

    override var memo: JsonObject = JsonObject(emptyMap())
}
