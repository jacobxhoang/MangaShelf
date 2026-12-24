package eu.kanade.tachiyomi.util

/** Aniyomi's source-api video-info types, kept so extensions that import them still link. */
sealed class Video

data class VideoUrl(val url: String) : Video()
