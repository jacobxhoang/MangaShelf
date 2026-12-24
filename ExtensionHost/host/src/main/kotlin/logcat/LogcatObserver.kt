package logcat

interface LogcatObserver {
    fun beforeLog(priority: LogPriority, tag: String)

    fun afterLog(priority: LogPriority, tag: String)
}

object PrintLogger : LogcatLogger {
    override fun isLoggable(priority: LogPriority): Boolean = true

    override fun isLoggable(priority: LogPriority, tag: String): Boolean = true

    override fun log(priority: LogPriority, tag: String, message: String) {
        println("${priority.name.first()}/$tag: $message")
    }
}
