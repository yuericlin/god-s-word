// VerseFormatting.swift
// Pure, testable logic for verse copy formatting and note key handling.
// Extracted from ReaderView/BookmarksPanel so requirements can be unit-tested.

import Foundation

/// Formats selected verses for the clipboard per REQ-CP-1..5.
/// - Single verse: `"text" Book C:V Version` (no number in text).
/// - Multiple: `"1 text 2 text" Book C:1-2 Version` (numbers in text).
public enum VerseFormatting {
    /// [1,2,3,5] -> "1-3, 5" (REQ-CP-5)
    public static func verseListString(_ verses: [Int]) -> String {
        guard !verses.isEmpty else { return "" }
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

    /// Builds the clipboard string. `verseTexts` maps verse number -> plain text.
    public static func copyString(
        selectedVerses: [Int],
        verseTexts: [Int: String],
        bookTitle: String,
        chapter: Int,
        version: String
    ) -> String? {
        let sorted = selectedVerses.sorted()
        guard !sorted.isEmpty else { return nil }
        let ref = "\(bookTitle) \(chapter):\(verseListString(sorted))"
        let single = sorted.count == 1
        let included = sorted.compactMap { v -> (verse: Int, text: String)? in
            guard let text = verseTexts[v] else { return nil }
            return (v, single ? text : "\(v) \(text)")
        }
        guard !included.isEmpty else { return nil }
        // An ellipsis marks each gap between non-consecutive
        // verses (REQ-CP-6): "4 text ... 6 text".
        var segments: [String] = []
        for (index, part) in included.enumerated() {
            if index > 0, part.verse > included[index - 1].verse + 1 {
                segments.append("...")
            }
            segments.append(part.text)
        }
        let quoted = "\"\(segments.joined(separator: " "))\""
        return "\(quoted) \(ref) \(version)"
    }
}

/// Book location math shared by bookmarks and the reader (REQ-BM-8).
/// A book is addressed either as (testament 1|2, 1-based book within the
/// testament) or as a 0-based index across the whole 66-book Bible.
public enum BookLocation {
    public static let otBookCount = 39
    public static let ntBookCount = 27
    public static let bookCount = otBookCount + ntBookCount

    /// (1, 1) -> 0 ... (1, 39) -> 38, (2, 1) -> 39 ... (2, 27) -> 65.
    /// Nil when the location is outside the Bible.
    public static func overallIndex(testament: Int, book: Int) -> Int? {
        switch testament {
        case 1 where (1...otBookCount).contains(book): return book - 1
        case 2 where (1...ntBookCount).contains(book): return otBookCount + book - 1
        default: return nil
        }
    }

    /// Keeps `chapter` within 1...`chapterCount`. Nil when the book has no
    /// chapters (e.g. a partial private Bible that lacks the book), so the
    /// caller can fall back instead of opening a chapter that doesn't exist.
    public static func clampedChapter(_ chapter: Int, chapterCount: Int) -> Int? {
        guard chapterCount > 0 else { return nil }
        return min(max(chapter, 1), chapterCount)
    }

    /// The inverse of `overallIndex`; nil when `overall` isn't in 0...65.
    public static func testamentAndBook(overall: Int)
        -> (testament: Int, book: Int)?
    {
        guard (0..<bookCount).contains(overall) else { return nil }
        return overall < otBookCount
            ? (1, overall + 1)
            : (2, overall - otBookCount + 1)
    }

    /// The book `step` books away from (testament, book) in the
    /// 66-book order, wrapping around the Bible's ends: forward
    /// from Malachi lands on Matthew, forward from Revelation
    /// wraps to Genesis (and backward likewise). Nil when the
    /// starting location is outside the Bible. Chapter turns use
    /// it to cross book boundaries (REQ-GS-1).
    public static func adjacentBook(testament: Int, book: Int, step: Int)
        -> (testament: Int, book: Int)?
    {
        guard let overall = overallIndex(testament: testament, book: book)
        else { return nil }
        let wrapped = ((overall + step) % bookCount + bookCount) % bookCount
        return testamentAndBook(overall: wrapped)
    }
}

/// Which versions the Compare panel shows (REQ-CM-3..5).
public enum CompareVersions {
    /// The version ids to show, current version first. `configured` is the
    /// user's Compare setting: nil or empty -> only the current version;
    /// otherwise the configured versions union the current one. The rest
    /// follow `available`'s order (the library's), so the panel's order
    /// doesn't depend on the order versions were ticked. Configured ids
    /// that aren't in `available` (e.g. since deleted) are skipped and
    /// duplicates dropped.
    public static func ids(current: String, configured: [String]?,
                           available: [String]) -> [String] {
        let wanted = Set(configured ?? [])
        var out = [current]
        for id in available where wanted.contains(id) && !out.contains(id) {
            out.append(id)
        }
        return out
    }
}

/// Note storage key handling per REQ-NT-11.
/// Format: "{testament}:{book}:{chapter}:{verse}". Notes belong to the
/// verse, not to a version (REQ-NT-19): the key carries no module id,
/// so a note written in one version shows in every version.
///
/// A note's identity is its scope (REQ-NT-22) — the exact set of
/// verses it was taken on. A multi-verse note's key appends "@"
/// and the scope's verses ("...:24@24,29"); a single-verse note
/// keeps the plain key, its scope being the anchor verse alone.
public enum NoteKey {
    public static func make(testament: Int, book: Int,
                            chapter: Int, verse: Int,
                            scope: [Int] = []) -> String {
        let anchor = "\(testament):\(book):\(chapter):\(verse)"
        guard scope.count > 1 else { return anchor }
        return anchor + "@" + scope.map { "\($0)" }.joined(separator: ",")
    }

