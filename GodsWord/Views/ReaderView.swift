// ReaderView.swift — renders one chapter at a time.
// Reads and writes the shared ReadingHistory, so the pickers and the
// version menu always reflect the current selection.

import SwiftUI
import UIKit
import SwordReader

/// The reading column's maximum width (REQ-IP-2): on iPad
/// the chapter text — and, in portrait, the auxiliary
/// panel's content — sits in a centered column this wide
/// instead of stretching across the screen. Wider than any
/// iPhone, so iPhone layout is unchanged.
let readingColumnWidth: CGFloat = 720

/// Whether this device is an iPad (REQ-IP-1): in landscape
/// the auxiliary panel is always shown there; in portrait
/// it collapses like iPhone (Dec 28, 2026). Main-actor
/// isolated because
/// `UIDevice.current` is; every caller is a view.
@MainActor var isPadDevice: Bool {
    UIDevice.current.userInterfaceIdiom == .pad
}

/// Imperatively-read geometry, kept out of @State so
/// per-frame writes during animations (drawer slide,
/// panel resize) don't invalidate the reader and rebuild
/// the chapter (Dec 20, 2026 audit, finding 3). Held in
/// @State only for lifetime; mutating its properties
/// publishes nothing.
final class ReaderGeometryBox {
    var readerFrame: CGRect = .zero
    var viewportHeight: CGFloat = 0
}

extension BibleVersion {
    /// Version-menu label: abbreviation · id, then display name in
    /// secondary color. The system Menu may override the color;
    /// rendered result is device-verified.
    var dropdownLabel: AttributedString {
        var label = AttributedString(dropdownTitle)
        if dropdownSubtitle != dropdownTitle {
            var subtitle = AttributedString("\n" + dropdownSubtitle)
            subtitle.foregroundColor = .secondary
            label += subtitle
        }
        return label
    }
}

struct ReaderView: View {
    let history: ReadingHistory

    @Environment(\.moduleStore) private var store
    @EnvironmentObject private var personalData: PersonalData
    @State private var verses: [(verse: Int, text: String)] = []
    @State private var verseTokens: [(verse: Int, tokens: [WordToken])] = []
    /// Section headings ("subtitles") by verse number (REQ-RS-5).
    @State private var headings: [Int: SectionHeading] = [:]
    /// Speaker labels by verse number (REQ-RS-8).
    @State private var speakerLabels: [Int: [SpeakerLabel]] = [:]
    /// Jesus-speech character spans by verse number (REQ-RL-1);
    /// empty for versions whose module carries no speech tags.
    @State private var jesusSpans: [Int: [(start: Int, end: Int)]] = [:]
    @State private var loadError: String?
    @State private var showingSettings = false
    @State private var showingAddBible = false
    @State private var showingSearch = false
    @State private var showingBookGrid = false
    @State private var searchSession = SearchSession()

    @State private var showingBookmarks = false
    /// The auxiliary panel starts collapsed on iPhone
    /// (REQ-AP-1) and expanded on iPad; its toggle is the
    /// arrow button in the bottom bar. In iPad landscape
    /// the panel is always shown regardless (REQ-IP-1) —
    /// this state then only takes effect back in portrait.
    @State private var panelCollapsed = true
    @State private var panelStateInitialized = false
    @State private var strongsKey: String?
    @State private var dwellTask: Task<Void, Never>?
    /// Read-aloud playback for the chapter on screen (REQ-RA).
    @State private var speech = SpeechService()
    @State private var availableVersions: [BibleVersion] = []
    /// Scroll-view width, read by the bottom capsule's
    /// width cap. Width alone is @State: it changes only
    /// on rotation/resize, unlike the height, which moves
    /// through panel animations and lives in the box.
    @State private var viewWidth: CGFloat = 0
    /// The reader's frame in window coordinates (the swipe
    /// observer reports window coordinates; this converts
    /// them into the reader's own start zones, REQ-GS-2)
    /// and the scroll viewport's height — both read
    /// imperatively, so they live in the non-observed box.
    @State private var geometry = ReaderGeometryBox()
    /// This view's total size, measured on the root stack:
    /// the height is passed to the auxiliary panel (the
    /// expanded panel is the Panel size setting's share of
    /// it in portrait), and width against height decides
    /// the side-by-side landscape layout (REQ-IP-3).
    @State private var rootHeight: CGFloat = 0
    @State private var rootWidth: CGFloat = 0
    @State private var bottomRowWidth: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var bottomIconSize: CGFloat = 19
    @ScaledMetric(relativeTo: .body) private var bottomRowHeight: CGFloat = 28
    /// Verse picker: tap a verse to select it (light sky blue highlight).
    /// Selection is by verse number, so it survives version changes.
    @State private var selectedVerses: Set<Int> = []
    /// The text the selection bar's Copy action last put on
    /// the clipboard; the Copy glyph's tint compares the
    /// live clipboard against it (see `selectionCopied`).
    @State private var lastCopiedString: String?
    /// Verse a note jump wants scrolled into view (REQ-NT-21).
    @State private var scrollTargetVerse: Int? = nil
    /// The sync channel to the auxiliary panel's Parallel tab
    /// (REQ-PA-2), shared with AuxiliaryPanelView: while sync
    /// is live, the verse both views keep at their top.
    @State private var parallelSync = ParallelSyncState()
    /// True while a sync-driven scroll of this view is settling:
    /// the scroll's own position reports must not be mistaken
    /// for the user moving the anchor.
    @State private var mainSyncApplying = false
    /// Generation counter for the apply-settle timer, so a stale
    /// timer can't release a newer apply's lock.
    @State private var syncApplyGeneration = 0
    /// The verse currently at this view's top, from its own
    /// position reports (sync mode only).
    @State private var mainTopVerse = 1
    /// chapterKey of the chapter actually on screen (set when a
    /// load completes), so a same-chapter verse jump lands at
    /// once while a chapter-changing one waits for its load.
    @State private var loadedChapterKey = ""
    @State private var noteEditorItem: NoteEditorItem?
    @State private var showingChapterNoteEditor = false
    @State private var showingBookNoteEditor = false
    @State private var showingCompare = false
    /// A parallel reference tapped in a section heading
    /// (REQ-RS-5), shown in the reference chapter sheet like
    /// a commentary reference (REQ-AP-19/20). Identifiable
    /// wrapper so the sheet always opens with fresh data.
    @State private var headingReference: HeadingReference?
    /// A heading reference tapped inside Compare, presented
    /// when the Compare sheet has dismissed (two sheets at
    /// once is unreliable).
    @State private var pendingHeadingReference: HeadingReference?

    private struct HeadingReference: Identifiable {
        let target: ScriptureReferenceTarget
        var id: String {
            "\(target.testament)-\(target.book)-\(target.chapter)"
                + "-\(target.verses.map(String.init).joined(separator: ","))"
        }
    }
    /// The Assign sheet's target, captured atomically with
    /// presentation (item-based sheet): verse nil for a
    /// chapter target, the selection's target verse
    /// otherwise (REQ-BM-13). Separate showing/verse state
    /// could present stale — chapter sheet for a selected
    /// verse (Dec 23, 2026).
    @State private var assignTarget: AssignTarget?
    /// Bookmark removal awaits its confirmation dialog,
    /// carrying the target captured at tap time.
    @State private var confirmingUnmark: AssignTarget?

    /// Identifiable Assign-sheet target (verse nil = chapter).
    private struct AssignTarget: Identifiable {
        let verse: Int?
        var id: String { verse.map(String.init) ?? "chapter" }
    }
    /// A new, unsaved bookmark started in the Assign sheet; its editor opens
    /// once that sheet has closed (presenting two sheets at once is unreliable).
    @State private var pendingNewBookmark: Bookmark?
    @State private var bookmarkToEdit: Bookmark?

    /// Identifiable wrapper so the note sheet always opens with fresh data.
    private struct NoteEditorItem: Identifiable {
        let id: String   // the note key
        let verse: Int
        let reference: String
        let initialText: String
        /// Pre-fill for a note that doesn't exist yet (ignored otherwise).
        let seedText: String
    }

    /// Whether to render tappable Strong's numbers: the toggle is on and
    /// the current version carries Strong's data (SWORD versions only).
    private var useStrongs: Bool {
        personalData.showStrongs && history.version.supportsStrongs
    }

    /// Strong's source for the definition footnote
    /// (REQ-ST-9): the reading version when it carries
    /// numbers, else the chosen fallback — the same
    /// resolution the auxiliary panel uses.
    private var strongsSource: BibleVersion? {
        let strongsVersions = availableVersions.filter {
            $0.supportsStrongs
        }
        guard let id = StrongsVerseSource.resolve(
            currentID: history.version.id,
            currentSupportsStrongs: history.version.supportsStrongs,
            fallbackID: personalData.strongsFallbackVersionID.isEmpty
                ? nil : personalData.strongsFallbackVersionID,
            strongsVersionIDs: strongsVersions.map(\.id))
        else { return nil }
        return availableVersions.first { $0.id == id }
    }

    private var chapterPickerSelection: Binding<Int> {
        Binding(get: { history.chapter }, set: { go(toChapter: $0) })
    }

    /// Binding for the version picker next to the book title. Keeps the same
    /// reference, clamped to the new version's chapter count.
    private var versionSelection: Binding<String> {
        Binding(
            get: { history.version.id },
            set: { newID in
                guard newID != history.version.id,
                      let v = availableVersions.first(where: { $0.id == newID }) else { return }
                history.version = v
                // Keep the chapter when it still applies;
                // otherwise fall back to chapter 1.
                if history.chapter > history.chapterCount {
                    history.chapter = 1
                }
            }
        )
    }

    /// Book dropdown (overall index). Changing book keeps
    /// the chapter when the new book has it, otherwise
    /// falls back to chapter 1 (Dec 20, 2026).
    private var bookSelection: Binding<Int> {
        Binding(
            get: { history.overallBookIndex },
            set: { overall in
                guard overall != history.overallBookIndex else { return }
                let t = overall < 39 ? 1 : 2
                let b = overall < 39 ? overall + 1 : overall - 39 + 1
                history.testament = t
                history.book = b
                if history.chapter > history.chapterCount {
                    history.chapter = 1
                }
            }
        )
    }

    private var chapterSelection: Binding<Int> {
        Binding(
            get: { history.chapter },
            set: { history.chapter = $0 }
        )
    }

