package yomu.host

import android.app.Application
import eu.kanade.tachiyomi.App
import eu.kanade.tachiyomi.network.JavaScriptEngine
import eu.kanade.tachiyomi.network.NetworkHelper
import kotlinx.serialization.json.Json
import kotlinx.serialization.protobuf.ProtoBuf
import nl.adaptivity.xmlutil.XmlDeclMode
import nl.adaptivity.xmlutil.core.XmlVersion
import nl.adaptivity.xmlutil.serialization.XML
import org.koin.core.context.startKoin
import org.koin.core.module.Module
import org.koin.dsl.module
import xyz.nulldev.androidcompat.AndroidCompat
import xyz.nulldev.androidcompat.AndroidCompatInitializer
import xyz.nulldev.androidcompat.androidCompatModule
import xyz.nulldev.ts.config.configManagerModule
import java.io.File

/**
 * Boots the emulated Android environment extensions expect: an Application, SharedPreferences
 * backed by files, and the Injekt/Koin singletons (NetworkHelper, Json, ...) that extensions
 * fetch with `Injekt.get()` / `injectLazy()`.
 *
 * Mirrors the extension-related part of Suwayomi-Server's ServerSetup, without the web server,
 * database, tray icon or FlareSolverr.
 */
object HostRuntime {
    @Volatile
    private var started = false

    lateinit var dataDir: File
        private set

    @Synchronized
    fun start(dataDir: File) {
        if (started) return
        this.dataDir = dataDir.absoluteFile.also { it.mkdirs() }

        // AndroidCompat stores the emulated app's files (prefs, cache) under this root.
        System.setProperty("suwayomi.tachidesk.config.server.rootDir", this.dataDir.path)
        System.setProperty("http.agent", USER_AGENT)
        // On iOS, TLS goes through the app's networking, which sites behind Cloudflare accept.
        yomu.host.net.NativeTls.install()
        // Android's crypto provider accepts "PKCS7Padding"; the JDK's own only says "PKCS5Padding".
        if (java.security.Security.getProvider("BC") == null) {
            java.security.Security.addProvider(yomu.host.crypto.Pkcs7Provider())
        }

        val app = App()
        startKoin {
            modules(
                hostModule(app),
                androidCompatModule(),
                configManagerModule(),
            )
        }

        AndroidCompatInitializer().init()
        AndroidCompat().startApp(app)
        startMainLooper()
        yomu.host.web.HostWebViews.install()

        ExtensionRegistry.init(File(this.dataDir, "extensions"))
        started = true
    }

    /**
     * Android's main thread loop, which extensions post to (`Handler(Looper.getMainLooper())`, often
     * around WebView work). Android always has one; without it they fail with "looper is null".
     * Suwayomi runs it the same way.
     */
    @Suppress("DEPRECATION")
    private fun startMainLooper() {
        val ready = java.util.concurrent.CountDownLatch(1)
        Thread({
            android.os.Looper.prepareMainLooper()
            ready.countDown()
            android.os.Looper.loop()
        }, "Android main looper").apply {
            isDaemon = true
            start()
        }
        ready.await(5, java.util.concurrent.TimeUnit.SECONDS)
    }

    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    private fun hostModule(app: Application): Module =
        module {
            single<Application> { app }
            single { NetworkHelper(app) }
            single { JavaScriptEngine(app) }
            single<Json> {
                Json {
                    ignoreUnknownKeys = true
                    explicitNulls = false
                }
            }
            single<XML> {
                XML.v1 {
                    policy {
                        ignoreUnknownChildren()
                        autoPolymorphic = true
                    }
                    xmlDeclMode = XmlDeclMode.Charset
                    xmlVersion = XmlVersion.XML10
                    setIndent(2)
                }
            }
            single<ProtoBuf> { ProtoBuf }
        }

    private const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/149.0.0.0 Mobile Safari/537.36"
}
