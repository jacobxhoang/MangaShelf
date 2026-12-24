package android.graphics

import kotlin.math.cos
import kotlin.math.sin

/**
 * Android's 4x5 color matrix, in place of the android.jar stub that throws "Stub!". Extensions make
 * these when they start (for color filters on pages); the host's JAR comes first on the class path,
 * so this class replaces the stub. Rows are red, green, blue and alpha; each has four factors and an
 * offset, as on Android.
 */
open class ColorMatrix() {
    private val values = FloatArray(20)

    init {
        reset()
    }

    constructor(src: FloatArray) : this() {
        set(src)
    }

    constructor(src: ColorMatrix) : this() {
        set(src)
    }

    /** The matrix's 20 values, row by row. Changing the array changes the matrix. */
    fun getArray(): FloatArray = values

    fun reset() {
        values.fill(0f)
        values[0] = 1f
        values[6] = 1f
        values[12] = 1f
        values[18] = 1f
    }

    fun set(src: ColorMatrix) {
        src.values.copyInto(values)
    }

    fun set(src: FloatArray) {
        src.copyInto(values, 0, 0, 20)
    }

    fun setScale(rScale: Float, gScale: Float, bScale: Float, aScale: Float) {
        values.fill(0f)
        values[0] = rScale
        values[6] = gScale
        values[12] = bScale
        values[18] = aScale
    }

    /** Rotates the color around the red (0), green (1) or blue (2) axis. */
    fun setRotate(axis: Int, degrees: Float) {
        reset()
        val radians = degrees * Math.PI.toFloat() / 180f
        val cosine = cos(radians)
        val sine = sin(radians)
        when (axis) {
            0 -> {
                values[6] = cosine
                values[7] = sine
                values[11] = -sine
                values[12] = cosine
            }
            1 -> {
                values[0] = cosine
                values[2] = -sine
                values[10] = sine
                values[12] = cosine
            }
            2 -> {
                values[0] = cosine
                values[1] = sine
                values[5] = -sine
                values[6] = cosine
            }
            else -> throw RuntimeException()
        }
    }

    fun setSaturation(sat: Float) {
        reset()
        val inverse = 1 - sat
        val r = 0.213f * inverse
        val g = 0.715f * inverse
        val b = 0.072f * inverse
        values[0] = r + sat
        values[1] = g
        values[2] = b
        values[5] = r
        values[6] = g + sat
        values[7] = b
        values[10] = r
        values[11] = g
        values[12] = b + sat
    }

    fun setRGB2YUV() {
        reset()
        set(floatArrayOf(
            0.299f, 0.587f, 0.114f, 0f, 0f,
            -0.16874f, -0.33126f, 0.5f, 0f, 0f,
            0.5f, -0.41869f, -0.08131f, 0f, 0f,
            0f, 0f, 0f, 1f, 0f,
        ))
    }

    fun setYUV2RGB() {
        reset()
        set(floatArrayOf(
            1f, 0f, 1.402f, 0f, 0f,
            1f, -0.34414f, -0.71414f, 0f, 0f,
            1f, 1.772f, 0f, 0f, 0f,
            0f, 0f, 0f, 1f, 0f,
        ))
    }

    /** Sets this to `matA` times `matB`: `matB` applies first. */
    fun setConcat(matA: ColorMatrix, matB: ColorMatrix) {
        val a = matA.values.copyOf()
        val b = matB.values.copyOf()
        var index = 0
        for (row in 0 until 20 step 5) {
            for (column in 0 until 4) {
                values[index++] = a[row] * b[column] + a[row + 1] * b[column + 5] +
                    a[row + 2] * b[column + 10] + a[row + 3] * b[column + 15]
            }
            values[index++] = a[row] * b[4] + a[row + 1] * b[9] + a[row + 2] * b[14] + a[row + 3] * b[19] + a[row + 4]
        }
    }

    fun preConcat(prematrix: ColorMatrix) = setConcat(this, prematrix)

    fun postConcat(postmatrix: ColorMatrix) = setConcat(postmatrix, this)

    override fun equals(other: Any?): Boolean = other is ColorMatrix && other.values.contentEquals(values)

    override fun hashCode(): Int = values.contentHashCode()
}
