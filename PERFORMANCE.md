# Loading, and keeping it fast

Where time goes when the app loads something, what is already done about it, and the rules a
change should keep. Measured work lives in the code named below; this page is the map, not the
source of truth.

## App launch

The first frame draws at once from the defaults: nothing is read on the launch thread.

- **State and lists** (`AppStore.loadPersistedState`, `ExtensionStore.loadIfNeeded`,
  `DownloadStore.loadIfNeeded`, `ReadingTime.loadIfNeeded`, `ExtensionRepositories.loadSaved`):
  `state.json`, the imported packages, the downloads, the reading time and the saved repositories
  are each read and decoded on a thread of their own and put in place when they arrive. The
  shelf holds its cover placeholders until the state arrives; its sort runs off the main thread
  as well.
- **Built-in extension catalogue** (`ExtensionRepositories`): `index.pb` (1,743 entries) is parsed
  in a detached task when the store is made; `loadBuiltIn()` puts it in place when the Extensions
  or a repository screen opens. A screen that lists it waits for that parse rather than
  fetching the index again.
- **Script sources** (`AppStore.reloadScriptedSources`): the JavaScript context is built on the
  background task that reads the installed sources, not on the launch thread.
- **The Nobu host** (`ExtensionRuntime`): unpacking `java-home.aar` (first launch of a build),
  creating the VM and reading its sources all run on the runtime's own threads. The VM is
  started straight away when the app opens, beside the first screen and the reading of the
  state, so the host answers as soon as it can. What the host last installed and offered is
  read from `host-cache.json` alongside the state, so the extensions and their sources are in
  place while the VM boots.
- **Optimized Run builds** (`Yomu.xcodeproj`): Debug compiles Swift with `-O` and C with `-O2`,
  so the app the Run button builds runs its interpreter, decoders and views at full speed.
- **State saves** (`AppStore.save`): written on a background queue, one write at a time, with
  the newest state winning; page turns and settings keystrokes never wait on the disk.

## The reader

Each page is one image, and for extension sources one call through the host:

- **One load per page** (`ImageStore.image(for:download:)`): the visible spread, the prefetch
  and the double-page width scan all ask for the same page; the first starts the download and
  the others wait on it.
- **Five at a time** (`ExtensionRuntime.workerCount`): the host runs five calls at once, and
  the app matches it — prefetch (`ImageStore.prefetch`), the width scan, chapter downloads
  (`DownloadStore.parallelDownloads`) and global search/update checks all run five in parallel.
  A spread loads its two pages together.
- **Decoded to size** (`ImageStore.prepared`): ImageIO makes the thumbnail directly at the
  display width (2000 px for pages, 640 px for covers) instead of decoding the full scan and
  shrinking it; this runs away from the main thread.
- **Kept on disk** (`RemoteImages`): extension pages are stored beside Suwayomi's, so turning
  back to a page costs no network; the folder is trimmed to 512 MB, oldest first.
- **Ahead of the reader** (`ReaderView.preloadUpcoming`): six pages ahead in webtoon mode and
  three spreads ahead in paged mode are loadable at any time — asked for as the pages on
  screen move (`.onAppear`, `onScrollTargetVisibilityChange`), not only when the scroll
  settles; the chapter list (needed only at the last page) loads alongside the width scan
  instead of before it.

## Lists and search

- **Extension installs** (`ExtensionStore.install`): a picked or downloaded package is read,
  parsed and written, with its icon, on a thread of its own; several packages picked together
  are installed side by side, the list they were added from stays live, and its spinner keeps
  turning while a large extension is installed.
- **Extension icons** (`ImageStore.extensionIcon`, `ExtensionStore.iconImage`): a repository's
  icon is decoded once and kept in memory like a cover, and an installed package's icon and size
  are read once instead of on every redraw, so scrolling a long catalogue back and forth and
  redrawing the imported packages cost no disk or ImageIO work.
