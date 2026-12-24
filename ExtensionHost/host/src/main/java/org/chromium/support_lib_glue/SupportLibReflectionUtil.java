package org.chromium.support_lib_glue;

import java.lang.reflect.InvocationHandler;

/**
 * Where Android's WebView support library (androidx.webkit, which extensions bring along) finds the
 * WebView's side of it. Stands in for AndroidCompat's, whose glue needs the desktop browser: this one
 * hands out the host's, on the app's web views (yomu.host.web.WebViewGlue).
 */
public class SupportLibReflectionUtil {
    /** Called by the support library by name; the signature can't change. */
    public static InvocationHandler createWebViewProviderFactory() {
        return yomu.host.web.WebViewGlue.factory();
    }
}
