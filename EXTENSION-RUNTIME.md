# The extension runtime

Run the extension's own Kotlin bytecode on a real JVM, embedded in the app.

## What the runtime is

- **JVM**: OpenJDK's iOS port — the Zero interpreter, since iOS forbids generated code — built
  as static libraries (`libjvm.a`, the JDK's natives, `libffi.a`) and linked into the app with
  `-force_load` and `-Wl,-export_dynamic`.
- **Extension host** (`ExtensionHost/`, a Kotlin/JVM Gradle project in this repository): loads
  each extension APK (signer check → dex2jar → JAR), gives it its own class loader with
  Suwayomi-Server's AndroidCompat stand-ins, and answers everything through one call:
  `HostApi.call(method, paramsJson) -> resultJson`.
- **App side**: everything the host asks the device for — HTTP, cookies, web views (WKWebView),
  Cloudflare bot checks, TLS, images, preferences — is answered in Swift. The two sides meet at
  one JNI door: `YomuJVM.c` (create the VM, call the host) and `YomuHostServices.c`
  (register Android natives).
- **JavaScript/TypeScript extensions**: JavaScriptCore, with the same host methods
  (`ModuleRuntime/`).
- **Build** (`.github/workflows/extension-runtime.yml`): the JVM is built on a macOS runner
  (hours, cached), the host JARs on Ubuntu with JDK 21 (Gradle), then the app links the static
  libraries and ships `Runtime/java-home.aar` (an Apple Archive of ~12,000 files, unpacked on
  first launch) plus `Runtime/app/*.jar`.

## What Tachidoku does now

- **The host is wired**: `Sources/YomuRuntimeSource.swift` turns the host's answers (`Dto.kt`)
  into the app's sources, and every call goes through `ExtensionRuntime.shared.call`. A source
  lists, searches, gets chapters and pages (`pages` come back as `.hosted`, downloaded through
  the extension's own client when the reader shows them: `ImageStore` and `DownloadStore`).
  Anime extensions also list seasons and episodes, resolve hosters and video streams, and play
  them in `AnimePlayerView`; their repositories from the EverythingMoe guide are offered by
  name in Extensions. Details and chapter/episode/season lists arrive in one combined host
  call (`HostApi.titleUpdate`), hosters resolve lazily on selection, and streams an extension
  serves through its own local proxy (`createHttpServer` with `http://localhost:1`
  placeholders) are pointed at that server's port before playback. Extensions built against
  Aniyomi extension-lib 17 and Keiyoushi's bundled `AniSource` helpers (combined updates,
  memos, `tachiyomi.core.common` utilities, `logcat`, request helpers) are served by the host's
  API stand-ins. Manga extensions built against tachiyomix 1.7 (Keiyoushi's `KeiSource` and its
  bundled `keiyoushi.*` classes) get the newer `SManga`/`SChapter` members, callback-based
  `SMangaUpdate` updates invoked by the app, related-manga hooks, and the host's pure-Java
  `OkioZstd` stand-in for their compressed filter cache. Repositories install and remove
  extensions through the host (`RepositoryView`,
  `ExtensionsView`), which checks the repository's signature (the key comes from repo.json when
  the index leaves it out) and converts the package itself.
  The app keeps the host's last installed/sources lists in `host-cache.json` so they show
  while the VM starts, loads the installed extensions' sources side by side, and passes each
  install's APK/JAR addresses and signing key along, so the host skips reading the repository
  index again for an install (`host-direct-install` in `HostApi.dispatch`).
  Pages' Cloudflare checks pass through `CloudflareSolver`/`CloudflarePrompt` (cookies and the
  web view's user agent go to the host). Requests carry their package and the app keeps cached
  source lists for unchanged packages, so the host class-loads an extension only when one of
  its sources is first used. `PERFORMANCE.md` lists the JVM flags and host-side speed rules.
- The app still keeps its own package store and Dalvik interpreter (`Support/`,
  `RuntimeSource.swift`): builds without the runtime use it, and it runs any imported APK the
  host doesn't have.
- Builds without the runtime (`isBundled == false` — the simulator build) behave as before.

## The build pipeline

1. **Build pipeline** — `.github/workflows/extension-runtime.yml` builds the JVM (`jvm`) and
   the host JARs (`host`) from this repository's `ExtensionHost/`, using Suwayomi-Server for
   the Android compatibility layer.
2. **The runtime files** — `Tachidoku/ExtensionRuntime/` holds `ExtensionRuntime.swift`,
   `YomuJVM.c/.h`, `YomuHostServices.c/.h`, `YomuImageServices.c`, `JNI/jni.h`,
   `HostWebViews.swift`, `HostTls.swift`, `CloudflareSolver.swift`, `CloudflarePrompt.swift`,
   `HostPageScripts.swift`, `ExtensionFailure.swift`, `JavaHome.swift`,
   `ModuleRuntime.swift/.js.txt`, and the app-side shims in `YomuAppShims.swift`.
3. **Wire the app** — `YomuRuntimeSource` (MangaSource) calls the host through
   `ExtensionRuntime.shared.call(method, params)`; the app lists the host's sources, installs
   from repositories through it, and loads pages through the extension.
4. **Link the runtime** — the workflow's `ipa` job downloads `jvm-ios-device` and
   `host-jars`, packs `lib/` into `Runtime/java-home.aar`, writes the xcconfig that links
   `static/*.a` (`-force_load`, `-export_dynamic`, `STRIP_STYLE=non-global`,
   `DEAD_CODE_STRIPPING=NO`), runs `.github/ios/build-ipa.sh` and uploads
   `Tachidoku-unsigned.ipa`. Push this repo to GitHub, run the **Extension runtime** workflow by
   hand (workflow_dispatch), then install the IPA from the run's artifacts (TrollStore or
   your own signing). The simulator build (Run) stays without the runtime.
5. **JavaScript/TypeScript extensions** (later) — the module runtime in JavaScriptCore.

## Tests

`.github/workflows/extension-runtime.yml` also runs the app's unit tests on every push to `main`
(job `tests`, on a simulator the runner already has; the app deploys to iOS 26, so it takes
the newest iOS runtime). The tests pin the rules the parity work rests on: merging a details
answer without losing what is known, which chapters count as new, an older settings or library
file still loading, a filter list read from a source, and a backup written and read back.

The host job runs a smoke test (`Sweep` in `yomu.host`) over a sample of real Keiyoushi manga and
Aniyomi anime extensions from their published repositories: install, warm-up, sources, filters,
latest and popular lists, the combined title update, pages or stream lists, and the first page
image or playable video, all through the same JSON calls the app makes. It talks to live sites, so
it never fails the build; each extension's result is a notice annotation and each failure a
warning that names the stage and error, on the run's check page. Beside it, a wider sweep over
each repository's English extensions reports its pass counts and grouped failure causes in one
notice, so compatibility gaps across many more sources show up without failing the build.

The `full-sweep` job runs every extension listed by all the repositories the app offers — Keiyoushi,
Cursed Yūzōnō, Yūzōnō anime, salmanbappi, Secozzi, hollow FR and Claudemirovsky — across every
language, through the same stages. Start it by ticking the sweep box when dispatching the workflow,
or by pushing a commit whose message contains `[sweep]`. It uses `shard=i/n` so the work spreads
over several jobs; each shard reports its pass count and grouped failures as annotations, writes a
summary table, and uploads its JSONL results and log as an artifact.
