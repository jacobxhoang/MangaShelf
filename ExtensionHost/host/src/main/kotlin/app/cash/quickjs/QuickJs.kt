package app.cash.quickjs

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import yomu.host.NativeServices
import org.mozilla.javascript.ConsString
import org.mozilla.javascript.Context
import org.mozilla.javascript.NativeArray
import org.mozilla.javascript.Scriptable
import org.mozilla.javascript.ScriptableObject
import org.mozilla.javascript.Undefined
import java.io.Closeable
import java.lang.reflect.Method
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * QuickJS's Java API (app.cash.quickjs), which extensions use to run a site's JavaScript (unpacking
 * players, decoding links). In the app it runs on JavaScriptCore, through [NativeServices]; on a
 * desktop JVM, on Mozilla Rhino. Suwayomi's version runs on GraalJS, which isn't in the iOS runtime.
 * The host's JAR comes first on the class path, so this class replaces AndroidCompat's.
 */
class QuickJs private constructor(
    private val engine: JsEngine,
) : Closeable {
    fun evaluate(script: String): Any? = evaluate(script, "script.js")

    fun evaluate(script: String, fileName: String): Any? =
        try {
            engine.evaluate(script, fileName)
        } catch (e: QuickJsException) {
            throw e
        } catch (e: Exception) {
            throw QuickJsException(e.message ?: e.toString(), e)
        }

    /** QuickJS compiles to bytecode; here the "bytecode" is the source, run again by [execute]. */
    fun compile(sourceCode: String, fileName: String): ByteArray = sourceCode.toByteArray()

    fun execute(bytecode: ByteArray): Any? = evaluate(String(bytecode))

    fun <T> set(name: String, type: Class<T>, value: T) = engine.set(name, type, value as Any)

    override fun close() = engine.close()

    companion object {
        @JvmStatic
        fun create(): QuickJs = QuickJs(if (NativeServices.hasJavaScript) JavaScriptCoreEngine() else RhinoEngine())
    }
}

private interface JsEngine {
    fun evaluate(script: String, fileName: String): Any?

    fun set(name: String, type: Class<*>, value: Any)

    fun close()
}

/** Numbers as QuickJS gives them: Integer when whole and in range, else Double. */
private fun jsNumber(double: Double): Any =
    if (double % 1.0 == 0.0 && double >= Int.MIN_VALUE && double <= Int.MAX_VALUE) double.toInt() else double

/** Arrays as QuickJS gives them: typed when every item has the same type. */
private fun jsArray(items: List<Any?>): Any =
    when {
        items.isEmpty() -> emptyArray<Any?>()
        items.all { it is String } -> items.map { it as String }.toTypedArray()
        items.all { it is Boolean } -> items.map { it as Boolean }.toBooleanArray()
        items.all { it is Int } -> items.map { it as Int }.toIntArray()
        items.all { it is Number } -> items.map { (it as Number).toDouble() }.toDoubleArray()
        else -> items.toTypedArray()
    }

/** Objects bound with QuickJs.set, for scripts to call. */
object JsBindings {
    private val objects = ConcurrentHashMap<Int, Pair<Any, List<Method>>>()
    private val nextId = AtomicInteger(1)

    internal fun methods(type: Class<*>): List<Method> =
        type.methods.filter { it.declaringClass != Any::class.java && !it.isSynthetic }

    internal fun add(type: Class<*>, value: Any): Int = nextId.getAndIncrement().also { objects[it] = value to methods(type) }

    internal fun remove(id: Int) {
        objects.remove(id)
    }

    /** Calls a bound object's method with JSON arguments; returns `{"v":result}` or `{"e":message}`. */
    fun call(binding: Int, name: String, arguments: String): String =
        try {
            val (target, methods) = objects[binding] ?: error("The object is gone.")
            val args = Json.parseToJsonElement(arguments).jsonArray
            val method = methods.firstOrNull { it.name == name && it.parameterCount == args.size }
                ?: methods.firstOrNull { it.name == name }
                ?: error("No method $name.")
            method.isAccessible = true
            val values = method.parameterTypes.mapIndexed { i, type -> fromJson(args.getOrNull(i) ?: JsonNull, type) }
            """{"v":${toJson(method.invoke(target, *values.toTypedArray()))}}"""
        } catch (e: Throwable) {
            val cause = (e as? java.lang.reflect.InvocationTargetException)?.targetException ?: e
            """{"e":${JsonPrimitive(cause.message ?: cause.toString())}}"""
        }

    private fun fromJson(element: JsonElement, type: Class<*>): Any? {
        if (element is JsonNull) return null
        val primitive = element as? JsonPrimitive
        return when (type) {
            String::class.java -> primitive?.content ?: element.toString()
            Int::class.javaPrimitiveType, Int::class.javaObjectType -> primitive?.doubleOrNull?.toInt() ?: 0
            Long::class.javaPrimitiveType, Long::class.javaObjectType -> primitive?.doubleOrNull?.toLong() ?: 0L
            Float::class.javaPrimitiveType, Float::class.javaObjectType -> primitive?.doubleOrNull?.toFloat() ?: 0f
            Double::class.javaPrimitiveType, Double::class.javaObjectType -> primitive?.doubleOrNull ?: 0.0
            Boolean::class.javaPrimitiveType, Boolean::class.javaObjectType -> primitive?.booleanOrNull ?: false
            Array<String>::class.java -> (element as? JsonArray)?.map { (it as? JsonPrimitive)?.content ?: it.toString() }?.toTypedArray()
            else -> JsResults.plain(element)
        }
    }

