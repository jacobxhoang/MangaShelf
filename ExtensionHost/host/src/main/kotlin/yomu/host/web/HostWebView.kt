package yomu.host.web

import android.net.Uri
import android.os.Handler
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebViewProvider
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import yomu.host.NativeServices
import okhttp3.Cookie
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.chromium.support_lib_boundary.WebMessageListenerBoundaryInterface
import org.chromium.support_lib_boundary.util.Features
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import xyz.nulldev.androidcompat.webkit.KcefWebSettings
import java.lang.reflect.InvocationHandler
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.lang.reflect.Proxy
import java.util.Base64
import java.util.Collections
import java.util.UUID
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Android's WebView on the app's WKWebView. An extension's `WebView(context)` gets a provider that
 * sends commands to the app (load, evaluate, destroy) and turns the app's events back into
 * WebViewClient, WebChromeClient and JavaScript interface calls.
 *
 * WKWebView can't hand a page's requests to the host, so `shouldInterceptRequest` is called for
 * each request the page makes (which is how most extensions find a link or token), but a response
 * it returns isn't used.
 *
 * What extensions add through Android's WebView support library (scripts in worlds, message bridges,
 * a profile's headers) comes in through [WebViewGlue] and goes to the app with the page's scripts.
 */
object HostWebViews {
    private val providers = ConcurrentHashMap<String, HostWebViewProvider>()

    fun install() {
        if (!NativeServices.hasWebView && NativeServices.webViewForTests == null) return
        WebView.setProviderFactory({ view: WebView ->
            val provider = HostWebViewProvider(view)
            providers[provider.id] = provider
            Proxy.newProxyInstance(
                WebViewProvider::class.java.classLoader,
                arrayOf(WebViewProvider::class.java),
                provider,
            ) as WebViewProvider
        })
    }

    internal fun forget(id: String) {
        providers.remove(id)
    }

    internal fun each(block: (HostWebViewProvider) -> Unit) = providers.values.forEach(block)

    /** An event from the app's web view. Returns JSON: what the app should do, or null. */
    fun event(id: String, type: String, data: JsonObject): JsonElement = providers[id]?.event(type, data) ?: JsonNull
}

