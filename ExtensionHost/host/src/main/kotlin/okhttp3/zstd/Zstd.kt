package okhttp3.zstd

import io.airlift.compress.zstd.ZstdInputStream
import okhttp3.CompressionInterceptor
import okio.BufferedSource
import okio.Source
import okio.source

/**
 * Replaces OkHttp's okhttp-zstd module, whose decoder (zstd-kmp) loads a native library that iOS
 * can't load. Same class and API (extensions compiled against okhttp-zstd use it as is), decoding
 * with aircompressor's pure-Java zstd implementation instead.
 */
object Zstd : CompressionInterceptor.DecompressionAlgorithm {
    override val encoding: String
        get() = "zstd"

    override fun decompress(compressedSource: BufferedSource): Source =
        ZstdInputStream(compressedSource.inputStream()).source()
}
