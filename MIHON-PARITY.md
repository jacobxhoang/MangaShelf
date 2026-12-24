# Where Tachidoku stands against Mihon

What the app does, what it deliberately does not, and where each piece lives. Written after
the parity pass that added a title's details, global search, source filters, library updates,
history, backup, categories and migration.

## Reading

| Mihon | Tachidoku | Where |
| --- | --- | --- |
| Browse a source: popular, latest | Both, with a Popular / Latest switch | `Views/BrowseView.swift` |
| Search inside a source | Yes, with the source's own filters | `Views/FilterSheet.swift`, `Models/SourceFilter.swift` |
| Search every source at once | Yes, four at a time, grouped per source | `Views/SearchViews.swift` |
| Title page: author, artist, status, tags, description | Yes; tags are chips that search the source | `Views/MangaDetailView.swift`, `Views/TagFlow.swift` |
| Chapter list: sort, filter, read marks | Newest/oldest, all/unread/downloaded, mark read, mark previous read | `Views/MangaDetailView.swift` |
| Reader: paged LTR/RTL, webtoon, double page, zoom | All four, with tap zones, double-tap zoom and preloading | `Views/ReaderView.swift` |
| Reader: next chapter at the end | Yes, in the same reader; says when it was the last | `Views/ReaderView.swift` |
| Reader: keep screen on, page numbers | Both, plus the background colour, under More → Reader | `Views/MoreView.swift` |
| Library: sort, filter, categories | Title/recently read/date added; unread/offline; category chips; multi-select to remove or file | `Views/LibraryView.swift`, `Views/CategoriesView.swift` |
| Updates: check the library for new chapters | Yes, with per-title counts, unread counts and auto-download | `Store/AppStore.swift`, `Views/LibraryView.swift` |
| History | Yes, newest first, with the page reached | `Views/HistoryView.swift` |
| Downloads for offline reading | Chapters and whole unread lists; remove read chapters or everything | `Sources/DownloadStore.swift`, `Views/DownloadsView.swift` |
| Backup and restore | One JSON file with the library, progress, marks, settings, history, categories and tracker links; daily or weekly automatic backups kept in the app | `Views/BackupView.swift`, `Store/AppStore.swift` |
| Tracking: MyAnimeList and AniList | Sign in from a title page, search and link the entry, see its score and progress, send progress as chapters are read or marked read | `Store/TrackerStore.swift`, `Views/TrackerLinkView.swift` |
| Migrate a title to another source | Yes; read marks and place come back by chapter number | `Views/MigrateView.swift` |
| Extensions: install, update, remove | Repositories, updates per extension, update all; the Aniyomi repositories from the EverythingMoe guide are offered by name | `Views/ExtensionsView.swift`, `Views/RepositoryView.swift` |
| Extension sources themselves | The extension's own Kotlin on an embedded JVM (extension host), manga and anime | `Sources/YomuRuntimeSource.swift`, `ExtensionRuntime/` |
| Anime: catalogues, seasons, episodes, streams | Browse, search and filters; seasons; server and quality picker; AVPlayer playback with headers; watched history | `Sources/YomuRuntimeSource.swift`, `Views/MangaDetailView.swift`, `Views/AnimePlayerView.swift` |

## Deliberate gaps

- **Other trackers** (Kitsu, Shikimori, Bangumi). MyAnimeList and AniList are built; the other
  services need their own OAuth apps and API mappings.
- **Background backups and updates.** iOS does not run the app on a schedule; scheduled backups
  and the update check run when the app opens, comes back to the front or the user asks.
- **Reading a novel source as text.** Novel extensions run (the host reports them), but the
  reader is a page reader; a text chapter has no pages to show.
- **Anime downloads.** Anime episodes stream in the player; offline video downloads are not built
  yet. Anime progress, history, reading time and MyAnimeList/AniList tracking work like a manga's.
- **Background updates.** iOS does not run the app on a schedule; the update check runs when
  the user asks for it.

## Notes for the next pass

- The Dalvik interpreter in `Support/` is still the fallback for builds without the runtime
  (the simulator) and for packages the host does not have. `EXTENSION-RUNTIME.md` says what
  replacing it means.
- Everything above is built against the simulator; the host path, Cloudflare checks and the
  reader's page downloads only prove themselves on a device with the runtime linked.
