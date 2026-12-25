package yomu.host

import eu.kanade.tachiyomi.animesource.AnimeSource
import eu.kanade.tachiyomi.animesource.AnimeSourceFactory
import eu.kanade.tachiyomi.network.NetworkHelper
import eu.kanade.tachiyomi.source.Source
import eu.kanade.tachiyomi.source.SourceFactory
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.Request
import suwayomi.tachidesk.manga.impl.util.ChildFirstURLClassLoader
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.get
import java.io.File
import java.net.URLClassLoader
import java.util.concurrent.ConcurrentHashMap

/** An installed extension, as recorded next to its JAR. */
@Serializable
data class InstalledExtension(
    val packageName: String,
    val name: String,
    val kind: ExtensionKind,
    val versionName: String,
    val versionCode: Long,
    val libVersion: Double,
    val sourceClassNames: List<String>,
    val signerSha256: String?,
    val repoBaseUrl: String?,
    val nsfw: Boolean,
    val binary: ExtensionBinary = ExtensionBinary.DEX2JAR,
)

/** Where the installed JAR came from. */
enum class ExtensionBinary { DEX2JAR, PREBUILT_JAR }

/** A source built from an installed extension. One extension can provide many (e.g. one per language). */
sealed interface LoadedSource {
    val id: Long
    val name: String
    val lang: String
    val packageName: String

    class Manga(val source: Source, override val packageName: String) : LoadedSource {
        override val id get() = source.id
        override val name get() = source.name
        override val lang get() = source.lang
    }

    class Anime(val source: AnimeSource, override val packageName: String) : LoadedSource {
        override val id get() = source.id
        override val name get() = source.name
        override val lang get() = source.lang
    }
}

open class ExtensionInstallException(message: String) : Exception(message)

/** The repo doesn't publish a signing key and the extension's signer hasn't been trusted yet. */
class UntrustedSignerException(message: String) : ExtensionInstallException(message)

/**
 * Installs extensions from a repo (download, check signer, convert APK to JAR) and loads them,
 * each in its own class loader.
 */
object ExtensionRegistry {
    // Extension-lib versions this host implements and was tested with. Others install too: older ones
    // use calls the host keeps, and a newer one usually only adds calls. One that needs something the
    // host lacks fails when that call is made, with a message that says so (see HostApi.linkageMessage).
    val MANGA_LIB_VERSIONS = 1.3..1.7
    val ANIME_LIB_VERSIONS = 12.0..17.0

    /** Whether [lib] is outside what this host was tested with, for [kind]. */
    fun untested(kind: ExtensionKind, lib: Double): Boolean =
        lib !in (if (kind == ExtensionKind.ANIME) ANIME_LIB_VERSIONS else MANGA_LIB_VERSIONS)

    private lateinit var root: File
    private val json by lazy { Injekt.get<Json>() }
    private val network by lazy { Injekt.get<NetworkHelper>() }

    private val classLoaders = ConcurrentHashMap<String, URLClassLoader>()
    private val loaded = ConcurrentHashMap<String, List<LoadedSource>>()
    /** Installed extensions as last read: every call on a source asks for them, and reading
     *  each package's JSON from disk again for every page or chapter is wasted work. */
    @Volatile
    private var installedCache: List<InstalledExtension>? = null
    /** Sources by their id, once looked up: a call on a source no longer scans them all. */
    private val sourceById = ConcurrentHashMap<Long, LoadedSource>()

    fun init(root: File) {
        this.root = root.also { it.mkdirs() }
    }

    fun clearLoadedSources() {
        loaded.clear()
        sourceById.clear()
    }

    private fun jarFile(pkg: String) = File(root, "$pkg.jar")
    private fun infoFile(pkg: String) = File(root, "$pkg.json")

    // Signers the user trusted for extensions from repos without a signing key, one "package signer"
    // per line. An update signed the same way installs without asking again, as in Mihon.
    private val trustedFile get() = File(root, "trusted-signers.txt")