internal class HostWebViewProvider(
    private val view: WebView,
) : InvocationHandler {
    val id: String = UUID.randomUUID().toString()

    private val network: NetworkHelper by lazy { Injekt.get() }
    private val settings: WebSettings = KcefWebSettings().also { it.userAgentString = network.defaultUserAgentProvider() }
    private val handler = Handler(view.webViewLooper)
    private var viewClient = WebViewClient()
    private var chromeClient = WebChromeClient()
    private val interfaces = ConcurrentHashMap<String, Any>()
    private val callbacks = ConcurrentHashMap<String, ValueCallback<String>>()

    @Volatile private var url: String? = null

    @Volatile private var title: String? = null

    @Volatile private var progress = 0

    val webViewClient: WebViewClient get() = viewClient

    val webChromeClient: WebChromeClient get() = chromeClient

    // ---- WebViewProvider ----

    @Suppress("UNCHECKED_CAST")
    override fun invoke(proxy: Any, method: Method, arguments: Array<out Any?>?): Any? {
        val args = arguments ?: emptyArray()
        when (method.name) {
            "equals" -> return proxy === args.getOrNull(0)
            "hashCode" -> return id.hashCode()
            "toString" -> return "HostWebView($id)"
            "init" -> send("create")
            "destroy" -> {
                send("destroy")
                callbacks.clear()
                evaluations.clear()
                HostWebViews.forget(id)
            }
            "loadUrl" -> load(args[0] as String, headers = args.getOrNull(1) as? Map<String, String>)
            "postUrl" -> load(args[0] as String, body = args[1] as ByteArray)
            "loadData" -> loadData(null, args[0] as String)
            "loadDataWithBaseURL" -> loadData(args[0] as String?, args[1] as String)
            "evaluateJavaScript" -> evaluate(args[0] as String, args[1] as ValueCallback<String>?)
            "stopLoading" -> send("stop")
            "reload" -> send("reload")
            "goBack" -> send("back")
            "goForward" -> send("forward")
            "getUrl", "getOriginalUrl" -> return url
            "getTitle" -> return title
            "getProgress" -> return progress
            "getContentHeight" -> return 1600
            "getContentWidth" -> return 900
            "getSettings" -> return settings
            "setWebViewClient" -> viewClient = args[0] as? WebViewClient ?: WebViewClient()
            "getWebViewClient" -> return viewClient
            "setWebChromeClient" -> chromeClient = args[0] as? WebChromeClient ?: WebChromeClient()
            "getWebChromeClient" -> return chromeClient
            "addJavascriptInterface" -> interfaces[args[1] as String] = args[0] as Any
            "removeJavascriptInterface" -> interfaces.remove(args[0] as String)
            "getViewDelegate", "getScrollDelegate" -> return inert(method.returnType)
        }
        return defaultValue(method.returnType)
    }

    /** Drawing, scrolling and focus, which a hidden web view has no use for. */
    private fun inert(type: Class<*>): Any =
        Proxy.newProxyInstance(type.classLoader, arrayOf(type)) { proxy, method, args ->
            when (method.name) {
                "equals" -> proxy === args?.getOrNull(0)
                "hashCode" -> id.hashCode()
                "toString" -> type.simpleName
                else -> defaultValue(method.returnType)
            }
        }

    private fun defaultValue(type: Class<*>): Any? =
        when (type) {
            Boolean::class.javaPrimitiveType -> false
            Int::class.javaPrimitiveType -> 0
            Long::class.javaPrimitiveType -> 0L
            Float::class.javaPrimitiveType -> 0f
            Double::class.javaPrimitiveType -> 0.0
            else -> null
        }

    // ---- commands ----

    private fun send(command: String, build: JsonObjectBuilder.() -> Unit = {}) =
        NativeServices.sendToWebView(
            command,
            buildJsonObject {
                put("id", id)
                build()
            }.toString(),
        )

    private fun load(target: String, headers: Map<String, String>? = null, body: ByteArray? = null) {
        if (target.startsWith("javascript:")) return evaluate(Uri.decode(target.removePrefix("javascript:")), null)
        startLoad(target) {
            put("url", target)
            headers?.takeIf { it.isNotEmpty() }?.let { map -> putJsonObject("headers") { map.forEach { (k, v) -> put(k, v) } } }
            body?.let { put("body", Base64.getEncoder().encodeToString(it)) }
        }
    }

    private fun loadData(baseUrl: String?, html: String) =
        startLoad(baseUrl ?: "about:blank") {
            put("html", html)
            put("url", baseUrl ?: "about:blank")
        }

    private fun startLoad(target: String, build: JsonObjectBuilder.() -> Unit) {
        url = target
        progress = 0
        chromeClient.onProgressChanged(view, 0)
        send("load") {
            build()
            put("userAgent", settings.userAgentString)
            put("watchRequests", watchesRequests())
            put("scripts", scriptState())
            putJsonObject("interfaces") {
                interfaces.forEach { (name, target) ->
                    putJsonArray(name) { methods(target).map { it.name }.distinct().forEach { add(JsonPrimitive(it)) } }
                }
            }
            // The site's cookies, as Android's shared CookieManager gives them to its WebView.
            target.toHttpUrlOrNull()?.let { address ->
                putJsonArray("cookies") { network.cookieStore.get(address).forEach { add(it.toJson()) } }
            }
        }
    }

    private fun evaluate(script: String, callback: ValueCallback<String>?) {
        val request = UUID.randomUUID().toString()
        if (callback != null) callbacks[request] = callback
        send("evaluate") {
            put("script", script.removePrefix("javascript:"))
            put("request", request)
        }
    }

    /** Whether the client looks at requests; watching them changes the page's `fetch`, so only then. */
    private fun watchesRequests(): Boolean {
        var type: Class<*>? = viewClient.javaClass
        while (type != null && type != WebViewClient::class.java) {
            if (type.declaredMethods.any { it.name == "shouldInterceptRequest" || it.name == "onLoadResource" }) return true
            type = type.superclass
        }
        return false
    }

    private fun methods(target: Any): List<Method> =
        target.javaClass.declaredMethods.filter { !it.isSynthetic && !Modifier.isStatic(it.modifiers) }

    // ---- events ----

    @Suppress("DEPRECATION")
    fun event(type: String, data: JsonObject): JsonElement {
        val address = data["url"]?.jsonPrimitive?.content
        when (type) {
            "started" -> {
                url = address
                handler.post { viewClient.onPageStarted(view, address, null) }
            }
            "finished" -> {
                url = address
                progress = 100
                data["title"]?.jsonPrimitive?.content?.let { title = it }
                keepCookies(data["cookies"] as? JsonArray)
                handler.post {
                    viewClient.onPageFinished(view, address)
                    chromeClient.onProgressChanged(view, 100)
                    title?.let { chromeClient.onReceivedTitle(view, it) }
                }
                val waiting = synchronized(visualStates) { visualStates.toList().also { visualStates.clear() } }
                waiting.forEach { callback -> handler.post { callback() } }
            }
            "failed" -> handler.post {
                viewClient.onReceivedError(
                    view,
                    WebViewClient.ERROR_UNKNOWN,
                    data["message"]?.jsonPrimitive?.content ?: "Failed",
                    address,
                )
            }
            "override" -> return JsonPrimitive(shouldOverride(request(data)))
            "request" -> {
                runCatching { viewClient.shouldInterceptRequest(view, request(data)) }
                handler.post { viewClient.onLoadResource(view, address) }
            }
            "result" -> {
                val request = data["request"]?.jsonPrimitive?.content.orEmpty()
                val value = data["value"]?.jsonPrimitive?.content ?: "null"
                val callback = callbacks.remove(request)
                if (callback != null) handler.post { callback.onReceiveValue(value) }
                val done = evaluations.remove(request)
                if (done != null) {
                    val error = data["error"]?.jsonPrimitive?.contentOrNull
                    val frameGone = data["frameGone"]?.jsonPrimitive?.booleanOrNull == true
                    handler.post { done(value, error, frameGone) }
                }
            }
            "message" -> receive(data)
            "call" -> return callInterface(data)
        }
        return JsonNull
    }

    private fun request(data: JsonObject): WebResourceRequest {
        val method = data["method"]?.jsonPrimitive?.content ?: "GET"
        val mainFrame = data["mainFrame"]?.jsonPrimitive?.booleanOrNull ?: false
        val address = data["url"]?.jsonPrimitive?.content.orEmpty()
        val headers = (data["headers"] as? JsonObject)?.mapValues { it.value.jsonPrimitive.content }.orEmpty().toMutableMap()
        // WebSettingsCompat.setIncludeCookiesOnIntercept: the request's cookies, as the page sends them.
        if (WebViewGlue.setting(settings, "IncludeCookiesOnIntercept") == true && headers.keys.none { it.equals("Cookie", ignoreCase = true) }) {
            val cookies = address.toHttpUrlOrNull()?.let { network.cookieStore.get(it) }.orEmpty()
            if (cookies.isNotEmpty()) headers["Cookie"] = cookies.joinToString("; ") { "${it.name}=${it.value}" }
        }
        return object : WebResourceRequest {
            override fun getUrl(): Uri = Uri.parse(address)

            override fun isForMainFrame(): Boolean = mainFrame

            override fun isRedirect(): Boolean = false

            override fun hasGesture(): Boolean = false

            override fun getMethod(): String = method

            override fun getRequestHeaders(): Map<String, String> = headers
        }
    }

    /** Asks the client on its own thread, as Android does; a client that doesn't answer lets it load. */
    private fun shouldOverride(request: WebResourceRequest): Boolean {
        val answer = CompletableFuture<Boolean>()
        handler.post { answer.complete(runCatching { viewClient.shouldOverrideUrlLoading(view, request) }.getOrDefault(false)) }
        return runCatching { answer.get(5, TimeUnit.SECONDS) }.getOrDefault(false)
    }

    private fun callInterface(data: JsonObject): JsonElement {
        val target = interfaces[data["interface"]?.jsonPrimitive?.content.orEmpty()] ?: return JsonNull
        val name = data["method"]?.jsonPrimitive?.content.orEmpty()
        val args = data["args"]?.jsonArray ?: JsonArray(emptyList())
        val candidates = methods(target).filter { it.name == name }
        val method = candidates.firstOrNull { it.parameterCount == args.size } ?: candidates.firstOrNull() ?: return JsonNull
        return runCatching {
            method.isAccessible = true
            val values = method.parameterTypes.mapIndexed { i, type -> argument(args.getOrNull(i) ?: JsonNull, type) }
            result(method.invoke(target, *values.toTypedArray()))
        }.getOrDefault(JsonNull)
    }

    private fun argument(element: JsonElement, type: Class<*>): Any? {
        if (element is JsonNull) return defaultValue(type)
        val primitive = element as? JsonPrimitive
        return when (type) {
            String::class.java -> primitive?.content ?: element.toString()
            Boolean::class.javaPrimitiveType -> primitive?.booleanOrNull ?: false
            Int::class.javaPrimitiveType -> primitive?.doubleOrNull?.toInt() ?: 0
            Long::class.javaPrimitiveType -> primitive?.doubleOrNull?.toLong() ?: 0L
            Float::class.javaPrimitiveType -> primitive?.doubleOrNull?.toFloat() ?: 0f
            Double::class.javaPrimitiveType -> primitive?.doubleOrNull ?: 0.0
            Array<String>::class.java ->
                (element as? JsonArray)?.map { (it as? JsonPrimitive)?.content ?: it.toString() }?.toTypedArray()
            else -> null
        }
    }

    private fun result(value: Any?): JsonElement =
        when (value) {
            null, is Unit -> JsonNull
            is Boolean -> JsonPrimitive(value)
            is Number -> JsonPrimitive(value)
            else -> JsonPrimitive(value.toString())
        }

    // ---- what the support library adds (WebViewGlue) ----

    private class Script(
        val source: String,
        val atStart: Boolean,
        val rules: List<String>,
        val world: String,
    )

    private class Bridge(
        val listener: WebMessageListenerBoundaryInterface,
        val rules: List<String>,
        val takesBinary: Boolean,
    )

    private val scripts = Collections.synchronizedMap(LinkedHashMap<Int, Script>())
    private val bridges = Collections.synchronizedMap(LinkedHashMap<Pair<String, String>, Bridge>())
    private val replies = ConcurrentHashMap<String, WebViewGlue.ReplyGlue>()
    private val worlds = LinkedHashMap<String, Int>()
    private val visualStates = mutableListOf<() -> Unit>()
    private val evaluations = ConcurrentHashMap<String, (String?, String?, Boolean) -> Unit>()
    private val nextScript = AtomicInteger()

    @Volatile var profileName = WebViewGlue.DEFAULT_PROFILE

    /** A script for each document from now on, at its start or end, in a world (`""` is the page's). */
    fun addScript(
        source: String,
        rules: List<String>,
        atStart: Boolean,
        world: String,
    ): Int {
        checkRules(rules)
        val id = nextScript.incrementAndGet()
        scripts[id] = Script(source, atStart, rules, world)
        sendScripts()
        return id
    }

    fun removeScript(id: Int) {
        if (scripts.remove(id) != null) sendScripts()
    }

    /** `window.<name>` in the world's pages, whose `postMessage` reaches [listener]. */
    fun addMessageListener(
        world: String,
        name: String,
        rules: List<String>,
        listener: WebMessageListenerBoundaryInterface,
    ) {
        checkRules(rules)
        require(name.isNotEmpty()) { "jsObjectName can't be empty" }
        val takesBinary = runCatching { Features.WEB_MESSAGE_ARRAY_BUFFER in listener.supportedFeatures }.getOrDefault(false)
        synchronized(bridges) {
            require(world to name !in bridges) { "jsObjectName $name was already added" }
            bridges[world to name] = Bridge(listener, rules, takesBinary)
        }
        sendScripts()
    }

    fun removeMessageListener(
        world: String,
        name: String,
    ) {
        if (bridges.remove(world to name) == null) return
        replies.keys.removeIf { it.endsWith("\n$world\n$name") }
        sendScripts()
    }

    fun worldId(name: String): Int = if (name.isEmpty()) 0 else synchronized(worlds) { worlds.getOrPut(name) { worlds.size + 1 } }

    /** Runs [callback] on the web view's thread once the page has loaded (now, if it has). */
    fun onVisualState(callback: () -> Unit) {
        synchronized(visualStates) {
            if (progress < 100) {
                visualStates += callback
                return
            }
        }
        handler.post { callback() }
    }

    /** WebViewCompat.postWebMessage: a `message` event on the page's window. */
    fun postToMainFrame(
        payload: WebViewGlue.Payload,
        targetOrigin: String,
    ) = send("postMessage") {
        putPayload(payload)
        put("origin", targetOrigin)
    }

    /** A bridge's reply to the frame and world a message came from. */
    fun reply(
        frame: String,
        world: String,
        bridge: String,
        payload: WebViewGlue.Payload,
    ) = send("reply") {
        put("frame", frame)
        put("world", world)
        put("object", bridge)
        putPayload(payload)
    }

    /** Runs a script in one frame and world; [done] gets its JSON value, or an error. */
    fun evaluateIn(
        frame: String,
        world: String,
        script: String,
        done: (value: String?, error: String?, frameGone: Boolean) -> Unit,
    ) {
        val request = UUID.randomUUID().toString()
        evaluations[request] = done
        send("evaluate") {
            put("script", script)
            put("request", request)
            put("frame", frame)
            put("world", world)
        }
    }

    fun sendScripts() = send("scripts") { put("state", scriptState()) }

    /** The bridges, scripts and headers, in the order Android adds them to a page. */
    private fun scriptState() =
        buildJsonObject {
            putJsonArray("bridges") {
                synchronized(bridges) {
                    bridges.forEach { (key, bridge) ->
                        addJsonObject {
                            put("world", key.first)
                            put("object", key.second)
                            putJsonArray("rules") { bridge.rules.forEach { add(JsonPrimitive(it)) } }
                        }
                    }
                }
            }
            putJsonArray("scripts") {
                synchronized(scripts) {
                    scripts.values.forEach { script ->
                        addJsonObject {
                            put("source", script.source)
                            put("atStart", script.atStart)
                            put("world", script.world)
                            putJsonArray("rules") { script.rules.forEach { add(JsonPrimitive(it)) } }
                        }
                    }
                }
            }
            putJsonArray("headers") {
                WebViewGlue.profile(profileName).headers().forEach { header ->
                    addJsonObject {
                        put("name", header.name)
                        put("value", header.value)
                        putJsonArray("rules") { header.rules.forEach { add(JsonPrimitive(it)) } }
                    }
                }
            }
        }

    private fun receive(data: JsonObject) {
        val world = data["world"]?.jsonPrimitive?.content.orEmpty()
        val name = data["object"]?.jsonPrimitive?.content.orEmpty()
        val bridge = bridges[world to name] ?: return
        val binary = data["type"]?.jsonPrimitive?.intOrNull == 1
        // As on Android: binary messages only reach listeners whose library reads them.
        if (binary && !bridge.takesBinary) return
        val text = data["data"]?.jsonPrimitive?.content.orEmpty()
        val payload = if (binary) WebViewGlue.Payload(null, Base64.getDecoder().decode(text)) else WebViewGlue.Payload(text)
        val frame = data["frame"]?.jsonPrimitive?.content ?: "main"
        val reply = replies.getOrPut("$frame\n$world\n$name") { WebViewGlue.ReplyGlue(this, frame, world, name) }
        val origin = Uri.parse(data["origin"]?.jsonPrimitive?.content ?: "null")
        val mainFrame = data["mainFrame"]?.jsonPrimitive?.booleanOrNull ?: (frame == "main")
        handler.post {
            runCatching { bridge.listener.onPostMessage(view, WebViewGlue.MessageGlue(payload), origin, mainFrame, reply) }
        }
    }

    private fun JsonObjectBuilder.putPayload(payload: WebViewGlue.Payload) {
        if (payload.isBinary) {
            put("type", 1)
            put("data", Base64.getEncoder().encodeToString(payload.bytes ?: ByteArray(0)))
        } else {
            put("type", 0)
            put("data", payload.text.orEmpty())
        }
    }

    /** Android's origin rules: `*`, or a scheme, a host (`*.` for its subdomains) and a port. */
    private fun checkRules(rules: List<String>) {
        rules.forEach { rule ->
            require(rule == "*" || ORIGIN_RULE.matches(rule)) { "Not an origin rule: $rule" }
        }
    }

    private companion object {
        val ORIGIN_RULE = Regex("[a-zA-Z][a-zA-Z0-9+.-]*://([*][.])?[^/:*]*(:[0-9]+)?/?")
    }

    // ---- cookies ----

    private fun Cookie.toJson() =
        buildJsonObject {
            put("name", name)
            put("value", value)
            put("domain", if (hostOnly) domain else ".$domain")
            put("path", path)
            if (persistent) put("expiresAt", expiresAt)
            put("secure", secure)
            put("httpOnly", httpOnly)
        }

    private fun keepCookies(cookies: JsonArray?) {
        val address = url?.toHttpUrlOrNull() ?: return
        val parsed = cookies.orEmpty().mapNotNull { element ->
            runCatching {
                val c = element.jsonObject
                Cookie.Builder()
                    .name(c.getValue("name").jsonPrimitive.content)
                    .value(c.getValue("value").jsonPrimitive.content)
                    .domain(c.getValue("domain").jsonPrimitive.content.trimStart('.'))
                    .path(c["path"]?.jsonPrimitive?.content ?: "/")
                    .apply {
                        c["expiresAt"]?.jsonPrimitive?.doubleOrNull?.let { expiresAt(it.toLong()) }
                        if (c["secure"]?.jsonPrimitive?.booleanOrNull == true) secure()
                        if (c["httpOnly"]?.jsonPrimitive?.booleanOrNull == true) httpOnly()
                    }
                    .build()
            }.getOrNull()
        }
        if (parsed.isNotEmpty()) network.cookieStore.addAll(address, parsed)
    }
}
