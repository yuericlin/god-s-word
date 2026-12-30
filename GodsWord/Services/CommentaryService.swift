// CommentaryService.swift — the commentaries available to the auxiliary
// panel: installed SWORD commentary modules (zCom) that the panel can
// render, plus loading of their entries via the shared ModuleLoader.
// A zCom module has the same .bzv/.bzs/.bzz layout as a zText Bible, so
// no separate reader is needed; entries come back as plain text, one per
// verse, with a single commentary entry repeated at every verse it
// covers (see CommentaryGrouping in SwordReader).

import Foundation
import SwordReader

/// Sendable (its only payload, InstalledModule, is Sendable) so the
/// panel can hand a module to the nonisolated async loaders below from
/// main-actor contexts without data-race errors.
public struct CommentaryModule: Identifiable, Equatable, Sendable {
    public let installed: InstalledModule

    public var id: String { installed.id }
    /// Full title, e.g. "Matthew Henry's Concise Commentary…".
    public var displayName: String { installed.info.description }
    /// Compact label: the module id (e.g. "MHCC").
    public var shortLabel: String { installed.id }
    /// The module's declared distribution license ("" when the conf
    /// declares none) — shown in the panel's info sheet (REQ-AP-8).
    public var license: String { installed.info.distributionLicense }
    /// The module's About text from its conf (copyright/publisher info).
    public var about: String { installed.info.about }

    public static func == (lhs: CommentaryModule, rhs: CommentaryModule) -> Bool {
        lhs.id == rhs.id
    }

    /// All installed commentaries the panel can render, in library order
    /// (ModuleStore sorts by display name).
    public static func allInstalled(in store: ModuleStore) -> [CommentaryModule] {
        store.installedModules()
            .filter { $0.info.isCommentaryRenderable }
            .map { CommentaryModule(installed: $0) }
    }

    /// The commentary to show: the user's setting when that module is
    /// still installed, otherwise the first installed commentary.
    public static func resolve(settingID: String,
                               installed: [CommentaryModule]) -> CommentaryModule? {
        if let chosen = installed.first(where: { $0.id == settingID }) {
            return chosen
        }
        return installed.first
    }

    /// Chapter count of a book in this commentary's versification.
    public func chapterCount(testament: Int, book: Int) -> Int {
        installed.info.versification?
            .book(testament: testament, book: book)?.chapters ?? 0
    }

    /// One chapter's entries as (verse, plain text), skipping verses the
    /// commentary doesn't cover. Throws when the module can't be opened
    /// (damaged, missing, unsupported) so the caller can show an error
    /// state instead of mistaking the failure for a chapter the
    /// commentary doesn't cover (REQ-AP-13).
    public func loadChapter(testament: Int, book: Int, chapter: Int) async throws
        -> [(verse: Int, text: String)]
    {
        let mod = try await ModuleLoader.shared.module(for: installed)
        return mod.chapter(testament: testament, book: book, chapter: chapter)
            .filter { !$0.text.isEmpty }
    }

    /// One chapter's entries with their scripture-reference segments
    /// (REQ-AP-19): the same rows `loadChapter` returns, each with
    /// the segments `ScriptureReferences` finds in the entry's raw
    /// markup and prose. Modules without reference markup get
    /// prose detection only, so callers can render uniformly.
    /// Each row also carries its formatting plan: from the
    /// entry's own markup when it has structure (paragraph
    /// milestones, headings, highlighted runs, line breaks —
    /// Dec 23, 2026 census), else the pattern plan over the
    /// plain text.
    public func loadChapterSegments(testament: Int, book: Int, chapter: Int)
        async throws
        -> [(verse: Int, text: String,
             segments: [ScriptureReferences.Segment],
             plan: CommentaryFormatting.Plan)]
    {
        let mod = try await ModuleLoader.shared.module(for: installed)
        let rows = mod.chapterPlainAndRaw(testament: testament,
                                          book: book, chapter: chapter)
            .filter { !$0.text.isEmpty }
        // A range entry repeats at every verse it covers;
        // segments and plan are computed once per unique
        // raw entry (CommentaryDedupe), not once per verse.
        let analyzed = CommentaryDedupe.mapUnique(rows) { row in
            analyze(row, testament: testament, book: book,
                    chapter: chapter)
        }
        return zip(rows, analyzed).map { row, analysis in
            (verse: row.verse, text: row.text,
             segments: analysis.segments, plan: analysis.plan)
        }
    }

    /// Verse scope (REQ-AP-5): the chapter's grouped entries
    /// (for the entry range and the scope picker's
    /// has-entries rule, REQ-AP-9) with segments and plan
    /// computed for the single entry covering `verse` only —
    /// the other entries are never analyzed until the
    /// Chapter or Book scope asks for them. Plain-text
    /// conversion still walks the chapter, deduped by raw
    /// entry in `chapterPlainAndRaw`.
    public func loadVerseSegments(testament: Int, book: Int,
                                  chapter: Int, verse: Int)
        async throws
        -> (entries: [CommentaryGrouping.Entry],
            segments: [Int: [ScriptureReferences.Segment]],
            plans: [Int: CommentaryFormatting.Plan])
    {
        let mod = try await ModuleLoader.shared.module(for: installed)
        let rows = mod.chapterPlainAndRaw(testament: testament,
                                          book: book, chapter: chapter)
            .filter { !$0.text.isEmpty }
        let entries = CommentaryGrouping.group(
            rows.map { (verse: $0.verse, text: $0.text) })
        guard let entry = CommentaryGrouping.entry(in: entries,
                                                   covering: verse),
              let row = rows.first(where: { $0.verse == entry.startVerse })
        else { return (entries, [:], [:]) }
        let analysis = analyze(row, testament: testament,
                               book: book, chapter: chapter)
        return (entries,
                [entry.startVerse: analysis.segments],
                [entry.startVerse: analysis.plan])
    }

    /// One entry's reference segments and formatting plan.
    /// The plan indexes the text the panel actually renders
    /// — the segments' text — so its offsets can never drift
    /// from the attributed string they are applied to.
    private func analyze(
        _ row: (verse: Int, text: String, raw: String),
        testament: Int, book: Int, chapter: Int
    ) -> (segments: [ScriptureReferences.Segment],
          plan: CommentaryFormatting.Plan)
    {
        let segments = ScriptureReferences.segments(
            plain: row.text, raw: row.raw,
            testament: testament, book: book, chapter: chapter)
        let rendered = segments.map { segment in
            switch segment {
            case .text(let s): return s
            case .reference(let display, _): return display
            }
        }.joined()
        let plan = CommentaryFormatting.markupPlan(
            raw: row.raw, plain: rendered)
            ?? CommentaryFormatting.plan(for: rendered)
        return (segments, plan)
    }
}