    public struct Parsed: Equatable {
        public let testament: Int
        public let book: Int
        public let chapter: Int
        public let verse: Int
        /// The note's scope (REQ-NT-22): the verses it was taken
        /// on. A plain key's scope is its anchor verse alone.
        public let scope: [Int]
    }

    public static func parse(_ key: String) -> Parsed? {
        let halves = key.split(separator: "@", maxSplits: 1)
        guard let anchor = halves.first else { return nil }
        let parts = anchor.split(separator: ":")
        guard parts.count == 4,
              let testament = Int(parts[0]),
              let book = Int(parts[1]),
              let chapter = Int(parts[2]),
              let verse = Int(parts[3]) else { return nil }
        var scope = [verse]
        if halves.count == 2 {
            let verses = halves[1].split(separator: ",").map { Int($0) }
            guard verses.count > 1,
                  verses.allSatisfy({ $0 != nil }) else { return nil }
            scope = verses.map { $0! }
        }
        return Parsed(testament: testament,
                      book: book, chapter: chapter, verse: verse,
                      scope: scope)
    }
}

/// Book-level note storage keys (REQ-NT-14). Book notes live in their own
/// store, so the format only needs to be unique within it:
/// "{testament}:{book}". Like verse notes, book notes are shared across
/// versions (REQ-NT-19) and carry no module id.
public enum BookNoteKey {
    public static func make(testament: Int, book: Int) -> String {
        "\(testament):\(book)"
    }

    public struct Parsed: Equatable {
        public let testament: Int
        public let book: Int
    }

    public static func parse(_ key: String) -> Parsed? {
        let parts = key.split(separator: ":")
        guard parts.count == 2,
              let testament = Int(parts[0]),
              let book = Int(parts[1]) else { return nil }
        return Parsed(testament: testament, book: book)
    }
}

/// Chapter-level note storage keys (REQ-NT-14). Chapter notes live in
/// their own store: "{testament}:{book}:{chapter}". Shared across
/// versions like the other note scopes (REQ-NT-19).
public enum ChapterNoteKey {
    public static func make(testament: Int, book: Int,
                            chapter: Int) -> String {
        "\(testament):\(book):\(chapter)"
    }

    public struct Parsed: Equatable {
        public let testament: Int
        public let book: Int
        public let chapter: Int
    }

    public static func parse(_ key: String) -> Parsed? {
        let parts = key.split(separator: ":")
        guard parts.count == 3,
              let testament = Int(parts[0]),
              let book = Int(parts[1]),
              let chapter = Int(parts[2]) else { return nil }
        return Parsed(testament: testament,
                      book: book, chapter: chapter)
    }
}

/// Splitting legacy note keys (REQ-NT-19 migration). Before REQ-NT-19,
/// note keys were prefixed with the module id of the version the note
/// was written in: "{moduleID}:{testament}:...". A key is legacy when
/// its first component is not an integer (module ids are never purely
/// numeric; a version-less key starts with the testament, 1 or 2).
public enum NoteKeyMigration {
    /// Splits a legacy key into its module id and its version-less
    /// key. `newPartCount` is the component count of the version-less
    /// key in the caller's store (2 book, 3 chapter, 4 verse). Returns
    /// nil when the key is already version-less or malformed.
    public static func splitLegacy(_ key: String,
                                   newPartCount: Int)
        -> (moduleID: String, key: String)? {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == newPartCount + 1,
              Int(parts[0]) == nil, !parts[0].isEmpty,
              parts.dropFirst().allSatisfy({ Int($0) != nil })
        else { return nil }
        return (String(parts[0]),
                parts.dropFirst().joined(separator: ":"))
    }
}

/// A highlighted verse range (REQ-HL-3). Like a note (REQ-NT-19),
/// a highlight belongs to the passage, not to a version: nothing
/// in its identity names a module, so it renders in every version;
/// the version it was made in is recorded in `version`, the way a
/// note records its source. `createdAt` is when it was made.
public struct Highlight: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var testament: Int  // 1 = OT, 2 = NT
    public var book: Int       // 1-based within testament
    public var chapter: Int
    public var startVerse: Int
    public var endVerse: Int
    /// The version (module id) the highlight was made in.
    public var version: String
    public var createdAt: Date

    public init(id: UUID = UUID(), testament: Int, book: Int,
                chapter: Int, startVerse: Int, endVerse: Int,
                version: String, createdAt: Date) {
        self.id = id
        self.testament = testament
        self.book = book
        self.chapter = chapter
        self.startVerse = min(startVerse, endVerse)
        self.endVerse = max(startVerse, endVerse)
        self.version = version
        self.createdAt = createdAt
    }

    /// The highlighted verses as a range.
    public var verses: ClosedRange<Int> { startVerse ... endVerse }

    /// Whether the highlight is in exactly this chapter.
    public func isAt(testament: Int, book: Int, chapter: Int) -> Bool {
        self.testament == testament && self.book == book
            && self.chapter == chapter
    }

    /// Whether the highlight covers this verse of its chapter.
    public func covers(_ verse: Int) -> Bool {
        verses.contains(verse)
    }
}

