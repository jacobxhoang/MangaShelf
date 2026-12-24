package yomu.host

/**
 * What the app offers the host: JavaScriptCore and WKWebView, as native methods registered by
 * `YomuHostServices.c` when the VM starts. On a desktop JVM nothing registers them, and the host
 * uses Rhino and has no WebView.
 */
object NativeServices {
    /** Set by the native side once the JavaScript natives are registered. */
    @JvmStatic
    @Volatile
    var hasJavaScript = false
        private set

    /** Set by the native side when the app can show web views. */
    @JvmStatic
    @Volatile
    var hasWebView = false
        private set

    /** Set by the native side when the app makes TLS connections for the host (see `net/NativeTls.kt`). */
    @JvmStatic
    @Volatile
    var hasTls = false
        private set

    /** Set by the native side when the app decodes images and PDF pages for the host (iOS's ImageIO). */
    @JvmStatic
    @Volatile
    var hasImages = false
        private set

    /** Called by the native side after registering the natives. */
    @JvmStatic
    fun registered(webView: Boolean) {
        hasJavaScript = true
        hasWebView = webView
    }

    /** Called by the native side after registering the TLS natives. */
    @JvmStatic
    fun registeredTls() {
        hasTls = true
    }

    /** Called by the native side after registering the image and PDF natives. */
    @JvmStatic
    fun registeredImages() {
        hasImages = true
    }

    // ---- Images and PDF pages (iOS's ImageIO and PDF renderer; see android.graphics) ----

    /**
     * Decodes an image at 1/[sampleSize] of its size: [width, height, 1 when every pixel is opaque,
     * then the pixels as unpremultiplied ARGB], or only the first three with [boundsOnly]. Null when
     * the data isn't an image.
     */
    @JvmStatic
    external fun imageDecode(data: ByteArray, sampleSize: Int, boundsOnly: Boolean): IntArray?

    /** Encodes unpremultiplied ARGB pixels as JPEG ([format] 0) or PNG (1); null on failure. */
    @JvmStatic
    external fun imageEncode(pixels: IntArray, width: Int, height: Int, format: Int, quality: Int): ByteArray?

    /** Opens a PDF document; 0 when it isn't one or is locked. Release it with [pdfClose]. */
    @JvmStatic
    external fun pdfOpen(data: ByteArray): Long

    @JvmStatic
    external fun pdfPageCount(handle: Long): Int

    /** The page's [width, height] in points, turned as the page says. */
    @JvmStatic
    external fun pdfPageSize(handle: Long, index: Int): IntArray?

    /**
     * Draws a page onto a transparent [width]×[height] picture; [transform] maps page points (from
     * the top left) to pixels, as Android's Matrix values 0–5. Returns unpremultiplied ARGB pixels.
     */
    @JvmStatic
    external fun pdfRender(handle: Long, index: Int, width: Int, height: Int, transform: FloatArray): IntArray?

    @JvmStatic
    external fun pdfClose(handle: Long)

    // ---- JavaScriptCore ----

    /** A new JavaScript context. Release it with [jsDestroy]. */
    @JvmStatic
    external fun jsCreate(): Long

    /**
     * Runs [script] in the context. The result's first character is its type: `u` undefined or null,
     * `b` a boolean, `n` a number, `s` a string, `j` anything else as JSON, `e` an exception.
     */
    @JvmStatic
    external fun jsEvaluate(context: Long, script: String, fileName: String): String

    @JvmStatic
    external fun jsDestroy(context: Long)

    /** Called by the native side when a script calls an object bound with QuickJs.set. Returns JSON. */
    @JvmStatic
    fun jsCall(binding: Int, method: String, arguments: String): String = app.cash.quickjs.JsBindings.call(binding, method, arguments)

    // ---- WKWebView ----

    /** Sends a web view command; returns at once. Events come back through HostApi "webViewEvent". */
    @JvmStatic
    external fun webView(command: String, params: String)

    // ---- TLS (Apple's Network framework) ----

    /**
     * Connects to [address]:[port] with TLS for [serverName], offering the [alpn] protocols (comma
     * separated). Returns "handle<TAB>version<TAB>cipher suite<TAB>agreed protocol<TAB>certificates"
     * (numbers, and base64 DER certificates separated by commas), or "!" and why it failed.
     */
    @JvmStatic
    external fun tlsOpen(address: String, port: Int, serverName: String, alpn: String, timeoutMillis: Int): String

    /** Reads up to [length] bytes: the count, -1 at the end, -2 when [timeoutMillis] (0: none) passed, -3 on an error. */
    @JvmStatic
    external fun tlsRead(handle: Long, buffer: ByteArray, offset: Int, length: Int, timeoutMillis: Int): Int

    /** Writes [length] bytes: 0, or -1 on an error. */
    @JvmStatic
    external fun tlsWrite(handle: Long, buffer: ByteArray, offset: Int, length: Int): Int

    /** Closes the connection; a read waiting on it returns. */
    @JvmStatic
    external fun tlsClose(handle: Long)

    /** The four TLS calls, so desktop tests can stand in for the app's (`tlsTest` in Main.kt). */
    interface TlsBackend {
        fun open(address: String, port: Int, serverName: String, alpn: String, timeoutMillis: Int): String
        fun read(handle: Long, buffer: ByteArray, offset: Int, length: Int, timeoutMillis: Int): Int
        fun write(handle: Long, buffer: ByteArray, offset: Int, length: Int): Int
        fun close(handle: Long)
    }

    @Volatile
    var tlsForTests: TlsBackend? = null

    /** Whether TLS connections can go through the app (or a test's stand-in). */
    val hasTlsBackend: Boolean get() = hasTls || tlsForTests != null

    fun openTls(address: String, port: Int, serverName: String, alpn: String, timeoutMillis: Int): String =
        tlsForTests?.open(address, port, serverName, alpn, timeoutMillis) ?: tlsOpen(address, port, serverName, alpn, timeoutMillis)

    fun readTls(handle: Long, buffer: ByteArray, offset: Int, length: Int, timeoutMillis: Int): Int =
        tlsForTests?.read(handle, buffer, offset, length, timeoutMillis) ?: tlsRead(handle, buffer, offset, length, timeoutMillis)

    fun writeTls(handle: Long, buffer: ByteArray, offset: Int, length: Int): Int =
        tlsForTests?.write(handle, buffer, offset, length) ?: tlsWrite(handle, buffer, offset, length)

    fun closeTls(handle: Long) {
        val test = tlsForTests
        if (test != null) test.close(handle) else tlsClose(handle)
    }

    /** Stands in for the app's web views in desktop tests. */
    @Volatile
    var webViewForTests: ((String, String) -> Unit)? = null

    fun sendToWebView(command: String, params: String) {
        val test = webViewForTests
        if (test != null) test(command, params) else webView(command, params)
    }
}
