@file:JvmName("Logcat")

package logcat

import logcat.internal.outerClassSimpleName

/** Square logcat's entry points, matching the methods extension bytecode calls. */
fun Any.logcat(
    priority: LogPriority = LogPriority.DEBUG,
    tag: String? = null,
    message: () -> String,
) {
    if (!LogcatLogger.isInstalled) return
    val tagOrCaller = tag ?: outerClassSimpleName(this)
    val iterator = LogcatLogger.loggers.iterator()
    val firstLogger = findFirstLogger(tagOrCaller, priority, iterator) ?: return
    val evaluatedMessage = message()
    sendToLoggers(tagOrCaller, priority, evaluatedMessage, firstLogger, iterator)
}

fun logcat(
    tag: String,
    priority: LogPriority = LogPriority.DEBUG,
    message: () -> String,
) {
    Unit.logcat(priority, tag, message)
}

@PublishedApi
@JvmName("internalDoNotCall_findFirstLogger")
internal fun findFirstLogger(
    tag: String,
    priority: LogPriority,
    iterator: Iterator<LogcatLogger>,
): LogcatLogger? {
    while (iterator.hasNext()) {
        val logger = iterator.next()
        if (logger.isLoggable(priority, tag)) return logger
    }
    return null
}

@PublishedApi
@JvmName("internalDoNotCall_sendToLoggers")
internal fun sendToLoggers(
    tag: String,
    priority: LogPriority,
    message: String,
    firstLogger: LogcatLogger,
    remainingLoggers: Iterator<LogcatLogger>,
) {
    val observer = LogcatLogger.observer
    observer?.beforeLog(priority, tag)
    try {
        firstLogger.log(priority, tag, message)
        while (remainingLoggers.hasNext()) {
            val logger = remainingLoggers.next()
            if (logger.isLoggable(priority, tag)) logger.log(priority, tag, message)
        }
    } finally {
        observer?.afterLog(priority, tag)
    }
}
