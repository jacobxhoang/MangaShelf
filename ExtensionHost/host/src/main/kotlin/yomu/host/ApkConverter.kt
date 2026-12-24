package yomu.host

import com.android.apksig.ApkVerifier
import com.googlecode.d2j.dex.Dex2jar
import com.googlecode.d2j.reader.MultiDexFileReader
import com.googlecode.dex2jar.tools.BaksmaliBaseDexExceptionHandler
import net.dongliu.apk.parser.ApkFile
import org.w3c.dom.Element
import org.w3c.dom.Node
import suwayomi.tachidesk.manga.impl.util.AndroidManifestParser
import suwayomi.tachidesk.manga.impl.util.BytecodeEditor
import java.io.File
import java.security.MessageDigest
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream
import javax.xml.parsers.DocumentBuilderFactory

/** What the host needs from an extension APK's manifest. */
data class ApkInfo(
    val packageName: String,
    val versionName: String,
    val versionCode: Long,
    val features: List<String>,
    val metaData: Map<String, String>,
    /** SHA-256 of the signing certificate, lowercase hex. Compared with the repo's signing key. */
    val signerSha256: String?,
) {
    val kind: ExtensionKind?
        get() = when {
            "tachiyomi.animeextension" in features -> ExtensionKind.ANIME
            "tachiyomi.extension" in features -> ExtensionKind.MANGA
            else -> null
        }

    /** The `tachiyomi[.anime]extension.class` value: one or more class names separated by `;`. */
    val sourceClassNames: List<String>
        get() {
            val raw = when (kind) {
                ExtensionKind.ANIME -> metaData["tachiyomi.animeextension.class"]
                ExtensionKind.MANGA -> metaData["tachiyomi.extension.class"]
                null -> null
            } ?: return emptyList()
            return raw.split(';').map { it.trim() }.filter { it.isNotEmpty() }.map {
                if (it.startsWith('.')) packageName + it else it
            }
        }

    /** Extension-lib version: "1.4" for manga, "14" for anime (the part of versionName before the last dot). */
    val libVersion: Double
        get() = versionName.substringBeforeLast('.').toDoubleOrNull() ?: 0.0
}

enum class ExtensionKind { MANGA, ANIME }

/**
 * Turns an Android extension APK into a JVM JAR. This is the step that lets Dalvik bytecode run on
 * a normal JVM (and later the iOS one): dex2jar rewrites it to Java bytecode, BytecodeEditor patches
 * the few Android-only calls, and the APK's assets/ are copied in so `getResourceAsStream` works.
 *
 * Adapted from Suwayomi-Server's PackageTools and Extension (MPL-2.0).
 */
object ApkConverter {
    private const val MANIFEST_FEATURE_TAG = "uses-feature"

    fun readInfo(apk: File): ApkInfo =
        ApkFile(apk).use { parsed ->
            val meta = parsed.apkMeta
            val doc = parsed.manifestXml.byteInputStream().use {
                DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(it)
            }

            val features = doc.getElementsByTagName(MANIFEST_FEATURE_TAG).elements()
                .mapNotNull { it.getAttribute("android:name").ifEmpty { null } }

            val appTag = doc.getElementsByTagName("application").item(0) as? Element
            val metaData = appTag?.childNodes?.elements()
                ?.filter { it.tagName == "meta-data" }
                ?.associate { it.getAttribute("android:name") to it.getAttribute("android:value") }
                .orEmpty()

            ApkInfo(
                packageName = meta.packageName,
                versionName = meta.versionName,
                versionCode = meta.versionCode,
                features = features,
                metaData = metaData,
                signerSha256 = verifiedSignerSha256(apk),
            )
        }

