# Performance and technical-debt review

Scan of the whole repository at `main` (v1.2.54, Dec 22 2026).
Scope: `GodsWord/` (app), `SwordReader/` (package + tests), `.github/`,
`tools/`, `docs/`.

## How to read this

- **Verified** means I read the code and quote the line. **Not measured**
  means the cost is inferred from the code and should be profiled before
  work starts (Instruments: SwiftUI, Time Profiler, Allocations). I could
  not build or run the app in the review environment (no Swift toolchain,
  no device), so nothing here comes from a profile.
- Several items from the Dec 20 audit are already fixed and are **not**
  repeated: installed-modules cache (`ModuleStore`), private-Bible decode
  cache (`PrivateBibleStore.loadAll`), search index fingerprint cache,
  `ReaderGeometryBox`, `ChapterRenderContext`, single-parse chapter load,
  lazy search, voice cache.

Effort: S ≈ under a day, M ≈ 1–3 days, L ≈ a week or more.

---

## Performance

### P1. The chapter text is rebuilt on every change to any user data — High, M (Verified; cost not measured)

- `ReaderView` observes the whole `PersonalData` (`@EnvironmentObject`,
  `ReaderView.swift:35+`). `PersonalData` is one `ObservableObject` with
  about 30 `@Published` properties (`PersonalData.swift:355+`), observed at
  35 sites.
- The chapter `AttributedString` is built inside the body path:
  `chapterStackContent` → `chapterRenderContext()` →
  `paragraphText` / `plainVerseRows` / `tokenVerseRows` →
  `attributedParagraph` / `attributedVerse`
  (`ReaderView.swift:477–575, 1132`). It is not memoized.
- So any published change (saving a note writes several properties —
  `setVerseNote` touches `verseNotes`, `verseNoteOrder`, `verseNoteTimes`,
  `noteSources` — plus history, position, highlight and setting changes)
  rebuilds and re-lays-out the whole chapter, including `applyVerseLink`,
  which walks every run of every verse.
- **Fix, in order of payoff:**
  1. Memoize the rendered chapter in a small `@Observable` model keyed on
     (chapter identity, verse text version, font size, Strong's/red-letter
     flags, selection, render-context hash). Rebuild only when the key
     changes. (M)
  2. Move `PersonalData` from `ObservableObject` to `@Observable`
     (iOS 17 is already the minimum) so a view re-renders only for the
     properties its body reads. Mechanical for the properties; the
     `@EnvironmentObject` sites become `@Environment`. (M)
  3. Better still, do 2 as part of the split in D1.

### P2. Module cache evicts everything at once, and modules are read twice into memory — Medium, S–M (Verified)

- `ModuleLoader.swift`: `if cache.count > 3 { cache.removeAll() }`. A
  Compare panel with several versions, plus the reader, Strong's source and
  a commentary, passes four modules, so the next access clears the lot and
  re-reads and re-parses the files.
- `SwordModule.init` reads each file with `Data(contentsOf:)` and copies it
  with `[UInt8](d)` (`SwordModule.swift:~105–140`): two copies at load, and
  the whole `.bzz` stays resident. Verse and block indexes are also
  materialized as arrays of structs.
- **Fix:** LRU keyed by an approximate byte budget instead of a count;
  read with `Data(contentsOf:options: .alwaysMapped)` and keep `.bzz` as
  mapped `Data` so the OS pages it; parse the indexes straight from the
  mapped bytes. (S for the LRU, M for mapping.)

### P3. Block cache eviction is arbitrary and tiny — Low, S (Verified)

- `SwordModule.swift:224–225`: when full, it removes
  `blockCache.keys.first!` (dictionary order, not least-recently-used) with
  a cap of 4 blocks. Chapter reads that alternate between two testaments or
  between a Bible and parallel view can evict a block that is about to be
  reused.
- **Fix:** small LRU, 8–16 blocks.

### P4. Pure-Swift inflate on the hot path — Low–Medium, M (Not measured)

- `Inflate.swift` (316 lines) decompresses every verse block, including
  when the search index is built (it decompresses every block of a
  version).
- **Fix, only if profiling shows it matters:** on Apple platforms use the
  Compression framework (`COMPRESSION_ZLIB` decodes raw deflate) behind
  `#if canImport(Compression)`, keeping the Swift version for Linux CI and
  as the fallback.

### P5. User data lives in `UserDefaults` and is re-encoded on every change — Medium (latent), M (Verified)

- 14 properties do `defaults.set(try? JSONEncoder().encode(x), forKey:)` in
  `didSet`, synchronously on the main thread (`PersonalData.swift:355–600`
  and on). Notes, highlights, history and bookmarks grow with use;
  `UserDefaults` is not meant for multi-megabyte, growing collections.
  Today's sizes are small, so this is a latent cost, not a current hitch.
