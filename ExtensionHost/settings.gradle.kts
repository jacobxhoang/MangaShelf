// Yomu extension host: runs Mihon/Tachiyomi manga extensions and Aniyomi anime extensions on a
// plain JVM, so the same JAR can later run inside the iOS app's embedded (interpreter-only) JVM.
//
// Suwayomi-Server is fetched into vendor/suwayomi by the build workflow and is compiled from
// source without modification: its AndroidCompat layer is included as-is, and selected server
// files are synced into the host module (see host/build.gradle.kts).

pluginManagement {
    repositories {
        gradlePluginPortal()
        mavenCentral()
        google()
    }
}

val suwayomiDir = file("vendor/suwayomi")
check(suwayomiDir.resolve("AndroidCompat").isDirectory) {
    "vendor/suwayomi is missing. Run: git submodule update --init"
}

dependencyResolutionManagement {
    versionCatalogs {
        // Reuse Suwayomi's catalog so AndroidCompat builds with exactly the versions it expects.
        create("libs") {
            from(files("vendor/suwayomi/gradle/libs.versions.toml"))
        }
    }
    repositories {
        mavenCentral()
        google()
        // Same repositories Suwayomi's root build declares for all of its projects.
        maven("https://github.com/Suwayomi/Suwayomi-Server/raw/android-jar/")
        maven("https://jitpack.io")
        maven("https://jogamp.org/deployment/maven")
        maven("https://packages.jetbrains.team/maven/p/ij/intellij-dependencies")
    }
}

enableFeaturePreview("TYPESAFE_PROJECT_ACCESSORS")

rootProject.name = "YomuExtensionHost"

// Project paths match Suwayomi's so its build scripts' `projects.androidCompat.config` accessor resolves.
include(":AndroidCompat")
project(":AndroidCompat").projectDir = suwayomiDir.resolve("AndroidCompat")
include(":AndroidCompat:Config")
project(":AndroidCompat:Config").projectDir = suwayomiDir.resolve("AndroidCompat/Config")

include(":host")
