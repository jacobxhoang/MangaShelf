# Loading, and keeping it fast

Where time goes when the app loads something, what is already done about it, and the rules a
change should keep. Measured work lives in the code named below; this page is the map, not the
source of truth.

## App launch

The first frame draws at once from the defaults: nothing is read on the launch thread.

- **State and lists** (`AppStore.loadPersistedState`, `ExtensionStore.loadIfNeeded`,
  `DownloadStore.loadIfNeeded`, `ReadingTime.loadIfNeeded`, `ExtensionRepositories.loadSaved`):
  `state.json`, the imported packages, the downloads, the reading time, the saved repositories
  and the automatic backups are each read and decoded on a thread of their own, side by side,
  and put in place when they arrive. The shelf holds its cover placeholders until the state
  arrives; its sort runs off the main thread as well. The state and host cache are mapped rather
  than copied into memory first, and a scheduled backup is encoded off the main thread too.
- **Built-in extension catalogue** (`ExtensionRepositories`): `index.pb` (1,743 entries) is parsed
  in a detached task when the store is made; `loadBuiltIn()` puts it in place when the Extensions
  or a repository screen opens. A screen that lists it waits for that parse rather than
  fetching the index again.
- **Script sources** (`AppStore.reloadScriptedSources`): the JavaScript context is built on the
  background task that reads the installed sources, not on the launch thread.
- **The extension host** (`ExtensionRuntime`): unpacking `java-home.aar` (first launch of a build),
  creating the VM and reading its sources all run on the runtime's own threads. The VM is
  started straight away when the app opens, beside the first screen and the reading of the
  state, so the host answers as soon as it can. What the host last installed and offered is
  read from `host-cache.json` alongside the state, so the extensions and their sources are in
  place while the VM boots.
- **Optimized Run builds** (`Tachidoku.xcodeproj`): Debug compiles Swift with `-O` and C with `-O2`,
  so the app the Run button builds runs its interpreter, decoders and views at full speed.
- **State saves** (`AppStore.save`): written on a background queue, one write at a time, with
  the newest state winning and writes at most a few times a second while something changes
  quickly, so page turns and a scrolling webtoon never wait on the disk; `flush()` wakes the
  queue at once when the app is about to be suspended. The reading time, download list and
  chapter cache write off the main thread as well, and the chapter cache skips rewriting an
  entry that came back unchanged.

## The reader

Each page is one image, and for extension sources one call through the host:

- **One load per page** (`ImageStore.image(for:download:)`): the visible spread, the prefetch
  and the double-page width scan all ask for the same page; the first starts the download and
  the others wait on it. Prefetch drops pages already in memory instead of starting tasks for
  them.
- **Eight at a time** (`ExtensionRuntime.workerCount`): the host runs eight calls at once, and
  the app matches it — prefetch (`ImageStore.prefetch`), the width scan, chapter downloads
  (`DownloadStore.parallelDownloads`) and global search/update checks all run eight in parallel.
  A spread loads its two pages together, and two chapters download side by side. Two threads of
  their own (`ExtensionRuntime.priorityWorkerCount`) take the calls a person is waiting on —
  opening a title, its details, a chapter's pages — so cover downloads and background updates
  never queue ahead of them.
- **Decoded to size, straight from the file** (`ImageStore.prepared`): ImageIO makes the
  thumbnail directly at the display width (2000 px for pages, 512 px for covers) instead of
  decoding the full scan or holding it in a `Data` first, and runs away from the main thread.
  Covers and pages download on a session with eight connections per host, and the memory cache
  keeps up to 400 pictures within its 384 MB budget.
- **Kept on disk** (`RemoteImages`): extension pages are stored in the cache, so turning back
  to a page costs no network. The folder is trimmed to 512 MB, oldest first.
