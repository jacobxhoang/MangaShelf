package yomu.host

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import yomu.host.api.HostApi
import java.io.File

/**
 * What the iOS app calls through JNI. Two static methods with string arguments and results keep
 * the native side small: the app finds this class once and calls [start], then [call] for
 * everything else (see HostApi for the methods).
 */
object NativeBridge {
    /**
     * Boots the host with its data (installed extensions, emulated app files) in [dataDir].
     * Returns `{"ok":true}`, or `{"error":...,"type":...}`.
     */
    @JvmStatic
    fun start(dataDir: String): String =
        try {
            HostRuntime.start(File(dataDir))
            // The runtime screen's checks start now, beside the app's first calls, so opening
            // that screen never waits for them.
            runCatching { HostApi.warmUpSelfTest() }
            """{"ok":true}"""
        } catch (e: Throwable) {
            error(e)
        }

    /** Runs a HostApi method with JSON parameters and returns its JSON result (or an error object). */
    @JvmStatic
    fun call(method: String, params: String): String = HostApi.call(method, params)

    private fun error(e: Throwable): String =
        Json.encodeToString(
            buildJsonObject {
                put("error", e.message ?: e.toString())
                put("type", e.javaClass.name)
                put("trace", e.stackTraceToString().take(4000))
            },
        )
}
