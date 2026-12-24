@file:JvmName("OkioZstd")

package com.squareup.zstd.okio

import io.airlift.compress.zstd.ZstdInputStream
import io.airlift.compress.zstd.ZstdOutputStream
import okio.Sink
import okio.Source
import okio.buffer
import okio.inputStream
import okio.outputStream
import okio.sink
import okio.source

/**
 * Replaces zstd-kmp-okio, which loads a native zstd library iOS can't. Extensions bundle Keiyoushi's
 * core, whose filter cache compresses with `Sink.zstdCompress()` and reads with
 * `Source.zstdDecompress()`; both keep the same class and method names, using aircompressor's
 * pure-Java zstd instead.
 */
fun Sink.zstdCompress(): Sink = ZstdOutputStream(buffer().outputStream()).sink().buffer()

fun Source.zstdDecompress(): Source = ZstdInputStream(buffer().inputStream()).source().buffer()