/// Pure operations on the highlight list (REQ-HL-3), kept in the
/// package so they are unit-tested.
public enum HighlightLogic {
    /// Adds a highlight, merging every existing highlight in the
    /// same chapter whose range overlaps or touches the new one
    /// into a single span (so a chapter's Highlights list holds
    /// one entry per contiguous highlighted span, never fragments
    /// of one). The merged span keeps the id, version, and
    /// createdAt of the earliest highlight folded into it.
    public static func adding(_ new: Highlight,
                              to list: [Highlight]) -> [Highlight] {
        var merged = new
        var kept: [Highlight] = []
        for h in list {
            if h.isAt(testament: new.testament, book: new.book,
                      chapter: new.chapter),
               h.startVerse <= merged.endVerse + 1,
               merged.startVerse <= h.endVerse + 1 {
                if h.createdAt < merged.createdAt {
                    merged.id = h.id
                    merged.version = h.version
                    merged.createdAt = h.createdAt
                }
                merged.startVerse = min(merged.startVerse, h.startVerse)
                merged.endVerse = max(merged.endVerse, h.endVerse)
            } else {
                kept.append(h)
            }
        }
        kept.append(merged)
        return kept
    }

    /// Whether a highlighted verse's number prefix — its
    /// number, bookmark hearts, note flags, and the spaces
    /// around them — takes the Jesus-speech background
    /// instead of the highlight yellow (REQ-HL-2): it does
    /// when the verse's first character is Jesus speech,
    /// i.e. a speech span starts at offset 0, so the
    /// prefix's background matches the background of the
    /// text it introduces.
    public static func numberPrefixUsesSpeechBackground(
        spans: [(start: Int, end: Int)]
    ) -> Bool {
        spans.contains { $0.start == 0 && $0.end > $0.start }
    }

    /// The verses highlighted in one chapter, across all versions
    /// the highlights were made in (REQ-HL-2).
    public static func highlightedVerses(in list: [Highlight],
                                         testament: Int, book: Int,
                                         chapter: Int) -> Set<Int> {
        var out: Set<Int> = []
        for h in list where h.isAt(testament: testament, book: book,
                                   chapter: chapter) {
            out.formUnion(h.verses)
        }
        return out
    }

    /// Removes one highlight by id; an unknown id changes nothing.
    public static func removing(id: UUID,
                                from list: [Highlight]) -> [Highlight] {
        list.filter { $0.id != id }
    }

    /// Removes the given verses from one chapter's highlights
    /// (the reader's Unhighlight action): a highlight fully
    /// covered by the removed verses disappears, one overlapped
    /// at an edge shrinks, and one cut in the middle splits —
    /// the earlier piece keeps the original's id, version, and
    /// createdAt; a split-off later piece keeps the version and
    /// createdAt under a fresh id. Highlights in other chapters
    /// and verses outside the removed set are untouched.
    public static func subtracting(verses removed: Set<Int>,
                                   testament: Int, book: Int,
                                   chapter: Int,
                                   from list: [Highlight]) -> [Highlight] {
        guard !removed.isEmpty else { return list }
        var out: [Highlight] = []
        for h in list {
            guard h.isAt(testament: testament, book: book,
                         chapter: chapter) else {
                out.append(h)
                continue
            }
            let remaining = runs(of: Set(h.verses).subtracting(removed))
            guard let first = remaining.first else { continue }
            var head = h
            head.startVerse = first.lowerBound
            head.endVerse = first.upperBound
            out.append(head)
            for run in remaining.dropFirst() {
                out.append(Highlight(testament: h.testament,
                                     book: h.book, chapter: h.chapter,
                                     startVerse: run.lowerBound,
                                     endVerse: run.upperBound,
                                     version: h.version,
                                     createdAt: h.createdAt))
            }
        }
        return out
    }

    /// The active book's highlights grouped by chapter
    /// (REQ-HL-4): chapters ascending, each chapter's highlights
    /// ordered by verse — the Highlights tab's Book sub-tab.
    public static func bookGroups(in list: [Highlight],
                                  testament: Int, book: Int)
        -> [(chapter: Int, highlights: [Highlight])] {
        let byChapter = Dictionary(
            grouping: list.filter {
                $0.testament == testament && $0.book == book
            }) { $0.chapter }
        return byChapter.keys.sorted().map { chapter in
            (chapter: chapter,
             highlights: byChapter[chapter]!.sorted {
                 ($0.startVerse, $0.endVerse) < ($1.startVerse, $1.endVerse)
             })
        }
    }

    /// The contiguous runs of a verse set: {1, 2, 3, 5} becomes
    /// [1...3, 5...5]. A verse selection becomes one highlight
    /// per run.
    public static func runs(of verses: Set<Int>) -> [ClosedRange<Int>] {
        let sorted = verses.sorted()
        guard let first = sorted.first else { return [] }
        var out: [ClosedRange<Int>] = []
        var start = first
        var prev = first
        for v in sorted.dropFirst() {
            if v == prev + 1 {
                prev = v
            } else {
                out.append(start ... prev)
                start = v
                prev = v
            }
        }
        out.append(start ... prev)
        return out
    }
}

/// The Highlights tab's sub-tabs, in bar order (REQ-HL-4):
/// Recents (newest first), Book (the active book's highlights
/// grouped by chapter).
/// Mirrors the Notes tab's sub-tab model (NotesTabLogic).
public enum HighlightsSubTab: Int, CaseIterable, Sendable {
    case recents = 0
    case book