    @Synchronized
    private fun trustedSigner(pkg: String): String? =
        trustedFile.takeIf { it.exists() }?.readLines()
            ?.map { it.trim().split(' ') }
            ?.lastOrNull { it.size == 2 && it[0] == pkg }
            ?.get(1)

    @Synchronized
    private fun trust(pkg: String, signer: String) {
        val kept = trustedFile.takeIf { it.exists() }?.readLines().orEmpty().filter { !it.startsWith("$pkg ") }
        trustedFile.writeText((kept + "$pkg $signer").joinToString("\n", postfix = "\n"))
    }

    fun installed(): List<InstalledExtension> {
        installedCache?.let { return it }
        return root.listFiles { f -> f.extension == "json" }.orEmpty()
            .mapNotNull { runCatching { json.decodeFromString<InstalledExtension>(it.readText()) }.getOrNull() }
            .sortedBy { it.name }
            .also { installedCache = it }
    }

    fun installedOrNull(pkg: String): InstalledExtension? =
        infoFile(pkg).takeIf { it.exists() }?.let { json.decodeFromString<InstalledExtension>(it.readText()) }

    /**
     * Downloads [ext]'s APK, checks it is signed with the repo's key, converts it and records it.
     * A repo that doesn't publish a signing key needs [trustUnknownSigner].
     */
    fun install(
        repo: Repo,
        ext: RepoExtension,
        trustUnknownSigner: Boolean = false,
        forceDex2jar: Boolean = false,
    ): InstalledExtension {
        val apk = File(root, "${ext.packageName}.apk")
        download(ext.apkUrl, apk)
        try {
            val info = ApkConverter.readInfo(apk)
            val kind = info.kind ?: throw ExtensionInstallException("${apk.name} isn't a Tachiyomi or Aniyomi extension.")

            if (info.packageName != ext.packageName) {
                throw ExtensionInstallException("Repo lists ${ext.packageName} but the APK is ${info.packageName}.")
            }
            when {
                repo.signingKey != null && info.signerSha256 != repo.signingKey ->
                    throw ExtensionInstallException(
                        "${ext.name} is signed by ${info.signerSha256 ?: "nobody"}, not the repo's key ${repo.signingKey}.",
                    )
                repo.signingKey == null && trustUnknownSigner ->
                    info.signerSha256?.let { trust(ext.packageName, it) }
                repo.signingKey == null && (info.signerSha256 == null || trustedSigner(ext.packageName) != info.signerSha256) ->
                    throw UntrustedSignerException(
                        "${repo.name} doesn't say who signs its extensions, so ${ext.name} can't be checked. " +
                            "Its signer is ${info.signerSha256 ?: "unknown"}. Install it only if you trust this repository.",
                    )
            }
            if (info.sourceClassNames.isEmpty()) throw ExtensionInstallException("${ext.name} declares no source class.")

            uninstall(ext.packageName)
            val binary = if (ext.jarUrl != null && !forceDex2jar) {
                installPrebuiltJar(ext, info)
                ExtensionBinary.PREBUILT_JAR
            } else {
                ApkConverter.convert(apk, jarFile(ext.packageName))
                ExtensionBinary.DEX2JAR
            }

            val installed = InstalledExtension(
                packageName = info.packageName,
                name = ext.name,
                kind = kind,
                versionName = info.versionName,
                versionCode = info.versionCode,
                libVersion = info.libVersion,
                sourceClassNames = info.sourceClassNames,
                signerSha256 = info.signerSha256,
                repoBaseUrl = repo.baseUrl,
                nsfw = ext.nsfw,
                binary = binary,
            )
            infoFile(ext.packageName).writeText(json.encodeToString(installed))
            installedCache = null
            return installed
        } finally {
            apk.delete()
        }
    }

