package android.os

import java.util.Locale

/**
 * Android's list of the user's languages, in place of the android.jar stub that throws "Stub!".
 * Extensions read it to send an Accept-Language header; the host's JAR comes first on the class path,
 * so this class replaces the stub. The list holds the JVM's default locale.
 */
class LocaleList(vararg locales: Locale) {
    private val list: List<Locale> = locales.distinct()

    operator fun get(index: Int): Locale? = list.getOrNull(index)

    fun size(): Int = list.size

    fun isEmpty(): Boolean = list.isEmpty()

    fun indexOf(locale: Locale?): Int = list.indexOf(locale)

    fun toLanguageTags(): String = list.joinToString(",") { it.toLanguageTag() }

    fun getFirstMatch(supportedLocales: Array<String>?): Locale? {
        val supported = supportedLocales.orEmpty().map { Locale.forLanguageTag(it) }
        return list.firstOrNull { locale -> supported.any { it.language == locale.language } }
            ?: supported.firstOrNull()
            ?: list.firstOrNull()
    }

    override fun equals(other: Any?): Boolean = other is LocaleList && other.list == list

    override fun hashCode(): Int = list.hashCode()

    override fun toString(): String = list.joinToString(",", "[", "]")

    companion object {
        private val empty = LocaleList()

        @JvmStatic
        fun getDefault(): LocaleList = LocaleList(Locale.getDefault())

        @JvmStatic
        fun getAdjustedDefault(): LocaleList = getDefault()

        @JvmStatic
        fun getEmptyLocaleList(): LocaleList = empty

        @JvmStatic
        fun forLanguageTags(list: String?): LocaleList =
            if (list.isNullOrBlank()) {
                empty
            } else {
                LocaleList(*list.split(',').map { Locale.forLanguageTag(it.trim()) }.toTypedArray())
            }

        @JvmStatic
        fun setDefault(locales: LocaleList) {
            locales[0]?.let { Locale.setDefault(it) }
        }

        @JvmStatic
        fun isPseudoLocale(locale: Locale?): Boolean = false
    }
}