- **Extension catalogues** (`ExtensionRepositories.refreshIfStale`): opening Extensions lists
  reads a repository's index again only when it is ten minutes old; a refresh added or pulled
  down replaces it at once. The bundled catalogue is put in place first, without fetching it
  again on the way to adding an extension.
- **Chapter rows** (`MangaDetailView`): lazy, filtered and sorted once per redraw. The chapters
  and details a title last came back with are kept in `ChapterCache` and shown at once on the
  next open while the source is asked again; the details and chapters calls are applied as each
  arrives instead of waiting for both, and update checks fill the same cache.
- **Library** (`LibraryView`): the sort runs when the library or its order changes, not on
  every redraw; the category counts are one pass; the offline filter reads downloads once.
- **Searches** (`SourceBrowserView`, `SubSourceBrowserView`, `TagSearchView`): 320 ms after
  typing stops (an emptied field searches at once), an answer a newer search replaced is
  dropped, and a reload shows a thin bar over the list that is already there.
- **A source's filters** are asked for after its titles are on screen, not before.

## Network

- **One client per Suwayomi address** (`SuwayomiSource`): its URLSession, connections and
  cookies carry from call to call instead of a fresh session per request.

## Extensions

- **Strings** (`VirtualMachine.utf16`): a string's UTF-16 units are built once for its handle
  and kept, so `length()`, `charAt(I)` and `substring` read them instead of rebuilding the
  whole string for every character. A source that scans a page a character at a time is
  linear: Armageddon's list went from 40 s to 0.5 s, Asura Toons from 16 s to 0.6 s.
- **Calls** (`VirtualMachine.callable`, `OperationTable`): a method is looked up once per class
  and member in a nested cache (no key string built per call), and each method's instructions
  are decoded once into an array indexed by code unit instead of a dictionary lookup per
  instruction. Register files are reused by call depth, a method's code units are read from
  the package once, constant strings keep their handles by index, and the call stack keeps
  class and method names without building text until something fails.
- **Catalogues** (`ExtensionRepositories.entry(for:)`): the repositories' entries are indexed
  by package name once per change, so the Extensions list and each update check look one
  package up instead of scanning every entry of every repository for every installed row.
- **The host keeps what it knows** (`ExtensionRegistry`, patched by the runtime workflow):
  the installed extension list and each source by its id are cached after the first read,
  instead of re-reading every package's JSON from disk and scanning all sources on every
  extension call and page image. Worker threads went from five to eight so more pages,
  details and update checks run side by side.
- **The embedded VM** (`AppStore.loadHostCache`, `AppStore.loadHost`): what the host last
  installed and offered is kept in `host-cache.json` and shown on the first screen while the
  VM starts. Each extension's sources are asked for one package at a time, side by side on
  the runtime's workers, and anime extensions are skipped since the app lists manga only.
  A refresh asked during another waits for it and then reads the host again.
- **Installs without the index again** (`AppStore.hostInstallParams`, the host patch applied
  by the Nobu runtime workflow): the app passes the entry's APK and prebuilt JAR addresses,
  its name and the repository's signing key with the install, so the host no longer downloads
  and parses the whole 1.8 MB repository index on the JVM for every package installed. The
  repository's signing key is read from its JSON or protobuf index and kept with it.
- **Warm machines** (`RuntimeSource.warmUp`): builds without the VM make each installed
  extension's machine and source in the background after the first screen, so the first time
  a source is opened it does not wait for them.

## UI rules that go with the above

- Taps answer within the moment: plain buttons use `PressedButtonStyle` (dim and ease, no
  layout shift), and reduce-motion keeps it to the dimming.
- Loading shows the shape of what is coming: `CoverPlaceholders` and `ChapterPlaceholders` hold
  the space (no jump when content arrives), static under reduce-motion.
- Reduce motion is honoured by the reader's chrome, page turns and zoom.
- Touch targets are at least 44 pt, including the visible-smaller chips and Update/Get buttons.
