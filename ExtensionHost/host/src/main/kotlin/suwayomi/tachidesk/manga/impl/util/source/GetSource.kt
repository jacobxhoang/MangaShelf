package suwayomi.tachidesk.manga.impl.util.source

import yomu.host.ExtensionRegistry

// Stand-in for Suwayomi's source cache. NetworkHelper calls this when the user agent changes, so
// already-built sources (which cache their headers) are rebuilt on next use.
object GetSource {
    fun unregisterAllSources() {
        ExtensionRegistry.clearLoadedSources()
    }
}
