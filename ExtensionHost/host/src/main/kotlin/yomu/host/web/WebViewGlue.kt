package yomu.host.web

import android.content.pm.PackageInfo
import android.net.Uri
import android.webkit.CookieManager
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import eu.kanade.tachiyomi.network.NetworkHelper
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.chromium.support_lib_boundary.ExecuteJavaScriptCallbackBoundaryInterface
import org.chromium.support_lib_boundary.VisualStateCallbackBoundaryInterface
import org.chromium.support_lib_boundary.WebMessageBoundaryInterface
import org.chromium.support_lib_boundary.WebMessageListenerBoundaryInterface
import org.chromium.support_lib_boundary.WebMessagePayloadBoundaryInterface
import org.chromium.support_lib_boundary.WebViewProviderFactoryBoundaryInterface
import org.chromium.support_lib_boundary.util.BoundaryInterfaceReflectionUtil
import org.chromium.support_lib_boundary.util.Features
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import xyz.nulldev.androidcompat.webkit.KcefWebSettings
import java.lang.reflect.InvocationHandler
import java.lang.reflect.Method
import java.lang.reflect.Proxy
import java.util.Collections
import java.util.WeakHashMap
import java.util.concurrent.Callable
import java.util.concurrent.ConcurrentHashMap

/**
 * Android's WebView support library (androidx.webkit, which extensions bring along) on the host's web
 * views. The library finds the WebView's glue by reflection (`SupportLibReflectionUtil`), asks which
 * features it has, and only calls what's listed. Every object here answers by method name, so a newer
 * library's added arguments still reach the right code, and a method nothing here knows gets an empty
 * answer instead of an error.
 *
 * The features: script worlds and frames (`JS_INJECTION_IN_FRAME_AND_WORLD`), message bridges
 * (`WEB_MESSAGE_LISTENER`) with text and binary messages, document start and end scripts, posting to
 * the page, visual state callbacks, profiles with extra request headers, cookie info, the WebView's
 * clients, and the settings (kept and given back; a hidden web view has no use for most of them).
 */
object WebViewGlue {
    /** What the host's web views do, in the support library's names. */
    val features: Array<String> =
        arrayOf(
            Features.VISUAL_STATE_CALLBACK,
            Features.GET_WEB_VIEW_CLIENT,
            Features.GET_WEB_CHROME_CLIENT,
            Features.WEB_MESSAGE_LISTENER,
            Features.WEB_MESSAGE_ARRAY_BUFFER,
            Features.WEB_MESSAGE_GET_MESSAGE_PAYLOAD,
            Features.POST_WEB_MESSAGE,
            Features.DOCUMENT_START_SCRIPT,
            // Its name before the support library renamed it; older libraries ask for this one.
            "DOCUMENT_START_SCRIPT",
            Features.JS_INJECTION_IN_FRAME_AND_WORLD,
            Features.WEB_RESOURCE_REQUEST_IS_REDIRECT,
            Features.WEB_RESOURCE_ERROR_GET_CODE,
            Features.WEB_RESOURCE_ERROR_GET_DESCRIPTION,
            Features.MULTI_PROCESS_QUERY,
            Features.GET_VARIATIONS_HEADER,
            Features.GET_COOKIE_INFO,
            Features.MULTI_PROFILE,
            Features.CUSTOM_REQUEST_HEADERS,
            Features.COOKIE_INTERCEPT,
            Features.USER_AGENT_METADATA,
            Features.OFF_SCREEN_PRERASTER,
            Features.SAFE_BROWSING_ENABLE,
            Features.DISABLED_ACTION_MODE_MENU_ITEMS,
            Features.SUPPRESS_ERROR_PAGE,
            Features.FORCE_DARK,
            Features.FORCE_DARK_BEHAVIOR,
            Features.ALGORITHMIC_DARKENING,
            Features.WEB_AUTHENTICATION,
            Features.ENTERPRISE_AUTHENTICATION_APP_LINK_POLICY,
            Features.REQUESTED_WITH_HEADER_ALLOW_LIST,
            Features.ATTRIBUTION_BEHAVIOR,
            Features.SPECULATIVE_LOADING,
            Features.BACK_FORWARD_CACHE,
            Features.PAYMENT_REQUEST,
            Features.HYPERLINK_CONTEXT_MENU_ITEMS,
            Features.DOWNLOAD_FAVICONS_ENABLED,
        )

