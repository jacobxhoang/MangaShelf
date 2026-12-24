package eu.kanade.tachiyomi.util

import kotlinx.serialization.json.Json
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get

// The owner Aniyomi's extensions-lib 17 compiles defaultJson calls into: JsonExtensionsKt.

val defaultJson: Json by lazy { Injekt.get<Json>() }