- **Ahead of the reader** (`ReaderView.preloadUpcoming`, `ReaderView.ensureAspects`): six pages
  ahead in webtoon mode and three spreads ahead in paged mode are loadable at any time — asked
  for as the pages on screen move (`.onAppear`, `onScrollTargetVisibilityChange`), not only when
  the scroll settles. In double-page mode the page widths are worked out for the window just
  ahead (eight pages), not the whole chapter at once, so opening a chapter no longer starts
  every one of its pages downloading up front; the chapter list loads alongside the pages
  instead of before them.
- **Page lists in hand** (`AppStore.cachedPages`, `ReaderView.load`): the pages a chapter
  answered with are kept for the session (24 chapters), so coming back to a chapter or moving
  into the next one shows its pages immediately instead of asking the extension again. In
  webtoon mode prefetch and the next-chapter request use the page index directly instead of
  building the paged spreads list on every scroll step.
- **Backups off the main thread** (`AppStore.exportBackupData`, `restoreFromBackupData`): a
  backup is encoded when exported and decoded when restored on a thread of its own, so a large
  library does not pause the Backup screen.
- **No list twice** (`ReaderView.loadChapters`, `setChapters`): a chapter list the title page just read is
  reused by the reader for the next-chapter offer, so opening a chapter does not ask the
  extension for the same list again while its pages are loading. A title's chapter list is
  sorted into reading order once when it arrives instead of on every next-chapter check.
  Recording the same title's list again skips encoding and writing an unchanged cache file
  (`ChapterCache.update`).
