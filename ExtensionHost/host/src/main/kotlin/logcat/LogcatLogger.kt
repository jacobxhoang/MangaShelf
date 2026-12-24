package logcat

import java.util.concurrent.CopyOnWriteArrayList

/**
 * The logger registry extensions' inlined `logcat { }` calls reach. Logging is off unless
 * something installs a logger, so calls cost almost nothing.
 */
interface LogcatLogger {
    @Deprecated("Override the method that takes priority and tag instead")
    fun isLoggable(priority: LogPriority): Boolean = true

    fun isLoggable(priority: LogPriority, tag: String): Boolean = isLoggable(priority)

    fun log(priority: LogPriority, tag: String, message: String)

    companion object {
        @JvmStatic
        val loggers: MutableList<LogcatLogger> = CopyOnWriteArrayList()

        @JvmStatic
        @Volatile
        var observer: LogcatObserver? = null

        @Volatile
        private var installed: Boolean = false

        @JvmStatic
        val isInstalled: Boolean
            get() = installed

        @JvmStatic
        fun install() {
            installed = true
        }

        @JvmStatic
        fun uninstall() {
            installed = false
        }

        @Deprecated("Use install()")
        @JvmStatic
        fun install(logger: LogcatLogger) {
            installed = true
            loggers += logger
        }

        @Deprecated("Kept for older inline logcat calls")
        @JvmStatic
        val logger: LogcatLogger
            get() = object : LogcatLogger {
                override fun log(priority: LogPriority, tag: String, message: String) {
                    loggers.forEach { if (it.isLoggable(priority, tag)) it.log(priority, tag, message) }
                }
            }
    }
}