    /** The support library's way in (`SupportLibReflectionUtil.createWebViewProviderFactory`). */
    @JvmStatic
    fun factory(): InvocationHandler = FactoryGlue

    /**
     * The WebView package Android would report: Chrome's, at the version the host's user agent names,
     * so extensions that check the WebView's version see the browser they're told they talk to.
     */
    @JvmStatic
    fun webViewPackage(): PackageInfo =
        PackageInfo().apply {
            packageName = "com.google.android.webview"
            versionName = chromeVersion()
            versionCode = (versionName.substringBefore('.').toIntOrNull() ?: 0) * 100_000
        }

    /** The browser agent the app chose (see HostApi.setUserAgent): no Injekt lookup needed here. */
    @Volatile
    var userAgentOverride: String? = null

    private fun chromeVersion(): String {
        val agent = userAgentOverride
            ?: runCatching { Injekt.get<NetworkHelper>().defaultUserAgentProvider() }.getOrNull().orEmpty()
        return Regex("""Chrome/([\d.]+)""").find(agent)?.groupValues?.get(1) ?: "149.0.0.0"
    }

    /**
     * For the host's self-test: finds the glue as the support library does and checks it's this one,
     * that it lists what sources check for, and that it answers what it doesn't know without failing.
     * Returns what's wrong.
     */
    fun selfTest(): List<String> {
        val problems = mutableListOf<String>()
        // androidx.webkit loads the glue with the class loader of WebView's factory.
        val loader =
            runCatching {
                WebView::class.java.getDeclaredMethod("getFactory").apply { isAccessible = true }.invoke(null).javaClass.classLoader
            }.getOrNull() ?: WebView::class.java.classLoader
        val handler =
            Class.forName("org.chromium.support_lib_glue.SupportLibReflectionUtil", true, loader)
                .getDeclaredMethod("createWebViewProviderFactory")
                .invoke(null) as InvocationHandler
        if (handler !== FactoryGlue) problems += "another glue answered: ${handler.javaClass.name}"
        val factory = peer(WebViewProviderFactoryBoundaryInterface::class.java, handler)!!
        val listed = factory.supportedFeatures.toSet()
        listOf(
            Features.JS_INJECTION_IN_FRAME_AND_WORLD,
            Features.WEB_MESSAGE_LISTENER,
            Features.DOCUMENT_START_SCRIPT,
            Features.MULTI_PROFILE,
            Features.VISUAL_STATE_CALLBACK,
        ).filterNot { it in listed }.forEach { problems += "doesn't list $it" }
        runCatching { factory.tracingController }.onFailure { problems += "an unknown call threw ${it.javaClass.simpleName}" }
        val version = webViewPackage().versionName.substringBefore('.').toIntOrNull() ?: 0
        if (version < 146) problems += "WebView version $version"
        return problems
    }

    // ---- settings, kept per WebSettings ----

    private val settings = Collections.synchronizedMap(WeakHashMap<WebSettings, SettingsGlue>())

    /** A setting an extension set through the support library, or null. */
    fun setting(of: WebSettings, name: String): Any? = settings[of]?.values?.get(name)

    // ---- profiles ----

    const val DEFAULT_PROFILE = "Default"

    private val profiles = ConcurrentHashMap<String, ProfileGlue>()

    fun profile(name: String): ProfileGlue = profiles.getOrPut(name) { ProfileGlue(name) }

    /** Tells the web views of a profile its extra headers changed. */
    internal fun profileChanged(name: String) {
        HostWebViews.each { if (it.profileName == name) it.sendScripts() }
    }

