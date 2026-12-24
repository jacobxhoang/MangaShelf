@file:JvmName("ThrowablesKt")

package logcat

import java.io.PrintWriter
import java.io.StringWriter

fun Throwable.asLog(): String {
    val stringWriter = StringWriter(256)
    val printWriter = PrintWriter(stringWriter, false)
    printStackTrace(printWriter)
    printWriter.flush()
    return stringWriter.toString()
}
