package android.icu.text

/**
 * The collator Android's Collator.getInstance returns, which extensions cast to. Java's collator does
 * the comparing; numeric collation, which Java's lacks, compares runs of digits by their value, so
 * "Chapter 2" comes before "Chapter 10".
 */
open class RuleBasedCollator internal constructor(private val collator: java.text.Collator) : Collator() {
    var numericCollation = false

    override var strength: Int
        get() = when (collator.strength) {
            java.text.Collator.PRIMARY -> PRIMARY
            java.text.Collator.SECONDARY -> SECONDARY
            java.text.Collator.IDENTICAL -> IDENTICAL
            else -> TERTIARY
        }
        set(value) {
            collator.strength = when (value) {
                PRIMARY -> java.text.Collator.PRIMARY
                SECONDARY -> java.text.Collator.SECONDARY
                IDENTICAL -> java.text.Collator.IDENTICAL
                else -> java.text.Collator.TERTIARY
            }
        }

    override var decomposition: Int
        get() = if (collator.decomposition == java.text.Collator.NO_DECOMPOSITION) NO_DECOMPOSITION else CANONICAL_DECOMPOSITION
        set(value) {
            collator.decomposition =
                if (value == NO_DECOMPOSITION) java.text.Collator.NO_DECOMPOSITION else java.text.Collator.CANONICAL_DECOMPOSITION
        }

    override fun compare(source: String?, target: String?): Int {
        val a = source.orEmpty()
        val b = target.orEmpty()
        if (!numericCollation) return collator.compare(a, b)
        val left = pieces(a)
        val right = pieces(b)
        for (index in 0 until minOf(left.size, right.size)) {
            val x = left[index]
            val y = right[index]
            val order = if (x.first().isDigit() && y.first().isDigit()) {
                val trimmedX = x.trimStart('0')
                val trimmedY = y.trimStart('0')
                if (trimmedX.length != trimmedY.length) trimmedX.length - trimmedY.length else trimmedX.compareTo(trimmedY)
            } else {
                collator.compare(x, y)
            }
            if (order != 0) return order.coerceIn(-1, 1)
        }
        return (left.size - right.size).coerceIn(-1, 1)
    }

    /** The text cut into runs of digits and runs of anything else. */
    private fun pieces(text: String): List<String> {
        if (text.isEmpty()) return emptyList()
        val found = mutableListOf<String>()
        var start = 0
        for (index in 1..text.length) {
            if (index == text.length || text[index].isDigit() != text[start].isDigit()) {
                found.add(text.substring(start, index))
                start = index
            }
        }
        return found
    }

    override fun clone(): Any = RuleBasedCollator(collator.clone() as java.text.Collator).also {
        it.numericCollation = numericCollation
    }
}
