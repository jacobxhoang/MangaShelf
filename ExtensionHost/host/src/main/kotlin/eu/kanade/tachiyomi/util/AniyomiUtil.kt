package eu.kanade.tachiyomi.util

import kotlinx.serialization.json.Json
import rx.Observable
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import suwayomi.tachidesk.manga.impl.util.lang.awaitSingle as suwayomiAwaitSingle

// Helpers from Aniyomi's source-api (eu.kanade.tachiyomi.util) that Suwayomi doesn't define.
// Anime extensions are compiled against these, so the names and packages must match exactly.

suspend fun <T> Observable<T>.awaitSingle(): T = suwayomiAwaitSingle()

val defaultJson: Json by lazy { Injekt.get<Json>() }