    /// Segment label in the sub-tab bar.
    public var label: String {
        switch self {
        case .recents: return "Recents"
        case .book: return "Book"
        }
    }
}

public enum HighlightsTabLogic {
    /// Whether each sub-tab has at least one highlight to show.
    public struct Availability: Equatable, Sendable {
        public var recents: Bool
        public var book: Bool

        public init(recents: Bool, book: Bool) {
            self.recents = recents
            self.book = book
        }

        public func hasHighlights(for tab: HighlightsSubTab) -> Bool {
            switch tab {
            case .recents: return recents
            case .book: return book
            }
        }
    }

    /// The sub-tabs to put in the bar, in bar order: exactly those
    /// with highlights. Empty when there are no highlights at all
    /// (the panel then hides the bar and shows its empty state).
    public static func visibleTabs(
        _ availability: Availability) -> [HighlightsSubTab] {
        HighlightsSubTab.allCases.filter {
            availability.hasHighlights(for: $0)
        }
    }

    /// The sub-tab to display: the selection when it is visible,
    /// otherwise the nearest visible sub-tab by bar position
    /// (ties go to the earlier sub-tab). Nil when no sub-tab is
    /// visible.
    public static func resolved(selected: HighlightsSubTab,
                                availability: Availability)
        -> HighlightsSubTab? {
        let visible = visibleTabs(availability)
        if visible.contains(selected) { return selected }
        return visible.min { a, b in
            let da = abs(a.rawValue - selected.rawValue)
            let db = abs(b.rawValue - selected.rawValue)
            return da != db ? da < db : a.rawValue < b.rawValue
        }
    }
}

/// The auxiliary panel's swipe-to-collapse decision
/// (REQ-AP-18). The panel's tab contents scroll, so a plain
/// drag must not collapse it: the gesture has to be a
/// committed swipe toward the panel's exit edge — down when
/// the panel sits below the reader, right when it sits
/// beside it (REQ-IP-3) — at least `minimumTranslation`
/// points of travel along that axis and a predicted end well
/// past the actual travel, which is what sets a flick apart
/// from a scroll drag that merely ends while moving that
/// way. And the swipe has to START in the panel's header —
/// at or above the bottom of the tab bar (`start <=
/// headerLimit`, both measured from the panel's top edge):
/// a swipe that starts in a tab's content belongs to that
/// content's scrolling, however committed it is.
public enum PanelCollapseGesture {
    /// Travel (points) along the collapse axis a swipe needs
    /// before it can collapse the panel.
    public static let minimumTranslation: CGFloat = 50
    /// Predicted end translation (points) a swipe needs; a flick's
    /// predicted end runs far ahead of its actual travel.
    public static let minimumPredictedEnd: CGFloat = 110

    public static func shouldCollapse(translation: CGFloat,
                                      predictedEnd: CGFloat,
                                      start: CGFloat,
                                      headerLimit: CGFloat) -> Bool {
        start <= headerLimit
            && translation >= minimumTranslation
            && predictedEnd >= minimumPredictedEnd
    }
}

/// The settings drawer's swipe-to-close decision (REQ-RS-2):
/// a committed leftward, horizontally dominant drag. The
/// gesture carrying it is scoped to the Settings root List —
/// pushed pages own their left swipes (swipe-to-delete).
public enum SettingsCloseGesture {
    /// Leftward travel (points) a swipe needs before it can
    /// close the panel; strictly more than this.
    public static let minimumTranslation: CGFloat = 50

    public static func shouldClose(translationWidth: CGFloat,
                                   translationHeight: CGFloat) -> Bool {
        translationWidth < -minimumTranslation
            && abs(translationWidth) > abs(translationHeight)
    }
}

/// Where a reader swipe starts decides what it does (REQ-GS-2):
/// a swipe starting in the left edge zone belongs to the settings
/// drawer, one starting in the right edge zone to the edge
/// navigation (at the reader, the bookmarks panel), and only a
/// swipe starting in the middle turns a chapter. The zones are
/// `edgeWidth` points in from each side — the same 20 points the
/// right-edge overlay strip occupies.
public enum ReaderSwipeZones {
    public static let edgeWidth: CGFloat = 20

    public enum Zone: Equatable {
        case leftEdge, middle, rightEdge
    }

    public static func zone(startX: CGFloat, viewWidth: CGFloat) -> Zone {
        guard viewWidth > 0 else { return .middle }
        if startX <= edgeWidth { return .leftEdge }
        if startX >= viewWidth - edgeWidth { return .rightEdge }
        return .middle
    }

    /// What a finished reader swipe does (REQ-GS-2), decided by
    /// where it started and how it travelled. This is the ONLY
    /// decision for the reader's swipes: the system's own edge-pan
    /// recognizer uses a wider, device-dependent edge zone than
    /// the app's 20pt, so when it made the drawer decision itself,
    /// swipes the user counts as middle swipes opened the drawer.
    public enum Action: Equatable {
        case none
        case openDrawer
        case turnChapter(forward: Bool)
    }

    public static func action(startX: CGFloat, viewWidth: CGFloat,
                              translationWidth: CGFloat,
                              translationHeight: CGFloat) -> Action {
        switch zone(startX: startX, viewWidth: viewWidth) {
        case .leftEdge:
            // Only a predominantly horizontal rightward pull opens
            // the drawer — never an edge-start vertical scroll.
            return translationWidth > 60
                && translationWidth > abs(translationHeight)
                ? .openDrawer : .none
        case .middle:
            if translationWidth < -60 { return .turnChapter(forward: true) }
            if translationWidth > 60 { return .turnChapter(forward: false) }
            return .none
        case .rightEdge:
            // The right-edge navigation overlay owns these.
            return .none
        }
    }
}