- **Data-loss edge case:** `defaults.set(nil, …)` removes the key. If an
  encode ever fails, `try?` yields `nil` and the stored data is deleted.
- **Fix:** one `Persisted<T>` helper (encode off the main thread, debounce,
  atomic file write in Application Support, never overwrite on encode
  failure). Keep `UserDefaults` for scalar settings only. A one-time
  migration reads the old keys. Pairs with D1.

### P6. Private Bibles stay decoded in memory — Low, S (Verified, not measured)

- `PrivateBibleStore.cache` keeps every decoded private Bible for the life
  of the process (`PrivateBible.swift:129–138`). Fine for one or two;
  memory-heavy for several large ones.
- **Fix:** count/byte-bounded cache, or decode only the book being read.

### P7. Search (`SearchIndexService`) — not reviewed in depth

- At 1,217 lines it mixes a SQLite wrapper, FTS querying, fuzzy
  correction, index building and Strong's lookup. I did not profile index
  build time or database size. Treat as "measure first". See D5 for the
  structure.

---

## Technical debt

### D1. `PersonalData` is a god object (1,610 lines, ~30 published properties) — High, L (Verified)

- It mixes reading settings, notes (verse, book and chapter notes, order,
  times, sources, scopes), bookmarks, highlights, history, panel and
  parallel-view UI state, positions, backup/restore payloads, iCloud sync
  and manual export/import.
- **Proposed split (each its own `@Observable` store, injected separately):**
  `ReaderSettings` (font size, verse-by-verse, Strong's, red letters,
  repeat, voice styles) · `NotesStore` (all note dictionaries and the
  migrations) · `BookmarkStore` · `HighlightStore` · `HistoryStore`
  (uses the existing package `ReadingHistoryLog`) · `PanelState`
  (`panelTab`, `panelHeightPercent`, parallel ids) · `BackupService`
  (makeBackup/applyBackup/export/import).
- Do it one store per PR; keep a thin `PersonalData` facade until the last
  call site moves. Fixes P1 and P5 along the way.

### D2. Two views of 2,000+ lines — Medium, M (Verified)

- `AuxiliaryPanelView.swift` is 3,408 lines (144 KB). The
  `AuxiliaryPanelView` struct alone is lines 163–2039. Natural seams that
  already exist as separate types in the file: `CommentaryModulePicker`
  (2039), `CommentaryInfoView` (2139), `StrongsFallbackPicker` (2188),
  `DictionarySettingsView` (2258), `ReferenceChapterView` (2388),
  `ParallelChapterView` (2837), `ParallelSettingsSheet` (3282), and the
  parallel-sync helpers at the top (27–160). Moving those into their own
  files is a pure move (S) and cuts the file by about half.
- `ReaderView.swift` is 2,243 lines; the `ReaderView` struct spans 35–2194.
  Seams: chapter rendering (`attributed*`/`apply*`, ~1000–1560), verse
  notes (from 2030), `BookGridSheet` (already separate, 2194), selection
  and chapter action buttons (~1850–1950).
- Moving the attributed-text builders into a `ChapterRenderer` value type
  also makes P1's memoization natural, and lets that code be unit-tested.

### D3. App-target logic is untested — Medium, M (Verified)

- CI runs `swift test` on Linux for `SwordReader` only; the iOS job
  archives but runs no tests. So the logic in `PersonalData` (note-scope
  migration, `stampedTimes`, bookmark assignment, import merge, backup
  payload decoding) has no automated test.
- **Fix:** keep doing what `ReadingHistoryLog` did — move pure logic into
  the package as value types with tests — and add an `xcodebuild test`
  step (or a small test target) for what must stay in the app.

### D4. Dead or unreachable code — Medium, S (Verified by grep)

- **Google Drive backup:** `GoogleDriveBackup.swift` (332 lines), the
  `GoogleOAuth.plist.template`, and `@StateObject driveBackup` plus its
  `.environmentObject` in `GodsWordApp.swift:7,14`. No view references it
  any more. It is created at every launch for nothing.
- **iCloud sync:** no view can enable or disable it any more (only
  `GodsWordApp.swift:72–74` references `iCloudSync.shared`). The 11
  `sync…ToiCloud()` hooks in `PersonalData` and `iCloudSync.swift` (256
  lines) are dormant for new users, but anyone who turned it on earlier
  still syncs with no way to turn it off. **Decision needed:** remove it,
  or bring the toggle back.
- **Fix:** delete (or re-expose) deliberately; both are cheap to restore
  from git history.

### D5. `SearchIndexService.swift` structure — Low–Medium, M (Verified structure)

