import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile

plugins {
    alias(libs.plugins.kotlin.jvm) apply false
    alias(libs.plugins.kotlin.serialization) apply false
    // AndroidCompat's build script applies ktlint; declare it so it resolves. We don't run its
    // format-on-compile hook (Suwayomi's root build adds that), so vendor sources stay untouched.
    alias(libs.plugins.ktlint) apply false
}

// Bytecode target. Java 21 keeps both iOS runtime candidates open: OpenJ9 (Java 21) and the
// OpenJDK mobile port (JDK 27) can both run Java 21 class files.
val hostJvmTarget = libs.versions.jvmTarget.get()

subprojects {
    plugins.withType<JavaPlugin> {
        extensions.configure<JavaPluginExtension> {
            val javaVersion = JavaVersion.toVersion(hostJvmTarget)
            sourceCompatibility = javaVersion
            targetCompatibility = javaVersion
        }
    }

    tasks.withType<KotlinJvmCompile>().configureEach {
        compilerOptions {
            jvmTarget = JvmTarget.fromTarget(hostJvmTarget)
        }
    }
}