    private fun toJson(value: Any?): String =
        when (value) {
            null, is Unit -> "null"
            is Boolean -> value.toString()
            is Number -> value.toString()
            is CharSequence -> JsonPrimitive(value.toString()).toString()
            is Array<*> -> value.joinToString(",", "[", "]") { toJson(it) }
            is IntArray -> value.joinToString(",", "[", "]")
            is DoubleArray -> value.joinToString(",", "[", "]")
            is BooleanArray -> value.joinToString(",", "[", "]")
            is ByteArray -> value.joinToString(",", "[", "]")
            is Iterable<*> -> value.joinToString(",", "[", "]") { toJson(it) }
            else -> JsonPrimitive(value.toString()).toString()
        }
}

private object JsResults {
    fun plain(element: JsonElement): Any? =
        when (element) {
            is JsonNull -> null
            is JsonPrimitive ->
                if (element.isString) {
                    element.content
                } else {
                    element.booleanOrNull ?: element.doubleOrNull?.let { jsNumber(it) } ?: element.content
                }
            is JsonArray -> jsArray(element.map { plain(it) })
            // QuickJS has no Java type for a plain object.
            else -> null
        }

    /** Reads [NativeServices.jsEvaluate]'s tagged result. */
    fun read(result: String): Any? {
        val text = result.drop(1)
        return when (result.firstOrNull()) {
            's' -> text
            'b' -> text == "1"
            'n' -> text.toDoubleOrNull()?.let { jsNumber(it) } ?: Double.NaN
            'j' -> plain(Json.parseToJsonElement(text))
            'e' -> throw QuickJsException(text, null)
            else -> null
        }
    }
}

/** JavaScriptCore, through the app. A context may be used from any thread, one at a time. */
private class JavaScriptCoreEngine : JsEngine {
    private var context = NativeServices.jsCreate()
    private val bindings = mutableListOf<Int>()

    @Synchronized
    override fun evaluate(script: String, fileName: String): Any? {
        check(context != 0L) { "QuickJs is closed" }
        return JsResults.read(NativeServices.jsEvaluate(context, script, fileName))
    }

    @Synchronized
    override fun set(name: String, type: Class<*>, value: Any) {
        val id = JsBindings.add(type, value)
        bindings += id
        val members = JsBindings.methods(type).map { it.name }.distinct().joinToString(",") { method ->
            val quoted = JsonPrimitive(method).toString()
            """$quoted:function(){var r=JSON.parse(__yomuCall($id,$quoted,JSON.stringify(Array.prototype.slice.call(arguments))));""" +
                """if('e' in r)throw new Error(r.e);return r.v;}"""
        }
        evaluate("globalThis[${JsonPrimitive(name)}]={$members};undefined", "bindings.js")
    }

    @Synchronized
    override fun close() {
        if (context == 0L) return
        NativeServices.jsDestroy(context)
        context = 0L
        bindings.forEach { JsBindings.remove(it) }
        bindings.clear()
    }
}

private class RhinoEngine : JsEngine {
    private var scope: ScriptableObject? = withRhino { it.initStandardObjects() }

    override fun evaluate(script: String, fileName: String): Any? {
        val scope = scope ?: throw IllegalStateException("QuickJs is closed")
        return withRhino { context -> translate(context.evaluateString(scope, script, fileName, 1, null)) }
    }

    override fun set(name: String, type: Class<*>, value: Any) {
        val scope = scope ?: throw IllegalStateException("QuickJs is closed")
        withRhino { ScriptableObject.putProperty(scope, name, Context.javaToJS(value, scope)) }
    }

    override fun close() {
        scope = null
    }

    private fun translate(value: Any?): Any? =
        when (value) {
            null, is Undefined -> null
            is ConsString -> value.toString()
            is CharSequence -> value.toString()
            is Boolean -> value
            is Number -> jsNumber(value.toDouble())
            is NativeArray -> jsArray((0 until value.length.toInt()).map { translate(value[it]) })
            is Scriptable -> Context.jsToJava(value, Any::class.java)
            else -> value
        }
}

/** Rhino ties a context to a thread; extensions call from coroutines, so each call enters its own. */
private inline fun <R> withRhino(block: (Context) -> R): R {
    val context = Context.enter()
    try {
        // Interpreted: an interpreter-only JVM can't run classes Rhino would generate as fast.
        @Suppress("DEPRECATION")
        context.optimizationLevel = -1
        context.languageVersion = Context.VERSION_ECMASCRIPT
        return block(context)
    } finally {
        Context.exit()
    }
}
