<div align="center">

<img src="Tachidoku/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="144" alt="Tachidoku app icon">

# Tachidoku

**Manga, read your way.**

A native SwiftUI manga reader and anime player for iPhone and iPad that runs Mihon, Tachiyomi
and Aniyomi extensions on device — no server required.

![Platform](https://img.shields.io/badge/platform-iOS%2026-1d1d1f?style=for-the-badge&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-5-F05138?style=for-the-badge&logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-native-5C52CC?style=for-the-badge&logo=swift&logoColor=white)
![Extensions](https://img.shields.io/badge/Mihon%20extensions-on%20device-2ea44f?style=for-the-badge)

[Features](#features) · [How it works](#how-it-works) · [Getting started](#getting-started) · [Project layout](#project-layout) · [Documentation](#documentation)

</div>

---

## Features

| | |
| --- | --- |
| **Library that stays out of the way** | A cover grid or compact list, sort by title, recently read or date added, filter to unread titles or ones available offline, category shelves, multi-select actions, and a reading progress bar on titles in progress. |
| **Updates** | Check the library for new chapters, see per-title counts on the tab badge, mark chapters read or unread, and optionally download new chapters automatically. |
| **Reader built for long sessions** | Paged left-to-right or right-to-left, double-page spreads that keep wide pages alone, pinch-to-zoom with panning and double-tap zoom, and a webtoon scroll that carries straight into the next chapter under a titled divider. |
| **Thoughtful reading controls** | Liquid Glass chrome on iOS 26, page slider, chapter sheet, page-number and keep-screen-on settings, black/dim/white backgrounds, and a download action without leaving the chapter. |
| **Mihon and Aniyomi extensions on device** | The Keiyoushi repository is built in, and the Aniyomi repositories from the EverythingMoe guide (Yūzōnō, salmanbappi, Secozzi, hollow FR, Claudemirovsky) are one tap away. Add any repository by its `index.min.json`, `index.json` or `index.pb` address, install extensions with signature checks, update them individually or all at once, and see each source's icon and language in Browse. |
| **Anime sources and player** | Install Aniyomi anime extensions, browse and search their catalogues, pick seasons, episodes, server and quality, and watch in the built-in player with the headers the extension needs. Watched episodes join history and continue watching. |
| **Offline downloads** | Download a chapter or every unread chapter of a title, see queued, downloading, downloaded and failed states, retry failures, read downloaded chapters in airplane mode, and manage storage from Downloads. |
| **Search everywhere** | Search inside a source with its own filters, search every source at once with results grouped by source, or tap a genre tag to search the source it came from. |
| **Your history and statistics** | Every opened chapter is kept with the page reached; reopen it straight in the reader. Reading time is tracked by day, with totals for today, this week and all time. |
| **Progress tracking** | Link a title to MyAnimeList or AniList from its page, see the score and progress the service holds, and send chapter progress as you read. |
| **Backup and restore** | Export the library, progress, read marks, categories, history and settings as one JSON file to Files, restore it on another device, or let Tachidoku keep daily or weekly automatic backups in the app with the last five kept. |
| **Private by design** | State, downloads, caches and extension packages live in the app's container. There is no account and no backend service; optional tracker tokens stay in the Keychain. |

---

## How it works

Tachidoku speaks the source model Mihon and Aniyomi extensions use. A source can list popular and
latest titles, search with filters, load details and chapter or episode lists, and resolve page
images or video streams. The app gives that model three ways to run:

```mermaid
flowchart LR
    UI["SwiftUI views"] --> Store["AppStore"]
    Store --> Sources["MangaSource"]
    Sources --> JVM["Extension runtime · embedded JVM"]
    Sources --> Interp["Dalvik interpreter"]
    Sources --> JS["JavaScriptCore"]
    Sources --> Sites["Manga sites & repositories"]
    Store --> Disk["Library · downloads · cache"]
    JVM --> Sites
    Interp --> Sites
    JS --> Sites
```

- **Extension runtime** — a release build embeds OpenJDK's iOS port and the extension host in
  `ExtensionHost/` so Mihon and Aniyomi extensions run their own Kotlin code on device, with
  Android compatibility stand-ins, cookies, TLS, web views and Cloudflare challenge handling
  wired through a small Swift/C bridge.
- **Dalvik interpreter** — builds without the embedded JVM (including the simulator) run
  extensions in the app's own bytecode interpreter, backed by stand-ins for RxJava 2 and 3,
  OkHttp, jsoup, the Kotlin standard library, java.lang/java.util and the Android surface
  (Context, Uri, Settings, Intents, resources and WebView), with try/catch and throw.
- **JavaScript sources** — `.js` sources added from Files run in JavaScriptCore against the same
  source interface.
- **Fast where it counts** — the extension host starts with the first frame, the library and
  state files are read off the main thread, chapter lists and covers are cached, and page
  images are decoded straight to display size. See [PERFORMANCE.md](PERFORMANCE.md).

---

## Getting started

Tachidoku targets **iOS 26** and is built as a standard Xcode project (`Tachidoku.xcodeproj`, scheme
`Tachidoku`). It has no third-party Swift package dependencies.

### Run in the app

Tap **Run** in FreeMilk to build and open the simulator app. The simulator build uses the
interpreted runtime and can install extensions from repositories and imported packages.

### Build the device IPA

The embedded JVM is built and packaged by the **Extension runtime** workflow
(`.github/workflows/extension-runtime.yml`):

1. Open the repository on GitHub and run **Actions → Extension runtime → Run workflow**.
2. When the run finishes, download the `Tachidoku-unsigned.ipa` artifact.
3. Sign and install it with your preferred method (for example TrollStore or your own signing).

The workflow also runs the unit tests on every push to `main`.

### From Xcode

1. Open `Tachidoku.xcodeproj` in Xcode 26 or newer.
2. Select the **Tachidoku** scheme and an iOS 26 simulator or device.
3. Run.

To make the embedded extension host part of a local device build, link the static libraries and
`Runtime/` folder produced by the workflow; [EXTENSION-RUNTIME.md](EXTENSION-RUNTIME.md) describes the
pieces.

---

## Project layout

```text
MangaShelf/
├── Tachidoku/
│   ├── TachidokuApp.swift              App entry point
│   ├── Views/                     SwiftUI screens (Library, Browse, Reader, More, …)
│   ├── Store/                     AppStore: library, progress, settings, persistence
│   ├── Sources/                   Source implementations, extension store, downloads, caches
│   ├── Models/                    Manga, Chapter, Settings, source and filter models
│   ├── ExtensionRuntime/          Extension runtime: JNI bridge, host services, cloudflare, TLS
│   ├── Support/                   Interpreter, image store, package/zip/dex readers, stand-ins
│   ├── Utils/                     Keychain-backed API key manager
│   ├── Resources/                 Bundled catalogue and custom resources
│   └── Assets.xcassets/           App icon and accent color
├── ExtensionHost/                 Extension host: Kotlin/JVM Gradle project
├── TachidokuTests/                     Unit tests
├── TachidokuUITests/                   UI tests
└── .github/                       Device build workflow and runtime scripts
```

---

## Roadmap

Built and working today:

- Library browsing, sorting, filtering, categories, updates and list/grid layout
- Paged and webtoon reader with double page, zoom, continuous next-chapter scroll and tap layouts
- On-device extension runtime, repository installs, updates and JavaScript sources
- Aniyomi anime repositories, anime catalogues, seasons, episodes and the in-app video player
- Offline downloads, global search with recent searches, reading history, statistics and backups
- Scheduled automatic backups kept in the app with restore and delete
- MyAnimeList and AniList progress tracking from the title page

Everything on the roadmap has been built.

---

## Documentation

| Document | What it covers |
| --- | --- |
| [EXTENSION-RUNTIME.md](EXTENSION-RUNTIME.md) | The embedded JVM extension host, how it is built and wired to the app |
| [PERFORMANCE.md](PERFORMANCE.md) | Launch, reader, list and extension performance work and the rules behind it |
| [MIHON-PARITY.md](MIHON-PARITY.md) | What Tachidoku matches in Mihon, deliberate gaps and where each feature lives |

---

<div align="center">

Built with SwiftUI for iOS 26. Extension ecosystem by Mihon and Tachiyomi.

</div>