/// Grouping of one chapter's commentary entries (REQ-AP-5). A commentary
/// stores a single entry covering a run of verses by repeating the same
/// text at every verse it covers (verified against MHCC: the entry for
/// Genesis 1:1-2 is stored identically at verses 1 and 2). Collapsing
/// consecutive verses with identical text recovers those ranges.
public enum CommentaryGrouping {
    public struct Entry: Equatable {
        public let startVerse: Int
        public let endVerse: Int
        public let text: String
        public init(startVerse: Int, endVerse: Int, text: String) {
            self.startVerse = startVerse
            self.endVerse = endVerse
            self.text = text
        }
    }

    /// Collapses (verse, text) pairs — in verse order — into ranges.
    /// Empty texts are skipped and break a run; the same text appearing
    /// again later (not consecutively) starts a new entry.
    public static func group(_ verses: [(verse: Int, text: String)]) -> [Entry] {
        var out = [Entry]()
        for v in verses where !v.text.isEmpty {
            if var last = out.last, last.text == v.text,
               last.endVerse == v.verse - 1 {
                last = Entry(startVerse: last.startVerse, endVerse: v.verse,
                             text: last.text)
                out[out.count - 1] = last
            } else {
                out.append(Entry(startVerse: v.verse, endVerse: v.verse,
                                 text: v.text))
            }
        }
        return out
    }

    /// The grouped entry covering `verse`, or nil when the commentary
    /// has no entry for it.
    public static func entry(in entries: [Entry], covering verse: Int) -> Entry? {
        entries.first { $0.startVerse <= verse && verse <= $0.endVerse }
    }
}

/// Analysis dedupe for commentary chapters (REQ-AP-5): a range
/// entry repeats identically at every verse it covers, so
/// per-entry analysis (reference segments, formatting plan)
/// runs once per unique raw entry, not once per verse —
/// Matthew 27 in MHC is 6 entries repeated across 66 verses,
/// and analyzing every row made the Verse scope spinner-bound
/// (Dec 28, 2026).
public enum CommentaryDedupe {
    /// Maps each row through `transform`, computing it only
    /// for the first row carrying each distinct raw entry;
    /// later rows with the same raw reuse that result.
    public static func mapUnique<T>(
        _ rows: [(verse: Int, text: String, raw: String)],
        _ transform: ((verse: Int, text: String, raw: String)) -> T
    ) -> [T] {
        var cache: [String: T] = [:]
        return rows.map { row in
            if let cached = cache[row.raw] { return cached }
            let value = transform(row)
            cache[row.raw] = value
            return value
        }
    }
}

/// Which version supplies the Strong's rendering of the selected verse
/// in the auxiliary panel (REQ-AP-7). The version being read wins when it
/// carries Strong's numbers; otherwise the user's fallback setting;
/// otherwise the first installed Strong's version (in library order).
public enum StrongsVerseSource {
    public static func resolve(currentID: String, currentSupportsStrongs: Bool,
                               fallbackID: String?,
                               strongsVersionIDs: [String]) -> String? {
        if currentSupportsStrongs { return currentID }
        if let fallbackID, strongsVersionIDs.contains(fallbackID) {
            return fallbackID
        }
        return strongsVersionIDs.first
    }
}

/// Note anchoring per REQ-NT-1..3.
/// - Selected verses -> anchor at the lowest selected verse.
/// - No selection -> chapter note anchored at verse 1.
public enum NoteAnchoring {
    public static func anchorVerse(selectedVerses: Set<Int>) -> Int {
        selectedVerses.min() ?? 1
    }
}

/// Bookmark ribbon palette per REQ-BM-2.
/// Colors cycle in order: sky blue, gold, purple, silver, green.
public enum BookmarkPalette {
    public static let colors: [(red: Double, green: Double, blue: Double)] = [
        (0.53, 0.81, 0.98), // light sky blue
        (1.00, 0.84, 0.40), // light gold
        (0.79, 0.66, 0.91), // light purple
        (0.83, 0.83, 0.83), // light silver
        (0.56, 0.93, 0.56), // light green
    ]

    /// Color for the bookmark created at `count` existing bookmarks (0-based).
    public static func color(forCount count: Int) -> (red: Double, green: Double, blue: Double) {
        colors[count % colors.count]
    }
}

/// Reading history log behavior per REQ-HI-2/3: dedupe-to-front, cap at `limit`.
public enum HistoryLogLogic {
    public static let limit = 100

    /// Insert `entry` at the front, removing any existing duplicate,
    /// then truncate to the cap. Entries must be Equatable to dedupe.
    public static func insert<T: Equatable>(_ entry: T, into log: [T], limit: Int = limit) -> [T] {
        var out = log.filter { $0 != entry }
        out.insert(entry, at: 0)
        if out.count > limit { out = Array(out.prefix(limit)) }
        return out
    }
}


/// Bottom-bar bookmark/note target (REQ-BM-13): the first
/// selected verse, or nil — the chapter as a whole — when
/// nothing is selected. Resolved at tap time from the
/// current selection, never captured at render time, so a
/// selected verse can't be lost to a button swap or stale
/// sheet state (Dec 23, 2026).
public enum BookmarkTargetLogic {
    public static func bookmarkTarget(selectedVerses: Set<Int>) -> Int? {
        selectedVerses.min()
    }
}