- **Title pages in one call** (`MangaDetailView.loadTitle`, `HostApi.titleUpdate`): the details
  and chapter/episode/season list are fetched through the extension's combined update
  (`getMangaUpdate`, `getAnimeEpisodeUpdate`/`getAnimeSeasonUpdate`), so a source that reads
  both from one page makes one request; if the combined call fails, the two halves are asked
  separately so one error does not hide the other. Newer updates hand back suspend callbacks; the
  host runs the details and chapter callbacks side by side and holds a title's update calls one at
  a time, so a source that refuses concurrent updates (Keiyoushi's `KeiSource`) never collides
  with itself. In the interpreter (`RuntimeSource.titleUpdate`), the details and chapter list
  are asked separately on two machines at once, so opening a title waits for the slower half
  instead of both one after another, and the combined call remains the fallback whenever either
  half is missing or fails. The title screen reads its earliest chapter and its chapter-menu
  counts from the sorted list instead of scanning every chapter again on each redraw.

## Lists and search

- **Extension installs** (`ExtensionStore.install`): a picked or downloaded package is read,
  parsed and written, with its icon, on a thread of its own; several packages picked together
  are installed side by side, the list they were added from stays live, and its spinner keeps
  turning while a large extension is installed.
- **Extension icons** (`ImageStore.extensionIcon`, `ExtensionStore.iconImageAsync`): a
  repository's icon is decoded once and kept in memory like a cover, and an installed package's
  icon is read and decoded on a thread of its own while its size is read once, instead of
  reading PNGs on the main thread as the list scrolls.
- **Extension catalogues** (`ExtensionRepositories.refreshIfStale`, `refreshAllIfStale`): opening
  Extensions lists reads a repository's index again only when it is ten minutes old, and stale
  repositories refresh side by side instead of one after another. A JSON or protobuf index —
  gzipped or not — is decompressed and parsed once for its entries, name and signing key. The
  bundled catalogue is put in place first, without fetching it again on the way to adding an
  extension.
- **Sources and language tags** (`AppStore.source(id:)`, `sourceSummaries`, `ExtensionLanguage`):
  the list of installed sources, a lookup by id and the summaries Browse reads are built once
  per change instead of allocating interpreter sources on every row redraw, and a repository's
  language tags split once and kept, so filtering a long catalogue does not re-split the same
  tags for every extension on every redraw.
- **Global search targets** (`GlobalSearchView.allTargets`): each source is asked for its
  sub-sources side by side and the answers are put back in source order.
- **Chapter rows** (`MangaDetailView`): lazy, filtered and sorted once per redraw. The chapters
  and details a title last came back with are kept in `ChapterCache` and shown at once on the
  next open while the source is asked again; the stored copy is read side by side with the
  network call, so the disk read never delays it. The details and chapters calls are applied as
  each arrives instead of waiting for both, and update checks fill the same cache.
- **Downloads** (`DownloadStore.state`, `pages(for:)`, `run`): downloaded and pending chapters
  are looked up by key in constant time on every chapter row, two chapters download side by
  side, a completed entry's pages are listed without checking every file on disk again, and the
  download list is written off the main thread.
- **Library** (`LibraryView`): the sort runs when the library or its order changes, not on
  every redraw; the category counts are one pass; the offline filter reads downloads once.
- **Searches** (`SourceBrowserView`, `SubSourceBrowserView`, `TagSearchView`): 320 ms after
  typing stops (an emptied field searches at once), an answer a newer search replaced is
  dropped, and a reload shows a thin bar over the list that is already there.
- **A source's filters** are asked for after its titles are on screen, not before.
- **Listings in hand** (`AppStore.cachedListing`, `SourceBrowserView`): a source's popular or
  latest list is kept for the session, so reopening a source or a sub-source shows its titles
  at once while the source is asked for a fresh list behind the thin progress bar.
- **Covers that need the extension** (`ImageStore.coverImage`, `HostApi.cover`): cover requests
  carry the source's headers (Referer, user agent) first; a site that still refuses is asked
  through the extension's own client, which marks the request as a cover (`no-store`) so
  Keiyoushi sources send their image headers, and writes straight into the app's image cache.

## Extensions

- **Strings** (`VirtualMachine.utf16`): a string's UTF-16 units are built once for its handle
  and kept, so `length()`, `charAt(I)` and `substring` read them instead of rebuilding the
  whole string for every character. A source that scans a page a character at a time is
  linear: Armageddon's list went from 40 s to 0.5 s, Asura Toons from 16 s to 0.6 s.
- **Calls** (`VirtualMachine.callableStatic`, `callableVirtual`, `callableNamed`, `CompiledMethod`):
  a static call is cached by its method reference index, a virtual call by reference and
  receiver class with the last class answered without hashing, and a call made by a stand-in by
  class, name and descriptor (no key string built). A resolved method is held by reference, so a
  cached call copies one pointer instead of a class and method with their strings and arrays.
  Each method's code units and instruction slots are one cache entry; a slot holds the decoded
  instruction's index, or a payload's size to skip, so the raw words are read once. Register
  files (a raw buffer, cleared with a memset) and argument-word buffers are reused by call
  depth, so an invoke in a loop neither allocates its registers nor its argument array. The call
  stack keeps a class's and method's places in the file, so a call retains no name string and
  the names are built only when something fails.
- **Instructions** (`Dalvik.Operation`, `VirtualMachine.execute`): a decoded instruction holds
  only integers — no name string and no argument array — so fetching one in the loop touches no
  retain count, and invoke arguments are packed into one integer. A method's return type is read
  once per call instead of building a string at every return; static fields keep their values in
  a slot array with a presence bitmap, so Kotlin's `INSTANCE` reads never hash; instance fields
  are a sorted run of pairs searched by bisection; a cast or `instance-of` checks an exact class
  first and otherwise reads a cached supertype set per class, with descriptors mapped to class
  names once per type index.
- **The interpreter's data** (`HeapInstance`, `Registers`, `DexMethodReference`): a method
  reference is a class copied by pointer, an instance's fields are a sorted array rather than a
  dictionary, and register words live in an unsafe mutable buffer, taking bounds and
  reference-count checks out of every register read.
- **Catalogues** (`ExtensionRepositories.entry(for:)`): the repositories' entries are indexed
  by package name once per change, so the Extensions list and each update check look one
  package up instead of scanning every entry of every repository for every installed row.
- **The host keeps what it knows** (`ExtensionRegistry`): the installed extension list
  and each source by its id are cached after the first read, instead of re-reading every
  package's JSON from disk and scanning all sources on every extension call and page image.
  Worker threads went from five to eight so more pages, details and update checks run side
  by side.
- **The embedded VM** (`AppStore.loadHostCache`, `AppStore.loadHost`): what the host last
  installed and offered is kept in `host-cache.json` and shown on the first screen while the
  VM starts. Each extension's sources are asked for one package at a time, side by side on
  the runtime's workers, manga and anime alike. A refresh asked during another waits for it
  and then reads the host again.
- **Installs without the index again** (`AppStore.hostInstallParams`, `HostApi.dispatch`):
  the app passes the entry's APK and prebuilt JAR addresses, its name and the repository's
  signing key with the install, so the host no longer downloads and parses the whole 1.8 MB
  repository index on the JVM for every package installed. The repository's signing key is
  read from its repository metadata, JSON or protobuf index and kept with it.
- **Warm machines** (`RuntimeSource.warmUp`, `RuntimeSource.acquire`): builds without the VM
  make each installed extension's machine and source in the background after the first screen,
  so the first time a source is opened it does not wait for them. A package is read and stated
  once per call, and a call waits for a busy machine or builds a new one outside the global
  lock, so one source's slow setup or queued calls never hold up every other source.
- **Host extensions warmed after launch** (`AppStore.warmHostExtensions`, `HostApi` `warm`): the
  host class-loads each installed package's extension, builds its sources and the first source's
  HTTP client in the background, several packages side by side, starting a little over a second
  after the first screen. Launch stays lazy (cached sources show at once), and opening a source
  for the first time no longer waits for its classes or client to load on the embedded JVM.
- **Anime lazy hosters** (`HostApi.videos`): servers whose stream list is not embedded are
  returned as lazy choices, so the first playable server is resolved as soon as it is picked
  instead of every server being resolved before playback can start.
- **Anime extension-lib 17 and Keiyoushi** (`AniSource`, `HostApi.titleUpdate`): combined
  updates, entry/episode/video/hoster memos, `AniSource`'s local stream proxy
  (`createHttpServer` + `http://localhost:1` placeholders) and the `tachiyomi.core.common` /
  `logcat` helpers extensions link against are all provided by the host, so newer anime
  extensions load, list episodes and play proxied streams without falling back.
- **Manga tachiyomix 1.7 and Keiyoushi `KeiSource`** (`SManga`, `SChapter`, `SMangaUpdate`,
  `CatalogueSource`, `OkioZstd`): the newer model members, lazy update callbacks, related-manga
  hooks and the pure-Java zstd stand-in extensions link against are in the host, so Keiyoushi's
  current manga extensions load, convert entries and read their filter cache without missing
  classes; the source's browser headers, compression and cache interceptors use the host's
  OkHttp 5.5 client, and the extra model fields extend the old `genre`/`scanlator` fields rather
  than replacing them, keeping older extensions working.

## The embedded JVM

The iOS JVM is OpenJDK's Zero interpreter: it generates no machine code (iOS forbids it), so
these paths cut work on the interpreter rather than expecting a JIT to warm it away.

- **Lazy extension classes** (`AppStore.loadHost`, `YomuRuntimeSource`, `YomuPageImage`,
  `HostApi.Params.source`): the app sends each request's package name, and on launch keeps the
  cached source list for every installed build that has not changed. The host creates a
  package's source objects only when that source is first used; only a new or updated package
  is built during a host refresh, and concurrent first calls for one package share a single
  load (`computeIfAbsent`). Sources no longer class-load all extensions at once on every
  launch. `setUserAgent` sets the flow directly (`NetworkHelper.setUserAgent`) instead of
  forcing the OkHttp client to be built at launch.
- **JVM options** (`YomuJVM.c`): Serial GC, a 128 MB initial heap, no PerfData, and remote
  bytecode verification off (extension JARs come from signed repositories through dex2jar and
  FrameFixer; host JARs are kotlinc output). Verification would otherwise run the Zero verifier
  over every class loaded from a URL class loader.
- **One JSON encoding** (`HostApi.call`/`dispatch`): every result is encoded straight from its
  DTO to a string (`out.encodeToString(value)`) instead of first building a `JsonElement` tree
  and then encoding that tree. Errors still use the same `ErrorDto` shape.
- **Images straight to their destination** (`HostApi.image`, `YomuPageImage.file`,
  `ImageStore.hostedPageImage`, `DownloadStore.write`): the app passes the cache or download
  path with the page request, so the host writes the image there once. The reader no longer
  reads the host's file just to write an identical copy into its cache; downloads skip the copy
  as well. Image file copies use 64 KiB buffers, and fallback cache names use a hex table
  instead of formatting every byte.
- **Network concurrency** (`NetworkHelper` patch): the shared OkHttp dispatcher allows 16 calls
  per host instead of five, matching the app's eight extension workers, and the BASIC HTTP
  logging interceptor is off. It formatted every request and response on the interpreter.
- **Fast host start** (`HostRuntime.start`/`awaitReady`, `NativeBridge.call`, `AppStore.init`):
  the host answers as soon as the VM and its data directory are up — TLS, Koin, the emulated
  Application, the main looper and web views are built on a thread of its own, and every call
  that needs them waits there. The startup gate's `ready` call is answered in `NativeBridge`
  without loading `HostApi`, and the first screen draws at once while the host starts beside
  it; the installed list and the self-test follow as it answers. `loadHost` reads
  `host-cache.json` before asking the host so unchanged packages keep their cached sources
  instead of being class-loaded again at launch, the VM skips local bytecode verification of
  the trusted JDK modules, and a stored self-test answer is read as plain text without loading
  the JSON library.
- **Fast host self-test** (`HostApi.selfTestFor`, `RuntimeHomeView`,
  `ExtensionRuntime.call(priority:)`): the host runs the checks on demand, on a kept pool of
  its own, and keeps the answer in memory and in `selftest.json` for the same host build, so
  opening the runtime screen (or the next launch) returns it at once. A fresh run executes the
  JavaScript, HTML, certificate, WebView and HTTPS checks side by side on a kept pool of
  threads, all JavaScript checks share one engine, the PEM file is reused from an earlier run,
  and the HTTPS probe uses the app's TLS directly and never holds the answer past 1.5 s. The app
  also shows the stored answer while the host starts, and asks on a dedicated thread that never
  waits behind extension loading.
- **JNI boundaries**: string parameters that are ASCII use `NewStringUTF` directly; TLS reads
  and writes under 8 KiB use a C stack buffer instead of malloc/free for every OkHttp read.
- **JavaScript modules** (`ModuleRuntime`): parameters are encoded with `JSONSerialization`, a
  wrapped result is decoded once instead of trying an error shape first, and an image is written
  straight to the cache path the reader asked for rather than a temporary file the app copies
  again.
- **Swift around the host** (`ExtensionRuntime`): flat string parameter maps are encoded with
  `JSONSerialization` (no Codable encoder setup per call), and the host's `{"error":` prefix is
  checked before trying the error struct, so successful results are decoded once instead of
  twice.

## UI rules that go with the above

- Taps answer within the moment: plain buttons use `PressedButtonStyle` (dim and ease, no
  layout shift), and reduce-motion keeps it to the dimming.
- Loading shows the shape of what is coming: `CoverPlaceholders` and `ChapterPlaceholders` hold
  the space (no jump when content arrives), static under reduce-motion.
- Reduce motion is honoured by the reader's chrome, page turns and zoom.
- Touch targets are at least 44 pt, including the visible-smaller chips and Update/Get buttons.