    /**
     * Reads the AndroidManifest.xml a prebuilt extension JAR carries.
     * A JAR has no Android signature, so [ApkInfo.signerSha256] is null; the installer checks the
     * matching APK's signature instead.
     */
    fun readJarInfo(jar: File): ApkInfo {
        val manifest = ZipFile(jar).use { zip ->
            val entry = zip.getEntry("AndroidManifest.xml") ?: error("${jar.name} has no AndroidManifest.xml")
            zip.getInputStream(entry).use { AndroidManifestParser.parse(it) }
        }
        return ApkInfo(
            packageName = manifest.packageName,
            versionName = manifest.versionName ?: error("${jar.name}: manifest has no versionName"),
            versionCode = manifest.versionCode?.toLong() ?: 0,
            features = manifest.usesFeatures.mapNotNull { it.name },
            metaData = manifest.application?.metaData.orEmpty().associate { it.name to it.value.orEmpty() },
            signerSha256 = null,
        )
    }

    /**
     * Verifies the APK's signature (v1, v2 and v3 schemes, via Google's apksig) and returns the
     * SHA-256 of its signing certificate, or null if the APK is unsigned or the signature is invalid.
     * This is the same fingerprint Android and Mihon compare against a repo's signing key.
     */
    private fun verifiedSignerSha256(apk: File): String? {
        val result = ApkVerifier.Builder(apk).build().verify()
        if (!result.isVerified) return null
        return result.signerCertificates.firstOrNull()?.encoded?.let(::sha256Hex)
    }

    /** Converts [apk] to [jar], then copies the APK's assets into it. */
    fun convert(apk: File, jar: File) {
        val raw = File(jar.parentFile, jar.nameWithoutExtension + ".dex2jar.jar")
        raw.delete()

        val handler = BaksmaliBaseDexExceptionHandler()
        Dex2jar
            .from(MultiDexFileReader.open(apk.readBytes()))
            .withExceptionHandler(handler)
            .reUseReg(false)
            .topoLogicalSort()
            .skipDebug(true)
            .optimizeSynchronized(false)
            .printIR(false)
            .noCode(false)
            .skipExceptions(false)
            .dontSanitizeNames(true)
            .computeFrames(true)
            .to(raw.toPath())

        if (handler.hasException()) {
            val report = File(jar.parentFile, jar.nameWithoutExtension + ".dex2jar-error.txt")
            handler.dump(report.toPath(), emptyArray())
            raw.delete()
            error("dex2jar failed for ${apk.name}; details in ${report.path}")
        }

        BytecodeEditor.fixAndroidClasses(raw.toPath())
        mergeAssets(apk, raw, jar)
        raw.delete()
    }

    private fun mergeAssets(apk: File, classesJar: File, out: File) {
        ZipOutputStream(out.outputStream().buffered()).use { zip ->
            val written = HashSet<String>()
            ZipFile(classesJar).use { classes ->
                val entries = classes.entries().toList()
                    .filter { !it.isDirectory && !it.name.startsWith("META-INF/") }
                val classBytes = entries.filter { it.name.endsWith(".class") }
                    .associate { it.name.removeSuffix(".class") to classes.getInputStream(it).use { s -> s.readBytes() } }
                val fixer = FrameFixer(classBytes, ApkConverter::class.java.classLoader)
                for (entry in entries) {
                    if (!written.add(entry.name)) continue
                    zip.putNextEntry(ZipEntry(entry.name))
                    val own = classBytes[entry.name.removeSuffix(".class")]
                    if (own != null) {
                        zip.write(fixer.fix(own))
                    } else {
                        classes.getInputStream(entry).use { it.copyTo(zip) }
                    }
                    zip.closeEntry()
                }
            }
            ZipFile(apk).use { apkZip ->
                for (entry in apkZip.entries()) {
                    // Kept under assets/, as Suwayomi does; extensions load them by that path.
                    if (entry.isDirectory || !entry.name.startsWith("assets/") || !written.add(entry.name)) continue
                    zip.putNextEntry(ZipEntry(entry.name))
                    apkZip.getInputStream(entry).use { it.copyTo(zip) }
                    zip.closeEntry()
                }
            }
        }
    }

    private fun org.w3c.dom.NodeList.elements(): List<Element> =
        (0 until length).map { item(it) }.filter { it.nodeType == Node.ELEMENT_NODE }.map { it as Element }

    private fun sha256Hex(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
}