    // ---- what nothing here answers ----

    private val reported = ConcurrentHashMap.newKeySet<String>()

    internal fun unknown(label: String, method: Method) {
        if (reported.add("$label.${method.name}")) {
            System.err.println("WebView support library: ${method.name} on $label isn't in the host; it got an empty answer.")
        }
    }

    /** A support-library object of the other side, as the host's copy of its interface. */
    internal fun <T> peer(type: Class<T>, handler: InvocationHandler?): T? = BoundaryInterfaceReflectionUtil.castToSuppLibClass(type, handler)

    internal fun provider(view: WebView): HostWebViewProvider {
        val provider = view.webViewProvider ?: error("The web view isn't set up")
        return (if (Proxy.isProxyClass(provider.javaClass)) Proxy.getInvocationHandler(provider) else null) as? HostWebViewProvider
            ?: error("Not one of the host's web views")
    }

    // ---- the objects ----

    private object FactoryGlue : Glue("WebViewProviderFactory") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "createWebView" -> ProviderGlue(provider(args[0] as WebView))
                "getWebkitToCompatConverter" -> ConverterGlue
                "getStatics" -> StaticsGlue
                "getProfileStore" -> ProfileStoreGlue
                else -> Unknown
            }
    }

    /** One web view's calls, made on the host's provider. */
    private class ProviderGlue(
        private val host: HostWebViewProvider,
    ) : Glue("WebViewProvider") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "insertVisualStateCallback" -> {
                    val id = args[0] as Long
                    val callback = peer(VisualStateCallbackBoundaryInterface::class.java, args[1] as InvocationHandler?)
                    host.onVisualState { callback?.onComplete(id) }
                }
                "addWebMessageListener" ->
                    host.addMessageListener(
                        world = args.getOrNull(3) as String? ?: "",
                        name = args[0] as String,
                        rules = strings(args[1]),
                        listener = peer(WebMessageListenerBoundaryInterface::class.java, args[2] as InvocationHandler?)!!,
                    )
                "removeWebMessageListener" -> host.removeMessageListener(args.getOrNull(1) as String? ?: "", args[0] as String)
                "addDocumentStartJavaScript" ->
                    ScriptHandlerGlue(host, host.addScript(args[0] as String, strings(args[1]), atStart = true, world = ""))
                "addJavaScriptOnEvent" -> {
                    val atStart =
                        when (args[2] as Int) {
                            0 -> true
                            1 -> false
                            else -> throw IllegalArgumentException("Unknown injection time ${args[2]}")
                        }
                    ScriptHandlerGlue(host, host.addScript(args[0] as String, strings(args[1]), atStart, args.getOrNull(3) as String? ?: ""))
                }
                "getJavaScriptWorld" -> host.worldId(args[0] as String? ?: "")
                "getWebViewClient" -> host.webViewClient
                "getWebChromeClient" -> host.webChromeClient
                "postMessageToMainFrame" -> host.postToMainFrame(messagePayload(args[0] as InvocationHandler?), (args.getOrNull(1) as Uri?)?.toString() ?: "*")
                "setProfile" -> {
                    host.profileName = profile(args[0] as String).name
                    host.sendScripts()
                }
                "getProfile" -> profile(host.profileName)
                "isAudioMuted" -> false
                else -> Unknown
            }
    }

    private class ScriptHandlerGlue(
        private val host: HostWebViewProvider,
        private val id: Int,
    ) : Glue("ScriptHandler") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "remove" -> host.removeScript(id)
                else -> Unknown
            }
    }

    /** Turns the framework's objects into the support library's. */
    private object ConverterGlue : Glue("WebkitToCompatConverter") {
        override fun answer(method: Method, args: Array<out Any?>): Any? {
            val value = args.getOrNull(0)
            // The reverse conversions (support library to framework) aren't used for what's listed.
            if (value is InvocationHandler) return Unknown
            return when (method.name) {
                "convertSettings" -> settings.getOrPut(value as WebSettings) { SettingsGlue(value) }
                "convertWebResourceRequest" -> RequestGlue(value as WebResourceRequest)
                "convertWebResourceError" -> ErrorGlue(value)
                "convertCookieManager" -> CookieManagerGlue
                else -> Unknown
            }
        }
    }

    private class RequestGlue(
        private val request: WebResourceRequest,
    ) : Glue("WebResourceRequest") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "isRedirect" -> request.isRedirect
                else -> Unknown
            }
    }

    private class ErrorGlue(
        private val error: Any?,
    ) : Glue("WebResourceError") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "getErrorCode" -> read("getErrorCode") as? Int ?: -1
                "getDescription" -> read("getDescription") as? CharSequence ?: ""
                else -> Unknown
            }

        private fun read(name: String): Any? = runCatching { error?.javaClass?.getMethod(name)?.invoke(error) }.getOrNull()
    }

    private object CookieManagerGlue : Glue("CookieManager") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                // Each cookie as a Set-Cookie header would have it.
                "getCookieInfo" -> {
                    val address = (args[0] as String).toHttpUrlOrNull()
                    if (address == null) emptyList() else Injekt.get<NetworkHelper>().cookieStore.get(address).map { it.toString() }
                }
                else -> Unknown
            }
    }

    private object StaticsGlue : Glue("Statics") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                // WKWebView runs pages in their own processes.
                "isMultiProcessEnabled" -> true
                "getVariationsHeader" -> ""
                else -> Unknown
            }
    }

    private object ProfileStoreGlue : Glue("ProfileStore") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "getOrCreateProfile" -> profile(args[0] as String)
                "getProfile" -> (args[0] as String).let { if (it == DEFAULT_PROFILE) profile(it) else profiles[it] }
                "getAllProfileNames" -> (profiles.keys + DEFAULT_PROFILE).distinct()
                "deleteProfile" -> {
                    val name = args[0] as String
                    check(name != DEFAULT_PROFILE) { "The default profile can't be deleted" }
                    profiles.remove(name) != null
                }
                else -> Unknown
            }
    }

    /** A profile: the shared cookies, and request headers added for matching origins. */
    class ProfileGlue(
        val name: String,
    ) : Glue("Profile") {
        class Header(
            val name: String,
            val value: String,
            val rules: Set<String>,
        )

        private val headers = Collections.synchronizedList(mutableListOf<Header>())

        fun headers(): List<Header> = synchronized(headers) { headers.toList() }

        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "getName" -> name
                "getCookieManager" -> CookieManager.getInstance()
                "addOriginMatchedHeader" -> change { headers += Header(args[0] as String, args[1] as String, strings(args[2]).toSet()) }
                "setOriginMatchedHeader" ->
                    change {
                        headers.removeAll { it.name.equals(args[0] as String, ignoreCase = true) }
                        headers += Header(args[0] as String, args[1] as String, strings(args[2]).toSet())
                    }
                "hasOriginMatchedHeader" -> headers().any { it.name.equals(args[0] as String, ignoreCase = true) }
                "getOriginMatchedHeaders" ->
                    headers()
                        .filter { header -> matches(header, args.getOrNull(0) as String?, args.getOrNull(1) as String?) }
                        .map { HeaderGlue(it) }
                "clearOriginMatchedHeader" ->
                    change { headers.removeAll { matches(it, args.getOrNull(0) as String?, args.getOrNull(1) as String?) } }
                "clearAllOriginMatchedHeaders" -> change { headers.clear() }
                // Prefetching and warming up have nothing to do here.
                "warmUpRendererProcess", "preconnect", "enqueuePreconnect", "addQuicHints" -> null
                else -> Unknown
            }

        private fun matches(header: Header, name: String?, value: String?) =
            (name == null || header.name.equals(name, ignoreCase = true)) && (value == null || header.value == value)

        private fun change(block: () -> Unit) {
            synchronized(headers) { block() }
            profileChanged(name)
        }
    }

    /** One of a profile's headers; the library reads its name, value and origin rules. */
    private class HeaderGlue(
        private val header: ProfileGlue.Header,
    ) : Glue("OriginMatchedHeader") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when {
                method.name.contains("Rule") || method.name.contains("Origin") -> header.rules
                method.name.contains("Value") -> header.value
                method.name.contains("Name") -> header.name
                else -> Unknown
            }
    }

    /**
     * WebSettingsCompat's settings, kept by name: `setForceDark(x)` is given back by `getForceDark()`.
     * The user agent's client hints go to the web view's own settings.
     */
    private class SettingsGlue(
        private val webSettings: WebSettings,
    ) : Glue("WebSettings") {
        val values = ConcurrentHashMap<String, Any>()

        override fun answer(method: Method, args: Array<out Any?>): Any? {
            val kcef = webSettings as? KcefWebSettings
            return when {
                method.name == "setUserAgentMetadataFromMap" && kcef != null -> {
                    @Suppress("UNCHECKED_CAST")
                    kcef.setUserAgentMetadataFromMap(args[0] as Map<String, Any?>?)
                }
                method.name == "getUserAgentMetadataMap" && kcef != null -> kcef.getUserAgentMetadataMap()
                method.name.startsWith("set") && args.size == 1 -> {
                    val key = method.name.removePrefix("set")
                    val value = args[0]
                    if (value == null) values.remove(key) else values[key] = value
                    null
                }
                method.name.startsWith("set") && args.size > 1 -> {
                    values[method.name.removePrefix("set")] = args.toList()
                    null
                }
                args.isEmpty() && (method.name.startsWith("get") || method.name.startsWith("is")) -> {
                    val key = method.name.removePrefix("get").removePrefix("is")
                    values[key]?.takeIf { method.returnType.isPrimitive || method.returnType.isInstance(it) }
                        ?: DEFAULT_SETTINGS[key]
                        ?: emptyValue(method.returnType)
                }
                else -> Unknown
            }
        }
    }

    /** Android's defaults where they aren't zero or off. */
    private val DEFAULT_SETTINGS: Map<String, Any> =
        mapOf(
            "SafeBrowsingEnabled" to true,
            // FORCE_DARK_AUTO and PREFER_WEB_THEME_OVER_USER_AGENT_DARKENING.
            "ForceDark" to 1,
            "ForceDarkBehavior" to 2,
            "DownloadFaviconsEnabled" to true,
            "PaymentRequestEnabled" to false,
        )

    // ---- messages ----

    // WebMessagePayloadBoundaryInterface's types.
    private const val TYPE_STRING = 0
    private const val TYPE_ARRAY_BUFFER = 1

    /** A message's content: text, or bytes (an ArrayBuffer in the page). */
    class Payload(
        val text: String?,
        val bytes: ByteArray? = null,
    ) {
        val isBinary get() = bytes != null
    }

    /** A message from the support library (WebMessageCompat). */
    fun messagePayload(handler: InvocationHandler?): Payload {
        val message = peer(WebMessageBoundaryInterface::class.java, handler) ?: return Payload("")
        val payload = runCatching { message.messagePayload }.getOrNull()
        return if (payload != null) payloadOf(payload) else Payload(message.data)
    }

    /** A payload from the support library (WebMessagePayload). */
    fun payloadOf(handler: InvocationHandler?): Payload {
        val payload = peer(WebMessagePayloadBoundaryInterface::class.java, handler) ?: return Payload("")
        return if (payload.type == TYPE_ARRAY_BUFFER) {
            Payload(null, payload.asArrayBuffer)
        } else {
            Payload(payload.asString)
        }
    }

    /** A page's message, as the support library reads it (WebMessageBoundaryInterface). */
    class MessageGlue(
        private val payload: Payload,
    ) : Glue("WebMessage") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "getData" -> payload.text
                "getMessagePayload" -> PayloadGlue(payload)
                "getPorts" -> arrayOfNulls<InvocationHandler>(0)
                else -> Unknown
            }
    }

    private class PayloadGlue(
        private val payload: Payload,
    ) : Glue("WebMessagePayload") {
        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "getType" -> if (payload.isBinary) TYPE_ARRAY_BUFFER else TYPE_STRING
                "getAsString" -> payload.text
                "getAsArrayBuffer" -> payload.bytes
                "getAsSharedArrayBuffer" -> null
                else -> Unknown
            }
    }

    /**
     * Answers a page's message bridge in one frame and world (JavaScriptReplyProxy): replies, scripts
     * run there, and the library's own object for it, made once.
     */
    internal class ReplyGlue(
        private val host: HostWebViewProvider,
        private val frame: String,
        private val world: String,
        private val bridge: String,
    ) : Glue("JsReplyProxy") {
        private var peer: Any? = null

        override fun answer(method: Method, args: Array<out Any?>): Any? =
            when (method.name) {
                "postMessage" -> host.reply(frame, world, bridge, Payload(args[0] as String?))
                "postMessageWithPayload" -> host.reply(frame, world, bridge, payloadOf(args[0] as InvocationHandler?))
                "executeJavaScript" -> {
                    val callback = peer(ExecuteJavaScriptCallbackBoundaryInterface::class.java, args.getOrNull(1) as InvocationHandler?)
                    host.evaluateIn(frame, world, args[0] as String) { value, error, frameGone ->
                        when {
                            callback == null -> Unit
                            error == null -> callback.onSuccess(value ?: "null")
                            else -> callback.onFailure(if (frameGone) 1 else 0, error)
                        }
                    }
                }
                "getOrCreatePeer" ->
                    synchronized(this) {
                        peer ?: (args[0] as Callable<*>).call().also { peer = it }
                    }
                else -> Unknown
            }
    }

    private fun strings(value: Any?): List<String> =
        when (value) {
            is Array<*> -> value.filterIsInstance<String>()
            is Collection<*> -> value.filterIsInstance<String>()
            else -> emptyList()
        }
}

