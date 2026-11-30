// PersonalData.swift
// All personal data lives in iPhone local storage by default:
// - Settings and reading positions: UserDefaults (suite-local)
// - Downloaded modules: Application Support/Modules (see ModuleStore)
// The BackupPayload below is what gets synced to Google Drive
// when the user consents and signs in.

import Foundation
import SwordReader

/// Where the user left off in a module: testament/book/chapter (1-based).
public struct ReadingPosition: Codable, Sendable {
    public var testament: Int
    public var book: Int
    public var chapter: Int
    public init(testament: Int, book: Int, chapter: Int) {
        self.testament = testament; self.book = book; self.chapter = chapter
    }
}

/// One entry in the reading history: a chapter with every visit (within
/// 24 hours of the first) and every version read. See ReadingHistoryLog.
public typealias HistoryEntry = ReadingHistoryEntry

/// Creation / last-edit times for one note (REQ-NT-17). `createdAt`
/// is nil for notes written before timestamps existed; their first
/// later edit stamps `updatedAt` only.
public struct NoteTimes: Codable, Sendable {
    public var createdAt: Date?
    public var updatedAt: Date
    public init(createdAt: Date?, updatedAt: Date) {
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Everything synced to Google Drive. Module *contents* are not included;
/// the backup records which module IDs were installed so they can be
/// re-downloaded from the repository on restore.
public struct BackupPayload: Codable, Sendable {
    public var version: Int = 17
    public var fontSize: Double
    public var verseByVerse: Bool
    public var showStrongs: Bool
    /// Red-letter display preference (REQ-RL-2); payloads written
    /// before it existed decode to the default, true.
    public var showRedLetters: Bool
    /// Read-aloud repeat preference (REQ-RA-6); payloads written
    /// before it existed decode to the default, false.
    public var repeatChapter: Bool
    /// Read-aloud voice style (REQ-RA-7/RA-8); payloads written
    /// before it existed decode to the defaults: male gender,
    /// 78% speed, 0.8s pause, no per-language voice picks.
    public var voiceGender: String
    public var speechSpeedPercent: Double
    public var versePauseSeconds: Double
    public var voiceChoices: [String: String]
    public var positions: [String: ReadingPosition]  // moduleID -> position
    public var installedModuleIDs: [String]
    public var bookmarks: [Bookmark]
    /// Verse highlights (REQ-HL-5). Payload v11+; older payloads
    /// decode to [] and leave current highlights alone.
    public var highlights: [Highlight]
    public var verseNotes: [String: String]
    /// Note keys, most recently saved first (the panel's list order).
    public var verseNoteOrder: [String]
    /// Versions the Compare panel shows besides the current one.
    public var compareVersionIDs: [String]
    /// Book-level notes (REQ-NT-14), keyed like BookNoteKey.
    public var bookNotes: [String: String]
    /// Chapter-level notes (REQ-NT-14), keyed like ChapterNoteKey.
    public var chapterNotes: [String: String]
    /// Note creation/edit times (REQ-NT-17), keyed like the notes.
    public var verseNoteTimes: [String: NoteTimes]
    public var bookNoteTimes: [String: NoteTimes]
    public var chapterNoteTimes: [String: NoteTimes]
    /// The version each note was first written in (REQ-NT-19),
    /// keyed like the notes. Payload v10+; older payloads decode
    /// to [:] and migration derives sources from the legacy keys.
    public var noteSources: [String: String]
    /// The verses each verse note was taken on (REQ-NT-22), keyed
    /// like the notes; absent = the anchor verse alone. Payload
    /// v15+; older payloads decode to [:].
    public var verseNoteScopes: [String: [Int]]
    /// Commentary module the auxiliary panel shows (REQ-AP-4); "" = none.
    public var commentaryModuleID: String
    /// Fallback Strong's version for the panel (REQ-AP-7); "" = automatic.
    public var strongsFallbackVersionID: String
    /// Primary language codes the download lists are filtered to
    /// (REQ-LG-1); empty = no filtering.
    public var interestedLanguages: [String]
    /// Dictionaries for Strong's lookups (REQ-DC-2); "" = automatic
    /// (StrongsHebrew / StrongsGreek).
    public var dictionaryHebrewID: String
    public var dictionaryGreekID: String
    /// Parallel tab (REQ-PA-5): the remembered mode (true =
    /// sync) and each mode's version id. Payload v12+; older
    /// payloads decode to sync mode and empty ids.
    public var parallelSyncMode: Bool
    public var parallelSyncVersionID: String
    public var parallelSeparateVersionID: String
    /// The auxiliary panel's remembered mode (REQ-AP-21): a
    /// PanelTab raw value; "" = never set — the panel starts
    /// on Notes. Payload v13+; older payloads decode to "".
    public var panelTab: String
    /// The auxiliary panel's height as a percentage of the
    /// reader's height (REQ-AP-22): one of the 25–50 stops in
    /// 5% steps. Payload v14+; older payloads decode to 0,
    /// which reads as "leave the current height alone".
    public var panelHeightPercent: Int
    public var backedUpAt: Date

    public init(fontSize: Double, verseByVerse: Bool = false, showStrongs: Bool = false,
                showRedLetters: Bool = true, repeatChapter: Bool = false,
                voiceGender: String = "male", speechSpeedPercent: Double = 78,
                versePauseSeconds: Double = 0.8, voiceChoices: [String: String] = [:],
                positions: [String: ReadingPosition], installedModuleIDs: [String],
                bookmarks: [Bookmark] = [], highlights: [Highlight] = [],
                verseNotes: [String: String] = [:],
                verseNoteOrder: [String] = [],
                compareVersionIDs: [String] = [],
                bookNotes: [String: String] = [:],
                chapterNotes: [String: String] = [:],
                verseNoteTimes: [String: NoteTimes] = [:],
                bookNoteTimes: [String: NoteTimes] = [:],
                chapterNoteTimes: [String: NoteTimes] = [:],
                noteSources: [String: String] = [:],
                verseNoteScopes: [String: [Int]] = [:],
                commentaryModuleID: String = "",
                strongsFallbackVersionID: String = "",
                interestedLanguages: [String] = [],
                dictionaryHebrewID: String = "",
                dictionaryGreekID: String = "",
                parallelSyncMode: Bool = true,
                parallelSyncVersionID: String = "",
                parallelSeparateVersionID: String = "",
                panelTab: String = "",
                panelHeightPercent: Int = 30,
                backedUpAt: Date) {
        self.fontSize = fontSize
        self.verseByVerse = verseByVerse
        self.showStrongs = showStrongs
        self.showRedLetters = showRedLetters
        self.repeatChapter = repeatChapter
        self.voiceGender = voiceGender
        self.speechSpeedPercent = speechSpeedPercent
        self.versePauseSeconds = versePauseSeconds
        self.voiceChoices = voiceChoices
        self.positions = positions
        self.installedModuleIDs = installedModuleIDs
        self.bookmarks = bookmarks
        self.highlights = highlights
        self.verseNotes = verseNotes
        self.verseNoteOrder = verseNoteOrder
        self.compareVersionIDs = compareVersionIDs
        self.bookNotes = bookNotes
        self.chapterNotes = chapterNotes
        self.verseNoteTimes = verseNoteTimes
        self.bookNoteTimes = bookNoteTimes
        self.chapterNoteTimes = chapterNoteTimes
        self.noteSources = noteSources
        self.verseNoteScopes = verseNoteScopes
        self.commentaryModuleID = commentaryModuleID
        self.strongsFallbackVersionID = strongsFallbackVersionID
        self.interestedLanguages = interestedLanguages
        self.dictionaryHebrewID = dictionaryHebrewID
        self.dictionaryGreekID = dictionaryGreekID
        self.parallelSyncMode = parallelSyncMode
        self.parallelSyncVersionID = parallelSyncVersionID
        self.parallelSeparateVersionID = parallelSeparateVersionID
        self.panelTab = panelTab
        self.panelHeightPercent = panelHeightPercent
        self.backedUpAt = backedUpAt
    }

    // Custom decoding so backups written before verseByVerse / showStrongs /
    // bookmarks / verseNotes / compareVersionIDs existed still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        fontSize = try c.decode(Double.self, forKey: .fontSize)
        verseByVerse = try c.decodeIfPresent(Bool.self, forKey: .verseByVerse) ?? false
        showStrongs = try c.decodeIfPresent(Bool.self, forKey: .showStrongs) ?? false
        showRedLetters = try c.decodeIfPresent(Bool.self, forKey: .showRedLetters) ?? true
        repeatChapter = try c.decodeIfPresent(Bool.self, forKey: .repeatChapter) ?? false
        voiceGender = try c.decodeIfPresent(String.self, forKey: .voiceGender) ?? "male"
        speechSpeedPercent = try c.decodeIfPresent(Double.self, forKey: .speechSpeedPercent) ?? 78
        versePauseSeconds = try c.decodeIfPresent(Double.self, forKey: .versePauseSeconds) ?? 0.8
        voiceChoices = try c.decodeIfPresent([String: String].self, forKey: .voiceChoices) ?? [:]
        positions = try c.decode([String: ReadingPosition].self, forKey: .positions)
        installedModuleIDs = try c.decode([String].self, forKey: .installedModuleIDs)
        bookmarks = try c.decodeIfPresent([Bookmark].self, forKey: .bookmarks) ?? []
        highlights = try c.decodeIfPresent([Highlight].self, forKey: .highlights) ?? []
        verseNotes = try c.decodeIfPresent([String: String].self, forKey: .verseNotes) ?? [:]
        verseNoteOrder = try c.decodeIfPresent([String].self, forKey: .verseNoteOrder) ?? []
        compareVersionIDs = try c.decodeIfPresent([String].self, forKey: .compareVersionIDs) ?? []
        bookNotes = try c.decodeIfPresent([String: String].self, forKey: .bookNotes) ?? [:]
        chapterNotes = try c.decodeIfPresent([String: String].self, forKey: .chapterNotes) ?? [:]
        verseNoteTimes = try c.decodeIfPresent([String: NoteTimes].self, forKey: .verseNoteTimes) ?? [:]
        bookNoteTimes = try c.decodeIfPresent([String: NoteTimes].self, forKey: .bookNoteTimes) ?? [:]
        chapterNoteTimes = try c.decodeIfPresent([String: NoteTimes].self, forKey: .chapterNoteTimes) ?? [:]
        noteSources = try c.decodeIfPresent([String: String].self, forKey: .noteSources) ?? [:]
        verseNoteScopes = try c.decodeIfPresent([String: [Int]].self, forKey: .verseNoteScopes) ?? [:]
        commentaryModuleID = try c.decodeIfPresent(String.self, forKey: .commentaryModuleID) ?? ""
        strongsFallbackVersionID = try c.decodeIfPresent(String.self, forKey: .strongsFallbackVersionID) ?? ""
        interestedLanguages = try c.decodeIfPresent([String].self, forKey: .interestedLanguages) ?? []
        dictionaryHebrewID = try c.decodeIfPresent(String.self, forKey: .dictionaryHebrewID) ?? ""
        dictionaryGreekID = try c.decodeIfPresent(String.self, forKey: .dictionaryGreekID) ?? ""
        parallelSyncMode = try c.decodeIfPresent(Bool.self, forKey: .parallelSyncMode) ?? true
        parallelSyncVersionID = try c.decodeIfPresent(String.self, forKey: .parallelSyncVersionID) ?? ""
        parallelSeparateVersionID = try c.decodeIfPresent(String.self, forKey: .parallelSeparateVersionID) ?? ""
        panelTab = try c.decodeIfPresent(String.self, forKey: .panelTab) ?? ""
        panelHeightPercent = try c.decodeIfPresent(Int.self, forKey: .panelHeightPercent) ?? 0
        backedUpAt = try c.decode(Date.self, forKey: .backedUpAt)
    }
}

@MainActor
public final class PersonalData: ObservableObject {
    private let defaults: UserDefaults
    private let positionsKey = "gw.readingPositions.v1"
    private let fontSizeKey = "gw.fontSize.v1"
    private let verseByVerseKey = "gw.verseByVerse.v1"
    private let showStrongsKey = "gw.showStrongs.v1"
    private let showRedLettersKey = "gw.showRedLetters.v1"
    private let repeatChapterKey = "gw.repeatChapter.v1"
    private let voiceGenderKey = "gw.voiceGender.v1"
    private let speechSpeedPercentKey = "gw.speechSpeedPercent.v1"
    private let versePauseSecondsKey = "gw.versePauseSeconds.v1"
    private let voiceChoicesKey = "gw.voiceChoices.v1"
    private let historyLogKey = "gw.historyLog.v1"
    private let lastReadingKey = "gw.lastReading.v1"
    private let bookmarksKey = "gw.bookmarks.v1"
    private let highlightsKey = "gw.highlights.v1"
    private let verseNotesKey = "gw.verseNotes.v1"
    private let verseNoteOrderKey = "gw.verseNoteOrder.v1"
    private let compareVersionsKey = "gw.compareVersions.v1"
    private let bookNotesKey = "gw.bookNotes.v1"
    private let chapterNotesKey = "gw.chapterNotes.v1"
    private let verseNoteTimesKey = "gw.verseNoteTimes.v1"
    private let bookNoteTimesKey = "gw.bookNoteTimes.v1"
    private let chapterNoteTimesKey = "gw.chapterNoteTimes.v1"
    private let noteSourcesKey = "gw.noteSources.v1"
    private let verseNoteScopesKey = "gw.verseNoteScopes.v1"
    private let commentaryModuleKey = "gw.commentaryModule.v1"
    private let strongsFallbackKey = "gw.strongsFallbackVersion.v1"
    private let interestedLanguagesKey = "gw.interestedLanguages.v1"
    private let dictionaryHebrewKey = "gw.dictionaryHebrew.v1"
    private let dictionaryGreekKey = "gw.dictionaryGreek.v1"
    private let parallelSyncModeKey = "gw.parallelSyncMode.v1"
    private let parallelSyncVersionKey = "gw.parallelSyncVersion.v1"
    private let parallelSeparateVersionKey = "gw.parallelSeparateVersion.v1"
    private let panelTabKey = "gw.panelTab.v1"
    private let panelHeightPercentKey = "gw.panelHeightPercent.v1"
    private let maxHistoryEntries = 100

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.double(forKey: fontSizeKey)
        self.fontSize = saved > 0 ? saved : 19
        self.verseByVerse = defaults.bool(forKey: verseByVerseKey)
        self.showStrongs = defaults.bool(forKey: showStrongsKey)
        // Default true (REQ-RL-2): only an explicitly stored value
        // turns red letters off.
        self.showRedLetters = defaults.object(forKey: showRedLettersKey) as? Bool ?? true
        self.repeatChapter = defaults.bool(forKey: repeatChapterKey)
        self.voiceGender = defaults.string(forKey: voiceGenderKey) ?? "male"
        self.speechSpeedPercent = defaults.object(forKey: speechSpeedPercentKey) as? Double ?? 78
        self.versePauseSeconds = defaults.object(forKey: versePauseSecondsKey) as? Double ?? 0.8
        if let data = defaults.data(forKey: voiceChoicesKey),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            self.voiceChoices = decoded
        } else {
            self.voiceChoices = [:]
        }
        let log: [HistoryEntry]
        if let data = defaults.data(forKey: "gw.historyLog.v1"),
           let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            log = ReadingHistoryLog.combined(decoded)
        } else {
            log = []
        }
        self.historyLog = log
        let marks: [Bookmark]
        if let data = defaults.data(forKey: "gw.bookmarks.v1"),
           let decoded = try? JSONDecoder().decode([Bookmark].self, from: data) {
            marks = decoded
        } else {
            // Fresh install: start with zero bookmarks.
            marks = []
            defaults.set(try? JSONEncoder().encode(marks), forKey: "gw.bookmarks.v1")
        }
        self.bookmarks = marks
        if let data = defaults.data(forKey: highlightsKey),
           let decoded = try? JSONDecoder().decode([Highlight].self, from: data) {
            self.highlights = decoded
        } else {
            self.highlights = []
        }
        self.verseNotes = defaults.dictionary(forKey: verseNotesKey) as? [String: String] ?? [:]
        self.verseNoteOrder = defaults.stringArray(forKey: verseNoteOrderKey) ?? []
        self.compareVersionIDs = defaults.stringArray(forKey: compareVersionsKey) ?? []
        self.bookNotes = defaults.dictionary(forKey: bookNotesKey) as? [String: String] ?? [:]
        self.chapterNotes = defaults.dictionary(forKey: chapterNotesKey) as? [String: String] ?? [:]
        self.verseNoteTimes = Self.decodeNoteTimes(defaults, verseNoteTimesKey)
        self.bookNoteTimes = Self.decodeNoteTimes(defaults, bookNoteTimesKey)
        self.chapterNoteTimes = Self.decodeNoteTimes(defaults, chapterNoteTimesKey)
        self.noteSources = defaults.dictionary(forKey: noteSourcesKey) as? [String: String] ?? [:]
        if let data = defaults.data(forKey: verseNoteScopesKey),
           let decoded = try? JSONDecoder().decode([String: [Int]].self, from: data) {
            self.verseNoteScopes = decoded
        } else {
            self.verseNoteScopes = [:]
        }
        self.commentaryModuleID = defaults.string(forKey: commentaryModuleKey) ?? ""
        self.strongsFallbackVersionID = defaults.string(forKey: strongsFallbackKey) ?? ""
        self.interestedLanguages = defaults.stringArray(forKey: interestedLanguagesKey) ?? []
        self.dictionaryHebrewID = defaults.string(forKey: dictionaryHebrewKey) ?? ""
        self.dictionaryGreekID = defaults.string(forKey: dictionaryGreekKey) ?? ""
        // Parallel tab (REQ-PA-5): sync is the default mode —
        // only an explicitly stored value selects separate.
        self.parallelSyncMode = defaults.object(forKey: parallelSyncModeKey) as? Bool ?? true
        self.parallelSyncVersionID = defaults.string(forKey: parallelSyncVersionKey) ?? ""
        self.parallelSeparateVersionID = defaults.string(forKey: parallelSeparateVersionKey) ?? ""
        self.panelTab = defaults.string(forKey: panelTabKey) ?? ""
        self.panelHeightPercent = Self.clampedPanelHeightPercent(
            defaults.object(forKey: panelHeightPercentKey) as? Int ?? 30)
        // REQ-NT-19: fold any legacy per-version note keys into the
        // version-less ones. didSet does not fire during init, so
        // persist the note stores explicitly afterwards.
        migrateNotesToVersionlessKeys()
        migrateNoteScopesIntoKeys()
        defaults.set(verseNotes, forKey: verseNotesKey)
        defaults.set(verseNoteOrder, forKey: verseNoteOrderKey)
        defaults.set(bookNotes, forKey: bookNotesKey)
        defaults.set(chapterNotes, forKey: chapterNotesKey)
        defaults.set(try? JSONEncoder().encode(verseNoteTimes),
                     forKey: verseNoteTimesKey)
        defaults.set(try? JSONEncoder().encode(bookNoteTimes),
                     forKey: bookNoteTimesKey)
        defaults.set(try? JSONEncoder().encode(chapterNoteTimes),
                     forKey: chapterNoteTimesKey)
        defaults.set(noteSources, forKey: noteSourcesKey)
        defaults.set(try? JSONEncoder().encode(verseNoteScopes),
                     forKey: verseNoteScopesKey)
    }

    @Published public var fontSize: Double {
        didSet { defaults.set(fontSize, forKey: fontSizeKey) }
    }

    /// When true, each verse renders on its own line; when false (default),
    /// the chapter flows as paragraphs (currently one paragraph per chapter,
    /// since modules carry no paragraph info).
    @Published public var verseByVerse: Bool {
        didSet { defaults.set(verseByVerse, forKey: verseByVerseKey) }
    }

    /// When true (default false), Strong's numbers show after words in
    /// modules that support them, and tapping a number opens its dictionary
    /// entry.
    @Published public var showStrongs: Bool {
        didSet { defaults.set(showStrongs, forKey: showStrongsKey) }
    }

    /// When true (default), the words of Jesus render red and bold
    /// in versions whose module markup tags them (REQ-RL-2/RL-3).
    @Published public var showRedLetters: Bool {
        didSet { defaults.set(showRedLetters, forKey: showRedLettersKey) }
    }

    /// When true, a finished read-aloud reading starts the same
    /// chapter over (REQ-RA-6); default false.
    @Published public var repeatChapter: Bool {
        didSet { defaults.set(repeatChapter, forKey: repeatChapterKey) }
    }

    /// Read-aloud voice gender (REQ-RA-7): a SpeechText
    /// GenderPreference raw value ("automatic", "female" or
    /// "male"); default "male".
    @Published public var voiceGender: String {
        didSet { defaults.set(voiceGender, forKey: voiceGenderKey) }
    }

    /// Read-aloud speed as a percentage of the iOS default
    /// rate (REQ-RA-7); default 78.
    @Published public var speechSpeedPercent: Double {
        didSet { defaults.set(speechSpeedPercent, forKey: speechSpeedPercentKey) }
    }

    /// The pause between verses when reading aloud, in
    /// seconds (REQ-RA-7); default 0.8.
    @Published public var versePauseSeconds: Double {
        didSet { defaults.set(versePauseSeconds, forKey: versePauseSecondsKey) }
    }

    /// The voice picked per language (REQ-RA-8): primary
    /// language code -> speech voice identifier. Absent =
    /// automatic (follow the gender preference).
    @Published public var voiceChoices: [String: String] {
        didSet {
            defaults.set(try? JSONEncoder().encode(voiceChoices),
                         forKey: voiceChoicesKey)
        }
    }

    /// Full reading history, most recent first. Persisted in UserDefaults.
    @Published public var historyLog: [HistoryEntry] {
        didSet {
            defaults.set(try? JSONEncoder().encode(historyLog), forKey: historyLogKey)
            syncHistoryToiCloud()
        }
    }

    /// Named ribbon bookmarks. Persisted in UserDefaults.
    @Published public var bookmarks: [Bookmark] {
        didSet {
            defaults.set(try? JSONEncoder().encode(bookmarks), forKey: bookmarksKey)
            syncBookmarksToiCloud()
        }
    }

    /// Verse highlights (REQ-HL-3): passage-keyed like notes, so
    /// they show in every version; each records the version it was
    /// made in and when. Persisted in UserDefaults.
    @Published public var highlights: [Highlight] {
        didSet {
            defaults.set(try? JSONEncoder().encode(highlights), forKey: highlightsKey)
            syncHighlightsToiCloud()
        }
    }

    /// Highlights the selected verses of one chapter: one
    /// highlight per contiguous run of the selection, each
    /// stamped with the current time and the version being read;
    /// overlapping or touching highlights merge (HighlightLogic).
    public func addHighlight(testament: Int, book: Int, chapter: Int,
                             verses: Set<Int>, version: String) {
        guard !verses.isEmpty else { return }
        var list = highlights
        for run in HighlightLogic.runs(of: verses) {
            list = HighlightLogic.adding(
                Highlight(testament: testament, book: book,
                          chapter: chapter,
                          startVerse: run.lowerBound,
                          endVerse: run.upperBound,
                          version: version, createdAt: Date()),
                to: list)
        }
        highlights = list
    }

    /// Removes the given verses of one chapter from the
    /// highlights (the reader's Unhighlight action on a fully
    /// highlighted selection): spans shrink or split as needed
    /// (HighlightLogic.subtracting).
    public func removeHighlight(testament: Int, book: Int, chapter: Int,
                                verses: Set<Int>) {
        guard !verses.isEmpty else { return }
        highlights = HighlightLogic.subtracting(verses: verses,
                                                testament: testament,
                                                book: book, chapter: chapter,
                                                from: highlights)
    }

    /// Removes one highlight (the Highlights tab's swipe-delete).
    public func removeHighlight(id: UUID) {
        highlights = HighlightLogic.removing(id: id, from: highlights)
    }

    /// The verses highlighted in the chapter being read — from
    /// highlights made in any version (REQ-HL-2).
    public func highlightedVerses(testament: Int, book: Int,
                                  chapter: Int) -> Set<Int> {
        HighlightLogic.highlightedVerses(in: highlights,
                                         testament: testament,
                                         book: book, chapter: chapter)
    }

    /// Per-verse text notes, keyed by
    /// "<testament>:<book>:<chapter>:<verse>" (REQ-NT-11) — no
    /// version: notes are shared across versions (REQ-NT-19).
    /// Persisted in UserDefaults.
    @Published public var verseNotes: [String: String] {
        didSet {
            defaults.set(verseNotes, forKey: verseNotesKey)
            syncNotesToiCloud()
        }
    }

    /// Verse-note keys ordered most-recently-saved first (notes
    /// missing from the list sort last, in canonical order).
    /// Maintained by `setVerseNote`.
    @Published public var verseNoteOrder: [String] {
        didSet { defaults.set(verseNoteOrder, forKey: verseNoteOrderKey) }
    }

    /// Ids of the versions the Compare panel shows besides the one being
    /// read. Empty (the default) means Compare shows only the current
    /// version. Persisted in UserDefaults.
    @Published public var compareVersionIDs: [String] {
        didSet { defaults.set(compareVersionIDs, forKey: compareVersionsKey) }
    }

    /// Adds or removes a version from the Compare setting.
    public func toggleCompareVersion(_ id: String) {
        if let i = compareVersionIDs.firstIndex(of: id) {
            compareVersionIDs.remove(at: i)
        } else {
            compareVersionIDs.append(id)
        }
    }

    /// Parallel tab: true while the parallel view is in sync
    /// mode (REQ-PA-5). Persisted in UserDefaults.
    @Published public var parallelSyncMode: Bool {
        didSet { defaults.set(parallelSyncMode, forKey: parallelSyncModeKey) }
    }

    /// The parallel view's version in sync mode (REQ-PA-5);
    /// empty until the user picks one. Persisted in UserDefaults.
    @Published public var parallelSyncVersionID: String {
        didSet { defaults.set(parallelSyncVersionID, forKey: parallelSyncVersionKey) }
    }

    /// The parallel view's version in separate mode (REQ-PA-5).
    /// Its book and chapter are deliberately not persisted: a
    /// fresh session starts separate mode from the chapter
    /// being read. Persisted in UserDefaults.
    @Published public var parallelSeparateVersionID: String {
        didSet { defaults.set(parallelSeparateVersionID, forKey: parallelSeparateVersionKey) }
    }

    /// The auxiliary panel's current mode (REQ-AP-21), held
    /// as a PanelTab raw value: the panel restores it when it
    /// opens and rewrites it on every mode change. Empty
    /// until a mode is first stored — the panel then starts
    /// on Notes. Persisted in UserDefaults.
    @Published public var panelTab: String {
        didSet { defaults.set(panelTab, forKey: panelTabKey) }
    }

    /// The Panel height stops (REQ-AP-22): 25% to 50% in 5%
    /// steps. A stored or restored value snaps to the nearest
    /// stop, so the setting always holds one of them.
    public static func clampedPanelHeightPercent(_ value: Int) -> Int {
        let snapped = Int((Double(value) / 5).rounded()) * 5
        return min(50, max(25, snapped))
    }

    /// The auxiliary panel's height (REQ-AP-22) as a
    /// percentage of the reader's height — 25% to 50% in 5%
    /// steps, 30% until changed. The one height serves every
    /// mode. Persisted in UserDefaults.
    @Published public var panelHeightPercent: Int {
        didSet { defaults.set(panelHeightPercent, forKey: panelHeightPercentKey) }
    }

    /// Book-level notes (REQ-NT-14), keyed by
    /// "<testament>:<book>" (see BookNoteKey). One note per book,
    /// shared across versions (REQ-NT-19), alongside the chapter-
    /// and verse-level notes. Persisted in UserDefaults.
    @Published public var bookNotes: [String: String] {
        didSet {
            defaults.set(bookNotes, forKey: bookNotesKey)
            syncBookNotesToiCloud()
        }
    }

    /// Chapter-level notes (REQ-NT-14), keyed by
    /// "<testament>:<book>:<chapter>" (see ChapterNoteKey), shared
    /// across versions (REQ-NT-19). Persisted in UserDefaults.
    @Published public var chapterNotes: [String: String] {
        didSet {
            defaults.set(chapterNotes, forKey: chapterNotesKey)
            syncChapterNotesToiCloud()
        }
    }

    /// Creation / last-edit times for verse notes (REQ-NT-17), keyed
    /// like `verseNotes`. Maintained by `setVerseNote`.
    /// Persisted in UserDefaults.
    @Published public var verseNoteTimes: [String: NoteTimes] {
        didSet {
            defaults.set(try? JSONEncoder().encode(verseNoteTimes), forKey: verseNoteTimesKey)
            syncVerseNoteTimesToiCloud()
        }
    }

    /// Creation / last-edit times for book notes (REQ-NT-17).
    @Published public var bookNoteTimes: [String: NoteTimes] {
        didSet {
            defaults.set(try? JSONEncoder().encode(bookNoteTimes), forKey: bookNoteTimesKey)
            syncBookNoteTimesToiCloud()
        }
    }

    /// Creation / last-edit times for chapter notes (REQ-NT-17).
    @Published public var chapterNoteTimes: [String: NoteTimes] {
        didSet {
            defaults.set(try? JSONEncoder().encode(chapterNoteTimes), forKey: chapterNoteTimesKey)
            syncChapterNoteTimesToiCloud()
        }
    }

    /// The version each note was first written in (REQ-NT-19), keyed
    /// like the notes; all three scopes share one map (their key
    /// shapes cannot collide). Shown as a tag in the Notes list.
    /// Maintained by the note setters and by migration.
    /// Persisted in UserDefaults.
    @Published public var noteSources: [String: String] {
        didSet {
            defaults.set(noteSources, forKey: noteSourcesKey)
            syncNoteSourcesToiCloud()
        }
    }

    /// The verses each verse note was taken on (REQ-NT-22), keyed
    /// like the notes: the note's scope when it was saved from a
    /// multi-verse selection. A note with no entry was taken on
    /// its anchor verse alone. Persisted in UserDefaults as JSON.
    @Published public var verseNoteScopes: [String: [Int]] {
        didSet {
            defaults.set(try? JSONEncoder().encode(verseNoteScopes),
                         forKey: verseNoteScopesKey)
            syncVerseNoteScopesToiCloud()
        }
    }

    private static func decodeNoteTimes(_ defaults: UserDefaults,
                                        _ key: String) -> [String: NoteTimes] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([String: NoteTimes].self, from: data)
        else { return [:] }
        return decoded
    }

    /// Applies the REQ-NT-17 stamping rules for one note key: a first
    /// save sets both times, saving changed text moves only
    /// `updatedAt`, saving identical text changes nothing. A note
    /// that predates timestamps has no times entry; its first later
    /// edit stamps `updatedAt` with `createdAt` left nil.
    private func stampedTimes(_ times: [String: NoteTimes], key: String,
                              isNew: Bool, changed: Bool) -> [String: NoteTimes] {
        guard isNew || changed else { return times }
        var t = times
        let now = Date()
        if isNew {
            t[key] = NoteTimes(createdAt: now, updatedAt: now)
        } else if var existing = t[key] {
            existing.updatedAt = now
            t[key] = existing
        } else {
            t[key] = NoteTimes(createdAt: nil, updatedAt: now)
        }
        return t
    }

    /// The commentary module the auxiliary panel shows (REQ-AP-4).
    /// "" means none chosen: the panel uses the first installed
    /// renderable commentary. Persisted in UserDefaults.
    @Published public var commentaryModuleID: String {
        didSet { defaults.set(commentaryModuleID, forKey: commentaryModuleKey) }
    }

    /// Version whose Strong's numbers render the selected verse in the
    /// auxiliary panel when the version being read has none (REQ-AP-7).
    /// "" means automatic: the first installed Strong's version.
    /// Persisted in UserDefaults.
    @Published public var strongsFallbackVersionID: String {
        didSet { defaults.set(strongsFallbackVersionID, forKey: strongsFallbackKey) }
    }

    /// Primary language codes the download lists are filtered to
    /// (REQ-LG-1), e.g. ["en", "zh"]. Empty means no filtering.
    /// Persisted in UserDefaults.
    @Published public var interestedLanguages: [String] {
        didSet { defaults.set(interestedLanguages, forKey: interestedLanguagesKey) }
    }

    /// Dictionaries used for Strong's lookups (REQ-DC-2): the module
    /// IDs serving Hebrew ("H") and Greek ("G") keys. "" means
    /// automatic — StrongsHebrew / StrongsGreek. Persisted in
    /// UserDefaults.
    @Published public var dictionaryHebrewID: String {
        didSet { defaults.set(dictionaryHebrewID, forKey: dictionaryHebrewKey) }
    }

    @Published public var dictionaryGreekID: String {
        didSet { defaults.set(dictionaryGreekID, forKey: dictionaryGreekKey) }
    }

    /// Records where a note was first written (REQ-NT-19): only the
    /// first save of a note sets its source; later edits keep it.
    private func recordNoteSource(_ source: String?, forKey key: String,
                                  isNew: Bool) {
        guard isNew, let source, !source.isEmpty,
              noteSources[key] == nil else { return }
        noteSources[key] = source
    }

    /// Builds the storage key for a book-level note.
    public func bookNoteKey(testament: Int, book: Int) -> String {
        BookNoteKey.make(testament: testament, book: book)
    }

    /// Returns the book-level note for a key, or nil when there is none.
    public func bookNote(forKey key: String) -> String? {
        let note = bookNotes[key]
        return (note?.isEmpty ?? true) ? nil : note
    }

    /// Stores a book-level note; an empty/nil text removes it (and
    /// its times and source). Saves stamp the note's times
    /// (REQ-NT-17) and record its source version (REQ-NT-19).
    public func setBookNote(_ text: String?, forKey key: String,
                            source: String? = nil) {
        if let text, !text.isEmpty {
            let old = bookNotes[key]
            bookNotes[key] = text
            bookNoteTimes = stampedTimes(bookNoteTimes, key: key,
                                         isNew: old == nil, changed: old != text)
            recordNoteSource(source, forKey: key, isNew: old == nil)
        } else {
            bookNotes.removeValue(forKey: key)
            bookNoteTimes.removeValue(forKey: key)
            noteSources.removeValue(forKey: key)
        }
    }

    /// Builds the storage key for a chapter-level note.
    public func chapterNoteKey(testament: Int, book: Int,
                               chapter: Int) -> String {
        ChapterNoteKey.make(testament: testament,
                            book: book, chapter: chapter)
    }

    /// Returns the chapter-level note for a key, or nil when there is none.
    public func chapterNote(forKey key: String) -> String? {
        let note = chapterNotes[key]
        return (note?.isEmpty ?? true) ? nil : note
    }

    /// Stores a chapter-level note; an empty/nil text removes it
    /// (and its times and source). Saves stamp the note's times
    /// (REQ-NT-17) and record its source version (REQ-NT-19).
    public func setChapterNote(_ text: String?, forKey key: String,
                               source: String? = nil) {
        if let text, !text.isEmpty {
            let old = chapterNotes[key]
            chapterNotes[key] = text
            chapterNoteTimes = stampedTimes(chapterNoteTimes, key: key,
                                            isNew: old == nil, changed: old != text)
            recordNoteSource(source, forKey: key, isNew: old == nil)
        } else {
            chapterNotes.removeValue(forKey: key)
            chapterNoteTimes.removeValue(forKey: key)
            noteSources.removeValue(forKey: key)
        }
    }

    /// Builds the storage key for a verse note; a multi-verse
    /// scope becomes part of the key (REQ-NT-22).
    public func verseNoteKey(testament: Int, book: Int,
                             chapter: Int, verse: Int,
                             scope: [Int] = []) -> String {
        NoteKey.make(testament: testament, book: book,
                     chapter: chapter, verse: verse, scope: scope)
    }

    /// The keys of every verse note anchored at a verse
    /// (REQ-NT-22): a verse can carry several notes, one per
    /// scope.
    public func verseNoteKeys(testament: Int, book: Int,
                              chapter: Int, verse: Int) -> [String] {
        verseNotes.keys.filter { key in
            guard let p = NoteKey.parse(key) else { return false }
            return p.testament == testament && p.book == book
                && p.chapter == chapter && p.verse == verse
        }
    }

    /// Returns the note for a verse, or nil when there is none.
    public func verseNote(forKey key: String) -> String? {
        let note = verseNotes[key]
        return (note?.isEmpty ?? true) ? nil : note
    }

    /// The verses a verse note was taken on (REQ-NT-22): the
    /// scope its key carries — the anchor verse alone for a
    /// plain key.
    public func verseNoteScope(forKey key: String) -> [Int] {
        NoteKey.parse(key)?.scope ?? []
    }

    /// Stores a verse note; an empty/nil text removes it (and its
    /// times and source). Saving moves the note to the front of
    /// `verseNoteOrder` (latest on top), stamps its times
    /// (REQ-NT-17), and records its source version (REQ-NT-19).
    public func setVerseNote(_ text: String?, forKey key: String,
                             source: String? = nil) {
        if let text, !text.isEmpty {
            let old = verseNotes[key]
            verseNotes[key] = text
            verseNoteOrder.removeAll { $0 == key }
            verseNoteOrder.insert(key, at: 0)
            verseNoteTimes = stampedTimes(verseNoteTimes, key: key,
                                           isNew: old == nil, changed: old != text)
            recordNoteSource(source, forKey: key, isNew: old == nil)
        } else {
            verseNotes.removeValue(forKey: key)
            verseNoteOrder.removeAll { $0 == key }
            verseNoteTimes.removeValue(forKey: key)
            noteSources.removeValue(forKey: key)
            verseNoteScopes.removeValue(forKey: key)
        }
    }

    /// REQ-NT-22: the first scope build kept a note's scope in
    /// the side store (`verseNoteScopes`); the scope now lives in
    /// the note's key. Fold any side-store scopes into the keys,
    /// carrying text, order, times, and source, then empty the
    /// side store.
    private func migrateNoteScopesIntoKeys() {
        guard !verseNoteScopes.isEmpty else { return }
        for (key, scope) in verseNoteScopes where scope.count > 1 {
            guard let parsed = NoteKey.parse(key),
                  parsed.scope.count == 1,
                  let text = verseNotes[key] else { continue }
            let scoped = NoteKey.make(testament: parsed.testament,
                                      book: parsed.book,
                                      chapter: parsed.chapter,
                                      verse: parsed.verse,
                                      scope: scope)
            verseNotes.removeValue(forKey: key)
            verseNotes[scoped] = text
            if let i = verseNoteOrder.firstIndex(of: key) {
                verseNoteOrder[i] = scoped
            }
            if let times = verseNoteTimes.removeValue(forKey: key) {
                verseNoteTimes[scoped] = times
            }
            if let source = noteSources.removeValue(forKey: key) {
                noteSources[scoped] = source
            }
        }
        verseNoteScopes = [:]
    }

    // MARK: - REQ-NT-19 migration (per-version keys -> shared keys)

    /// One note store after migration; `changed` is false when the
    /// store held no legacy keys, in which case nothing is applied.
    private struct MigratedNotes {
        var notes: [String: String]
        var times: [String: NoteTimes]
        var order: [String]
        var sources: [String: String]
        var changed: Bool
    }

    /// Folds one store's legacy per-version entries
    /// ("{moduleID}:...") into their version-less keys. Constituents
    /// of a merged note sort newest first — an already version-less
    /// entry first, then by `order` position (verse notes), then by
    /// last-edit time; ties break by key so the result is
    /// deterministic. Merged text joins the distinct constituent
    /// texts in that order with a blank line between; merged times
    /// keep the earliest creation and the latest edit; the source
    /// is the newest legacy constituent's module (an existing source
    /// for the note is kept).
    private static func mergedVersionless(
        notes: [String: String], times: [String: NoteTimes],
        order: [String], sources: [String: String], newPartCount: Int
    ) -> MigratedNotes {
        var groups: [String: [(moduleID: String?, oldKey: String)]] = [:]
        var changed = false
        for key in notes.keys {
            if let split = NoteKeyMigration.splitLegacy(
                key, newPartCount: newPartCount) {
                groups[split.key, default: []].append((split.moduleID, key))
                changed = true
            } else {
                groups[key, default: []].append((nil, key))
            }
        }
        guard changed else {
            return MigratedNotes(notes: notes, times: times, order: order,
                                 sources: sources, changed: false)
        }
        let rank = Dictionary(uniqueKeysWithValues:
            order.enumerated().map { ($0.element, $0.offset) })
        func recency(_ oldKey: String) -> (Int, Date) {
            (rank[oldKey] ?? .max, times[oldKey]?.updatedAt ?? .distantPast)
        }
        var newNotes: [String: String] = [:]
        var newTimes: [String: NoteTimes] = [:]
        var newSources = sources
        for (newKey, constituents) in groups {
            let sorted = constituents.sorted { a, b in
                if (a.moduleID == nil) != (b.moduleID == nil) {
                    return a.moduleID == nil
                }
                let ra = recency(a.oldKey), rb = recency(b.oldKey)
                if ra.0 != rb.0 { return ra.0 < rb.0 }
                if ra.1 != rb.1 { return ra.1 > rb.1 }
                return a.oldKey < b.oldKey
            }
            var texts: [String] = []
            for c in sorted {
                if let t = notes[c.oldKey], !t.isEmpty,
                   !texts.contains(t) {
                    texts.append(t)
                }
            }
            newNotes[newKey] = texts.joined(separator: "\n\n")
            let stamps = sorted.compactMap { times[$0.oldKey] }
            if !stamps.isEmpty {
                newTimes[newKey] = NoteTimes(
                    createdAt: stamps.compactMap(\.createdAt).min(),
                    updatedAt: stamps.map(\.updatedAt).max() ?? .distantPast)
            }
            if newSources[newKey] == nil {
                newSources[newKey] =
                    sorted.first { $0.moduleID != nil }?.moduleID
            }
        }
        let newOrder = groups.keys.sorted { a, b in
            let ra = groups[a]!.map { rank[$0.oldKey] ?? .max }.min() ?? .max
            let rb = groups[b]!.map { rank[$0.oldKey] ?? .max }.min() ?? .max
            if ra != rb { return ra < rb }
            return a < b
        }
        return MigratedNotes(notes: newNotes, times: newTimes,
                             order: newOrder, sources: newSources,
                             changed: true)
    }

    /// Converts all three note stores to version-less keys
    /// (REQ-NT-19). Runs at init and after any backup, iCloud, or
    /// file import applies data, so notes arriving in the legacy
    /// format from an older build are folded in too. Idempotent:
    /// with no legacy keys it changes nothing.
    private func migrateNotesToVersionlessKeys() {
        let v = Self.mergedVersionless(
            notes: verseNotes, times: verseNoteTimes,
            order: verseNoteOrder, sources: noteSources, newPartCount: 4)
        if v.changed {
            verseNotes = v.notes
            verseNoteTimes = v.times
            verseNoteOrder = v.order
            noteSources = v.sources
        }
        let b = Self.mergedVersionless(
            notes: bookNotes, times: bookNoteTimes,
            order: [], sources: noteSources, newPartCount: 2)
        if b.changed {
            bookNotes = b.notes
            bookNoteTimes = b.times
            noteSources = b.sources
        }
        let c = Self.mergedVersionless(
            notes: chapterNotes, times: chapterNoteTimes,
            order: [], sources: noteSources, newPartCount: 3)
        if c.changed {
            chapterNotes = c.notes
            chapterNoteTimes = c.times
            noteSources = c.sources
        }
    }

    /// Replaces the bookmark with the same id, stamping its
    /// `updatedAt` (REQ-BM-10); `createdAt` is carried over from the
    /// stored copy (or the passed one, or now, in that order).
    public func updateBookmark(_ bookmark: Bookmark) {
        if let i = bookmarks.firstIndex(where: { $0.id == bookmark.id }) {
            var b = bookmark
            b.createdAt = bookmarks[i].createdAt ?? b.createdAt ?? Date()
            b.updatedAt = Date()
            bookmarks[i] = b
        }
    }

    /// Points an existing bookmark at another chapter. Used by the bookmarks
    /// panel's Assign and the reader's Assign Bookmark so both behave alike.
    public func assignBookmark(_ bookmark: Bookmark,
                               testament: Int, book: Int, chapter: Int,
                               verse: Int? = nil) {
        updateBookmark(bookmark.moved(testament: testament, book: book,
                                      chapter: chapter, verse: verse))
    }

    /// Removes the bookmark with the same id.
    public func deleteBookmark(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
    }

    /// Reorders the bookmarks (the panel's drag, REQ-BM-14).
    /// The array's order is the display order everywhere —
    /// panel, reader ribbons, Assign list — and the move
    /// persists like any other change. Reordering is not an
    /// edit: it stamps no times (REQ-BM-10).
    public func moveBookmarks(fromOffsets source: IndexSet, toOffset destination: Int) {
        bookmarks.move(fromOffsets: source, toOffset: destination)
    }

    /// A new bookmark at the given location that is NOT stored yet. The
    /// ribbon color comes from the default palette in creation order. The
    /// editor stores it with `saveBookmark` when the user taps Save; cancelling
    /// the editor just drops the draft.
    public func makeBookmarkDraft(name: String, testament: Int, book: Int,
                                  chapter: Int, verse: Int? = nil) -> Bookmark {
        let c = Bookmark.paletteColor(at: bookmarks.count)
        return Bookmark(name: name, red: c.red, green: c.green, blue: c.blue,
                        testament: testament, book: book, chapter: chapter,
                        verse: verse)
    }

    /// Stores a bookmark: replaces the one with the same id, or appends a
    /// new one (a draft from `makeBookmarkDraft`). Stamps its times
    /// (REQ-BM-10): a new bookmark gets both, a replacement only
    /// `updatedAt`.
    public func saveBookmark(_ bookmark: Bookmark) {
        if bookmarks.contains(where: { $0.id == bookmark.id }) {
            updateBookmark(bookmark)
        } else {
            var b = bookmark
            let now = Date()
            if b.createdAt == nil { b.createdAt = now }
            b.updatedAt = now
            bookmarks.append(b)
        }
    }

    /// Records a visited chapter. A revisit within 24 hours of an entry's
    /// first visit joins that entry (another timestamp, and the version if
    /// new) and moves it to the front; otherwise a new entry is added.
    public func recordHistory(moduleID: String, bookName: String,
                              testament: Int, book: Int, chapter: Int) {
        historyLog = ReadingHistoryLog.recording(
            moduleID: moduleID, bookName: bookName, testament: testament,
            book: book, chapter: chapter, into: historyLog,
            limit: maxHistoryEntries)
    }

    public func deleteHistory(at offsets: IndexSet) {
        historyLog.remove(atOffsets: offsets)
    }

    public func clearHistory() {
        historyLog = []
    }

    /// Remembers the last selected reading location across app launches.
    public func saveLastReading(moduleID: String, testament: Int, book: Int, chapter: Int) {
        defaults.set([
            "moduleID": moduleID,
            "testament": testament,
            "book": book,
            "chapter": chapter
        ], forKey: lastReadingKey)
    }

    public func loadLastReading() -> (moduleID: String, testament: Int, book: Int, chapter: Int)? {
        guard let dict = defaults.dictionary(forKey: lastReadingKey),
              let moduleID = dict["moduleID"] as? String,
              let testament = dict["testament"] as? Int,
              let book = dict["book"] as? Int,
              let chapter = dict["chapter"] as? Int
        else { return nil }
        return (moduleID, testament, book, chapter)
    }

    public func position(for moduleID: String) -> ReadingPosition? {
        positions[moduleID]
    }

    public func savePosition(_ position: ReadingPosition, for moduleID: String) {
        var p = positions
        p[moduleID] = position
        positions = p
    }

    private var positions: [String: ReadingPosition] {
        get {
            guard let data = defaults.data(forKey: positionsKey),
                  let decoded = try? JSONDecoder().decode([String: ReadingPosition].self, from: data)
            else { return [:] }
            return decoded
        }
        set {
            defaults.set(try? JSONEncoder().encode(newValue), forKey: positionsKey)
        }
    }

    public func makeBackup(installedModuleIDs: [String]) -> BackupPayload {
        BackupPayload(fontSize: fontSize,
                      verseByVerse: verseByVerse,
                      showStrongs: showStrongs,
                      showRedLetters: showRedLetters,
                      repeatChapter: repeatChapter,
                      voiceGender: voiceGender,
                      speechSpeedPercent: speechSpeedPercent,
                      versePauseSeconds: versePauseSeconds,
                      voiceChoices: voiceChoices,
                      positions: positions,
                      installedModuleIDs: installedModuleIDs,
                      bookmarks: bookmarks,
                      highlights: highlights,
                      verseNotes: verseNotes,
                      verseNoteOrder: verseNoteOrder,
                      compareVersionIDs: compareVersionIDs,
                      bookNotes: bookNotes,
                      chapterNotes: chapterNotes,
                      verseNoteTimes: verseNoteTimes,
                      bookNoteTimes: bookNoteTimes,
                      chapterNoteTimes: chapterNoteTimes,
                      noteSources: noteSources,
                      verseNoteScopes: verseNoteScopes,
                      commentaryModuleID: commentaryModuleID,
                      strongsFallbackVersionID: strongsFallbackVersionID,
                      interestedLanguages: interestedLanguages,
                      dictionaryHebrewID: dictionaryHebrewID,
                      dictionaryGreekID: dictionaryGreekID,
                      parallelSyncMode: parallelSyncMode,
                      parallelSyncVersionID: parallelSyncVersionID,
                      parallelSeparateVersionID: parallelSeparateVersionID,
                      panelTab: panelTab,
                      panelHeightPercent: panelHeightPercent,
                      backedUpAt: Date())
    }

    public func applyBackup(_ payload: BackupPayload) {
        fontSize = payload.fontSize
        verseByVerse = payload.verseByVerse
        showStrongs = payload.showStrongs
        showRedLetters = payload.showRedLetters
        repeatChapter = payload.repeatChapter
        voiceGender = payload.voiceGender
        speechSpeedPercent = payload.speechSpeedPercent
        versePauseSeconds = payload.versePauseSeconds
        if !payload.voiceChoices.isEmpty {
            voiceChoices = payload.voiceChoices
        }
        positions = payload.positions
        // Old backups predate bookmarks (decode yields []); don't let
        // those wipe the current ribbons.
        if !payload.bookmarks.isEmpty {
            bookmarks = payload.bookmarks
        }
        // Same guard for notes.
        if !payload.verseNotes.isEmpty {
            verseNotes = payload.verseNotes
        }
        if !payload.verseNoteOrder.isEmpty {
            verseNoteOrder = payload.verseNoteOrder
        }
        // Same guard: backups made before Compare existed decode to [].
        if !payload.compareVersionIDs.isEmpty {
            compareVersionIDs = payload.compareVersionIDs
        }
        // Same guard for the scoped notes (payloads before v7 decode to [:]).
        if !payload.bookNotes.isEmpty {
            bookNotes = payload.bookNotes
        }
        if !payload.chapterNotes.isEmpty {
            chapterNotes = payload.chapterNotes
        }
        // Note times (payload v8+; older payloads decode to [:] and
        // leave current times alone). Times for notes that don't
        // exist are dropped.
        if !payload.verseNoteTimes.isEmpty {
            verseNoteTimes = payload.verseNoteTimes.filter { verseNotes[$0.key] != nil }
        }
        if !payload.bookNoteTimes.isEmpty {
            bookNoteTimes = payload.bookNoteTimes.filter { bookNotes[$0.key] != nil }
        }
        if !payload.chapterNoteTimes.isEmpty {
            chapterNoteTimes = payload.chapterNoteTimes.filter { chapterNotes[$0.key] != nil }
        }
        if !payload.commentaryModuleID.isEmpty {
            commentaryModuleID = payload.commentaryModuleID
        }
        if !payload.strongsFallbackVersionID.isEmpty {
            strongsFallbackVersionID = payload.strongsFallbackVersionID
        }
        // Download languages + dictionaries (payload v9+; older
        // payloads decode to empty and leave current values alone).
        if !payload.interestedLanguages.isEmpty {
            interestedLanguages = payload.interestedLanguages
        }
        if !payload.dictionaryHebrewID.isEmpty {
            dictionaryHebrewID = payload.dictionaryHebrewID
        }
        if !payload.dictionaryGreekID.isEmpty {
            dictionaryGreekID = payload.dictionaryGreekID
        }
        // Parallel tab (payload v12+; older payloads decode to
        // sync mode and empty ids, which leave current version
        // choices alone).
        parallelSyncMode = payload.parallelSyncMode
        if !payload.parallelSyncVersionID.isEmpty {
            parallelSyncVersionID = payload.parallelSyncVersionID
        }
        if !payload.parallelSeparateVersionID.isEmpty {
            parallelSeparateVersionID = payload.parallelSeparateVersionID
        }
        // Panel mode (payload v13+; older payloads decode to
        // "" and leave the current mode alone).
        if !payload.panelTab.isEmpty {
            panelTab = payload.panelTab
        }
        // Panel height (payload v14+; older payloads decode to
        // 0 and leave the current height alone).
        if payload.panelHeightPercent > 0 {
            panelHeightPercent = Self.clampedPanelHeightPercent(payload.panelHeightPercent)
        }
        // Note sources (payload v10+; older payloads decode to [:]
        // and leave current sources alone).
        if !payload.noteSources.isEmpty {
            noteSources = payload.noteSources
        }
        // Note scopes (payload v15+; older payloads decode to [:]
        // and leave current scopes alone). Scopes for notes that
        // don't exist are dropped.
        if !payload.verseNoteScopes.isEmpty {
            verseNoteScopes = payload.verseNoteScopes.filter { verseNotes[$0.key] != nil }
        }
        // Fold any side-store scopes (payloads from the first
        // scope build) into the notes' keys (REQ-NT-22).
        migrateNoteScopesIntoKeys()
        // Highlights (payload v11+; older payloads decode to []
        // and leave current highlights alone, like bookmarks).
        if !payload.highlights.isEmpty {
            highlights = payload.highlights
        }
        // Notes in payloads from older builds still carry per-version
        // keys; fold them into the shared keys (REQ-NT-19). Also
        // derives sources for those payloads.
        migrateNotesToVersionlessKeys()
    }

    // MARK: - iCloud sync

    /// Settings snapshot for iCloud (JSON). Includes repository URL and
    /// installed module IDs so a new device can restore its library.
    public struct iCloudSettings: Codable {
        public var fontSize: Double
        public var verseByVerse: Bool
        public var showStrongs: Bool
        /// Optional so settings files written before red letters
        /// existed still decode (nil = leave the current value).
        public var showRedLetters: Bool?
        public var repositoryURL: String
        public var installedModuleIDs: [String]
        /// Optional so settings.json files written before Compare existed
        /// still decode (nil = leave the current setting alone).
        public var compareVersionIDs: [String]?
        /// Optional so older settings.json files still decode
        /// (nil = leave the current setting alone).
        public var commentaryModuleID: String?
        public var strongsFallbackVersionID: String?
        /// Download-list languages + Strong's dictionaries (REQ-LG-1,
        /// REQ-DC-2); optional for the same reason.
        public var interestedLanguages: [String]?
        public var dictionaryHebrewID: String?
        public var dictionaryGreekID: String?
        /// Parallel tab mode + per-mode versions (REQ-PA-5);
        /// optional for the same reason.
        public var parallelSyncMode: Bool?
        public var parallelSyncVersionID: String?
        public var parallelSeparateVersionID: String?
        /// The panel's remembered mode (REQ-AP-21); optional
        /// for the same reason.
        public var panelTab: String?
        /// The panel's height percentage (REQ-AP-22); optional
        /// for the same reason.
        public var panelHeightPercent: Int?
        /// The read-aloud repeat preference (REQ-RA-6); optional
        /// for the same reason.
        public var repeatChapter: Bool?
        /// Read-aloud voice style (REQ-RA-7/RA-8); optional
        /// for the same reason.
        public var voiceGender: String?
        public var speechSpeedPercent: Double?
        public var versePauseSeconds: Double?
        public var voiceChoices: [String: String]?
    }

    private func syncBookmarksToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(bookmarks, as: .bookmarks)
    }

    private func syncHighlightsToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(highlights, as: .highlights)
    }

    private func syncNotesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(verseNotes, as: .notes)
    }

    private func syncBookNotesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(bookNotes, as: .bookNotes)
    }

    private func syncChapterNotesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(chapterNotes, as: .chapterNotes)
    }

    private func syncVerseNoteTimesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(verseNoteTimes, as: .verseNoteTimes)
    }

    private func syncBookNoteTimesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(bookNoteTimes, as: .bookNoteTimes)
    }

    private func syncChapterNoteTimesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(chapterNoteTimes, as: .chapterNoteTimes)
    }

    private func syncNoteSourcesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(noteSources, as: .noteSources)
    }

    private func syncVerseNoteScopesToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(verseNoteScopes, as: .verseNoteScopes)
    }

    private func syncHistoryToiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        try? iCloudSync.shared.save(historyLog, as: .history)
    }

    /// Syncs all data to iCloud immediately (called when the toggle is enabled).
    /// Ensures the JSON files exist so the folder becomes visible in Files.
    public func syncAllToiCloud(repositoryURL: String,
                                installedModuleIDs: [String]) {
        guard iCloudSync.shared.isEnabled else { return }
        iCloudSync.shared.ensureFolders()
        // Save even empty collections so the files (and folder) appear.
        try? iCloudSync.shared.save(bookmarks, as: .bookmarks)
        try? iCloudSync.shared.save(highlights, as: .highlights)
        try? iCloudSync.shared.save(verseNotes, as: .notes)
        try? iCloudSync.shared.save(bookNotes, as: .bookNotes)
        try? iCloudSync.shared.save(chapterNotes, as: .chapterNotes)
        try? iCloudSync.shared.save(verseNoteTimes, as: .verseNoteTimes)
        try? iCloudSync.shared.save(bookNoteTimes, as: .bookNoteTimes)
        try? iCloudSync.shared.save(chapterNoteTimes, as: .chapterNoteTimes)
        try? iCloudSync.shared.save(noteSources, as: .noteSources)
        try? iCloudSync.shared.save(verseNoteScopes, as: .verseNoteScopes)
        try? iCloudSync.shared.save(historyLog, as: .history)
        syncSettingsToiCloud(repositoryURL: repositoryURL,
                              installedModuleIDs: installedModuleIDs)
    }

    /// Call when settings change (font size, toggles, installed modules).
    public func syncSettingsToiCloud(repositoryURL: String,
                                     installedModuleIDs: [String]) {
        guard iCloudSync.shared.isEnabled else { return }
        let settings = iCloudSettings(
            fontSize: fontSize, verseByVerse: verseByVerse,
            showStrongs: showStrongs, showRedLetters: showRedLetters,
            repositoryURL: repositoryURL,
            installedModuleIDs: installedModuleIDs,
            compareVersionIDs: compareVersionIDs,
            commentaryModuleID: commentaryModuleID,
            strongsFallbackVersionID: strongsFallbackVersionID,
            interestedLanguages: interestedLanguages,
            dictionaryHebrewID: dictionaryHebrewID,
            dictionaryGreekID: dictionaryGreekID,
            parallelSyncMode: parallelSyncMode,
            parallelSyncVersionID: parallelSyncVersionID,
            parallelSeparateVersionID: parallelSeparateVersionID,
            panelTab: panelTab,
            panelHeightPercent: panelHeightPercent,
            repeatChapter: repeatChapter,
            voiceGender: voiceGender,
            speechSpeedPercent: speechSpeedPercent,
            versePauseSeconds: versePauseSeconds,
            voiceChoices: voiceChoices)
        try? iCloudSync.shared.save(settings, as: .settings)
    }

    /// Loads all data from iCloud Drive (when enabled). Called on launch.
    public func loadFromiCloud() {
        guard iCloudSync.shared.isEnabled else { return }
        if let b: [Bookmark] = try? iCloudSync.shared.load([Bookmark].self,
                                                            as: .bookmarks),
           !b.isEmpty {
            bookmarks = b
        }
        if let h: [Highlight] = try? iCloudSync.shared.load([Highlight].self,
                                                             as: .highlights),
           !h.isEmpty {
            highlights = h
        }
        if let n: [String: String] = try? iCloudSync.shared.load(
            [String: String].self, as: .notes), !n.isEmpty {
            verseNotes = n
        }
        if let bn: [String: String] = try? iCloudSync.shared.load(
            [String: String].self, as: .bookNotes), !bn.isEmpty {
            bookNotes = bn
        }
        if let cn: [String: String] = try? iCloudSync.shared.load(
            [String: String].self, as: .chapterNotes), !cn.isEmpty {
            chapterNotes = cn
        }
        if let vt: [String: NoteTimes] = try? iCloudSync.shared.load(
            [String: NoteTimes].self, as: .verseNoteTimes), !vt.isEmpty {
            verseNoteTimes = vt
        }
        if let bt: [String: NoteTimes] = try? iCloudSync.shared.load(
            [String: NoteTimes].self, as: .bookNoteTimes), !bt.isEmpty {
            bookNoteTimes = bt
        }
        if let ct: [String: NoteTimes] = try? iCloudSync.shared.load(
            [String: NoteTimes].self, as: .chapterNoteTimes), !ct.isEmpty {
            chapterNoteTimes = ct
        }
        if let h: [HistoryEntry] = try? iCloudSync.shared.load(
            [HistoryEntry].self, as: .history), !h.isEmpty {
            historyLog = ReadingHistoryLog.combined(h)
        }
        if let ns: [String: String] = try? iCloudSync.shared.load(
            [String: String].self, as: .noteSources), !ns.isEmpty {
            noteSources = ns
        }
        if let sc: [String: [Int]] = try? iCloudSync.shared.load(
            [String: [Int]].self, as: .verseNoteScopes), !sc.isEmpty {
            verseNoteScopes = sc
        }
        // iCloud files written by older builds still carry per-version
        // note keys; fold them into the shared keys (REQ-NT-19).
        migrateNotesToVersionlessKeys()
        migrateNoteScopesIntoKeys()
    }

    // MARK: - Manual export/import (Files app)

    /// Exports all data as JSON files to Documents/god-s-word-export/.
    /// Returns the folder URL for sharing via the Files app or AirDrop.
    public func exportToDocuments() throws -> URL {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let folder = docs.appendingPathComponent("god-s-word-export",
                                                 isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        try encoder.encode(bookmarks)
            .write(to: folder.appendingPathComponent("bookmarks.json"))
        try encoder.encode(highlights)
            .write(to: folder.appendingPathComponent("highlights.json"))
        try encoder.encode(verseNotes)
            .write(to: folder.appendingPathComponent("notes.json"))
        try encoder.encode(verseNoteOrder)
            .write(to: folder.appendingPathComponent("noteOrder.json"))
        try encoder.encode(bookNotes)
            .write(to: folder.appendingPathComponent("bookNotes.json"))
        try encoder.encode(chapterNotes)
            .write(to: folder.appendingPathComponent("chapterNotes.json"))
        try encoder.encode(verseNoteTimes)
            .write(to: folder.appendingPathComponent("verseNoteTimes.json"))
        try encoder.encode(bookNoteTimes)
            .write(to: folder.appendingPathComponent("bookNoteTimes.json"))
        try encoder.encode(chapterNoteTimes)
            .write(to: folder.appendingPathComponent("chapterNoteTimes.json"))
        try encoder.encode(noteSources)
            .write(to: folder.appendingPathComponent("noteSources.json"))
        try encoder.encode(historyLog)
            .write(to: folder.appendingPathComponent("history.json"))
        let settings = iCloudSettings(
            fontSize: fontSize, verseByVerse: verseByVerse,
            showStrongs: showStrongs, showRedLetters: showRedLetters,
            repositoryURL: "https://crosswire.org/ftpmirror/pub/sword/raw",
            installedModuleIDs: [],
            compareVersionIDs: compareVersionIDs,
            commentaryModuleID: commentaryModuleID,
            strongsFallbackVersionID: strongsFallbackVersionID,
            interestedLanguages: interestedLanguages,
            dictionaryHebrewID: dictionaryHebrewID,
            dictionaryGreekID: dictionaryGreekID,
            parallelSyncMode: parallelSyncMode,
            parallelSyncVersionID: parallelSyncVersionID,
            parallelSeparateVersionID: parallelSeparateVersionID,
            panelTab: panelTab,
            panelHeightPercent: panelHeightPercent,
            repeatChapter: repeatChapter,
            voiceGender: voiceGender,
            speechSpeedPercent: speechSpeedPercent,
            versePauseSeconds: versePauseSeconds,
            voiceChoices: voiceChoices)
        try encoder.encode(settings)
            .write(to: folder.appendingPathComponent("settings.json"))
        return folder
    }

    /// Imports data from JSON files (selected via document picker).
    /// Only non-empty values are applied (never wipes with empty files).
    public func importFrom(urls: [URL]) throws {
        for url in urls {
            // Handle both "bookmarks.json" and "bookmarks.json.gz".
            var name = url.deletingPathExtension().lastPathComponent
            if url.pathExtension == "gz" {
                name = URL(fileURLWithPath: name).deletingPathExtension()
                    .lastPathComponent
            }
            let data = try Data(contentsOf: url)
            let json: Data
            if url.pathExtension == "gz" {
                guard let d = try? (data as NSData)
                    .decompressed(using: .zlib) as Data else { continue }
                json = d
            } else {
                json = data
            }
            switch name {
            case "bookmarks":
                let b = try JSONDecoder().decode([Bookmark].self, from: json)
                if !b.isEmpty { bookmarks = b }
            case "highlights":
                let h = try JSONDecoder().decode([Highlight].self, from: json)
                if !h.isEmpty { highlights = h }
            case "notes":
                let n = try JSONDecoder().decode([String: String].self,
                                                 from: json)
                if !n.isEmpty { verseNotes = n }
            case "noteOrder":
                let o = try JSONDecoder().decode([String].self, from: json)
                if !o.isEmpty { verseNoteOrder = o }
            case "bookNotes":
                let bn = try JSONDecoder().decode([String: String].self,
                                                  from: json)
                if !bn.isEmpty { bookNotes = bn }
            case "chapterNotes":
                let cn = try JSONDecoder().decode([String: String].self,
                                                  from: json)
                if !cn.isEmpty { chapterNotes = cn }
            case "verseNoteTimes":
                let vt = try JSONDecoder().decode([String: NoteTimes].self,
                                                  from: json)
                if !vt.isEmpty { verseNoteTimes = vt }
            case "bookNoteTimes":
                let bt = try JSONDecoder().decode([String: NoteTimes].self,
                                                  from: json)
                if !bt.isEmpty { bookNoteTimes = bt }
            case "chapterNoteTimes":
                let ct = try JSONDecoder().decode([String: NoteTimes].self,
                                                  from: json)
                if !ct.isEmpty { chapterNoteTimes = ct }
            case "noteSources":
                let ns = try JSONDecoder().decode([String: String].self,
                                                  from: json)
                if !ns.isEmpty { noteSources = ns }
            case "history":
                let h = try JSONDecoder().decode([HistoryEntry].self,
                                                 from: json)
                if !h.isEmpty { historyLog = ReadingHistoryLog.combined(h) }
            case "settings":
                let s = try JSONDecoder().decode(iCloudSettings.self,
                                                 from: json)
                fontSize = s.fontSize
                verseByVerse = s.verseByVerse
                showStrongs = s.showStrongs
                if let sr = s.showRedLetters { showRedLetters = sr }
                if let rc = s.repeatChapter { repeatChapter = rc }
                if let vg = s.voiceGender { voiceGender = vg }
                if let sp = s.speechSpeedPercent { speechSpeedPercent = sp }
                if let ps = s.versePauseSeconds { versePauseSeconds = ps }
                if let vc = s.voiceChoices, !vc.isEmpty { voiceChoices = vc }
                if let ids = s.compareVersionIDs { compareVersionIDs = ids }
                if let cid = s.commentaryModuleID, !cid.isEmpty {
                    commentaryModuleID = cid
                }
                if let fid = s.strongsFallbackVersionID, !fid.isEmpty {
                    strongsFallbackVersionID = fid
                }
                if let langs = s.interestedLanguages, !langs.isEmpty {
                    interestedLanguages = langs
                }
                if let hid = s.dictionaryHebrewID, !hid.isEmpty {
                    dictionaryHebrewID = hid
                }
                if let gid = s.dictionaryGreekID, !gid.isEmpty {
                    dictionaryGreekID = gid
                }
                if let pm = s.parallelSyncMode { parallelSyncMode = pm }
                if let sid = s.parallelSyncVersionID, !sid.isEmpty {
                    parallelSyncVersionID = sid
                }
                if let sid = s.parallelSeparateVersionID, !sid.isEmpty {
                    parallelSeparateVersionID = sid
                }
                if let pt = s.panelTab, !pt.isEmpty {
                    panelTab = pt
                }
                if let ph = s.panelHeightPercent {
                    panelHeightPercent = Self.clampedPanelHeightPercent(ph)
                }
            default:
                continue
            }
        }
        // Imported files written by older builds still carry
        // per-version note keys; fold them into the shared keys
        // (REQ-NT-19).
        migrateNotesToVersionlessKeys()
    }
}