    /**
     * Uses the repo's prebuilt JAR instead of converting the APK. Some repos minify
     * their APKs in ways dex2jar can't always translate into verifiable Java bytecode, and publish a
     * JAR built from the same source for hosts like this one.
     *
     * The JAR isn't signed, so it is accepted only alongside an APK whose signature was already
     * checked, and only if both describe the same package and version.
     */
    private fun installPrebuiltJar(ext: RepoExtension, verifiedApk: ApkInfo) {
        val jar = jarFile(ext.packageName)
        download(ext.jarUrl!!, jar)
        val jarInfo = runCatching { ApkConverter.readJarInfo(jar) }.getOrElse {
            jar.delete()
            throw ExtensionInstallException("${ext.name}: can't read the prebuilt JAR (${it.message}).")
        }
        if (jarInfo.packageName != verifiedApk.packageName || jarInfo.versionCode != verifiedApk.versionCode ||
            jarInfo.sourceClassNames != verifiedApk.sourceClassNames
        ) {
            jar.delete()
            throw ExtensionInstallException(
                "${ext.name}: the prebuilt JAR (${jarInfo.packageName} ${jarInfo.versionCode}) doesn't match " +
                    "the signed APK (${verifiedApk.packageName} ${verifiedApk.versionCode}).",
            )
        }
    }

    /** Rebuilds an extension's sources on next use, after a setting changed (the class loader is kept). */
    fun reload(pkg: String) {
        loaded.remove(pkg)
        sourceById.clear()
    }

    fun uninstall(pkg: String) {
        loaded.remove(pkg)
        sourceById.clear()
        classLoaders.remove(pkg)?.close()
        jarFile(pkg).delete()
        infoFile(pkg).delete()
        installedCache = null
    }

    /** Builds (once) and returns the sources an installed extension provides. */
    fun sources(pkg: String): List<LoadedSource> =
        loaded.computeIfAbsent(pkg) {
            val info = installedOrNull(pkg) ?: throw ExtensionInstallException("$pkg isn't installed.")
            val loader = classLoaders.computeIfAbsent(pkg) { ChildFirstURLClassLoader(arrayOf(jarFile(pkg).toURI().toURL())) }

            info.sourceClassNames.flatMap { className ->
                val instance = Class.forName(className, false, loader).getDeclaredConstructor().newInstance()
                when (instance) {
                    is Source -> listOf(LoadedSource.Manga(instance, pkg))
                    is SourceFactory -> instance.createSources().map { LoadedSource.Manga(it, pkg) }
                    is AnimeSource -> listOf(LoadedSource.Anime(instance, pkg))
                    is AnimeSourceFactory -> instance.createSources().map { LoadedSource.Anime(it, pkg) }
                    else -> throw ExtensionInstallException("$className isn't a source or source factory.")
                }
            }
        }

    fun allSources(): List<LoadedSource> = installed().flatMap { runCatching { sources(it.packageName) }.getOrDefault(emptyList()) }

    fun source(id: Long): LoadedSource =
        sourceById[id] ?: allSources().firstOrNull { it.id == id }?.also { sourceById[id] = it }
            ?: throw ExtensionInstallException("No installed source with id $id.")

    private fun download(url: String, to: File) {
        val response = network.client.newCall(Request.Builder().url(url).build()).execute()
        response.use {
            if (!it.isSuccessful) throw ExtensionInstallException("Download failed (HTTP ${it.code}): $url")
            val length = it.body.contentLength()
            // Some repositories (Codeberg) keep packages in Git LFS: the raw address returns a
            // small pointer text instead of the file, and the media address serves the file.
            if (length in 1L..4096L) {
                val bytes = it.body.bytes()
                val text = bytes.toString(Charsets.UTF_8)
                if (text.startsWith("version https://git-lfs.github.com/spec/v1")) {
                    val media = url.replace("/raw/branch/", "/media/branch/")
                    if (media != url) {
                        download(media, to)
                        return
                    }
                }
                to.writeBytes(bytes)
                return
            }
            to.outputStream().use { out -> it.body.byteStream().copyTo(out) }
        }
    }
}