/** Answers a support-library interface by method name; one it doesn't know gets an empty answer. */
abstract class Glue(
    private val label: String,
) : InvocationHandler {
    protected object Unknown

    protected abstract fun answer(
        method: Method,
        args: Array<out Any?>,
    ): Any?

    final override fun invoke(
        proxy: Any?,
        method: Method,
        arguments: Array<out Any?>?,
    ): Any? {
        val args = arguments ?: emptyArray()
        when {
            method.name == "equals" && args.size == 1 -> return proxy === args[0] || this === args[0]
            method.name == "hashCode" && args.isEmpty() -> return System.identityHashCode(this)
            method.name == "toString" && args.isEmpty() -> return label
            method.name == "getSupportedFeatures" && args.isEmpty() -> return WebViewGlue.features.copyOf()
        }
        val result = answer(method, args)
        if (result !== Unknown) return if (method.returnType == Void.TYPE) null else result
        WebViewGlue.unknown(label, method)
        return emptyValue(method.returnType)
    }
}

/** Nothing, as a method of this return type gives it. */
internal fun emptyValue(type: Class<*>): Any? =
    when {
        type == Boolean::class.javaPrimitiveType -> false
        type == Int::class.javaPrimitiveType -> 0
        type == Long::class.javaPrimitiveType -> 0L
        type == Float::class.javaPrimitiveType -> 0f
        type == Double::class.javaPrimitiveType -> 0.0
        type == Short::class.javaPrimitiveType -> 0.toShort()
        type == Byte::class.javaPrimitiveType -> 0.toByte()
        type == Char::class.javaPrimitiveType -> 0.toChar()
        type.isArray -> java.lang.reflect.Array.newInstance(type.componentType, 0)
        Set::class.java.isAssignableFrom(type) -> emptySet<Any>()
        Map::class.java.isAssignableFrom(type) -> emptyMap<Any, Any>()
        List::class.java.isAssignableFrom(type) || type == Collection::class.java -> emptyList<Any>()
        else -> null
    }
