package eu.kanade.tachiyomi

// Replaces Suwayomi's AppInfo.kt, which reads the server's generated BuildConfig.
// Extensions call this (extension-lib 1.3+) to learn the host app's version and image support.
object AppInfo {
    private const val VERSION_NAME = "0.1.0"

    /** @since extension-lib 1.3 */
    fun getVersionCode(): Int = VERSION_NAME.split('.').joinToString("").toInt()

    /** @since extension-lib 1.3 */
    fun getVersionName(): String = VERSION_NAME

    /**
     * MIME types the reader can display. On iOS this should match what the image pipeline decodes.
     *
     * @since extension-lib 1.5
     */
    fun getSupportedImageMimeTypes(): List<String> =
        listOf("image/jpeg", "image/png", "image/gif", "image/webp", "image/avif", "image/heif")
}