- One file holds `SearchDatabase` (the SQLite wrapper, lines 54–123), the
  query engine (`searchAll`, `fuzzyHits`, `ftsHits`, ~356–960) and the
  index builder (`buildIndex`, `writeDatabase`, `writeRows`, ~968–1200).
  Split into `SearchDatabase.swift`, `SearchQuery.swift`,
  `SearchIndexBuilder.swift`. Mostly moves; the query and builder halves
  can then be reviewed and tested separately.

### D6. Swallowed errors — Medium, M (Verified count)

- 136 uses of `try?` in app and package sources (56 in `PersonalData`
  alone). Most are in persistence and file operations, where a failure is
  silent: the user is never told that a backup, import, save or install
  did not happen (the zip-import path reports failures; much else does
  not).
- **Fix:** a tiny `log.error` helper plus `do/catch` at persistence and
  import boundaries, surfacing user-visible failures in the existing
  `message` areas.

### D7. Repeated install code in `RepositoryView` — Low, S (Verified)

- The same download → `store.install` → refresh sequence appears three
  times (`RepositoryView.swift:199, 410, 621`), with three copies of the
  `.onAppear { installedIDs = … }` line (137, 348, 559).
- **Fix:** one `ModuleInstaller` (download, install, progress, error) used
  by all three tabs.

### D8. Concurrency annotations — Low, S (Verified)

- Four `@unchecked Sendable` classes (`SwordModule`, `StrongsService`,
  `StrongsLexicon`, `PackageDownloader`) and two `nonisolated(unsafe)`
  caches guarded by `NSLock` (`ModuleStore.cachedModules`,
  `PrivateBibleStore.cache`).
  They look correct today; they are a maintenance risk because the
  compiler stops checking them. When touching these files, prefer an
  actor or `Mutex`/`OSAllocatedUnfairLock`. The `PreferenceKey`
  `nonisolated(unsafe)` uses are the standard pattern and are fine.

### D9. Tests: one 2,552-line file — Low, S (Verified)

- `RequirementsTests.swift` holds most requirement tests in one file.
  Splitting by requirement area (history, bookmarks, backup, notes,
  commentary, …) makes failures and merge conflicts easier to handle. No
  behavior change.

---

## Build, CI and repository hygiene

### C1. Project generator has a hard-coded path — Medium, S (Verified)

- `tools/gen_pbxproj.py:5,390` write to
  `/home/hatch/workspace/god-s-word/…`. It only runs on that one machine
  unless the path is patched (I have been `sed`-patching it per session).
- **Fix:** derive paths from `Path(__file__)`. Then add a CI step:
  `python3 tools/gen_pbxproj.py && git diff --exit-code` so the committed
  project cannot drift from the files on disk (a new file missing from the
  project is currently caught only when someone notices).

### C2. Version lives in three places — Low, S (Verified)

- `1.2.54` appears in `tools/gen_pbxproj.py:301`, `GodsWord/Info.plist:20`
  and `project.pbxproj` (lines 292, 311). Bump one source (the generator)
  and have the plist read `$(MARKETING_VERSION)`.

### C3. CI speed and drift — Medium, S (Verified)

- `build-ipa` runs on every PR on `macos-latest` (unpinned, so the Xcode
  version can change under you) with no build cache and a Release archive
  each time. The Linux job installs Swift with `setup-swift` on every run.
- **Fix:** pin the runner and Xcode (`macos-15` + `xcode-select`), cache
  `DerivedData`/SwiftPM, run the Linux job in a `swift:6.2` container (no
  setup step), and consider a Debug build for PRs with the Release archive
  only on `main` and tags. Add `concurrency:` to cancel superseded runs.

### C4. 136 remote branches — Low, S (Verified)

- Most are merged feature/diag/chore branches (`diag/*`, `feat/*`,
  `chore/version-*`). Enable "Automatically delete head branches" in the
  repo settings and prune the merged ones.

---

## Suggested order

1. **D4** (delete or re-expose dead Drive/iCloud code) and **C1**
   (generator path + drift check): small, and they remove ongoing
   friction.
2. **P1 step 1** (memoize the chapter) — biggest likely user-visible win;
   profile first to confirm.
3. **P2/P3** (LRU module cache, mapped reads, LRU blocks).
4. **D1 + P5 + P1 step 2** as one series of PRs, one store at a time.
5. **D2, D5, D7, D9** (file moves and dedup): low risk, do alongside other
   work in those files.
6. **D3, D6, C3** continuously as files are touched.

## Not covered

- No profiling or device testing; every performance item above is
  code-reading, so confirm with Instruments before investing in the larger
  ones.
- Search index build time and size (P7) and `Inflate` speed (P4) are the
  two largest unknowns.
- I did not review `docs/requirements.md` for accuracy against the code,
  the Info.plist/entitlements settings, or localization.