/// Commentary entry formatting (Dec 23, 2026 mockup):
/// italic verse quote, paragraph break before "Note" and
/// each numbered point, bold point numbers. Pattern-based
/// over the entry's plain text — MHC/MHCC entries quote
/// the verse then "Note, 1. … 2. …"; Clarke/JFB use
/// sequential numbered points. Numbered points must run
/// 1, 2, 3… in order, so verse numbers and references
/// ("15:6.") never match. Returns character-offset edits;
/// the panel applies them to the attributed string, so
/// reference links survive untouched.
public enum CommentaryFormatting {
    public struct Plan: Equatable, Sendable {
        /// Offsets where a paragraph break goes before.
        public var breaks: [Int] = []
        /// Offsets where a single line break goes before
        /// (ThML `<br/>`, table rows, poetry lines).
        public var lineBreaks: [Int] = []
        /// Ranges to bold ("Note.", "1.", headings, …).
        public var bold: [Range<Int>] = []
        /// The verse quote to italicize, when identified
        /// by the pattern plan.
        public var italic: Range<Int>?
        /// Italic ranges from markup (`<hi type="italic">`).
        public var italicRanges: [Range<Int>] = []
        /// Superscript ranges from markup
        /// (`<hi type="super">` verse numbers).
        public var superscript: [Range<Int>] = []
        /// Small-caps ranges from markup
        /// (`<hi type="small-caps">`).
        public var smallCaps: [Range<Int>] = []
        public init() {}

        /// True when the plan carries no formatting at all.
        public var isEmpty: Bool {
            breaks.isEmpty && lineBreaks.isEmpty
                && bold.isEmpty && italic == nil
                && italicRanges.isEmpty
                && superscript.isEmpty && smallCaps.isEmpty
        }
    }

    public static func plan(for text: String) -> Plan {
        var plan = Plan()
        let chars = Array(text)
        func regex(_ pattern: String) -> [NSTextCheckingResult] {
            guard let re = try? NSRegularExpression(pattern: pattern)
            else { return [] }
            return re.matches(
                in: text,
                range: NSRange(text.startIndex..., in: text))
        }
        func offset(_ range: NSRange) -> Int {
            text.distance(
                from: text.startIndex,
                to: Range(range, in: text)!.lowerBound)
        }
        // Range entry: bold heading, then quoted verses
        // "1 And … 2 The …" — break before each verse
        // number (no period, so points never collide).
        var quoteStart: Int?
        if let m = regex(
            #"^(.{3,90}?\.)\s+(1)\s+(?=[A-Z\u201C"])"#).first {
            let headRange = m.range(at: 1)
            let verseRange = m.range(at: 2)
            // Confirm a verse sequence follows (2, 3, …).
            var expectedVerse = 2
            var verseBreaks: [Int] = []
            for vm in regex(#"\s(\d{1,3})\s+(?=[A-Z\u201C"])"#) {
                let nr = vm.range(at: 1)
                guard let r = Range(nr, in: text),
                      Int(text[r]) == expectedVerse else { continue }
                verseBreaks.append(offset(nr))
                expectedVerse += 1
            }
            if expectedVerse >= 4 {
                plan.bold.append(
                    offset(headRange)
                        ..< offset(headRange) + headRange.length)
                quoteStart = offset(verseRange)
                plan.breaks.append(quoteStart!)
                plan.breaks.append(contentsOf: verseBreaks)
            }
        }
        // "Note." / "Note," after a leading verse quote.
        if let m = regex(#"\bNote[.,](?=\s)"#).first {
            let start = offset(m.range)
            let prefix = String(chars[..<start])
            let quoteLed = quoteStart != nil || prefix.range(
                of: #"^\s*(Verse\s+)?\d+"#,
                options: .regularExpression) != nil
            if quoteLed, start > 0,
               quoteStart != nil || start < 600 {
                var end = start
                while end > 0, chars[end - 1] == " " { end -= 1 }
                plan.italic = (quoteStart ?? 0) ..< end
                plan.breaks.append(start)
                plan.bold.append(start ..< start + m.range.length)
            }
        }
        // Roman-numeral sections: I. II. III. … in order,
        // after a sentence end. Lowercase references
        // ("Prov. ix. 4, 5") never match.
        let romans = ["I", "II", "III", "IV", "V",
                      "VI", "VII", "VIII", "IX", "X"]
        var expectedRoman = 0
        var romanStarts: [Int] = []
        for m in regex(
            #"(?:^|[.!?]\s)(I{1,3}|IV|V|VI{1,3}|IX|X)\.\s+(?=[A-Z\u201C"])"#) {
            let rr = m.range(at: 1)
            guard let r = Range(rr, in: text),
                  expectedRoman < romans.count,
                  String(text[r]) == romans[expectedRoman]
            else { continue }
            let start = offset(rr)
            if start > 0 { plan.breaks.append(start) }
            plan.bold.append(start ..< start + rr.length + 1)
            romanStarts.append(start)
            expectedRoman += 1
        }
        // Sequential numbered points: 1. 2. 3. …, with
        // restarts ("Now, 1." under a new section).
        var expected = 1
        for m in regex(#"(?:^|\s)(\d{1,2})\.\s+(?=[A-Z\u201C"])"#) {
            let numRange = m.range(at: 1)
            guard let r = Range(numRange, in: text),
                  let num = Int(text[r]) else { continue }
            let start = offset(numRange)
            let restart = num == 1 && expected > 1
                && (expected > 2 || romanStarts.contains {
                    $0 < start })
            guard num == expected || restart else { continue }
            if start > 0 { plan.breaks.append(start) }
            plan.bold.append(start ..< start + numRange.length + 1)
            expected = num + 1
        }
        // Parenthesized points: (1.) (2.) … in order —
        // MHC's form carries the period inside the parens
        // (14,730 occurrences, census Dec 23, 2026); the
        // bare (1) form is accepted too.
        var expectedParen = 1
        for m in regex(
            #"(?:^|\s)(\((\d{1,2})\.?\))\s+(?=[A-Z\u201C"])"#) {
            let wholeRange = m.range(at: 1)
            let numRange = m.range(at: 2)
            guard let r = Range(numRange, in: text),
                  let num = Int(text[r]) else { continue }
            let start = offset(wholeRange)
            let restart = num == 1 && expectedParen > 2
            guard num == expectedParen || restart else { continue }
            if start > 0 { plan.breaks.append(start) }
            plan.bold.append(start ..< start + wholeRange.length)
            expectedParen = num + 1
        }
        plan.breaks = Array(Set(plan.breaks)).sorted()
        plan.bold.sort { $0.lowerBound < $1.lowerBound }
        return plan
    }

