package mihon.core.common.extensions

import kotlinx.serialization.json.JsonObject

// Extension-lib 17's source-api stores empty JSON memos with these.

val JsonObjectEmpty = JsonObject(emptyMap())

val JsonObjectEmptyBytes = byteArrayOf(0x7B, 0x7D)

val JsonObject.Companion.EMPTY: JsonObject
    inline get() = JsonObjectEmpty
