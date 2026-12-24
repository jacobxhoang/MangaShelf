# The Nobu runtime

Scrapping the hand-written Dalvik interpreter in favour of what Nobuyomi does: run the
extension's own Kotlin bytecode on a real JVM, embedded in the app.

## What Nobu does

Nobuyomi (https://github.com/Shojoian/Nobu, MPL-2.0) runs Mihon/Aniyomi extensions on device:

- **JVM**: OpenJDK's iOS port — the Zero interpreter, since iOS forbids generated code — built
  as static libraries (`libjvm.a`, the JDK's natives, `libffi.a`) and linked into the app with
  `-force_load` and `-Wl,-export_dynamic`.
- **Extension host** (`ExtensionHost/`, a Kotlin/JVM Gradle project): loads each extension APK
  (signer check → dex2jar → JAR), gives it its own class loader with Suwayomi-Server's
  AndroidCompat stand-ins, and answers everything through one call:
  `HostApi.call(method, paramsJson) -> resultJson`.
- **App side**: everything the host asks the device for — HTTP, cookies, web views (WKWebView),
  Cloudflare bot checks, TLS, images, preferences — is answered in Swift. The two sides meet at
  one JNI door: `NobuJVM.c` (create the VM, call the host) and `NobuHostServices.c`
  (register Android natives).
- **JavaScript/TypeScript extensions**: JavaScriptCore, with the same host methods
  (`ModuleRuntime/`).
- **Build** (`.github/workflows/ios.yml`): the JVM is built on a macOS runner (hours, cached),
  the host JARs on Ubuntu with JDK 21 (Gradle), then the app links the static libraries and
  ships `Runtime/java-home.aar` (an Apple Archive of ~12,000 files, unpacked on first launch)
  plus `Runtime/app/*.jar`.

## What Yomu does now

- **The host is wired**: `Sources/NobuRuntimeSource.swift` turns the host's answers (`Dto.kt`)
  into the app's sources, and every call goes through `ExtensionRuntime.shared.call`. A source
  lists, searches, gets chapters and pages (`pages` come back as `.hosted`, downloaded through
  the extension's own client when the reader shows them: `ImageStore` and `DownloadStore`).
  Anime extensions also list seasons and episodes, resolve hosters and video streams, and play
  them in `AnimePlayerView`; their repositories from the EverythingMoe guide are offered by
  name in Extensions. Repositories install and remove extensions through the host (`RepositoryView`,
  `ExtensionsView`), which checks the repository's signature (the key comes from repo.json when
  the index leaves it out) and converts the package itself.
  The app keeps the host's last installed/sources lists in `host-cache.json` so they show
  while the VM starts, loads the installed extensions' sources side by side, and passes each
  install's APK/JAR addresses and signing key along: the host job applies
  `.github/ios/host-direct-install.patch` so the host skips reading the repository index again
  for an install.
  Pages' Cloudflare checks pass through `CloudflareSolver`/`CloudflarePrompt` (cookies and the
  web view's user agent go to the host). Requests carry their package and the app keeps cached
  source lists for unchanged packages, so the host class-loads an extension only when one of
  its sources is first used. `PERFORMANCE.md` lists the JVM flags and host-side speed rules.
- The app still keeps its own package store and Dalvik interpreter (`Support/`,
  `RuntimeSource.swift`): builds without the runtime use it, and it runs any imported APK the
  host doesn't have.
- Builds without the runtime (`isBundled == false` — the simulator build) behave as before.

## The plan

1. **Build pipeline** — done: `.github/workflows/nobu-runtime.yml` builds the JVM (`jvm`) and
   the host JARs (`host`) with Nobuyomi's recipe, pinned to a reviewed commit (source:
   `.github/ios/`, `ExtensionHost/` from Nobu, MPL-2.0, notice kept).
2. **Port the runtime** — done: copied from Nobu into `Yomu/ExtensionRuntime/` (with a
   small logging shim in place of Nobu's app logger): `ExtensionRuntime.swift`, `NobuJVM.c/.h`,
   `NobuHostServices.c/.h`, `NobuImageServices.c`, `JNI/jni.h`, `HostWebViews.swift`,
   `HostTls.swift`, `CloudflareSolver.swift`, `CloudflarePrompt.swift`, `HostPageScripts.swift`,
   `ExtensionFailure.swift`, `JavaHome.swift`, `ModuleRuntime.swift/.js.txt`, and the app-side
   shims in `NobuAppShims.swift`.
3. **Wire the app** — done: `NobuRuntimeSource` (MangaSource) calls the host through
   `ExtensionRuntime.shared.call(method, params)`; the app lists the host's sources, installs
   from repositories through it, and loads pages through the extension.
4. **Link the runtime** — the workflow's `ipa` job does it: downloads `jvm-ios-device` and
   `host-jars`, packs `lib/` into `Runtime/java-home.aar`, writes the xcconfig that links
   `static/*.a` (`-force_load`, `-export_dynamic`, `STRIP_STYLE=non-global`,
   `DEAD_CODE_STRIPPING=NO`), runs `.github/ios/build-ipa.sh` and uploads
   `Yomu-unsigned.ipa`. Push this repo to GitHub, run the **Nobu runtime** workflow by
   hand (workflow_dispatch), then install the IPA from the run's artifacts (TrollStore or
   your own signing). The simulator build (Run) stays without the runtime.
5. **Scrap** — remove the Dalvik interpreter and stand-ins (`Support/`), the interpreter
   runtime source, and the mock views around them, once the JVM path runs the survey's 12
   extensions like Nobu would.
6. **JavaScript/TypeScript extensions** (later) — Nobu's `ModuleRuntime/` in JavaScriptCore.

## Tests

`.github/workflows/nobu-runtime.yml` also runs the app's unit tests on every push to `main`
(job `tests`, on a simulator the runner already has; the app deploys to iOS 26, so it takes
the newest iOS runtime). The tests pin the rules the parity work rests on: merging a details
answer without losing what is known, which chapters count as new, an older settings or library
file still loading, a filter list read from a source, and a backup written and read back.