    /// Formatting plan from the entry's own markup — the
    /// ground truth the Dec 23, 2026 census measured:
    /// OSIS `<div type="x-p">` paragraph milestones,
    /// `<title>` headings, `<hi type="super/bold/italic/
    /// small-caps">`, ThML `<br/>` line breaks. The raw
    /// markup is re-rendered to plain text exactly as
    /// `OsisPlain.plainText` renders it (notes and
    /// preverse section/speaker titles removed,
    /// whitespace collapsed); the plan's offsets index
    /// that text. Returns nil when the markup carries no
    /// structure or the re-rendered text differs from
    /// `plain` — the caller then falls back to the
    /// pattern plan, so offsets can never drift from
    /// the text the panel shows.
    public static func markupPlan(raw: String, plain: String)
        -> Plan?
    {
        let source = OsisPlain.removeNotes(
            OsisPlain.removingSpeakerLabels(
                OsisPlain.removingSectionTitles(raw)))
        var plan = Plan()
        var out: [Character] = []
        out.reserveCapacity(plain.count)
        var pendingSpace = false
        var pendingBreak = false
        var pendingLineBreak = false
        var sawStructure = false
        // Open style elements: (kind, start offset). The
        // start resolves when the first styled character
        // lands, so a collapsed leading space stays out.
        var openStyles: [(kind: String, start: Int?)] = []

        func appendChar(_ c: Character) {
            if c.isWhitespace || c == "\u{00A0}" {
                pendingSpace = true
                return
            }
            // Mirror OsisPlain.sanitized: no space before
            // closing punctuation , . ) ] — but a space
            // before ; : ! ? in the module stays.
            if pendingSpace, let last = out.last,
               last != " ",
               !",.)]".contains(c) {
                out.append(" ")
            }
            pendingSpace = false
            if pendingBreak || pendingLineBreak {
                if !out.isEmpty {
                    if pendingBreak {
                        plan.breaks.append(out.count)
                    } else {
                        plan.lineBreaks.append(out.count)
                    }
                }
                pendingBreak = false
                pendingLineBreak = false
            }
            for idx in openStyles.indices
            where openStyles[idx].start == nil {
                openStyles[idx].start = out.count
            }
            out.append(c)
        }
        func appendText(_ s: Substring) {
            var i = s.startIndex
            while i < s.endIndex {
                if s[i] == "&",
                   let (decoded, next) = decodeEntity(
                       at: i, in: s) {
                    appendChar(decoded)
                    i = next
                } else {
                    appendChar(s[i])
                    i = s.index(after: i)
                }
            }
        }
        func closeStyle(
            _ kind: String,
            _ openStyles: inout [(kind: String, start: Int?)]
        ) {
            guard let idx = openStyles.lastIndex(
                where: { $0.kind == kind }) else { return }
            let opened = openStyles.remove(at: idx)
            guard let start = opened.start,
                  start < out.count else { return }
            let range = start ..< out.count
            switch kind {
            case "bold", "hiBold": plan.bold.append(range)
            case "italic", "hiItalic":
                plan.italicRanges.append(range)
            case "super", "hiSuper":
                plan.superscript.append(range)
            case "smallCaps": plan.smallCaps.append(range)
            default: break
            }
        }

        var i = source.startIndex
        let end = source.endIndex
        while i < end {
            if source[i] == "<",
               source[i...].firstIndex(of: ">") == nil {
                // A stray "<" with no closing ">": the
                // rest is text, not a tag.
                appendText(source[i...])
                break
            }
            if source[i] == "<",
               let close = source[i...].firstIndex(of: ">") {
                let tag = source[source.index(after: i) ..< close]
                handleTag(
                    tag,
                    pendingSpace: &pendingSpace,
                    pendingBreak: &pendingBreak,
                    pendingLineBreak: &pendingLineBreak,
                    sawStructure: &sawStructure,
                    openStyles: &openStyles,
                    closeStyle: closeStyle)
                i = source.index(after: close)
            } else {
                let next = source[i...].firstIndex(of: "<") ?? end
                appendText(source[i ..< next])
                i = next
            }
        }
        guard sawStructure, String(out) == plain else {
            return nil
        }
        plan.breaks = Array(Set(plan.breaks))
            .filter { $0 > 0 && $0 < out.count }.sorted()
        let breakSet = Set(plan.breaks)
        plan.lineBreaks = Array(Set(plan.lineBreaks))
            .filter {
                $0 > 0 && $0 < out.count
                    && !breakSet.contains($0)
            }
            .sorted()
        plan.bold.sort { $0.lowerBound < $1.lowerBound }
        plan.italicRanges.sort {
            $0.lowerBound < $1.lowerBound
        }
        plan.superscript.sort {
            $0.lowerBound < $1.lowerBound
        }
        plan.smallCaps.sort { $0.lowerBound < $1.lowerBound }
        return plan.isEmpty ? nil : plan
    }