    /// Landscape (wider than tall) puts the auxiliary panel
    /// beside the reader instead of below it (REQ-IP-3) —
    /// reachable only on iPad, while the iPhone stays
    /// portrait. Landscape always shows the panel, even
    /// if it was collapsed in portrait (Dec 28, 2026).
    private var sideBySide: Bool {
        rootHeight > 0 && rootWidth > rootHeight
    }

    /// The auxiliary panel: Notes / Commentary / Strong's /
    /// Recents / Highlights tabs (REQ-AP-1). It reads the
    /// same history and the verse selection; the reading
    /// text is untouched. Collapsed (iPhone, iPad portrait)
    /// it renders nothing until the bottom-bar toggle opens
    /// it; iPad landscape always shows it (REQ-IP-1).
    private var auxiliaryPanel: some View {
        AuxiliaryPanelView(history: history,
                           selectedVerses: selectedVerses,
                           availableVersions: availableVersions,
                           parallelSync: parallelSync,
                           collapsed: sideBySide
                               ? .constant(false) : $panelCollapsed,
                           totalHeight: rootHeight,
                           sideBySide: sideBySide,
                           collapsible: !sideBySide)
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // Side panel behind the main view (REQ-RS-2):
            // opening it pushes everything — navigation bar
            // and hamburger included — right by the panel's
            // width instead of overlapping it.
            if showingSettings {
                settingsDrawer
            }
            if showingBookmarks {
                bookmarksDrawer
            }
            NavigationStack {
            ZStack {
            Group {
                if sideBySide {
                    HStack(spacing: 0) {
                        readerContent
                        Divider()
                        auxiliaryPanel
                            .frame(width: rootWidth
                                * CGFloat(personalData.panelHeightPercent)
                                / 100)
                    }
                    // Landscape: the screen's right edge is the
                    // auxiliary panel's, not the reader's, so the
                    // bookmarks strip must sit on the whole row
                    // (Dec 28, 2026) — the reader's own strip is
                    // mid-screen beside the divider here.
                    .edgeNavigation(onForward: {
                        showingBookmarks = true
                    })
                } else {
                    VStack(spacing: 0) {
                        readerContent
                        auxiliaryPanel
                    }
                }
            }
            .onGeometryChange(for: CGSize.self, of: \.size) {
                if rootWidth != $0.width { rootWidth = $0.width }
                if rootHeight != $0.height { rootHeight = $0.height }
            }
            .animation(.easeInOut(duration: 0.25), value: sideBySide)
            }
            }
            // Overlay before offset: attached after, its tap
            // area stayed at the un-pushed position and
            // swallowed taps meant for the panel (gear,
            // handle) as close-the-panel taps.
            .overlay {
                if showingSettings || showingBookmarks {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture {
                            showingSettings = false
                            showingBookmarks = false
                        }
                }
            }
            .offset(x: showingSettings ? panelWidth
                    : showingBookmarks ? -300 : 0)
            .shadow(color: .black.opacity(
                        showingSettings || showingBookmarks
                            ? 0.25 : 0),
                    radius: 12, x: showingBookmarks ? 4 : -4)
            .animation(.easeInOut(duration: 0.25), value: showingSettings)
            .animation(.easeInOut(duration: 0.25), value: showingBookmarks)
        }
        // The swipe guard (EdgeNavigation) is permanent; the
        // reader arms its handler while it is on screen and
        // clears it when it leaves, so reports never reach a
        // reader that is not there. (On the body, not on
        // readerContent — see the factoring note there.)
        .onAppear {
            SwipeBackGuard.shared.onSwipe = handleReaderSwipe
            if !panelStateInitialized {
                panelStateInitialized = true
                if isPadDevice { panelCollapsed = false }
            }
        }
        .onDisappear { SwipeBackGuard.shared.onSwipe = nil }
    }

    // MARK: - readerContent pieces
    //
    // readerContent used to be one giant expression and hit
    // the compiler's type-check time limit (CI, Nov 11, 2026).
    // It is factored into the pieces below — the same views,
    // composed the same way, each small enough to check alone.

    /// The chapter itself: the load error, or the scrolling text.
    @ViewBuilder private var chapterPane: some View {
        if let loadError {
            ContentUnavailableView("Couldn't open chapter", systemImage: "exclamationmark.triangle",
                                    description: Text(loadError))
        } else {
            ScrollViewReader { proxy in
                readingScrollView(proxy: proxy)
            }
            .environment(\.openURL, OpenURLAction(handler: handleOpenURL))
        }
    }

    /// Link taps inside the reading text (see chapterPane's
    /// openURL environment).
    private func handleOpenURL(_ url: URL) -> OpenURLAction.Result {
        switch url.scheme {
        case "strongs":
            // Tapping a Strong's number opens its dictionary entry.
            if let key = url.host, !key.isEmpty {
                strongsKey = key
                return .handled
            }
        case "verse":
            // Tapping a verse's words toggles its selection.
            if let host = url.host, let n = Int(host) {
                // A verse tap also dismisses any free text
                // selection and its system bar (Dec 21, 2026).
                UIApplication.shared.sendAction(
                    #selector(UIResponder.resignFirstResponder),
                    to: nil, from: nil, for: nil)
                toggleSelection(n)
                return .handled
            }
        case "note":
            // Tapping a note flag opens its note (REQ-NT-6): the
            // book and chapter flags name their scope; a verse
            // flag carries its note's key in the path.
            if url.host == "book" {
                openBookNoteEditor()
                return .handled
            }
            if url.host == "chapter" {
                openChapterNoteEditor()
                return .handled
            }
            if url.host == "verse" {
                openNoteEditor(forKey: String(url.path.dropFirst()))
                return .handled
            }
        case "ref":
            // Tapping a heading's parallel reference opens the
            // referenced passage (REQ-RS-5), as a commentary
            // reference does (REQ-AP-19).
            if let target = ScriptureReferences.target(from: url) {
                headingReference = HeadingReference(target: target)
                return .handled
            }
        default:
            break
        }
        return .systemAction
    }

    private func readingScrollView(proxy: ScrollViewProxy) -> some View {
        ScrollView {
            chapterTextStack
        }
        .onChange(of: history.chapter) { proxy.scrollTo("top", anchor: .top) }
        .onChange(of: scrollTargetVerse) {
            guard let target = scrollTargetVerse else { return }
            scrollTargetVerse = nil
            if personalData.verseByVerse {
                proxy.scrollTo("v\(target)", anchor: .center)
            } else if let i = paragraphAnchorIndex(for: target) {
                // Paragraph mode has no per-verse anchors:
                // scroll to the ladder slice at the verse's
                // share of the chapter's text (REQ-NT-21).
                proxy.scrollTo("frac-\(i)", anchor: .center)
            }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) {
            if viewWidth != $0.width { viewWidth = $0.width }
            geometry.viewportHeight = $0.height
        }
        // Sync mode (REQ-PA-2): report this view's top verse to
        // the shared anchor, and follow the anchor when the
        // parallel view moved it. Both directions are inert
        // unless the panel's Parallel tab has sync live.
        .coordinateSpace(name: "mainReading")
        .onPreferenceChange(VerseTopFramesKey.self) { frames in
            guard personalData.verseByVerse,
                  let top = topVisibleVerse(frames: frames, threshold: 20)
            else { return }
            mainTopVerse = top
            guard parallelSync.active, !mainSyncApplying,
                  top != parallelSync.anchorVerse else { return }
            parallelSync.anchorVerse = top
            parallelSync.lastMovedByMain = true
        }
        .onPreferenceChange(ScrollFractionKey.self) { fraction in
            guard !personalData.verseByVerse, let fraction else { return }
            let top = verseAtScrollFraction(fraction)
            mainTopVerse = top
            guard parallelSync.active, !mainSyncApplying,
                  top != parallelSync.anchorVerse else { return }
            parallelSync.anchorVerse = top
            parallelSync.lastMovedByMain = true
        }
        .onChange(of: parallelSync.anchorVerse) {
            guard parallelSync.active, !parallelSync.lastMovedByMain,
                  parallelSync.anchorVerse != mainTopVerse else { return }
            mainSyncApplying = true
            syncApplyGeneration += 1
            let generation = syncApplyGeneration
            if personalData.verseByVerse {
                proxy.scrollTo("v\(parallelSync.anchorVerse)", anchor: .top)
            } else if let i = paragraphAnchorIndex(for: parallelSync.anchorVerse) {
                proxy.scrollTo("frac-\(i)", anchor: .top)
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 700_000_000)
                if syncApplyGeneration == generation {
                    mainSyncApplying = false
                }
            }
        }
        .onChange(of: readingLocationKey) {
            // A new chapter restarts the anchor at its top; the
            // parallel view reloads the same chapter with it.
            if parallelSync.active {
                parallelSync.anchorVerse = 1
                parallelSync.lastMovedByMain = true
                mainTopVerse = 1
            }
        }
    }

    /// Testament/book/chapter as one key, for changes that move
    /// the reading location (a version change alone is not one).
    private var readingLocationKey: String {
        "\(history.testament)-\(history.book)-\(history.chapter)"
    }

    /// The verse at a scroll fraction of the chapter text, by
    /// character share — the inverse of paragraphAnchorIndex,
    /// for sync reporting in paragraph mode (REQ-PA-2).
    private func verseAtScrollFraction(_ fraction: Double) -> Int {
        guard !verses.isEmpty else { return 1 }
        let total = verses.reduce(0) { $0 + $1.text.count }
        guard total > 0 else { return verses[0].verse }
        var acc = 0.0
        for v in verses {
            acc += Double(v.text.count) / Double(total)
            if fraction < acc { return v.verse }
        }
        return verses[verses.count - 1].verse
    }

    /// The main text is always directly selectable
    /// (REQ-RS-9): long-press selects, no select mode.
    private var chapterTextStack: some View {
        chapterStackContent
    }

    private var chapterStackContent: some View {
        let ctx = chapterRenderContext()
        return VStack(alignment: .leading, spacing: 12) {
            Color.clear.frame(height: 0).id("top")
            if personalData.verseByVerse {
                if useStrongs {
                    tokenVerseRows(ctx: ctx)
                } else {
                    plainVerseRows(ctx: ctx)
                }
            } else {
                paragraphText(ctx: ctx)
            }
        }
        .padding()
        // The reading column (REQ-IP-2): capped and centered
        // on iPad, full width on iPhone.
        .frame(maxWidth: readingColumnWidth)
        .frame(maxWidth: .infinity)
    }

    private func tokenVerseRows(ctx: ChapterRenderContext) -> some View {
        ForEach(verseTokens, id: \.verse) { v in
            Group {
                if let heading = headings[v.verse] {
                    headingRow(heading)
                }
                Text(attributedVerseTokens(number: v.verse, tokens: v.tokens, ctx: ctx))
                    .id("v\(v.verse)")
                    .reportVerseTop(v.verse, space: "mainReading",
                                    enabled: parallelSync.active)
                    .font(.system(size: personalData.fontSize, design: .serif))
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
        }
    }

    private func plainVerseRows(ctx: ChapterRenderContext) -> some View {
        ForEach(verses, id: \.verse) { v in
            Group {
                if let heading = headings[v.verse] {
                    headingRow(heading)
                }
                Text(attributedVerse(number: v.verse, text: v.text, ctx: ctx))
                    .textSelection(.enabled)
                    .id("v\(v.verse)")
                    .reportVerseTop(v.verse, space: "mainReading",
                                    enabled: parallelSync.active)
                    .font(.system(size: personalData.fontSize, design: .serif))
                    .lineSpacing(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func paragraphText(ctx: ChapterRenderContext) -> some View {
        // Paragraph mode: no paragraph info in the modules,
        // so the whole chapter flows as one paragraph.
        Text(useStrongs ? attributedParagraphTokens(ctx: ctx) : attributedParagraph(ctx: ctx))
            .textSelection(.enabled)
            .font(.system(size: personalData.fontSize, design: .serif))
            .lineSpacing(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Invisible ladder of 20 equal slices
            // spanning the chapter text's height:
            // the approximate scroll targets for
            // verse jumps in paragraph mode.
            .background {
                GeometryReader { geo in
                    VStack(spacing: 0) {
                        ForEach(0..<20, id: \.self) { i in
                            Color.clear
                                .id("frac-\(i)")
                        }
                    }
                    .frame(height: geo.size.height)
                    .allowsHitTesting(false)
                }
            }
            // Sync reporting in paragraph mode (REQ-PA-2): the
            // text's scroll fraction in this view.
            .background {
                if parallelSync.active {
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ScrollFractionKey.self,
                            value: scrollFraction(
                                frame: geo.frame(in: .named("mainReading")),
                                viewportHeight: geometry.viewportHeight))
                    }
                }
            }
    }

    /// Ribbons for the bookmarks pointing at the chapter
    /// being read (REQ-BM-3) — chapter-level and verse-level
    /// alike; every bookmark shows at the top-right corner.
    /// Nothing shows when the current chapter has none.
    @ViewBuilder private var ribbonsOverlay: some View {
        let currentMarks = personalData.bookmarks.filter {
            $0.isAt(testament: history.testament,
                    book: history.book,
                    chapter: history.chapter)
        }
        if !currentMarks.isEmpty {
            BookmarkRibbonsRow(history: history,
                               bookmarks: currentMarks,
                               style: .mini,
                               onJump: { _ in })
                // At the reading column's trailing edge
                // (REQ-IP-2), 10 points inside it — the
                // screen's edge on iPhone.
                .padding(.trailing, 10)
                .frame(maxWidth: readingColumnWidth, alignment: .trailing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    /// Bookmarks panel behind the reader's trailing edge,
    /// revealed by pushing the main view left — the mirror
    /// of the settings drawer (Dec 21, 2026). Opened with a
    /// right-edge swipe; closes with Done, a tap on the
    /// pushed reader, or a right swipe in the panel.
    private var bookmarksDrawer: some View {
        BookmarksPanel(history: history, showing: $showingBookmarks)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: .trailing)
    }

    private var readerContent: some View {
        ZStack(alignment: .leading) {
            chapterPane
            ribbonsOverlay
        }
        .animation(.easeInOut(duration: 0.25), value: showingSettings)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
            geometry.readerFrame = $0
        }
        .background(ReaderSwipeGesture(onSwipe: handleReaderSwipe).frame(width: 0, height: 0))
        .navigationBarTitleDisplayMode(.inline)
        .edgeNavigation(onForward: {
            // Right-edge swipe left: open the bookmarks panel.
            // (No right-edge swipe right: swiping back is
            // disabled, Nov 11, 2026.)
            showingBookmarks = true
        })
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showingSettings.toggle()
                    }
                } label: {
                    Label("Settings", systemImage: "line.3.horizontal")
                }
            }
            ToolbarItem(placement: .principal) {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Version", selection: versionSelection) {
                            ForEach(availableVersions, id: \.id) { v in
                                Text(v.dropdownLabel).tag(v.id)
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text(history.version.shortLabel)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                        }
                    }
                    Button {
                        showingBookGrid = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(history.bookTitle)
                                .font(.headline)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                        }
                    }
                    Menu {
                        Picker("Chapter", selection: chapterSelection) {
                            ForEach(1...max(history.chapterCount, 1), id: \.self) { c in
                                Text("\(c)").tag(c)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("\(history.chapter)")
                                .font(.headline)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                                .foregroundStyle(.blue)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Capsule().fill(Color.primary.opacity(0.24)))
            }
        }
        .safeAreaInset(edge: .bottom) {
            bottomControl
        }
        // Reader swipes are decided by handleReaderSwipe from the
        // swipe observer in the background above (REQ-GS-2) — not by
        // a SwiftUI drag gesture, whose reported start location
        // proved unreliable on device.
        .task(id: loadKey) {
            await load()
            applyPendingVerse()
        }
        // Selection lives within a chapter: clear it when the location
        // changes, but keep it when only the version (module) changes.
        .onChange(of: history.testament) { selectedVerses = [] }
        .onChange(of: history.book) { selectedVerses = [] }
        .onChange(of: history.chapter) { selectedVerses = [] }
        // Read-aloud belongs to the chapter and version it
        // started on: any move stops it (REQ-RA-5), as does
        // leaving the reader.
        .onChange(of: chapterKey) { speech.stop() }
        .onDisappear { speech.stop() }
        // A verse-note jump to the chapter already on screen lands
        // at once; a chapter-changing jump is applied by the load
        // task above instead (REQ-NT-21).
        .onChange(of: history.pendingVerse) {
            if history.pendingVerse != nil,
               loadedChapterKey == chapterKey {
                applyPendingVerse()
            }
        }
        .onAppear {
            availableVersions = allLibraryVersions()
            adoptReimportedVersion()
        }
        .onDisappear { dwellTask?.cancel() }
        .onChange(of: showingSettings) {
            guard !showingSettings else { return }
            // Downloads and deletions inside Settings change the
            // installed versions; refresh the snapshot. If every
            // version was deleted, Add Bible opens, as on first
            // run (REQ-LG-1); if the version being read was
            // deleted, the reader switches to a remaining one.
            availableVersions = allLibraryVersions()
            if availableVersions.isEmpty {
                showingAddBible = true
            } else if !availableVersions.contains(where: { $0.id == history.version.id }) {
                history.version = availableVersions[0]
                if history.chapter > history.chapterCount {
                    history.chapter = 1
                }
            }
            adoptReimportedVersion()
        }
        .sheet(isPresented: $showingAddBible, onDismiss: {
            availableVersions = allLibraryVersions()
            if let first = availableVersions.first,
               !availableVersions.contains(where: { $0.id == history.version.id }) {
                history.version = first
                history.testament = 1
                history.book = 1
                history.chapter = 1
            }
        }) {
            RepositoryView(requireInstalledVersion: true)
                .interactiveDismissDisabled()
        }
        .sheet(isPresented: $showingBookGrid) {
            BookGridSheet(history: history) { overall in
                bookSelection.wrappedValue = overall
                showingBookGrid = false
            }
        }
        .sheet(isPresented: $showingSearch) {
            BibleSearchView(history: history, session: searchSession)
                .environmentObject(personalData)
        }
        .sheet(isPresented: Binding(
            get: { strongsKey != nil },
            set: { if !$0 { strongsKey = nil } }
        )) {
            if let key = strongsKey {
                StrongsDefinitionView(key: key,
                                      version: history.version,
                                      strongsVersion: strongsSource) { target in
                    history.testament = target.testament
                    history.book = target.book
                    history.chapter = target.chapter
                    history.pendingVerse = target.verses.first
                }
            }
        }
        .sheet(item: $assignTarget, onDismiss: {
            if let created = pendingNewBookmark {
                bookmarkToEdit = created
                pendingNewBookmark = nil
            }
        }) { target in
            AssignBookmarkView(history: history, verse: target.verse,
                               onCreate: { pendingNewBookmark = $0 })
                .environmentObject(personalData)
        }
        .sheet(item: $bookmarkToEdit) { bookmark in
            BookmarkEditView(bookmark: bookmark, history: history)
                .environmentObject(personalData)
        }
        .sheet(isPresented: $showingCompare, onDismiss: {
            if let pending = pendingHeadingReference {
                pendingHeadingReference = nil
                headingReference = pending
            }
        }) {
            CompareView(current: history.version,
                        available: availableVersions,
                        testament: history.testament,
                        book: history.book,
                        chapter: history.chapter,
                        bookTitle: history.bookTitle,
                        selectedVerses: selectedVerses.sorted(),
                        onOpenReference: { target in
                            pendingHeadingReference =
                                HeadingReference(target: target)
                            showingCompare = false
                        })
                .environmentObject(personalData)
        }
        .sheet(item: $headingReference) { ref in
            ReferenceChapterView(version: history.version,
                                 target: ref.target,
                                 onReadChapter: {
                                     history.testament = ref.target.testament
                                     history.book = ref.target.book
                                     history.chapter = ref.target.chapter
                                     history.pendingVerse =
                                         ref.target.verses.first
                                 },
                                 onOpenReference: { target in
                                     headingReference =
                                         HeadingReference(target: target)
                                 })
                .environmentObject(personalData)
        }
        .sheet(item: $noteEditorItem) { item in
            NoteEditor(reference: item.reference,
                       initialText: item.initialText,
                       seedText: item.seedText,
                       onReadChapter: {
                           if let p = NoteKey.parse(item.id) {
                               history.testament = p.testament
                               history.book = p.book
                               history.chapter = p.chapter
                               history.pendingVerse = p.verse
                           }
                       }) { text in
                personalData.setVerseNote(text, forKey: item.id,
                                          source: history.version.id)
            }
        }
        .sheet(isPresented: $showingChapterNoteEditor) {
            NoteEditor(
                reference: "\(history.bookTitle) \(history.chapter)",
                initialText: personalData.chapterNote(forKey: currentChapterNoteKey) ?? ""
            ) { text in
                personalData.setChapterNote(text, forKey: currentChapterNoteKey,
                                            source: history.version.id)
            }
        }
        .sheet(isPresented: $showingBookNoteEditor) {
            NoteEditor(
                reference: history.bookTitle,
                initialText: personalData.bookNote(forKey: currentBookNoteKey) ?? ""
            ) { text in
                personalData.setBookNote(text, forKey: currentBookNoteKey,
                                         source: history.version.id)
            }
        }
    }

    /// One decision for every reader swipe (REQ-GS-2), fed by the
    /// UIKit swipe observer: `start` is the touch's start point in
    /// window coordinates — where the finger actually landed — and
    /// converting it into the reader's frame is what keeps a middle
    /// swipe out of the drawer's 20pt zone. Swipes starting on the
    /// bottom control (the reader's bottom 80pt) scroll its row;
    /// they never turn chapters, and swipes starting outside the
    /// reader (the auxiliary panel, the navigation bar) are not
    /// reader swipes at all.
    private func handleReaderSwipe(start: CGPoint, translation: CGSize) {
        guard !showingSettings && !showingBookmarks else { return }
        guard geometry.readerFrame.width > 0 else { return }
        let localX = start.x - geometry.readerFrame.minX
        let localY = start.y - geometry.readerFrame.minY
        guard localX >= 0, localX <= geometry.readerFrame.width,
              localY >= 0, localY < geometry.readerFrame.height - 80
        else { return }
        switch ReaderSwipeZones.action(
            startX: localX,
            viewWidth: geometry.readerFrame.width,
            translationWidth: translation.width,
            translationHeight: translation.height)
        {
        case .openDrawer:
            showingSettings = true
        case .turnChapter(let forward):
            turnChapter(by: forward ? 1 : -1)
        case .none:
            break
        }
    }

    /// Side panel holding all settings, revealed behind
    /// the reader (REQ-RS-2) — no separate full Settings
    /// page. Closes with the hamburger, Done, or a tap on
    /// the pushed reader. Panel width: full width minus a
    /// 56pt sliver of
    /// pushed main view (Dec 20, 2026). On iPad that rule
    /// makes the panel nearly full-screen, so it caps at
    /// 360pt there (Dec 28, 2026); iPhone unchanged.
    private var panelWidth: CGFloat {
        let width = max(rootWidth - 56, 300)
        return isPadDevice ? min(width, 360) : width
    }

    private var settingsDrawer: some View {
        SettingsView(history: history, onClose: { showingSettings = false })
            .frame(width: panelWidth)
            .frame(maxHeight: .infinity)
            .simultaneousGesture(
                DragGesture(minimumDistance: 30)
                    .onEnded { value in
                        if value.translation.width < -50,
                           abs(value.translation.width)
                               > abs(value.translation.height) {
                            showingSettings = false
                        }
                    }
            )
    }

    private var chapterKey: String {
        "\(history.version.id)-\(history.testament)-\(history.book)-\(history.chapter)"
    }

    /// Load identity: chapter plus the settings that gate
    /// token/span loading, so toggling Strong's or red
    /// letters reloads what was skipped (Dec 21, 2026).
    private var loadKey: String {
        "\(chapterKey)-\(personalData.showStrongs)-\(personalData.showRedLetters)"
    }

    /// All installed versions (downloaded + private imports).
    private func allLibraryVersions() -> [BibleVersion] {
        BibleVersion.allInstalled(in: store)
    }

    /// A re-import replaces a private Bible's file on disk, but this reader
    /// renders the instance captured in `history` — without rebinding, the
    /// old text would stay on screen indefinitely (the chapter key does not
    /// change when only the file's contents do). On appear, adopt the
    /// freshly loaded instance for the current version id; if the displayed
    /// chapter's text changed, reload it. SWORD modules are immutable
    /// installs, so only private versions need this.
    private func adoptReimportedVersion() {
        guard let fresh = availableVersions.first(where: { $0.id == history.version.id }),
              fresh.isPrivate else { return }
        history.version = fresh
        // On first appear `verses` is still empty and the chapter task below
        // loads from the rebound instance; only an already-rendered chapter
        // needs the explicit comparison (and reload when it changed).
        guard !verses.isEmpty else { return }
        Task {
            let newVerses = (try? await fresh.loadChapter(
                testament: history.testament, book: history.book,
                chapter: history.chapter)) ?? []
            if newVerses.map({ $0.text }) != verses.map({ $0.text }) {
                await load()
            }
        }
    }

    private func canGo(toChapter c: Int) -> Bool {
        // Same-book check: the chapter menu's range, and the
        // in-book fast path of turnChapter (REQ-GS-1).
        c >= 1 && c <= history.chapterCount
    }

    private func go(toChapter c: Int) {
        guard canGo(toChapter: c) else { return }
        history.chapter = c
    }

    /// Chapter turn (REQ-GS-1), shared by the middle swipes and
    /// the bottom-bar arrows: inside the book it is
    /// go(toChapter:); at the book's edge it crosses into the
    /// adjacent book — forward from the last chapter to the next
    /// book's first chapter, backward from the first chapter to
    /// the previous book's last chapter — wrapping around the
    /// Bible (Revelation 22 -> Genesis 1, Genesis 1 -> Revelation
    /// 22). With the wrap, every chapter has a turn both ways,
    /// so the arrows are never disabled.
    private func turnChapter(by step: Int) {
        if canGo(toChapter: history.chapter + step) {
            go(toChapter: history.chapter + step)
            return
        }
        guard let adjacent = BookLocation.adjacentBook(
            testament: history.testament, book: history.book, step: step)
        else { return }
        if step > 0 {
            jumpTo(testament: adjacent.testament, book: adjacent.book, chapter: 1)
        } else {
            // Land on the previous book's last chapter; a probe
            // history reads that book's chapter count for the
            // current version.
            let probe = ReadingHistory(version: history.version,
                                       testament: adjacent.testament,
                                       book: adjacent.book, chapter: 1)
            jumpTo(testament: adjacent.testament, book: adjacent.book,
                   chapter: max(probe.chapterCount, 1))
        }
    }

    /// Moves the reading to another book/chapter in place (the
    /// chapter picker's assignment order).
    private func jumpTo(testament t: Int, book b: Int, chapter c: Int) {
        history.testament = t
        history.book = b
        history.chapter = c
    }

    /// Per-render chapter context (Dec 20, 2026 audit,
    /// finding 2): bookmarks, notes, and highlights grouped
    /// by verse in one pass each, so per-verse painters
    /// look up instead of rescanning all user data (and
    /// re-parsing every note key) for every verse.
    private struct ChapterRenderContext {
        var highlighted: Set<Int> = []
        var bookmarkFlags: [Int: [Bookmark]] = [:]
        var noteFlags: [Int: [NoteFlag]] = [:]
        var noteCoverage: Set<Int> = []

        func prefixLength(_ verse: Int) -> Int {
            let flags = bookmarkFlags[verse]?.count ?? 0
            let notes = noteFlags[verse]?.count ?? 0
            return "\(verse) ".count + flags + notes
                + (flags > 0 && notes > 0 ? 1 : 0) + 1
        }
    }

    private func chapterRenderContext() -> ChapterRenderContext {
        var ctx = ChapterRenderContext()
        ctx.highlighted = personalData.highlightedVerses(
            testament: history.testament, book: history.book,
            chapter: history.chapter)
        for mark in personalData.bookmarks
        where mark.isAt(testament: history.testament,
                        book: history.book,
                        chapter: history.chapter) {
            // A chapter-level flag sits at verse 1 (REQ-BM-17).
            ctx.bookmarkFlags[mark.verse ?? 1, default: []].append(mark)
        }
        var noteKeys: [Int: [String]] = [:]
        for key in personalData.verseNotes.keys {
            guard let parsed = NoteKey.parse(key),
                  parsed.testament == history.testament,
                  parsed.book == history.book,
                  parsed.chapter == history.chapter else { continue }
            noteKeys[parsed.verse, default: []].append(key)
            ctx.noteCoverage.formUnion(parsed.scope)
        }
        let hasBookNote = personalData.bookNote(
            forKey: currentBookNoteKey) != nil
        let hasChapterNote = personalData.chapterNote(
            forKey: currentChapterNoteKey) != nil
        var flagVerses = Set(noteKeys.keys)
        flagVerses.insert(1)
        for verse in flagVerses {
            ctx.noteFlags[verse] = NoteFlagLogic.flags(
                isBookStart: history.chapter == 1 && verse == 1,
                isChapterStart: verse == 1,
                hasBookNote: hasBookNote,
                hasChapterNote: hasChapterNote,
                verseNoteKeys: noteKeys[verse] ?? [])
        }
        return ctx
    }

    private func attributedVerse(number: Int, text: String,
                                 ctx: ChapterRenderContext)
        -> AttributedString
    {
        var out = attributedVerseNumber(number)
        out += attributedMarks(for: number, ctx: ctx)
        out += AttributedString(" ")
        out += AttributedString(text)
        // Invisible verse:// link makes the verse tappable for selection
        // without changing how it renders. Runs that already have a link
        // (the note flags) keep theirs.
        applyVerseLink(to: &out, verse: number)
        applyRedLetters(to: &out, verse: number, ctx: ctx)
        applyHighlight(to: &out, verse: number, ctx: ctx)
        applyRedLetterHighlight(to: &out, verse: number, ctx: ctx)
        applySelectionHighlight(to: &out, verse: number)
        applyNoteUnderline(to: &out, verse: number, ctx: ctx)
        insertSpeakerLabels(into: &out, verse: number, ctx: ctx)
        return out
    }

    /// One speaker label (REQ-RS-8): gray and italic in the
    /// reading serif, the words exactly as the version
    /// provides them.
    private func speakerLabelRun(_ text: String) -> AttributedString {
        var run = AttributedString(text)
        run.font = .system(size: personalData.fontSize, design: .serif).italic()
        run.foregroundColor = .secondary
        return run
    }

    /// Speaker labels (REQ-RS-8) go in after every other
    /// painter: the span painters index into the verse text
    /// and the labels are not part of it. A label run carries
    /// the verse link itself (applyVerseLink has already run)
    /// and the band background the whole-verse painters laid
    /// down, so a highlighted or selected verse's band runs
    /// unbroken through its labels. Labels take no note
    /// underline — they are apparatus, not verse text.
    private func insertSpeakerLabels(into attr: inout AttributedString,
                                     verse: Int,
                                     ctx: ChapterRenderContext) {
        guard let labels = speakerLabels[verse] else { return }
        let prefix = ctx.prefixLength(verse)
        for label in labels.reversed() {
            let pos = prefix + label.offset
            guard pos <= attr.characters.count else { continue }
            let plain = String(attr.characters)
            var text = label.text
            if pos > 0,
               plain[plain.index(plain.startIndex, offsetBy: pos - 1)] != " " {
                text = " " + text
            }
            if pos < plain.count,
               plain[plain.index(plain.startIndex, offsetBy: pos)] != " " {
                text += " "
            }
            var run = speakerLabelRun(text)
            run.link = URL(string: "verse://\(verse)")
            run.underlineStyle = []
            if selectedVerses.contains(verse) {
                run.backgroundColor = UIColor(red: 0.53, green: 0.81, blue: 0.98, alpha: 0.55)
            } else if ctx.highlighted.contains(verse) {
                run.backgroundColor = UIColor(red: 1.0, green: 0.9, blue: 0.0, alpha: 0.65)
            }
            attr.insert(run, at: attr.index(attr.startIndex, offsetByCharacters: pos))
        }
    }

    /// A section heading ("subtitle", REQ-RS-5) as its own row in
    /// verse-by-verse mode: the reading serif, semibold, with
    /// its parallel reference inline after it.
    private func headingRow(_ heading: SectionHeading) -> some View {
        Text(attributedHeading(heading))
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A section heading as a semibold run in paragraph mode,
    /// its parallel reference inline after it: blue, no
    /// underline (style C, Eric Dec 27, 2026), tappable to
    /// open the referenced passage.
    private func attributedHeading(_ heading: SectionHeading) -> AttributedString {
        var out = AttributedString("")
        if !heading.text.isEmpty {
            var run = AttributedString(heading.text)
            run.font = .system(size: personalData.fontSize, design: .serif)
                .weight(.semibold)
            out += run
        }
        for (index, ref) in heading.parallelRefs.enumerated() {
            if index == 0, !heading.text.isEmpty {
                out += AttributedString(" ")
            }
            var run = AttributedString(ref.display)
            run.font = .system(size: personalData.fontSize, design: .serif)
                .weight(.semibold)
            if let target = ref.target,
               let url = ScriptureReferences.url(for: target) {
                run.foregroundColor = .blue
                run.underlineStyle = []
                run.link = url
            }
            out += run
        }
        return out
    }

    /// Whole chapter as one flowing paragraph (paragraph mode). Verse numbers
    /// stay inline; verses are joined with spaces. A verse with a section
    /// heading starts a new line block: heading on its own line, then
    /// the verse (REQ-RS-5).
    private func attributedParagraph(ctx: ChapterRenderContext) -> AttributedString {
        var out = AttributedString("")
        for (i, v) in verses.enumerated() {
            if let heading = headings[v.verse] {
                if i > 0 { out += AttributedString("\n\n") }
                out += attributedHeading(heading)
                out += AttributedString("\n")
            } else if i > 0 {
                out += paragraphJoin(after: verses[i - 1].verse, before: v.verse, ctx: ctx)
            }
            out += attributedVerse(number: v.verse, text: v.text, ctx: ctx)
        }
        return out
    }

    /// One Strong's number as small raised linked text, e.g. " H7225".
    /// Tapping opens the dictionary entry (handled via the openURL environment).
    private func attributedStrongsNumber(_ key: String) -> AttributedString {
        var num = AttributedString(" \(key)")
        num.font = .system(size: personalData.fontSize * 0.55, design: .serif)
        num.foregroundColor = .blue
        num.baselineOffset = personalData.fontSize * 0.22
        num.underlineStyle = .single
        num.link = URL(string: "strongs://\(key)")
        return num
    }

    /// Verse text from segments, with Strong's numbers after the segment
    /// they belong to. Segments concatenate directly (they already carry
    /// their spacing); numbers render small and raised.
    private func attributedVerseTokens(number: Int, tokens: [WordToken],
                                       ctx: ChapterRenderContext)
        -> AttributedString
    {
        var out = attributedVerseNumber(number)
        out += attributedMarks(for: number, ctx: ctx)
        out += AttributedString(" ")
        // Character ranges of the Jesus-speech tokens, for the
        // blue-gray highlight background (REQ-HL-2): the Strong's
        // numbers interspersed below shift the plain-text span
        // coordinates, so the ranges are tracked as the string is
        // built instead of read from jesusSpans.
        var jesusRanges: [(start: Int, end: Int)] = []
        var labelRanges: [(start: Int, end: Int)] = []
        /// Where the verse's first text character lands, for
        /// the number prefix's background (REQ-HL-2).
        var firstTextStart: Int? = nil
        var cursor = out.characters.count
        // Speaker labels (REQ-RS-8) are placed as the string
        // is built, like the Jesus ranges: a label heads the
        // speech that follows it, so it goes in before the
        // token that carries that speech. Label offsets index
        // into the plain verse text, which the tokens
        // concatenate to exactly, so a plain-text cursor
        // locates each one.
        let labels = speakerLabels[number] ?? []
        var nextLabel = 0
        var plainCursor = 0
        var previousText = ""
        for token in tokens {
            while nextLabel < labels.count, labels[nextLabel].offset <= plainCursor {
                var text = labels[nextLabel].text
                if plainCursor > 0, !previousText.hasSuffix(" ") { text = " " + text }
                if !token.text.hasPrefix(" ") { text += " " }
                out += speakerLabelRun(text)
                labelRanges.append((start: cursor, end: cursor + text.count))
                cursor += text.count
                nextLabel += 1
            }
            var seg = AttributedString(token.text)
            if personalData.showRedLetters, token.isJesusSpeech {
                seg.foregroundColor = Self.redLetterColor
                seg.font = .system(size: personalData.fontSize, design: .serif).weight(.bold)
                jesusRanges.append((start: cursor,
                                    end: cursor + token.text.count))
            }
            if firstTextStart == nil { firstTextStart = cursor }
            out += seg
            cursor += token.text.count
            for key in token.strongs {
                out += attributedStrongsNumber(key)
                cursor += " \(key)".count
            }
            plainCursor += token.text.count
            previousText = token.text
        }
        while nextLabel < labels.count {
            var text = labels[nextLabel].text
            if plainCursor > 0, !previousText.hasSuffix(" ") { text = " " + text }
            out += speakerLabelRun(text)
            labelRanges.append((start: cursor, end: cursor + text.count))
            cursor += text.count
            nextLabel += 1
        }
        // Verse link skips the Strong's numbers and the verse number (already linked).
        applyVerseLink(to: &out, verse: number)
        applyHighlight(to: &out, verse: number, ctx: ctx)
        if ctx.highlighted.contains(number) {
            for range in jesusRanges {
                guard range.start < range.end,
                      range.end <= out.characters.count else { continue }
                let r = out.index(out.startIndex, offsetByCharacters: range.start)
                    ..< out.index(out.startIndex, offsetByCharacters: range.end)
                out[r].backgroundColor = Self.redLetterHighlightColor
            }
            // The number prefix takes the speech background
            // when the verse's first character is Jesus speech
            // (REQ-HL-2), as in the plain path.
            if let first = jesusRanges.first,
               first.start == firstTextStart {
                let prefix = ctx.prefixLength(number)
                let r = out.index(out.startIndex, offsetByCharacters: 0)
                    ..< out.index(out.startIndex, offsetByCharacters: prefix)
                out[r].backgroundColor = Self.redLetterHighlightColor
            }
        }
        applySelectionHighlight(to: &out, verse: number)
        applyNoteUnderline(to: &out, verse: number, ctx: ctx)
        // Labels are apparatus, not verse text: they take no
        // note underline (the plain path inserts them after
        // the underline painter; here their ranges are cleared
        // instead).
        for range in labelRanges {
            guard range.start < range.end,
                  range.end <= out.characters.count else { continue }
            let r = out.index(out.startIndex, offsetByCharacters: range.start)
                ..< out.index(out.startIndex, offsetByCharacters: range.end)
            out[r].underlineStyle = []
        }
        return out
    }

    /// Whole chapter as one flowing paragraph from word tokens.
    /// Section headings break the flow exactly as in
    /// `attributedParagraph()` (REQ-RS-5).
    private func attributedParagraphTokens(ctx: ChapterRenderContext) -> AttributedString {
        var out = AttributedString("")
        for (i, v) in verseTokens.enumerated() {
            if let heading = headings[v.verse] {
                if i > 0 { out += AttributedString("\n\n") }
                out += attributedHeading(heading)
                out += AttributedString("\n")
            } else if i > 0 {
                out += paragraphJoin(after: verseTokens[i - 1].verse, before: v.verse, ctx: ctx)
            }
            out += attributedVerseTokens(number: v.verse, tokens: v.tokens, ctx: ctx)
        }
        return out
    }

    /// The raised verse number prefix shared by both verse renderers.
    private func attributedVerseNumber(_ number: Int) -> AttributedString {
        var num = AttributedString("\(number) ")
        num.font = .system(size: personalData.fontSize * 0.65, design: .serif)
        num.foregroundColor = .secondary
        num.baselineOffset = personalData.fontSize * 0.25
        return num
    }

    /// The marks after a verse number: bookmark flags
    /// (REQ-BM-17), then note marks (REQ-NT-5), with a
    /// regular space between the groups when both are
    /// present — adjacent, SwiftUI's font fallback shrinks
    /// the ❐, which is not in the reading serif and borrows
    /// the larger Zapf Dingbats square only when separated
    /// from a flag (device-diagnosed Dec 11, 2026).
    private func attributedMarks(for verse: Int,
                                 ctx: ChapterRenderContext)
        -> AttributedString
    {
        var out = attributedBookmarkFlags(for: verse, ctx: ctx)
        let notes = attributedNoteFlags(for: verse, ctx: ctx)
        if !out.characters.isEmpty && !notes.characters.isEmpty {
            out += AttributedString(" ")
        }
        out += notes
        return out
    }

    /// The bookmark flags after a verse number (REQ-BM-17):
    /// one ⚑ per bookmark pointing at the verse, each in its
    /// bookmark's color — a chapter-level bookmark's flag
    /// sits at verse 1 — drawn at the reading size, on the
    /// text's baseline, before the note marks (REQ-NT-5).
    private func attributedBookmarkFlags(for verse: Int,
                                         ctx: ChapterRenderContext)
        -> AttributedString
    {
        var out = AttributedString("")
        for mark in ctx.bookmarkFlags[verse] ?? [] {
            var run = AttributedString("⚑")
            run.font = .system(size: personalData.fontSize, design: .serif)
            run.foregroundColor = mark.color
            run.underlineStyle = []
            out += run
        }
        return out
    }

    /// The note marks after a verse number (REQ-NT-5): one blue
    /// ❐ per note covering the verse — its own note, plus the
    /// chapter's at verse 1 and the book's at chapter 1 verse 1 —
    /// each tappable to open its note (REQ-NT-6). The marks are
    /// drawn at the reading size, on the text's baseline.
    private func attributedNoteFlags(for verse: Int,
                                     ctx: ChapterRenderContext)
        -> AttributedString
    {
        var out = AttributedString("")
        for flag in ctx.noteFlags[verse] ?? [] {
            var run = AttributedString("❐")
            run.font = .system(size: personalData.fontSize, design: .serif)
            run.foregroundColor = .blue
            run.underlineStyle = []
            switch flag {
            case .book:
                run.link = URL(string: "note://book")
            case .chapter:
                run.link = URL(string: "note://chapter")
            case .verse(let key):
                run.link = URL(string: "note://verse/\(key)")
            }
            out += run
        }
        return out
    }

    /// Dotted underline in the flag's blue under the
    /// text of a verse a verse-level note covers (REQ-NT-23), in addition
    /// to the flag itself. Only the text is underlined — never
    /// the verse number or the flags. Runs after every other
    /// painter: applyVerseLink clears underline styles, so an
    /// underline set earlier would be wiped.
    private func applyNoteUnderline(to attr: inout AttributedString,
                                    verse: Int,
                                    ctx: ChapterRenderContext) {
        guard ctx.noteCoverage.contains(verse) else { return }
        let prefix = ctx.prefixLength(verse)
        guard prefix < attr.characters.count else { return }
        let r = attr.index(attr.startIndex, offsetByCharacters: prefix)
            ..< attr.endIndex
        // The SwiftUI line style, set natively: the earlier
        // build set an NSUnderlineStyle [.thick, .patternDot],
        // whose thickness Text.LineStyle cannot represent —
        // the conversion fails and SwiftUI Text drops the
        // underline entirely (the Nov 30 regression).
        attr[r].underlineStyle = Text.LineStyle(pattern: .dot,
                                                color: .blue)
    }

    // MARK: - Verse picker (invisible links; rendering unchanged)

    /// Sets an invisible verse://N link on every run without one, so the
    /// verse is tappable for selection. Link styling is neutralized
    /// (no underline, normal colors) so rendering is pixel-identical.
    private func applyVerseLink(to attr: inout AttributedString, verse: Int) {
        let url = URL(string: "verse://\(verse)")
        struct Item { let range: Range<AttributedString.Index>; let hasColor: Bool }
        let items = attr.runs.compactMap { run -> Item? in
            guard run.link == nil else { return nil }
            return Item(range: run.range, hasColor: run.foregroundColor != nil)
        }
        for item in items {
            attr[item.range].link = url
            attr[item.range].underlineStyle = []
            if !item.hasColor {
                attr[item.range].foregroundColor = .primary
            }
        }
    }

    /// Light sky blue background on a selected verse.
    private func applySelectionHighlight(to attr: inout AttributedString, verse: Int) {
        guard selectedVerses.contains(verse) else { return }
        attr.backgroundColor = UIColor(red: 0.53, green: 0.81, blue: 0.98, alpha: 0.55)
    }

    /// The verses of the chapter being read that carry a
    /// highlight — made in any version (REQ-HL-2).
    private var highlightedInChapter: Set<Int> {
        personalData.highlightedVerses(testament: history.testament,
                                       book: history.book,
                                       chapter: history.chapter)
    }

    /// Red-letter color (REQ-RL-3): the classic deep red on light
    /// backgrounds, brighter on dark so it stays readable.
    private static let redLetterColor = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.42, blue: 0.36, alpha: 1)
            : UIColor(red: 0.76, green: 0.09, blue: 0.07, alpha: 1)
    })

    /// Background for Jesus's words inside a highlighted verse
    /// (REQ-HL-2): a blue-gray instead of the verse's bright
    /// yellow — red on that yellow is low-contrast. Light on
    /// light backgrounds, deeper on dark, in the same dynamic
    /// pattern as redLetterColor.
    private static let redLetterHighlightColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.16, green: 0.23, blue: 0.38, alpha: 0.95)
            : UIColor(red: 0.78, green: 0.86, blue: 0.99, alpha: 0.9)
    }

    /// Paints the verse's Jesus-speech spans red and bold
    /// (REQ-RL-3). Spans are character offsets into the verse text;
    /// the number prefix is skipped exactly as in applyHighlight.
    /// No-op when the setting is off or the version's module
    /// carries no speech tags for the verse (REQ-RL-1).
    private func applyRedLetters(to attr: inout AttributedString, verse: Int,
                                 ctx: ChapterRenderContext) {
        guard personalData.showRedLetters, let spans = jesusSpans[verse] else { return }
        let prefix = ctx.prefixLength(verse)
        for span in spans {
            let start = prefix + span.start
            let end = prefix + span.end
            guard start < end, end <= attr.characters.count else { continue }
            let r = attr.index(attr.startIndex, offsetByCharacters: start)
                ..< attr.index(attr.startIndex, offsetByCharacters: end)
            attr[r].foregroundColor = Self.redLetterColor
            attr[r].font = .system(size: personalData.fontSize, design: .serif).weight(.bold)
        }
    }

    /// The space joining two verses in a paragraph: painted
    /// with the selection's sky blue when both neighbors are
    /// selected, and with the highlight yellow when both are
    /// highlighted, so the band runs unbroken from the first
    /// verse's number through the last verse's text
    /// (REQ-VP-1, REQ-HL-2). The blue wins, as it does on the
    /// verses themselves: a verse both highlighted and
    /// selected renders blue.
    private func paragraphJoin(after previous: Int, before next: Int,
                               ctx: ChapterRenderContext)
        -> AttributedString
    {
        var join = AttributedString(" ")
        if selectedVerses.contains(previous),
           selectedVerses.contains(next) {
            join.backgroundColor = UIColor(red: 0.53, green: 0.81, blue: 0.98, alpha: 0.55)
        } else if ctx.highlighted.contains(previous),
                  ctx.highlighted.contains(next) {
            join.backgroundColor = UIColor(red: 1.0, green: 0.9, blue: 0.0, alpha: 0.65)
        }
        return join
    }

    /// Bright yellow background on a highlighted verse
    /// (REQ-HL-2): the whole verse — its number, its bookmark
    /// flags, its note marks, the spaces around the number,
    /// and its text — so
    /// consecutive highlighted verses read as one band. The
    /// marks keep their blue foreground on the band, so a
    /// noted verse stays visible; the selection's sky blue,
    /// applied after this, covers the yellow while the verse
    /// is selected.
    private func applyHighlight(to attr: inout AttributedString, verse: Int,
                                ctx: ChapterRenderContext) {
        guard ctx.highlighted.contains(verse) else { return }
        let yellow = UIColor(red: 1.0, green: 0.9, blue: 0.0, alpha: 0.65)
        // The whole string joins the band: the number run, the
        // note flags, the separator space, and the text. Only
        // the background is painted, so the flags keep their
        // blue foreground.
        let prefix = ctx.prefixLength(verse)
        guard attr.characters.count > prefix else { return }
        attr.backgroundColor = yellow
    }

    /// Repaints the background of a highlighted verse's
    /// Jesus-speech spans with redLetterHighlightColor (REQ-HL-2),
    /// over the yellow applyHighlight laid down. Same span
    /// coordinates applyRedLetters uses. No-op when the verse is
    /// not highlighted, red letters are off, or the verse carries
    /// no speech spans. When the verse's first character is
    /// Jesus speech, the number prefix takes the same
    /// background, so the band's head matches the text it
    /// introduces; a verse opening in narration keeps the
    /// yellow head.
    private func applyRedLetterHighlight(to attr: inout AttributedString,
                                         verse: Int,
                                         ctx: ChapterRenderContext) {
        guard ctx.highlighted.contains(verse),
              personalData.showRedLetters,
              let spans = jesusSpans[verse] else { return }
        let prefix = ctx.prefixLength(verse)
        for span in spans {
            let start = prefix + span.start
            let end = prefix + span.end
            guard start < end, end <= attr.characters.count else { continue }
            let r = attr.index(attr.startIndex, offsetByCharacters: start)
                ..< attr.index(attr.startIndex, offsetByCharacters: end)
            attr[r].backgroundColor = Self.redLetterHighlightColor
        }
        if HighlightLogic.numberPrefixUsesSpeechBackground(spans: spans) {
            let r = attr.index(attr.startIndex, offsetByCharacters: 0)
                ..< attr.index(attr.startIndex, offsetByCharacters: prefix)
            attr[r].backgroundColor = Self.redLetterHighlightColor
        }
    }

    /// The selection bar's Marker action (REQ-HL-1): records
    /// the selected verses as highlights made in the version
    /// being read, then clears the selection so the yellow shows.
    private func highlightSelection() {
        personalData.addHighlight(testament: history.testament,
                                  book: history.book,
                                  chapter: history.chapter,
                                  verses: selectedVerses,
                                  version: history.version.id)
        selectedVerses = []
    }

    /// Whether every selected verse already carries a highlight:
    /// the bar's Marker then removes instead of adding (the
    /// label stays "Marker" in both states, REQ-HL-1).
    private var selectionFullyHighlighted: Bool {
        !selectedVerses.isEmpty
            && selectedVerses.isSubset(of: highlightedInChapter)
    }

    /// The selection bar's Marker action on a fully highlighted
    /// selection (REQ-HL-1): removes
    /// the selected verses from the chapter's highlights — spans
    /// shrink or split as needed — then clears the selection.
    private func unhighlightSelection() {
        personalData.removeHighlight(testament: history.testament,
                                     book: history.book,
                                     chapter: history.chapter,
                                     verses: selectedVerses)
        selectedVerses = []
    }

    /// The target of the selection bar's Bookmark action
    /// (REQ-BM-13): the selected verse — the first (anchor)
    /// verse when several are selected, as notes anchor. A
    /// selection never targets the chapter as a whole: a
    /// chapter bookmark is a separate target, assigned from
    /// the reading area's menu, so it neither lights this
    /// button nor is removed by it.
    private var selectionTargetVerse: Int? {
        BookmarkTargetLogic.bookmarkTarget(selectedVerses: selectedVerses)
    }

    /// Whether the clipboard still holds this selection's
    /// copied text: the bar's Copy glyph then shows filled,
    /// in the same yellow as Marker's active state (the
    /// Bookmark button's filled-and-yellow pattern).
    /// Changing the selection, or copying anything else,
    /// clears it.
    private var selectionCopied: Bool {
        guard !selectedVerses.isEmpty,
              let lastCopiedString else { return false }
        return UIPasteboard.general.string == lastCopiedString
            && lastCopiedString == selectionClipboardString()
    }

    /// Whether any note covers the selection's context — a
    /// verse note covering a selected verse, the chapter
    /// note, or the book note (the coverage the note flags
    /// in the text are drawn from): the bar's Note glyph
    /// then carries the same yellow tint.
    private var selectionHasNotes: Bool {
        guard !selectedVerses.isEmpty else { return false }
        if personalData.bookNote(forKey: currentBookNoteKey) != nil {
            return true
        }
        if personalData.chapterNote(forKey: currentChapterNoteKey) != nil {
            return true
        }
        return selectedVerses.contains { verse in
            !personalData.verseNoteKeys(
                testament: history.testament, book: history.book,
                chapter: history.chapter, verse: verse).isEmpty
        }
    }

    /// The selection bar's Bookmark action on an already
    /// bookmarked target (REQ-BM-13), once its confirmation
    /// is given: deletes the bookmark(s) there, then clears
    /// the selection.
    private func unmarkSelection(target: AssignTarget) {
        for mark in personalData.bookmarks where
            mark.isAt(testament: history.testament, book: history.book,
                      chapter: history.chapter,
                      verse: target.verse) {
            personalData.deleteBookmark(mark)
        }
        selectedVerses = []
    }

    /// The bottom control: the chapter navigation and — while
    /// verses are selected — the selection actions, all in ONE
    /// horizontally scrollable row inside a capsule (Nov 9,
    /// 2026). It replaces the system bottom toolbar, whose
    /// height and scrolling iOS owns (a second row spilled out
    /// of it, and it cannot scroll): as a custom safe-area inset
    /// the row holds every control at once and scrolls the
    /// overflow. When a selection appears, the row scrolls the
    /// actions into view. The capsule hugs the row's width —
    /// measured as the row lays out and capped at the screen
    /// width — so an unselected chapter shows a small centered
    /// pill instead of a full-width bar with empty space. Its
    /// ultra-thin-material background is drawn at 75% opacity,
    /// because the material alone still reads as a solid bar
    /// over the page, while full transparency left the controls
    /// with too little contrast against the text showing
    /// through. The capsule does not change height when the
    /// selection actions appear — the row height is constant
    /// for a given Text Size — and the icons and row height
    /// scale with the phone's Text Size via ScaledMetric
    /// (19pt icons in a 28pt row at the default size), not
    /// hard-coded constants (Nov 9, 2026).
    /// Starts read-aloud for the chapter on screen (REQ-RA-3):
    /// from the first selected verse when verses are selected,
    /// otherwise from verse 1.
    private func startSpeech() {
        let style = personalData.voiceStyle(
            forPrimaryLanguage: SpeechText.primaryLanguage(
                history.version.language))
        speech.speak(verses: verses,
                     startingVerse: selectedVerses.min(),
                     language: history.version.language,
                     repeatChapter: personalData.repeatChapter,
                     gender: SpeechText.GenderPreference(
                         rawValue: style.gender) ?? .automatic,
                     pickedVoiceID: style.voiceID.isEmpty
                         ? nil : style.voiceID,
                     speedPercent: style.speedPercent,
                     pauseSeconds: style.pauseSeconds)
    }

    private var bottomControl: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    // Read-aloud (REQ-RA-2): at the left of the
                    // chapter controls, set off by the same
                    // divider the selection actions use. The
                    // speaker shows only when iOS has a voice
                    // for this version's language (REQ-RA-1);
                    // while reading, pause/play and stop take
                    // its place (REQ-RA-5).
                    if speech.state != .idle {
                        Button {
                            if speech.state == .speaking { speech.pause() }
                            else { speech.resume() }
                        } label: {
                            Label(speech.state == .speaking ? "Pause" : "Resume",
                                  systemImage: speech.state == .speaking ? "pause.fill" : "play.fill")
                        }
                        .labelStyle(.iconOnly)
                        Button { speech.stop() } label: {
                            Label("Stop", systemImage: "stop.fill")
                        }
                        .labelStyle(.iconOnly)
                        Rectangle()
                            .fill(Color.secondary.opacity(0.4))
                            .frame(width: 1, height: bottomRowHeight * 22 / 28)
                    } else if SpeechService.isSupported(language: history.version.language) {
                        Button { startSpeech() } label: {
                            Label("Read Aloud", systemImage: "speaker.wave.3")
                        }
                        .labelStyle(.iconOnly)
                        Rectangle()
                            .fill(Color.secondary.opacity(0.4))
                            .frame(width: 1, height: bottomRowHeight * 22 / 28)
                    }
                    Button { turnChapter(by: -1) } label: {
                        Label("Previous", systemImage: "chevron.left")
                    }
                    .labelStyle(.iconOnly)
                    if history.chapterCount > 0 {
                        Menu {
                            Picker("Chapter", selection: chapterPickerSelection) {
                                ForEach(1...history.chapterCount, id: \.self) { c in
                                    Text("\(c)").tag(c)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text("\(history.chapter) / \(history.chapterCount)")
                                Image(systemName: "chevron.down")
                            }
                            // The buttons' accent blue, a little
                            // dimmer (Nov 9, 2026) — the secondary
                            // gray washed out against the text
                            // showing through the capsule. The
                            // chapter numbers use the callout
                            // style — 16pt at the default Text
                            // Size, up from caption — and, like
                            // caption, it scales with the phone's
                            // Text Size rather than a hard-coded
                            // number.
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Color.accentColor.opacity(0.75))
                        }
                    } else {
                        Text("\(history.chapter) / \(history.chapterCount)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(Color.accentColor.opacity(0.75))
                    }
                    Button { turnChapter(by: 1) } label: {
                        Label("Next", systemImage: "chevron.right")
                    }
                    .labelStyle(.iconOnly)
                    // Auxiliary panel toggle, next to the chapter
                    // controls (REQ-AP-1): an up arrow when the panel
                    // is collapsed, a down arrow when it is open.
                    // No toggle in iPad landscape, where the panel
                    // is always shown (REQ-IP-1); iPad portrait
                    // collapses like iPhone (Dec 28, 2026).
                    if !sideBySide {
                        Button { panelCollapsed.toggle() } label: {
                            Label(panelCollapsed ? "Show Panel" : "Hide Panel",
                                  systemImage: panelCollapsed ? "chevron.up" : "chevron.down")
                        }
                        .labelStyle(.iconOnly)
                    }
                    // Search (REQ-SE-1), next to the panel toggle.
                    Button { showingSearch = true } label: {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .labelStyle(.iconOnly)
                    Rectangle()
                        .fill(Color.secondary.opacity(0.4))
                        .frame(width: 1, height: bottomRowHeight * 22 / 28)
                    // Bookmark/note are always present and
                    // resolve their target at tap time —
                    // selection's first verse, else the
                    // chapter (Dec 21, 2026). One button
                    // each, never swapped: a tap during the
                    // selection animation can't hit an
                    // outgoing chapter button (Dec 23, 2026).
                    bottomActionButtons
                }
                .font(.system(size: bottomIconSize))
                .frame(height: bottomRowHeight)
                .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) {
                    bottomRowWidth = $0
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
            }
            .frame(width: bottomCapsuleWidth)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .opacity(0.75)
            }
            .overlay {
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
            }
            .padding(.top, 6)
            .padding(.bottom, 6)
            .onChange(of: selectedVerses.isEmpty) {
                if !selectedVerses.isEmpty {
                    withAnimation {
                        proxy.scrollTo("selectionActions", anchor: .center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.25), value: selectedVerses.isEmpty)
    }

    /// The capsule's width: the row's measured width plus its
    /// horizontal padding (18 + 18), capped at the screen width
    /// minus margins — the capsule hugs its content and only
    /// stops growing at the point where the row must scroll.
    /// Nil until the row has been measured (no constraint).
    private var bottomCapsuleWidth: CGFloat? {
        guard bottomRowWidth > 0, viewWidth > 0 else { return nil }
        return min(bottomRowWidth + 36, viewWidth - 24)
    }

    /// The selection action buttons (Copy / Bookmark / Marker /
    /// Note / Compare / Close) as a fragment of the bottom
    /// control's row. Icon-only — state is carried by the
    /// glyphs: a filled bookmark when a bookmark already sits at
    /// the selection's target, a yellow highlighter when every
    /// selected verse already carries a highlight. The same
    /// yellow tints the filled bookmark, the Note glyph when a
    /// note covers the selection's context, and the Copy glyph
    /// — filled — while the clipboard holds the selection's
    /// copied text.
    /// Tapping toggles, exactly as the old text bar did;
    /// VoiceOver keeps the actions' names.
    private var chapterHasNote: Bool {
        personalData.chapterNote(forKey: currentChapterNoteKey) != nil
    }

    /// The bottom row's action buttons. Bookmark and note
    /// are single buttons present with or without a
    /// selection, resolving their target at tap time from
    /// the current selection (first selected verse, else
    /// the chapter) — never swapped views, so a quick tap
    /// right after selecting can't land on an outgoing
    /// chapter button (Dec 23, 2026). Copy/Marker/Compare/
    /// Close appear only with a selection, around them, in
    /// the established order. Yellow/filled state follows
    /// whichever target is current.
    @ViewBuilder
    private var bottomActionButtons: some View {
        if !selectedVerses.isEmpty {
            Button { copySelectedVerses() } label: {
                if selectionCopied {
                    Image(systemName: "square.fill.on.square.fill")
                        .foregroundStyle(Color.yellow)
                } else {
                    Image(systemName: "square.on.square")
                }
            }
            .accessibilityLabel("Copy")
            .id("selectionActions")
        }
        bookmarkButton
        if !selectedVerses.isEmpty {
            if selectionFullyHighlighted {
                Button { unhighlightSelection() } label: {
                    Image(systemName: "highlighter")
                        .foregroundStyle(Color.yellow)
                }
                .accessibilityLabel("Marker")
            } else {
                Button { highlightSelection() } label: {
                    Image(systemName: "highlighter")
                }
                .accessibilityLabel("Marker")
            }
        }
        noteButton
        if !selectedVerses.isEmpty {
            Button { showingCompare = true } label: {
                Image(systemName: "rectangle.split.2x1")
            }
            .accessibilityLabel("Compare")
            Button { selectedVerses = [] } label: {
                Image(systemName: "xmark")
            }
            .accessibilityLabel("Close")
        }
    }

    /// Whether a bookmark sits at the current target: the
    /// selection's first verse, or the chapter (verse nil)
    /// with no selection.
    private var currentTargetBookmarked: Bool {
        personalData.bookmarks.contains {
            $0.isAt(testament: history.testament, book: history.book,
                    chapter: history.chapter, verse: selectionTargetVerse)
        }
    }

    @ViewBuilder
    private var bookmarkButton: some View {
        if currentTargetBookmarked {
            Button {
                confirmingUnmark = AssignTarget(
                    verse: BookmarkTargetLogic.bookmarkTarget(
                        selectedVerses: selectedVerses))
            } label: {
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(Color.yellow)
            }
            .accessibilityLabel("Bookmark")
            .confirmationDialog(
                "Remove this bookmark?",
                isPresented: Binding(
                    get: { confirmingUnmark != nil },
                    set: { if !$0 { confirmingUnmark = nil } }),
                titleVisibility: .visible,
                presenting: confirmingUnmark)
            { target in
                Button("Delete", role: .destructive) {
                    unmarkSelection(target: target)
                }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                if let verse = target.verse {
                    Text("The bookmark at \(history.bookTitle) "
                        + "\(history.chapter):\(verse) will be removed.")
                } else {
                    Text("The bookmark at \(history.bookTitle) "
                        + "\(history.chapter) will be removed.")
                }
            }
        } else {
            Button {
                assignTarget = AssignTarget(
                    verse: BookmarkTargetLogic.bookmarkTarget(
                        selectedVerses: selectedVerses))
            } label: {
                Image(systemName: "bookmark")
            }
            .accessibilityLabel("Bookmark")
        }
    }

    private var noteButton: some View {
        Button {
            if selectedVerses.isEmpty {
                openChapterNoteEditor()
            } else {
                openNoteEditorForSelection()
            }
        } label: {
            if selectedVerses.isEmpty ? chapterHasNote
                : selectionHasNotes {
                Image(systemName: "square.and.pencil")
                    .foregroundStyle(Color.yellow)
            } else {
                Image(systemName: "square.and.pencil")
            }
        }
        .accessibilityLabel("Note")
    }

    private func toggleSelection(_ verse: Int) {
        if selectedVerses.contains(verse) {
            selectedVerses.remove(verse)
        } else {
            selectedVerses.insert(verse)
        }
    }

    /// Copies the selected verses as "Book Chapter:1, 3" + "1 text" lines.
    /// The selected verses' text: a single verse plain, multiple verses
    /// numbered ("1 text 2 text").
    private func selectionVerseText() -> String {
        let sorted = selectedVerses.sorted()
        let single = sorted.count == 1
        let included = sorted.compactMap { v -> (verse: Int, text: String)? in
            guard let text = verses.first(where: { $0.verse == v })?.text else { return nil }
            return (v, single ? text : "\(v) \(text)")
        }
        // An ellipsis marks each gap between non-consecutive
        // verses (REQ-CP-6): "4 text ... 6 text". Copy and the
        // note seed share this text, so both show the gaps.
        var segments: [String] = []
        for (index, part) in included.enumerated() {
            if index > 0, part.verse > included[index - 1].verse + 1 {
                segments.append("...")
            }
            segments.append(part.text)
        }
        return segments.joined(separator: " ")
    }

    /// The clipboard format for the current selection:
    /// "\"verse text\" Book Chapter:Verses Version". Copy uses it
    /// verbatim; a new note is seeded with it (plus a newline).
    private func selectionClipboardString() -> String {
        let sorted = selectedVerses.sorted()
        let ref = "\(history.bookTitle) \(history.chapter):\(verseListString(sorted))"
        return "\"\(selectionVerseText())\" \(ref) \(history.version.id)"
    }

    private func copySelectedVerses() {
        guard !selectedVerses.isEmpty else { return }
        let text = selectionClipboardString()
        UIPasteboard.general.string = text
        lastCopiedString = text
    }

    /// [1,2,3,5] -> "1-3, 5"
    private func verseListString(_ verses: [Int]) -> String {
        var parts: [String] = []
        var start = verses[0]
        var prev = verses[0]
        for v in verses.dropFirst() {
            if v == prev + 1 {
                prev = v
            } else {
                parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
                start = v
                prev = v
            }
        }
        parts.append(start == prev ? "\(start)" : "\(start)-\(prev)")
        return parts.joined(separator: ", ")
    }

    // MARK: - Verse notes

    private func openNoteEditor(forKey key: String) {
        noteEditorItem = NoteEditorItem(
            id: key,
            verse: NoteKey.parse(key)?.verse ?? 1,
            reference: noteReference(forKey: key),
            initialText: personalData.verseNote(forKey: key) ?? "",
            seedText: "\(history.bookTitle) \(history.chapter)\n")
    }

    /// Notes from the selection bar are identified by the whole
    /// selection (REQ-NT-22): the editor opens the note whose
    /// scope exactly matches it — anchored at the first selected
    /// verse — and starts a new note when none does. A new note
    /// is seeded with the selection in the clipboard format.
    private func openNoteEditorForSelection() {
        guard let first = selectedVerses.min() else { return }
        let sorted = selectedVerses.sorted()
        let key = personalData.verseNoteKey(
            testament: history.testament, book: history.book,
            chapter: history.chapter, verse: first, scope: sorted)
        noteEditorItem = NoteEditorItem(
            id: key,
            verse: first,
            reference: noteReference(forKey: key),
            initialText: personalData.verseNote(forKey: key) ?? "",
            seedText: selectionClipboardString() + "\n")
    }

    private func noteReference(forKey key: String) -> String {
        // A note taken on several verses titles itself with its
        // whole scope (REQ-NT-22).
        guard let parsed = NoteKey.parse(key) else {
            return "\(history.bookTitle) \(history.chapter)"
        }
        guard parsed.scope.count > 1 else {
            return "\(history.bookTitle) \(history.chapter):\(parsed.verse)"
        }
        return "\(history.bookTitle) \(history.chapter):\(verseListString(parsed.scope))"
    }

    /// The storage key of the current chapter's chapter-level note
    /// (REQ-NT-14).
    private var currentChapterNoteKey: String {
        personalData.chapterNoteKey(testament: history.testament,
                                    book: history.book,
                                    chapter: history.chapter)
    }

    /// A chapter note is scoped to the whole chapter (REQ-NT-14): it
    /// lives in the chapter-notes store, not on any verse.
    private func openChapterNoteEditor() {
        showingChapterNoteEditor = true
    }

    /// The storage key of the current book's book-level note.
    private var currentBookNoteKey: String {
        personalData.bookNoteKey(testament: history.testament,
                                 book: history.book)
    }

    /// A book note is scoped to the whole book: it lives in the
    /// book-notes store, not on any verse. Its flag sits at
    /// chapter 1 verse 1 (REQ-NT-5).
    private func openBookNoteEditor() {
        showingBookNoteEditor = true
    }

    private func load() async {
        loadError = nil
        dwellTask?.cancel()
        do {
            // One parse for the whole chapter, into locals,
            // assigned once: one render per chapter turn.
            // Tokens/spans load only when their settings are on.
            let bundle = try await history.version.loadChapterBundle(
                testament: history.testament, book: history.book,
                chapter: history.chapter,
                includeTokens: useStrongs,
                includeJesusSpans: personalData.showRedLetters)
            guard !bundle.verses.isEmpty else {
                loadError = "This chapter has no text in this version."
                return
            }
            // A fast chapter flip cancels this task; never let
            // a stale load overwrite the newer chapter.
            guard !Task.isCancelled else { return }
            verses = bundle.verses
            verseTokens = bundle.tokens
            jesusSpans = bundle.jesusSpans
            headings = bundle.headings
            speakerLabels = bundle.speakerLabels
            loadedChapterKey = chapterKey
            personalData.savePosition(ReadingPosition(testament: history.testament,
                                                      book: history.book,
                                                      chapter: history.chapter),
                                      for: history.version.id)
            personalData.saveLastReading(moduleID: history.version.id,
                                          testament: history.testament,
                                          book: history.book,
                                          chapter: history.chapter)
            // Recents records a chapter only after it has been
            // read for 60 seconds (REQ-HI-1): the dwell timer
            // records the visit if the user is still on this
            // chapter when it fires, and turning chapters restarts
            // it, so chapters flipped through quickly are never
            // recorded. Bookmark jumps follow the same rule
            // (REQ-HI-6).
            startDwellTimer(for: chapterKey)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// The ladder slice (of 20) at a verse's share of the
    /// chapter's text length — the approximate scroll target for
    /// a verse jump in paragraph mode (REQ-NT-21). Nil when the
    /// verse isn't in the loaded chapter.
    private func paragraphAnchorIndex(for verse: Int) -> Int? {
        guard verses.contains(where: { $0.verse == verse }) else { return nil }
        var total = 0
        var before = 0
        for v in verses {
            if v.verse < verse { before += v.text.count }
            total += v.text.count
        }
        guard total > 0 else { return nil }
        return min(19, Int(Double(before) / Double(total) * 20))
    }

    /// Lands a verse-note jump (REQ-NT-21) once its chapter is on
    /// screen: select the verse and arm the scroll to it.
    private func applyPendingVerse() {
        guard let verse = history.pendingVerse else { return }
        history.pendingVerse = nil
        selectedVerses = [verse]
        scrollTargetVerse = verse
    }

    /// Records a history entry only if the user is still on the
    /// same chapter after 60 seconds (REQ-HI-1's reading-time
    /// rule), then leaves dwell mode.
    private func startDwellTimer(for key: String) {
        dwellTask?.cancel()
        dwellTask = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled else { return }
            if key == chapterKey {
                personalData.recordHistory(moduleID: history.version.id,
                                            bookName: history.bookTitle,
                                            testament: history.testament,
                                            book: history.book,
                                            chapter: history.chapter)
                history.dwellMode = false
            }
        }
    }
}

/// Two-level picker sheet: books list drills into chapter grids.

/// Book picker: 3-column pill grid, OT/NT sections,
/// current book highlighted (Dec 20, 2026).
struct BookGridSheet: View {
    let history: ReadingHistory
    var onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    section("Old Testament", range: 0..<39)
                    section("New Testament", range: 39..<66)
                }
                .padding()
            }
            .navigationTitle("Books")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func section(_ title: String, range: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10),
                                     count: 3),
                      spacing: 10) {
                ForEach(range, id: \.self) { i in
                    Button {
                        onSelect(i)
                    } label: {
                        Text(history.bookName(overall: i))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(i == history.overallBookIndex
                                ? Color.accentColor.opacity(0.35)
                                : Color(.secondarySystemBackground),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
