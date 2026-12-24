plugins {
    id(libs.plugins.kotlin.jvm.get().pluginId)
    id(libs.plugins.kotlin.serialization.get().pluginId)
    application
}

val suwayomiServerSrc = rootProject.file("vendor/suwayomi/server/src/main/kotlin")

// Copy the Suwayomi server files that extensions need into build/, unmodified. The few server
// helpers they import are replaced by small stand-ins under src/main/kotlin/suwayomi/.
val syncSuwayomiSources by tasks.registering(Sync::class) {
    from(suwayomiServerSrc) {
        // The Tachiyomi extension API, network stack and utilities.
        include("eu/kanade/tachiyomi/**")
        // Left out: the local-files source (needs Suwayomi's database), the server's Koin setup,
        // AppInfo (reads the server's BuildConfig), and the FlareSolverr Cloudflare client.
        exclude("eu/kanade/tachiyomi/source/local/**")
        exclude("eu/kanade/tachiyomi/util/storage/EpubFile.kt") // only the local source reads EPUBs
        exclude("eu/kanade/tachiyomi/AppModule.kt")
        exclude("eu/kanade/tachiyomi/AppInfo.kt")
        exclude("eu/kanade/tachiyomi/network/interceptor/CloudflareInterceptor.kt")
        // Replaced by the host's Requests.kt, which adds Aniyomi's suspend request helpers.
        exclude("eu/kanade/tachiyomi/network/Requests.kt")
        // Replaced by the host's copies, which add tachiyomix 1.7's model members and lazy updates.
        exclude("eu/kanade/tachiyomi/source/CatalogueSource.kt")
        exclude("eu/kanade/tachiyomi/source/model/SManga.kt")
        exclude("eu/kanade/tachiyomi/source/model/SMangaImpl.kt")
        exclude("eu/kanade/tachiyomi/source/model/SChapter.kt")
        exclude("eu/kanade/tachiyomi/source/model/SChapterImpl.kt")
        exclude("eu/kanade/tachiyomi/source/model/SMangaUpdate.kt")
        exclude("eu/kanade/tachiyomi/source/model/Page.kt")

        // Helpers those files import, plus the APK conversion pieces.
        include("suwayomi/tachidesk/manga/impl/util/lang/JsonObject.kt")
        include("suwayomi/tachidesk/manga/impl/util/lang/RxCoroutineBridge.kt")
        include("suwayomi/tachidesk/manga/impl/util/ChildFirstURLClassLoader.kt")
        include("suwayomi/tachidesk/manga/impl/util/BytecodeEditor.kt")
        include("suwayomi/tachidesk/manga/impl/util/AndroidManifestParser.kt")
    }
    into(layout.buildDirectory.dir("generated/suwayomi-src"))
}

kotlin {
    sourceSets.main {
        kotlin.srcDir(syncSuwayomiSources)
    }
}

dependencies {
    implementation(projects.androidCompat)
    implementation(projects.androidCompat.config)

    // Same library set Suwayomi's server compiles these files against.
    implementation(libs.bundles.shared)
    implementation(libs.bundles.okhttp)
    implementation(libs.okio)
    implementation(libs.injekt)
    implementation(libs.rxjava)
    implementation(libs.jsoup)
    implementation(libs.serialization.xml.core)
    implementation(libs.serialization.xml)
    implementation(libs.asm)
    implementation(libs.sort)
    implementation(libs.apksig) // verifies extension APK signatures (v1/v2/v3)
    implementation(libs.android.stubs)
    implementation(libs.bundles.polyglot)
    implementation(libs.bundles.settings)

    // Aniyomi's HttpServer (used by some anime extensions to serve local streams).
    implementation("org.nanohttpd:nanohttpd:2.3.1")

    // JavaScript for extensions (app.cash.quickjs stand-in): plain Java, so it runs on the iOS JVM.
    implementation("org.mozilla:rhino:1.9.2")

    // Pure-Java zstd for the okhttp3.zstd.Zstd stand-in (src/main/kotlin/okhttp3/zstd).
    implementation("io.airlift:aircompressor:0.27")
}

configurations.configureEach {
    // Replaced by okhttp3.zstd.Zstd here: the original needs a native zstd library.
    exclude(group = "com.squareup.okhttp3", module = "okhttp-zstd")
    exclude(group = "com.squareup.zstd")
}

// The JARs the iOS app bundles: the host and its runtime class path, minus libraries that only
// work on a desktop JVM. JavaScript (GraalJS/Truffle) and WebView (JCEF) will be replaced by
// JavaScriptCore and WKWebView on iOS; zstd and webp-imageio need desktop native libraries.
// JNA stays: AndroidCompat's config always calls AppDirs, which uses JNA on Windows (only), so the
// same JAR set can be tested on a Windows desktop.
val iosRuntimeJars by tasks.registering(Sync::class) {
    val graal = libs.versions.polyglot.get()
    from(tasks.jar)
    from(configurations.runtimeClasspath) {
        exclude("*-$graal.jar")
        exclude("jcef-*.jar", "kcef-*.jar")
        exclude("zstd-*.jar", "okhttp-zstd-*.jar", "webp-imageio-*.jar")
    }
    into(layout.buildDirectory.dir("ios-runtime"))
}

application {
    mainClass = "yomu.host.MainKt"
    applicationName = "yomu-host"
}

tasks.named<JavaExec>("run") {
    workingDir = rootProject.projectDir
    standardInput = System.`in`
}
