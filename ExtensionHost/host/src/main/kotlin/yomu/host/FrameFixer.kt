package yomu.host

import org.objectweb.asm.ClassReader
import org.objectweb.asm.ClassWriter
import org.objectweb.asm.Opcodes

/**
 * Recomputes the stack map frames of classes dex2jar produced.
 *
 * dex2jar translates Dalvik bytecode correctly, but for some methods the stack map frames it
 * writes are wrong ("Inconsistent stackmap frames", "Instruction type does not match stack map"),
 * and the JVM's verifier rejects the class. Android never checks these frames, so extensions work
 * there. Recomputing them with ASM, resolving the class hierarchy from the extension's own classes
 * and the host's, gives frames the verifier accepts, while verification stays on.
 */
class FrameFixer(
    /** Class bytes by internal name ("a/b/C") for the classes being converted. */
    private val own: Map<String, ByteArray>,
    /** Where everything else (the JDK, Android shims, OkHttp...) is found. */
    private val parent: ClassLoader,
) {
    private class Info(val superName: String?, val isInterface: Boolean)

    private val cache = HashMap<String, Info?>()

    private fun info(name: String): Info? =
        cache.getOrPut(name) {
            val bytes = own[name]
                ?: parent.getResourceAsStream("$name.class")?.use { it.readBytes() }
                ?: ClassLoader.getSystemResourceAsStream("$name.class")?.use { it.readBytes() }
                ?: return@getOrPut null
            val reader = ClassReader(bytes)
            Info(reader.superName, reader.access and Opcodes.ACC_INTERFACE != 0)
        }

    private fun ancestors(name: String): List<String> {
        val chain = ArrayList<String>()
        var current: String? = name
        while (current != null && chain.size < 64) {
            chain += current
            current = info(current)?.superName
        }
        if (chain.last() != OBJECT) chain += OBJECT
        return chain
    }

    private fun commonSuperClass(a: String, b: String): String {
        if (a == b) return a
        // As the verifier does, an interface type merges with anything to Object.
        if (info(a)?.isInterface != false || info(b)?.isInterface != false) return OBJECT
        val ofB = ancestors(b).toHashSet()
        return ancestors(a).firstOrNull { it in ofB } ?: OBJECT
    }

    /** Returns the class with recomputed frames, or the original bytes if ASM can't process it. */
    fun fix(bytes: ByteArray): ByteArray =
        runCatching {
            val reader = ClassReader(bytes)
            val writer = object : ClassWriter(COMPUTE_FRAMES) {
                override fun getCommonSuperClass(type1: String, type2: String): String = commonSuperClass(type1, type2)
            }
            // Old frames are dropped and rebuilt from the code.
            reader.accept(writer, ClassReader.SKIP_FRAMES)
            writer.toByteArray()
        }.getOrElse { bytes }

    private companion object {
        const val OBJECT = "java/lang/Object"
    }
}
