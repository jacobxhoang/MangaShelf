package eu.kanade.tachiyomi.util;

import kotlin.coroutines.Continuation;
import kotlinx.serialization.json.Json;
import rx.Observable;

/**
 * Former class name for Aniyomi's util helpers; some extensions compiled against older libs call
 * them here. Both forward to the classes Aniyomi's own files compile to.
 */
public final class AniyomiUtilKt {
    private AniyomiUtilKt() {
    }

    public static Json getDefaultJson() {
        return JsonExtensionsKt.getDefaultJson();
    }

    @SuppressWarnings("unchecked")
    public static <T> Object awaitSingle(Observable<T> receiver, Continuation<? super T> completion) {
        return RxExtensionKt.awaitSingle(receiver, completion);
    }
}
