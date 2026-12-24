@file:JvmName("Utils_jvmCommonKt")

package logcat.internal

/** The tag logcat's inlined calls pick for a receiver: its outer class's simple name. */
fun outerClassSimpleName(receiver: Any): String {
    val fullClassName = receiver.javaClass.name
    val outerClassName = fullClassName.substringBefore('$')
    val simplerOuterClassName = outerClassName.substringAfterLast('.')
    return if (simplerOuterClassName.isEmpty()) {
        fullClassName
    } else {
        simplerOuterClassName.removeSuffix("Kt")
    }
}
