package android.icu.text

import java.util.Locale

/**
 * Android's ICU collator, in place of the android.jar stub that throws "Stub!". It compares text as a
 * language sorts it, which Java's own collator does; the host's JAR comes first on the class path, so
 * this class replaces the stub.
 */
abstract class Collator : Comparator<Any?>, Cloneable {
    /** PRIMARY tells only base letters apart; SECONDARY also accents; TERTIARY also case. */
    abstract var strength: Int

    abstract var decomposition: Int

    abstract fun compare(source: String?, target: String?): Int

    override fun compare(a: Any?, b: Any?): Int = compare(a?.toString(), b?.toString())

    open fun equals(source: String?, target: String?): Boolean = compare(source, target) == 0

    public override fun clone(): Any = super.clone()

    /** Android collators can be frozen against changes; these never change while in use. */
    open fun freeze(): Collator = this

    open fun isFrozen(): Boolean = false

    open fun cloneAsThawed(): Collator = clone() as Collator

    companion object {
        const val PRIMARY = 0
        const val SECONDARY = 1
        const val TERTIARY = 2
        const val QUATERNARY = 3
        const val IDENTICAL = 15
        const val FULL_DECOMPOSITION = IDENTICAL
        const val NO_DECOMPOSITION = 16
        const val CANONICAL_DECOMPOSITION = 17

        @JvmStatic
        fun getInstance(): Collator = getInstance(Locale.getDefault())

        @JvmStatic
        fun getInstance(locale: Locale): Collator = RuleBasedCollator(java.text.Collator.getInstance(locale))
    }
}