    /// One markup tag's effect on the plan being built.
    private static func handleTag(
        _ tag: Substring,
        pendingSpace: inout Bool,
        pendingBreak: inout Bool,
        pendingLineBreak: inout Bool,
        sawStructure: inout Bool,
        openStyles: inout [(kind: String, start: Int?)],
        closeStyle: (String,
                     inout [(kind: String, start: Int?)]) -> Void
    ) {
        var body = tag
        let closing = body.hasPrefix("/")
        if closing { body = body.dropFirst() }
        let selfClosing = body.hasSuffix("/")
        if selfClosing { body = body.dropLast() }
        let name = body.prefix {
            !$0.isWhitespace
        }.lowercased()
        let attrs = body.lowercased()
        func attr(_ key: String) -> String? {
            guard let r = attrs.range(of: key + "=\"")
            else { return nil }
            let rest = attrs[r.upperBound...]
            guard let q = rest.firstIndex(of: "\"")
            else { return nil }
            return String(rest[..<q])
        }
        switch name {
        case "div":
            // Paragraph milestones: <div type="x-p" sID=…/>
            // opens a paragraph; the matching eID closes
            // the previous one. Either marks a break —
            // duplicates dedupe in the plan.
            if attr("type") == "x-p" {
                pendingBreak = true
                sawStructure = true
            }
        case "title":
            // A heading on its own line, bold.
            sawStructure = true
            if closing {
                closeStyle("bold", &openStyles)
                pendingBreak = true
            } else if !selfClosing {
                pendingBreak = true
                openStyles.append((kind: "bold", start: nil))
            }
        case "hi":
            sawStructure = true
            if closing {
                // A closing </hi> carries no type: it ends
                // the most recent hi style.
                if let last = openStyles.last(where: {
                    $0.kind.hasPrefix("hi")
                        || $0.kind == "smallCaps"
                }) {
                    closeStyle(last.kind, &openStyles)
                }
                return
            }
            guard let type = attr("type") else { return }
            let kind: String
            switch type {
            case "bold": kind = "hiBold"
            case "italic": kind = "hiItalic"
            case "super": kind = "hiSuper"
            case "small-caps": kind = "smallCaps"
            default: return
            }
            if !selfClosing {
                openStyles.append((kind: kind, start: nil))
            }
        case "b", "strong":
            sawStructure = true
            if closing {
                closeStyle("bold", &openStyles)
            } else if !selfClosing {
                openStyles.append((kind: "bold", start: nil))
            }
        case "i", "em":
            sawStructure = true
            if closing {
                closeStyle("italic", &openStyles)
            } else if !selfClosing {
                openStyles.append((kind: "italic", start: nil))
            }
        case "sup":
            sawStructure = true
            if closing {
                closeStyle("super", &openStyles)
            } else if !selfClosing {
                openStyles.append((kind: "super", start: nil))
            }
        case "br", "lb":
            // ThML line break (TSK) / OSIS line break.
            // Plain text carries a space here (OsisPlain),
            // so the words never glue ("father.The").
            pendingSpace = true
            pendingLineBreak = true
            sawStructure = true
        case "p":
            pendingBreak = true
            sawStructure = true
        case "row", "l":
            // Table rows (MHCC outlines) and poetry lines
            // each take their own line.
            if closing {
                pendingLineBreak = true
                sawStructure = true
            }
        case "cell":
            break
        case "lg":
            pendingBreak = true
            sawStructure = true
        default:
            break
        }
    }

    /// Decodes one entity starting at `i` (which points
    /// at '&'), mirroring `OsisPlain`'s set.
    private static func decodeEntity(
        at i: Substring.Index, in s: Substring
    ) -> (Character, Substring.Index)? {
        guard let semi = s[i...].firstIndex(of: ";"),
              s.distance(from: i, to: semi) <= 10
        else { return nil }
        let entity = s[s.index(after: i) ..< semi]
        let decoded: Character?
        switch entity.lowercased() {
        case "lt": decoded = "<"
        case "gt": decoded = ">"
        case "amp": decoded = "&"
        case "quot": decoded = "\""
        case "apos": decoded = "'"
        case "nbsp": decoded = " "
        default:
            if entity.hasPrefix("#x")
                || entity.hasPrefix("#X") {
                guard let v = UInt32(
                        entity.dropFirst(2), radix: 16),
                      let scalar = UnicodeScalar(v)
                else { return nil }
                decoded = Character(scalar)
            } else if entity.hasPrefix("#") {
                guard let v = UInt32(entity.dropFirst()),
                      let scalar = UnicodeScalar(v)
                else { return nil }
                decoded = Character(scalar)
            } else {
                return nil
            }
        }
        return (decoded!, s.index(after: semi))
    }
}
