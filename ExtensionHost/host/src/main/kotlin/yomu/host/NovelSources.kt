package yomu.host

import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.model.Page
import java.lang.reflect.InvocationTargetException
import java.lang.reflect.Method
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.intrinsics.suspendCoroutineUninterceptedOrReturn

/**
 * Novel extensions are manga extensions whose pages are text: they also have
 * `suspend fun fetchPageText(page: Page): String`. They bring their own copy of the interface that
 * declares it, so the method is found by name, as Nekoyomi does.
 */
object NovelSources {
    private val methods = ConcurrentHashMap<Class<*>, List<Method>>()

    private fun method(source: Source): Method? =
        methods.getOrPut(source.javaClass) {
            listOfNotNull(
                runCatching { source.javaClass.methods.firstOrNull { it.name == "fetchPageText" && it.parameterTypes.size == 2 } }.getOrNull(),
            )
        }.firstOrNull()

    fun isNovel(source: Source): Boolean = method(source) != null

    suspend fun text(source: Source, page: Page): String {
        val method = method(source) ?: error("${source.name} has no text.")
        return try {
            suspendCoroutineUninterceptedOrReturn<Any?> { continuation -> method.invoke(source, page, continuation) } as? String ?: ""
        } catch (e: InvocationTargetException) {
            throw e.targetException
        }
    }
}
