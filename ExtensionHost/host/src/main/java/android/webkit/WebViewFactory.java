package android.webkit;

import android.content.pm.PackageInfo;

/**
 * The little of Android's WebViewFactory that the WebView support library reads by reflection:
 * the loaded WebView package, which `WebViewCompat.getCurrentWebViewPackage` reports (extensions
 * check its version). It names Chrome at the version the host's user agent gives.
 */
public final class WebViewFactory {
    private WebViewFactory() {}

    public static PackageInfo getLoadedPackageInfo() {
        return yomu.host.web.WebViewGlue.webViewPackage();
    }
}
