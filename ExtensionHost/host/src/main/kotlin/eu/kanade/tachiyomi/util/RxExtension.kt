package eu.kanade.tachiyomi.util

import rx.Observable
import tachiyomi.core.common.util.lang.awaitSingle as awaitSingleCore

// The owner Aniyomi's extensions-lib 17 compiles awaitSingle calls into: RxExtensionKt.

suspend fun <T> Observable<T>.awaitSingle(): T = this.awaitSingleCore()
