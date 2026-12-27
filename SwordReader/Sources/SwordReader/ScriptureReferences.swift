// ScriptureReferences.swift
// Clickable scripture references inside commentary entries
// (REQ-AP-19). ThML commentaries such as TSK carry their cross
// references in <scripRef> elements, and OSIS commentaries such
// as MHCC and Clarke carry theirs in <reference osisRef="...">
// elements; the plain-text conversion keeps the reference text
// but drops the tags, so this scanner works from the RAW entry:
// it parses each element's reference list into targets, then
// anchors the parsed items in the entry's plain text (whose
// wording it never changes) to produce segments the UI can
// render with links. Text the markup does not cover is then
// scanned for references written as ordinary prose — a full
// book + chapter:verse reference, and in a commentary (where
// the entry's own passage is known) the contextual forms
// "Chapter 5", "Verse 1", "ver. 16" and a parenthesised
// chapter:verse continuation. Every candidate is validated
// against the versification; anything that does not parse
// stays plain text.
//
// The list grammar, verified against the whole TSK module
// (85,508 scripRef elements, 316,273 list items):
//   list  := item (";" item)*
//   item  := [Book] chapter ":" verseList | chapter ":" verseList
//          | verseList                      (continuations)
//   verseList := part ("," part)*
//   part  := verse | verse "-" verse | verse "-" chapter ":" verse
// A continuation reuses the book / chapter of the item before it,
// starting from the entry's own book and chapter. An item starting
// with "*" ("*marg:", "*title") is a margin marker, not a
// reference. A range that crosses into a later chapter targets
// its starting chapter, with the verses it covers there. Anything
// that does not parse stays plain text — a reference is never
// guessed.

import Foundation

/// One parsed scripture reference: a chapter plus the verses in
/// it the reference covers.
public struct ScriptureReferenceTarget: Equatable, Sendable {
    /// 1 = Old Testament, 2 = New Testament.
    public let testament: Int
    /// 1-based book index within its testament.
    public let book: Int
    public let chapter: Int
    /// The referenced verses in `chapter`, ascending, de-duplicated.
    public let verses: [Int]

    public init(testament: Int, book: Int, chapter: Int, verses: [Int]) {
        self.testament = testament
        self.book = book
        self.chapter = chapter
        self.verses = verses
    }

    /// 0-based book index across the whole Bible (0–65).
    public var overallBook: Int {
        testament == 1 ? book - 1 : 39 + book - 1
    }
}

/// One parallel-passage reference printed with a section
/// heading (REQ-RS-5): its display text exactly as the
/// version prints it (separators included), and the passage
/// it opens — nil when the printed form does not parse, in
/// which case it renders as plain text.
public struct ParallelReference: Equatable, Sendable {
    public let display: String
    public let target: ScriptureReferenceTarget?
    public init(display: String, target: ScriptureReferenceTarget?) {
        self.display = display
        self.target = target
    }
}

public enum ScriptureReferences {
    public enum Segment: Equatable, Sendable {
        case text(String)
        case reference(display: String, target: ScriptureReferenceTarget)
    }

    /// Resolution context carried across the items of one entry:
    /// continuations inherit the book and chapter last referenced.
    private struct Context {
        var overall: Int
        var chapter: Int
    }

    /// Split one commentary entry into text and reference segments.
    /// `plain` is the entry's rendered plain text (what the UI
    /// shows today); `raw` is the entry's raw markup, used to find
    /// and parse its scripRef and OSIS reference elements. The
    /// text between markup references is scanned for prose
    /// references (see `detect(in:context:allowContextual:)`).
    /// When nothing parses, the result is a single text segment
    /// holding `plain`.
    public static func segments(plain: String, raw: String,
                                testament: Int, book: Int, chapter: Int)
        -> [Segment]
    {
        let base: [Segment]
        let refs = markupRefs(in: raw)
        if refs.isEmpty {
            base = plain.isEmpty ? [] : [.text(plain)]
        } else {
            base = markupSegments(plain: plain, refs: refs,
                                  testament: testament, book: book,
                                  chapter: chapter)
        }
        // Prose detection over the text the markup left over,
        // with the entry's own passage as the starting context.
        var context = DetContext(
            overall: testament == 1 ? book - 1 : 39 + book - 1,
            chapter: chapter)
        var out: [Segment] = []
        for segment in base {
            switch segment {
            case .reference(_, let target):
                out.append(segment)
                context.overall = target.overallBook
                context.chapter = target.chapter
            case .text(let s):
                out.append(contentsOf: detect(in: s, context: &context,
                                              allowContextual: true))
            }
        }
        return out
    }

    /// The segments the raw markup alone produces, before prose
    /// detection: each element's items are parsed (advancing the
    /// context whether or not they anchor) and anchored in the
    /// plain text in order.
    private static func markupSegments(plain: String, refs: [MarkupRef],
                                       testament: Int, book: Int,
                                       chapter: Int) -> [Segment]
    {
        var context = Context(overall: testament == 1 ? book - 1 : 39 + book - 1,
                              chapter: chapter)
        var out: [Segment] = []
        var cursor = plain.startIndex
        for ref in refs {
            // Parse first (this advances the context whether or not
            // the content can be anchored in the plain text).
            let items: [(display: String, target: ScriptureReferenceTarget?)]
            switch ref.source {
            case .scripRef(let passage):
                if let passage {
                    let target = parseItem(passage, context: &context)
                    items = [(display: ref.content, target: target)]
                } else {
                    items = contentItems(ref.content, context: &context)
                }
            case .osisRef(let target):
                if let target {
                    items = [(display: ref.content, target: target)]
                    context.overall = target.overallBook
                    context.chapter = target.chapter
                } else {
                    // A <reference> element whose osisRef does not
                    // parse: fall back to parsing its display text
                    // as a reference list, like a scripRef's.
                    items = contentItems(ref.content, context: &context)
                }
            }
            guard !ref.content.isEmpty,
                  let span = plain.range(of: ref.content,
                                         range: cursor ..< plain.endIndex)
            else { continue }
            if span.lowerBound > cursor {
                out.append(.text(String(plain[cursor ..< span.lowerBound])))
            }
            // Emit the items inside the span, keeping the exact
            // separators and any unparsed item as plain text.
            var inner = span.lowerBound
            for item in items {
                guard !item.display.isEmpty,
                      let r = plain.range(of: item.display,
                                          range: inner ..< span.upperBound)
                else { continue }
                if r.lowerBound > inner {
                    out.append(.text(String(plain[inner ..< r.lowerBound])))
                }
                if let target = item.target {
                    out.append(.reference(display: item.display, target: target))
                } else {
                    out.append(.text(item.display))
                }
                inner = r.upperBound
            }
            if inner < span.upperBound {
                out.append(.text(String(plain[inner ..< span.upperBound])))
            }
            cursor = span.upperBound
        }
        if cursor < plain.endIndex {
            out.append(.text(String(plain[cursor ..< plain.endIndex])))
        }
        // Coalesce neighbouring text segments; drop empty ones.
        var merged: [Segment] = []
        for segment in out {
            switch segment {
            case .text(let s) where s.isEmpty:
                continue
            case .text(let s):
                if let last = merged.last, case .text(let prev) = last {
                    merged[merged.count - 1] = .text(prev + s)
                } else {
                    merged.append(segment)
                }
            case .reference:
                merged.append(segment)
            }
        }
        return merged
    }

    // MARK: - Markup element extraction

    /// One reference element found in a raw entry: a ThML
    /// `<scripRef>` or an OSIS `<reference>`, in document order.
    private struct MarkupRef {
        enum Source {
            /// ThML: the `passage` attribute, when present.
            case scripRef(passage: String?)
            /// OSIS: the target parsed from the `osisRef`
            /// attribute; nil when it does not parse (the
            /// display text is then parsed as a fallback).
            case osisRef(target: ScriptureReferenceTarget?)
        }
        let source: Source
        /// The element's inner text, trimmed (nested tags
        /// stripped, as the plain-text conversion renders it).
        let content: String
    }

    /// Parse a reference element's display text as a
    /// semicolon-separated reference list (the scripRef content
    /// grammar), advancing the context item by item.
    private static func contentItems(_ content: String,
                                     context: inout Context)
        -> [(display: String, target: ScriptureReferenceTarget?)]
    {
        content
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { part in
                let display = String(part)
                    .trimmingCharacters(in: .whitespaces)
                return (display: display,
                        target: display.isEmpty
                            ? nil : parseItem(display, context: &context))
            }
    }

    private static func markupRefs(in raw: String) -> [MarkupRef] {
        var out: [MarkupRef] = []
        var search = raw.startIndex
        while search < raw.endIndex {
            let scripOpen = raw.range(of: "<scripRef", range: search ..< raw.endIndex)
            let osisOpen = raw.range(of: "<reference", range: search ..< raw.endIndex)
            let open: Range<String.Index>
            let isScrip: Bool
            switch (scripOpen, osisOpen) {
            case let (s?, o?):
                if s.lowerBound <= o.lowerBound { open = s; isScrip = true }
                else { open = o; isScrip = false }
            case let (s?, nil): open = s; isScrip = true
            case let (nil, o?): open = o; isScrip = false
            case (nil, nil): return out
            }
            let closeTag = isScrip ? "</scripRef>" : "</reference>"
            guard let tagEnd = raw.range(of: ">", range: open.upperBound ..< raw.endIndex),
                  let close = raw.range(of: closeTag,
                                         range: tagEnd.upperBound ..< raw.endIndex)
            else { return out }
            let attrs = String(raw[open.upperBound ..< tagEnd.lowerBound])
            let inner = String(raw[tagEnd.upperBound ..< close.lowerBound])
            let content = stripTags(inner)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if isScrip {
                var passage: String?
                if let p = attrs.range(of: "passage=\""),
                   let q = attrs.range(of: "\"", range: p.upperBound ..< attrs.endIndex)
                {
                    passage = String(attrs[p.upperBound ..< q.lowerBound])
                }
                out.append(MarkupRef(source: .scripRef(passage: passage),
                                     content: content))
            } else {
                var target: ScriptureReferenceTarget?
                if let p = attrs.range(of: "osisRef=\""),
                   let q = attrs.range(of: "\"", range: p.upperBound ..< attrs.endIndex)
                {
                    target = parseOsisRef(String(attrs[p.upperBound ..< q.lowerBound]))
                }
                out.append(MarkupRef(source: .osisRef(target: target),
                                     content: content))
            }
            search = close.upperBound
        }
        return out
    }

    /// Remove `<...>` tag spans from a markup fragment, keeping
    /// the text between them (how the plain-text conversion
    /// renders an element's content).
    private static func stripTags(_ s: String) -> String {
        var out = ""
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true }
            else if ch == ">" { inTag = false }
            else if !inTag { out.append(ch) }
        }
        return out
    }

    // MARK: - Item parsing

    /// Parse one list item ("Ps 33:6,9", "104:30", "10,12",
    /// "Isa 13:1-14:32") against the running context, updating the
    /// context to the item's last referenced location. Returns nil
    /// when the item is not a reference (margin markers, prose,
    /// malformed data) — it then renders as plain text.
    private static func parseItem(_ item: String, context: inout Context)
        -> ScriptureReferenceTarget?
    {
        let trimmed = item.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("*") else { return nil }
        var tokens = trimmed.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return nil }
        var overall = context.overall
        if tokens.count > 1, let book = bookIndex(forToken: tokens[0]) {
            overall = book
            tokens.removeFirst()
        }
        guard tokens.count == 1 else { return nil }
        let body = tokens[0]

        // Verse parts, comma-separated; the first may carry the
        // chapter as "chapter:rest".
        var parts = body.split(separator: ",", omittingEmptySubsequences: false)
            .map(String.init)
        guard !parts.isEmpty else { return nil }
        var chapter = context.chapter
        if let colon = parts[0].firstIndex(of: ":") {
            guard let ch = Int(parts[0][..<colon]) else { return nil }
            chapter = ch
            parts[0] = String(parts[0][parts[0].index(after: colon)...])
            guard !parts[0].isEmpty else { return nil }
        }
        guard chapter >= 1,
              chapter <= Versification.kjv.books[overall].chapters
        else { return nil }

        let targetChapter = chapter
        var currentChapter = chapter
        var verses = Set<Int>()
        for (index, part) in parts.enumerated() {
            guard let contributed = parsePart(part,
                                              chapter: &currentChapter,
                                              overall: overall,
                                              isFirst: index == 0)
            else { return nil }
            if currentChapter == targetChapter || index == 0 {
                verses.formUnion(contributed)
            }
        }
        // Only the target chapter's verses can be shown; parts that
        // moved on to a later chapter contribute nothing here, but
        // they still moved the context (below). A part can also
        // wander back — its verses count when it is in the target
        // chapter, which parsePart reports through `chapter`.
        guard !verses.isEmpty else { return nil }
        context.overall = overall
        context.chapter = currentChapter
        let testament = overall < 39 ? 1 : 2
        let book = overall < 39 ? overall + 1 : overall - 39 + 1
        return ScriptureReferenceTarget(testament: testament, book: book,
                                        chapter: targetChapter,
                                        verses: verses.sorted())
    }

    /// Parse one comma-separated verse part: "7", "6-9", "1-21:45",
    /// or (not as the first part) "104:30". `chapter` is the part's
    /// starting chapter and is updated to the chapter the part ends
    /// in. Returns the verses the part covers in the chapter it
    /// STARTS in (the caller keeps only its target chapter's), or
    /// nil when the part is malformed.
    private static func parsePart(_ part: String, chapter: inout Int,
                                  overall: Int, isFirst: Bool) -> Set<Int>?
    {
        guard chapter >= 1,
              chapter <= Versification.kjv.books[overall].chapters
        else { return nil }
        var startChapter = chapter
        var rest = part
        // A "chapter:verse" part (not the first part, whose chapter
        // prefix the item parser already consumed).
        if !isFirst, let colon = part.firstIndex(of: ":") {
            guard let ch = Int(part[..<colon]),
                  ch >= 1, ch <= Versification.kjv.books[overall].chapters
            else { return nil }
            startChapter = ch
            rest = String(part[part.index(after: colon)...])
            chapter = ch
        }
        let ends = rest.split(separator: "-", omittingEmptySubsequences: false)
            .map(String.init)
        guard ends.count == 1 || ends.count == 2,
              let startVerse = Int(ends[0]), startVerse >= 1
        else { return nil }
        let count = Versification.kjv.versesPerChapter[overall][startChapter - 1]
        guard startVerse <= count else { return nil }
        guard ends.count == 2 else {
            return [startVerse]
        }
        // Range end: "verse" in the same chapter, or "chapter:verse".
        var endChapter = startChapter
        var endVerseText = ends[1]
        if let colon = ends[1].firstIndex(of: ":") {
            guard let ch = Int(ends[1][..<colon]),
                  ch >= 1, ch <= Versification.kjv.books[overall].chapters
            else { return nil }
            endChapter = ch
            endVerseText = String(ends[1][ends[1].index(after: colon)...])
        }
        guard let endVerse = Int(endVerseText), endVerse >= 1 else { return nil }
        chapter = endChapter
        if endChapter == startChapter {
            guard endVerse >= startVerse else { return nil }
            return Set(startVerse ... min(endVerse, count))
        }
        guard endChapter > startChapter else { return nil }
        // Crossing into a later chapter: the part covers the rest
        // of its starting chapter.
        return Set(startVerse ... count)
    }

    // MARK: - Book tokens

    /// 0-based overall book index for a reference token, matched
    /// case-insensitively ("ge", "Ge", "Gen", "Josh", "1Sa", …).
    /// The table covers every token TSK uses (enumerated from the
    /// module itself) plus the OSIS book ids and common variants,
    /// so other ThML commentaries resolve too. It also carries
    /// the short OSIS ids ("Mat", "Exo", "Act", ...) that Clarke
    /// uses in both osisRef attributes and display text; without
    /// them 10,040 of Clarke's 32,783 reference elements resolved
    /// through neither the attribute nor the display fallback.
    private static func bookIndex(forToken token: String) -> Int? {
        bookTokens[token.lowercased()]
    }

    private static let bookTokens: [String: Int] = {
        let table: [(Int, [String])] = [
            (0, ["ge", "gen", "genesis"]),
            (1, ["ex", "exo", "exod", "exodus"]),
            (2, ["le", "lev", "leviticus"]),
            (3, ["nu", "num", "numbers"]),
            (4, ["de", "deu", "deut", "deuteronomy"]),
            (5, ["jos", "josh", "joshua"]),
            (6, ["jud", "jdg", "judg", "judges"]),
            (7, ["ru", "rut", "ruth"]),
            (8, ["1sa", "1sam", "1samuel"]),
            (9, ["2sa", "2sam", "2samuel"]),
            (10, ["1ki", "1kings"]),
            (11, ["2ki", "2kings"]),
            (12, ["1ch", "1chr", "1chronicles"]),
            (13, ["2ch", "2chr", "2chronicles"]),
            (14, ["ezr", "ezra"]),
            (15, ["ne", "neh", "nehemiah"]),
            (16, ["es", "est", "esth", "esther"]),
            (17, ["job"]),
            (18, ["ps", "psa", "psalm", "psalms"]),
            (19, ["pr", "pro", "prov", "proverbs"]),
            (20, ["ec", "ecc", "eccl", "ecclesiastes"]),
            (21, ["so", "song", "cant"]),
            (22, ["isa", "isaiah"]),
            (23, ["jer", "jeremiah"]),
            (24, ["la", "lam", "lamentations"]),
            (25, ["eze", "ezek", "ezekiel"]),
            (26, ["da", "dan", "daniel"]),
            (27, ["ho", "hos", "hosea"]),
            (28, ["joe", "joel"]),
            (29, ["am", "amo", "amos"]),
            (30, ["ob", "oba", "obad", "obadiah"]),
            (31, ["jon", "jonah"]),
            (32, ["mic", "micah"]),
            (33, ["na", "nah", "nahum"]),
            (34, ["hab", "habakkuk"]),
            (35, ["zep", "zeph", "zephaniah"]),
            (36, ["hag", "haggai"]),
            (37, ["zac", "zec", "zech", "zechariah"]),
            (38, ["mal", "malachi"]),
            (39, ["mt", "mat", "matt", "matthew"]),
            (40, ["mr", "mar", "mark"]),
            (41, ["lu", "luk", "luke"]),
            (42, ["joh", "john"]),
            (43, ["ac", "act", "acts"]),
            (44, ["ro", "rom", "romans"]),
            (45, ["1co", "1cor"]),
            (46, ["2co", "2cor"]),
            (47, ["ga", "gal", "galatians"]),
            (48, ["eph", "ephesians"]),
            (49, ["php", "phi", "phil", "philippians"]),
            (50, ["col", "colossians"]),
            (51, ["1th", "1thes", "1thess"]),
            (52, ["2th", "2thes", "2thess"]),
            (53, ["1ti", "1tim"]),
            (54, ["2ti", "2tim"]),
            (55, ["tit", "titus"]),
            (56, ["phm", "plm", "phlm", "philemon"]),
            (57, ["heb", "hebrews"]),
            (58, ["jas", "jam", "james"]),
            (59, ["1pe", "1pet", "1peter"]),
            (60, ["2pe", "2pet", "2peter"]),
            (61, ["1jo", "1jn", "1john"]),
            (62, ["2jo", "2jn", "2john"]),
            (63, ["3jo", "3jn", "3john"]),
            (64, ["jde", "jude"]),
            (65, ["re", "rev", "revelation"]),
        ]
        var out: [String: Int] = [:]
        for (index, tokens) in table {
            for token in tokens { out[token] = index }
        }
        return out
    }()

    // MARK: - OSIS osisRef parsing

    /// OSIS book ids (from the versification's own table) plus
    /// the variants modules use in osisRef attributes ("Sol"
    /// for the Song in Clarke).
    private static let osisTokens: [String: Int] = {
        var out: [String: Int] = [:]
        for (index, book) in Versification.kjv.books.enumerated() {
            out[book.osis.lowercased()] = index
        }
        out["sol"] = 21
        // Modules write the same abbreviations in osisRef
        // attributes as in display text (Clarke's "Mat.6.1"
        // above all), so every book token is accepted here
        // too; each token names the same book in both tables.
        for (token, index) in bookTokens where out[token] == nil {
            out[token] = index
        }
        return out
    }()

    /// Parse an OSIS `osisRef` attribute value ("Gen.12.3",
    /// "Sol.5.1-Sol.5.3", "Isa.13.1-Isa.14.32") into a target.
    /// With several space-separated references the first is the
    /// link's target. A range crossing into a later chapter
    /// targets its starting chapter with the verses it covers
    /// there, as the list grammar does. Returns nil when the
    /// value does not parse (an apocryphal book, malformed
    /// data) — the element's display text is then parsed as a
    /// fallback, or stays plain.
    private static func parseOsisRef(_ value: String) -> ScriptureReferenceTarget? {
        guard let first = value.split(separator: " ").first else { return nil }
        let startText: String
        let endText: String?
        if let dash = first.firstIndex(of: "-") {
            startText = String(first[..<dash])
            endText = String(first[first.index(after: dash)...])
        } else {
            startText = String(first)
            endText = nil
        }
        guard let start = parseOsisPoint(startText) else { return nil }
        let (overall, chapter, verse) = start
        guard chapter >= 1, chapter <= Versification.kjv.books[overall].chapters
        else { return nil }
        guard let verse else {
            return ScriptureReferenceTarget(
                testament: overall < 39 ? 1 : 2,
                book: overall < 39 ? overall + 1 : overall - 39 + 1,
                chapter: chapter, verses: [])
        }
        let count = Versification.kjv.versesPerChapter[overall][chapter - 1]
        guard verse >= 1, verse <= count else { return nil }
        func target(_ verses: [Int]) -> ScriptureReferenceTarget {
            ScriptureReferenceTarget(
                testament: overall < 39 ? 1 : 2,
                book: overall < 39 ? overall + 1 : overall - 39 + 1,
                chapter: chapter, verses: verses)
        }
        guard let endText else { return target([verse]) }
        guard let end = parseOsisPoint(endText, inheritBook: overall,
                                       inheritChapter: chapter),
              end.book == overall
        else { return nil }
        let endVerse = end.verse
            ?? Versification.kjv.versesPerChapter[overall][end.chapter - 1]
        if end.chapter == chapter {
            guard endVerse >= verse else { return nil }
            return target(Array(verse ... min(endVerse, count)))
        }
        guard end.chapter > chapter else { return nil }
        return target(Array(verse ... count))
    }

    /// One point of an osisRef: "Gen.12.3", "12.3" (book
    /// inherited), or "3" (book and chapter inherited, a verse).
    private static func parseOsisPoint(_ text: String, inheritBook: Int? = nil,
                                       inheritChapter: Int? = nil)
        -> (book: Int, chapter: Int, verse: Int?)?
    {
        var book = inheritBook
        var numbers: [Int] = []
        for part in text.split(separator: ".", omittingEmptySubsequences: false) {
            if let n = Int(part) {
                numbers.append(n)
            } else if let b = osisTokens[part.lowercased()] {
                book = b
            } else {
                return nil
            }
        }
        guard let book else { return nil }
        switch numbers.count {
        case 2:
            return (book, numbers[0], numbers[1])
        case 1:
            if let inheritChapter {
                return (book, inheritChapter, numbers[0])
            }
            return (book, numbers[0], nil)
        case 0:
            return inheritChapter.map { (book, $0, nil) }
        default:
            return nil
        }
    }

    // MARK: - Prose detection

    /// Resolution context for prose detection: the book and
    /// chapter a bookless or contextual reference continues
    /// from. `overall` is nil when no book is known yet (a
    /// dictionary entry), in which case only references that
    /// name their book can parse.
    private struct DetContext {
        var overall: Int?
        var chapter: Int
    }

    /// Detect explicit scripture references in plain prose with
    /// no surrounding passage context (a Strong's dictionary
    /// entry, REQ-ST-7): a reference must name its book, in the
    /// full book + chapter:verse forms, with ranges, verse
    /// lists, semicolon continuations and chapter-only forms.
    /// Bare chapter:verse numbers and the contextual forms are
    /// NOT detected — without a context they are not certainly
    /// references. Anything that does not parse stays text.
    public static func detectReferences(in text: String) -> [Segment] {
        var context = DetContext(overall: nil, chapter: 1)
        return detect(in: text, context: &context, allowContextual: false)
    }

    /// Scan `text` for prose references, threading `context`
    /// across the matches (a match updates it, so continuations
    /// and contextual forms resolve against the reference
    /// before them). With `allowContextual`, "Chapter N",
    /// "Verse N" / "ver. N" and parenthesised chapter:verse
    /// forms also resolve against the context.
    private static func detect(in text: String, context: inout DetContext,
                               allowContextual: Bool) -> [Segment]
    {
        let chars = Array(text)
        var out: [Segment] = []
        var last = 0
        var i = 0
        while i < chars.count {
            var match: (items: [(start: Int, end: Int,
                                 target: ScriptureReferenceTarget)],
                        end: Int, context: DetContext)?
            if chars[i].isLetter || chars[i].isNumber {
                match = matchExplicit(chars, at: i, context: context)
                if match == nil, allowContextual {
                    match = matchContextual(chars, at: i, context: context)
                }
            } else if chars[i] == "(", allowContextual {
                match = matchParenthesised(chars, at: i, context: context)
            }
            guard let match else { i += 1; continue }
            let first = match.items[0]
            if first.start > last {
                out.append(.text(String(chars[last ..< first.start])))
            }
            var prev = first.start
            for item in match.items {
                if item.start > prev {
                    out.append(.text(String(chars[prev ..< item.start])))
                }
                out.append(.reference(display: String(chars[item.start ..< item.end]),
                                      target: item.target))
                prev = item.end
            }
            last = match.end
            i = match.end
            context = match.context
        }
        if last < chars.count {
            out.append(.text(String(chars[last...])))
        }
        // Coalesce neighbouring text segments; drop empty ones.
        var merged: [Segment] = []
        for segment in out {
            switch segment {
            case .text(let s) where s.isEmpty:
                continue
            case .text(let s):
                if let lastSeg = merged.last, case .text(let prev) = lastSeg {
                    merged[merged.count - 1] = .text(prev + s)
                } else {
                    merged.append(segment)
                }
            case .reference:
                merged.append(segment)
            }
        }
        return merged
    }

    /// The word (letters and digits) starting at `i`, and the
    /// index just past it.
    private static func readWord(_ chars: [Character], at i: Int)
        -> (word: String, end: Int)
    {
        var j = i
        while j < chars.count, chars[j].isLetter || chars[j].isNumber { j += 1 }
        return (String(chars[i ..< j]), j)
    }

    private static func skipSpaces(_ chars: [Character], from i: Int) -> Int {
        var j = i
        while j < chars.count, chars[j] == " " { j += 1 }
        return j
    }

    private static func boundaryOK(_ chars: [Character], at i: Int) -> Bool {
        i == 0 || !(chars[i - 1].isLetter || chars[i - 1].isNumber)
    }

    /// Book tokens accepted in prose: the list-grammar table
    /// minus the shortest forms that are also ordinary words
    /// ("so", "am", "es", ... — prose writes those books out or
    /// abbreviates them longer), plus "Sol" and "Canticles"
    /// for the Song.
    private static let plainBookTokens: [String: Int] = {
        var out = bookTokens
        for token in ["so", "am", "es", "le", "de", "nu", "ru",
                      "ob", "na", "pr", "ec"] {
            out[token] = nil
        }
        out["sol"] = 21
        out["canticles"] = 21
        return out
    }()

    /// The canonical single token for a book (used to feed
    /// `parseItem` a one-token book prefix).
    private static func canonicalToken(for overall: Int) -> String {
        let table = ["ge", "ex", "le", "nu", "de", "jos", "jud", "ru",
                     "1sa", "2sa", "1ki", "2ki", "1ch", "2ch", "ezr", "ne",
                     "es", "job", "ps", "pr", "ec", "so", "isa", "jer",
                     "la", "eze", "da", "ho", "joe", "am", "ob", "jon",
                     "mic", "na", "hab", "zep", "hag", "zec", "mal",
                     "mt", "mr", "lu", "joh", "ac", "ro", "1co", "2co",
                     "ga", "eph", "php", "col", "1th", "2th", "1ti", "2ti",
                     "tit", "phm", "heb", "jas", "1pe", "2pe", "1jo", "2jo",
                     "3jo", "jude", "re"]
        return table[overall]
    }

    /// Two-word numbered book names in prose ("1 Samuel",
    /// "2 Cor."): the second word maps to the canonical token.
    private static func numberedCanonical(numeral: String, name: String) -> String? {
        switch (numeral, name) {
        case ("1", "samuel"), ("1", "sam"): return "1sa"
        case ("2", "samuel"), ("2", "sam"): return "2sa"
        case ("1", "kings"): return "1ki"
        case ("2", "kings"): return "2ki"
        case ("1", "chronicles"), ("1", "chr"): return "1ch"
        case ("2", "chronicles"), ("2", "chr"): return "2ch"
        case ("1", "corinthians"), ("1", "cor"): return "1co"
        case ("2", "corinthians"), ("2", "cor"): return "2co"
        case ("1", "thessalonians"), ("1", "thess"): return "1th"
        case ("2", "thessalonians"), ("2", "thess"): return "2th"
        case ("1", "timothy"), ("1", "tim"): return "1ti"
        case ("2", "timothy"), ("2", "tim"): return "2ti"
        case ("1", "peter"), ("1", "pet"): return "1pe"
        case ("2", "peter"), ("2", "pet"): return "2pe"
        case ("1", "john"): return "1jo"
        case ("2", "john"): return "2jo"
        case ("3", "john"): return "3jo"
        default: return nil
        }
    }

    /// Match a book name at `i` in prose: "Song of Solomon",
    /// a two-word numbered name, or a single token (with an
    /// optional trailing period, "Eccl."). Returns the book,
    /// its canonical token, and the index past the name.
    private static func matchBook(_ chars: [Character], at i: Int)
        -> (overall: Int, canonical: String, end: Int)?
    {
        let (w1, e1) = readWord(chars, at: i)
        guard !w1.isEmpty else { return nil }
        let lw1 = w1.lowercased()
        if lw1 == "song" {
            let j = skipSpaces(chars, from: e1)
            let (w2, e2) = readWord(chars, at: j)
            if w2.lowercased() == "of" {
                let k = skipSpaces(chars, from: e2)
                let (w3, e3) = readWord(chars, at: k)
                if w3.lowercased() == "solomon" {
                    let end = e3 < chars.count && chars[e3] == "." ? e3 + 1 : e3
                    return (21, "so", end)
                }
            }
        }
        if w1.allSatisfy({ $0.isNumber }), ["1", "2", "3"].contains(lw1) {
            let j = skipSpaces(chars, from: e1)
            if j > e1 {
                let (w2, e2) = readWord(chars, at: j)
                if let canonical = numberedCanonical(numeral: lw1,
                                                     name: w2.lowercased()),
                   let overall = bookIndex(forToken: canonical)
                {
                    let end = e2 < chars.count && chars[e2] == "." ? e2 + 1 : e2
                    return (overall, canonical, end)
                }
            }
            return nil
        }
        if let overall = plainBookTokens[lw1] {
            let end = e1 < chars.count && chars[e1] == "." ? e1 + 1 : e1
            return (overall, canonicalToken(for: overall), end)
        }
        return nil
    }

    /// Consume a reference body run starting at a digit:
    /// digits, ":", ",", "-", ";" and the spaces that continue
    /// the run, plus a book name heading a ";" item. Returns
    /// the index just past the run (untrimmed).
    private static func extractRun(_ chars: [Character], from start: Int) -> Int {
        var j = start
        while j < chars.count {
            let c = chars[j]
            if c.isNumber || c == ":" || c == "," || c == "-" {
                j += 1
            } else if c == ";" {
                let k = skipSpaces(chars, from: j + 1)
                if k < chars.count,
                   chars[k].isNumber || matchBook(chars, at: k) != nil
                {
                    j = k
                } else { break }
            } else if c == " " {
                let k = skipSpaces(chars, from: j)
                if k < chars.count,
                   chars[k].isNumber || chars[k] == "," || chars[k] == ";"
                    || chars[k] == "-"
                {
                    j = k
                } else { break }
            } else if c.isLetter {
                // A book name belongs to the run only directly
                // after a ";" item separator.
                var p = j - 1
                while p >= start, chars[p] == " " { p -= 1 }
                if p >= start, chars[p] == ";",
                   let book = matchBook(chars, at: j)
                {
                    j = book.end
                } else { break }
            } else { break }
        }
        return j
    }

    private static func trimRun(_ chars: [Character], from start: Int,
                                end: Int) -> Int
    {
        var e = end
        while e > start, chars[e - 1] == "," || chars[e - 1] == ";"
                || chars[e - 1] == "-" || chars[e - 1] == " " {
            e -= 1
        }
        return e
    }

    /// Parse the ";" items of a body run at [runStart, runEnd),
    /// threading a copy of `context`. `firstBook` is the book a
    /// bookless first item belongs to (the explicit match's
    /// book), with the position its display starts at. Returns
    /// the items' absolute display ranges and targets, and the
    /// advanced context; nil when any item does not parse.
    private static func parseRunItems(
        _ chars: [Character], runStart: Int, runEnd: Int,
        firstBook: (overall: Int, canonical: String, displayStart: Int)?,
        context: DetContext)
        -> (items: [(start: Int, end: Int, target: ScriptureReferenceTarget)],
            context: DetContext)?
    {
        var work = context
        var items: [(start: Int, end: Int, target: ScriptureReferenceTarget)] = []
        var pos = runStart
        var index = 0
        while pos <= runEnd {
            var itemEnd = pos
            while itemEnd < runEnd, chars[itemEnd] != ";" { itemEnd += 1 }
            var s = pos
            var e = itemEnd
            while s < e, chars[s] == " " { s += 1 }
            while e > s, chars[e - 1] == " " { e -= 1 }
            guard s < e else { return nil }
            // Build the parse string: an item naming its book is
            // normalised to the canonical one-token prefix.
            var parseString = String(chars[s ..< e])
            var hasBook = false
            if chars[s].isLetter || chars[s].isNumber,
               let book = matchBook(chars, at: s), book.end <= e
            {
                let after = skipSpaces(chars, from: book.end)
                if after < e, chars[after].isNumber {
                    parseString = book.canonical + " "
                        + String(chars[after ..< e])
                    hasBook = true
                }
            }
            if !hasBook, index == 0, let firstBook {
                parseString = firstBook.canonical + " " + parseString
                hasBook = true
            }
            guard hasBook || work.overall != nil else { return nil }
            var sub = Context(overall: work.overall ?? 0,
                              chapter: work.chapter)
            guard let target = parseItem(parseString, context: &sub)
            else { return nil }
            work.overall = sub.overall
            work.chapter = sub.chapter
            let displayStart = index == 0 && firstBook != nil
                ? firstBook!.displayStart : s
            items.append((displayStart, e, target))
            index += 1
            pos = itemEnd + 1
            if itemEnd >= runEnd { break }
        }
        return (items, work)
    }

    /// An explicit prose reference at `i`: a book name followed
    /// by a chapter:verse body (with lists, ranges and ";"
    /// continuations), or a book name and a bare chapter number
    /// ("Ps 33").
    private static func matchExplicit(
        _ chars: [Character], at i: Int, context: DetContext)
        -> (items: [(start: Int, end: Int, target: ScriptureReferenceTarget)],
            end: Int, context: DetContext)?
    {
        guard boundaryOK(chars, at: i),
              let book = matchBook(chars, at: i) else { return nil }
        let j = skipSpaces(chars, from: book.end)
        guard j > book.end, j < chars.count, chars[j].isNumber else { return nil }
        let runEnd = trimRun(chars, from: j, end: extractRun(chars, from: j))
        guard runEnd > j else { return nil }
        let runText = String(chars[j ..< runEnd])
        if !runText.contains(":") {
            // Chapter-only: a bare number, nothing else.
            guard runText.allSatisfy({ $0.isNumber }),
                  let num = Int(runText),
                  num >= 1,
                  num <= Versification.kjv.books[book.overall].chapters
            else { return nil }
            var work = context
            work.overall = book.overall
            work.chapter = num
            let target = ScriptureReferenceTarget(
                testament: book.overall < 39 ? 1 : 2,
                book: book.overall < 39 ? book.overall + 1 : book.overall - 39 + 1,
                chapter: num, verses: [])
            return ([(i, runEnd, target)], runEnd, work)
        }
        guard let parsed = parseRunItems(
            chars, runStart: j, runEnd: runEnd,
            firstBook: (book.overall, book.canonical, i), context: context)
        else { return nil }
        return (parsed.items, runEnd, parsed.context)
    }

    /// A contextual prose reference at `i` (commentaries only):
    /// "Chapter N" / "ch. N" in the context's book, or "Verse N"
    /// / "Verses N-M" / "ver. N" / "v. N" in its chapter.
    private static func matchContextual(
        _ chars: [Character], at i: Int, context: DetContext)
        -> (items: [(start: Int, end: Int, target: ScriptureReferenceTarget)],
            end: Int, context: DetContext)?
    {
        guard let overall = context.overall,
              boundaryOK(chars, at: i) else { return nil }
        let (word, e) = readWord(chars, at: i)
        let lw = word.lowercased()
        if lw == "chapter" || (lw == "ch" && e < chars.count && chars[e] == ".") {
            var j = lw == "ch" ? e + 1 : e
            let beforeSpaces = j
            j = skipSpaces(chars, from: j)
            guard j > beforeSpaces else { return nil }
            let (digits, de) = readWord(chars, at: j)
            guard !digits.isEmpty, digits.allSatisfy({ $0.isNumber }),
                  let num = Int(digits),
                  num >= 1,
                  num <= Versification.kjv.books[overall].chapters
            else { return nil }
            // "ch. 5:1" is a bare chapter:verse, not a chapter
            // reference; leave it to the parenthesised form.
            guard de >= chars.count || chars[de] != ":" else { return nil }
            var work = context
            work.chapter = num
            let target = ScriptureReferenceTarget(
                testament: overall < 39 ? 1 : 2,
                book: overall < 39 ? overall + 1 : overall - 39 + 1,
                chapter: num, verses: [])
            return ([(i, de, target)], de, work)
        }
        let isVerseWord = lw == "verse" || lw == "verses"
        let isVer = (lw == "ver" || lw == "v")
            && e < chars.count && chars[e] == "."
        guard isVerseWord || isVer else { return nil }
        var j = isVer ? e + 1 : e
        let beforeSpaces = j
        j = skipSpaces(chars, from: j)
        guard j > beforeSpaces, j < chars.count, chars[j].isNumber
        else { return nil }
        let runEnd = trimRun(chars, from: j, end: extractRun(chars, from: j))
        guard runEnd > j else { return nil }
        let runText = String(chars[j ..< runEnd])
        guard !runText.contains(":") else { return nil }
        var sub = Context(overall: overall, chapter: context.chapter)
        guard let target = parseItem(runText, context: &sub) else { return nil }
        var work = context
        work.chapter = sub.chapter
        return ([(i, runEnd, target)], runEnd, work)
    }

    /// A parenthesised chapter:verse reference at `i`
    /// (commentaries only): "(5:9-16)", "(22:18)" — the
    /// parentheses stay text; the items inside resolve against
    /// the context.
    private static func matchParenthesised(
        _ chars: [Character], at i: Int, context: DetContext)
        -> (items: [(start: Int, end: Int, target: ScriptureReferenceTarget)],
            end: Int, context: DetContext)?
    {
        guard context.overall != nil, chars[i] == "(" else { return nil }
        let j = skipSpaces(chars, from: i + 1)
        guard j < chars.count, chars[j].isNumber else { return nil }
        let runEnd = trimRun(chars, from: j, end: extractRun(chars, from: j))
        guard runEnd > j else { return nil }
        let k = skipSpaces(chars, from: runEnd)
        guard k < chars.count, chars[k] == ")" else { return nil }
        let runText = String(chars[j ..< runEnd])
        guard runText.contains(":") else { return nil }
        guard let parsed = parseRunItems(chars, runStart: j, runEnd: runEnd,
                                          firstBook: nil, context: context)
        else { return nil }
        return (parsed.items, runEnd, parsed.context)
    }

    // MARK: - Parallel-passage references (section headings)

    /// Parse a heading's parallel-passage reference — the
    /// cross-reference a version prints with a section heading
    /// (REQ-RS-5): a Chinese parallel title's "（路19·11—27）",
    /// an ISV sechead's trailing scripRef ("Luke 3:23-28"), or
    /// an English parallel title's "(Luke 19:11-27)". Returns
    /// one entry per referenced passage, displays decorated
    /// with the source's own separators (the Chinese
    /// parentheses and "；" ride on the displays, so joining
    /// them reproduces the printed form). A reference that
    /// does not parse comes back as a single entry with a nil
    /// target: it renders as plain text, never guessed and
    /// never dropped. `contextOverallBook` is the 0-based book
    /// the heading sits in, for a bookless first item
    /// ("（4·1—14·22）" in Job names Job itself).
    public static func parallelReferences(
        in text: String, contextOverallBook: Int
    ) -> [ParallelReference] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("（") || trimmed.contains("·")
            || trimmed.contains(where: { $0.unicodeScalars.first.map {
                (0x4E00 ... 0x9FFF).contains($0.value) } ?? false }) {
            if let parsed = chineseParallelReferences(
                trimmed, contextOverallBook: contextOverallBook) {
                return parsed
            }
            return [ParallelReference(display: trimmed, target: nil)]
        }
        // English: the prose detector, which already knows
        // book names and ranges, item by item — a scripRef
        // list ("Mark 14:53-65; Luke 22:54-55, 63-71") whose
        // comma verse continuations the detector rejects as a
        // whole still parses per item.
        var refs: [ParallelReference] = []
        var lastTarget: ScriptureReferenceTarget? = nil
        for item in trimmed.split(separator: ";")
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            where !item.isEmpty {
            // A bookless item ("13:25-27") continues the
            // previous item's book; an item that still does
            // not parse (ISV's own "Mark 14:43-40") renders
            // plain without taking the rest down with it.
            let target = englishItemTarget(item)
                ?? lastTarget.flatMap {
                    englishContinuationTarget(item, after: $0)
                }
            if let target { lastTarget = target }
            refs.append(ParallelReference(
                display: refs.isEmpty ? item : "; " + item,
                target: target))
        }
        return refs.isEmpty
            ? [ParallelReference(display: trimmed, target: nil)]
            : refs
    }

/// One English parallel item ("Luke 6:27-28, 32-36"): the
    /// detector's target for its first part, plus any comma
    /// verse continuations in the same chapter.
    private static func englishItemTarget(
        _ item: String
    ) -> ScriptureReferenceTarget? {
        let parts = item.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first else { return nil }
        var target: ScriptureReferenceTarget? = nil
        for segment in detectReferences(in: first) {
            if case .reference(_, let found) = segment {
                guard target == nil else { return nil }
                target = found
            }
        }
        guard var result = target else { return nil }
        var verses = result.verses
        for part in parts.dropFirst() {
            let range = part.split(separator: "-").map(String.init)
            if range.count == 1, let v = Int(range[0]) {
                verses.append(v)
            } else if range.count == 2, let a = Int(range[0]),
                      let b = Int(range[1]), b >= a, b - a <= 200 {
                verses.append(contentsOf: a ... b)
            } else {
                return nil
            }
        }
        result = ScriptureReferenceTarget(
            testament: result.testament, book: result.book,
            chapter: result.chapter,
            verses: Array(Set(verses)).sorted())
        return result
    }

/// A bookless English continuation item ("13:25-27",
    /// "12:10") in the previous item's book.
    private static func englishContinuationTarget(
        _ item: String, after previous: ScriptureReferenceTarget
    ) -> ScriptureReferenceTarget? {
        let parts = item.split(separator: ":").map(String.init)
        guard parts.count == 2, let chapter = Int(parts[0]),
              chapter >= 1
        else { return nil }
        let range = parts[1].split(separator: "-").map(String.init)
        guard range.count == 1 || range.count == 2,
              let a = Int(range[0]),
              let b = range.count == 2 ? Int(range[1]) : a,
              a >= 1, b >= a, b - a <= 200
        else { return nil }
        let books = Versification.kjv.books
        guard previous.overallBook < books.count,
              chapter <= books[previous.overallBook].chapters
        else { return nil }
        return ScriptureReferenceTarget(
            testament: previous.testament, book: previous.book,
            chapter: chapter, verses: Array(a ... b))
    }

    /// Chinese book abbreviations (和合本 form) in canonical
    /// order, for parallel titles: 路 is Luke, 代上 is
    /// 1 Chronicles, and so on.
    private static let chineseBookAbbreviations: [String] = [
        "创", "出", "利", "民", "申", "书", "士", "得", "撒上", "撒下",
        "王上", "王下", "代上", "代下", "拉", "尼", "斯", "伯", "诗",
        "箴", "传", "歌", "赛", "耶", "哀", "结", "但", "何", "珥",
        "摩", "俄", "拿", "弥", "鸿", "哈", "番", "该", "亚", "玛",
        "太", "可", "路", "约", "徒", "罗", "林前", "林后", "加",
        "弗", "腓", "西", "帖前", "帖后", "提前", "提后", "多",
        "门", "来", "雅", "彼前", "彼后", "约一", "约二", "约三",
        "犹", "启",
    ]

    /// The Chinese parallel grammar, measured on the cmn
    /// module's 619 parallel titles:
    ///   list := item ("；" item)*
    ///   item := [Book] chapter "·" verse ["—" [chapter "·"] verse]
    ///           ("," verse ["—" verse])*
    /// A bookless item continues the previous item's book (the
    /// first, the heading's own book). A range crossing into a
    /// later chapter targets its starting chapter's first
    /// referenced verse, as commentary ranges do. Nil when
    /// any item does not parse.
    private static func chineseParallelReferences(
        _ text: String, contextOverallBook: Int
    ) -> [ParallelReference]? {
        var body = text
        if body.hasPrefix("（") || body.hasPrefix("(") {
            body = String(body.dropFirst())
        }
        if body.hasSuffix("）") || body.hasSuffix(")") {
            body = String(body.dropLast())
        }
        let items = body.split(whereSeparator: { $0 == "；" || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !items.isEmpty, items.allSatisfy({ !$0.isEmpty })
        else { return nil }
        var overall = contextOverallBook
        var lastChapter: Int? = nil
        var out: [ParallelReference] = []
        for (index, item) in items.enumerated() {
            var rest = item
            var namedBook = false
            // A leading book abbreviation, longest first so
            // 约一 wins over 约.
            let books = chineseBookAbbreviations.enumerated()
                .sorted { $0.element.count > $1.element.count }
            for (bookIndex, abbrev) in books where rest.hasPrefix(abbrev) {
                let tail = String(rest.dropFirst(abbrev.count))
                if tail.first?.isNumber == true {
                    overall = bookIndex
                    rest = tail
                    namedBook = true
                    break
                }
            }
            guard rest.first?.isNumber == true,
                  let target = chineseItemTarget(
                      rest, overall: overall,
                      continuationChapter: namedBook ? nil : lastChapter)
            else { return nil }
            lastChapter = target.chapter
            var display = (index == 0 ? "（" : "；") + item
            if index == items.count - 1 { display += "）" }
            out.append(ParallelReference(display: display, target: target))
        }
        return out
    }

    /// One Chinese item's target from its numeric tail
    /// ("19·11—27", "1·1—14·22", "12·1—9，25").
    private static func chineseItemTarget(
        _ tail: String, overall: Int, continuationChapter: Int?
    ) -> ScriptureReferenceTarget? {
        let normalized = tail
            .replacingOccurrences(of: "：", with: "·")
            .replacingOccurrences(of: ":", with: "·")
            .replacingOccurrences(of: ".", with: "·")
            .replacingOccurrences(of: "–", with: "—")
            .replacingOccurrences(of: "-", with: "—")
            .replacingOccurrences(of: "~", with: "—")
            .replacingOccurrences(of: "，", with: ",")
        let parts = normalized.split(separator: ",")
            .map(String.init)
        guard let first = parts.first else { return nil }
        // No "·": a chapter alone ("诗18" -> Psalm 18), or a
        // verse continuation in the previous item's chapter
        // ("赛38·1—8；21—22").
        if !first.contains("·") {
            let range = first.split(separator: "—").map(String.init)
            let books = Versification.kjv.books
            guard overall >= 0, overall < books.count else { return nil }
            if let chapter = continuationChapter {
                guard range.count == 1 || range.count == 2,
                      let a = Int(range[0]),
                      let b = range.count == 2 ? Int(range[1]) : a,
                      b >= a, b - a <= 200
                else { return nil }
                return ScriptureReferenceTarget(
                    testament: overall < 39 ? 1 : 2,
                    book: overall < 39 ? overall + 1 : overall - 39 + 1,
                    chapter: chapter, verses: Array(a ... b))
            }
            guard range.count == 1, let chapter = Int(range[0]),
                  chapter >= 1, chapter <= books[overall].chapters
            else { return nil }
            return ScriptureReferenceTarget(
                testament: overall < 39 ? 1 : 2,
                book: overall < 39 ? overall + 1 : overall - 39 + 1,
                chapter: chapter, verses: [])
        }
        // chapter·verse [— [chapter·] verse]
        let range = first.split(separator: "—").map(String.init)
        guard range.count == 1 || range.count == 2 else { return nil }
        let start = range[0].split(separator: "·").map(String.init)
        guard start.count == 2,
              let chapter = Int(start[0]), let verse = Int(start[1])
        else { return nil }
        var verses = [verse]
        if range.count == 2 {
            let end = range[1].split(separator: "·").map(String.init)
            if end.count == 2 {
                // Cross-chapter: target the starting verse.
                guard let endChapter = Int(end[0]),
                      let endVerse = Int(end[1]),
                      endChapter > chapter, endVerse >= 1
                else { return nil }
            } else if end.count == 1, let endVerse = Int(end[0]) {
                guard endVerse >= verse, endVerse - verse <= 200
                else { return nil }
                verses = Array(verse ... endVerse)
            } else {
                return nil
            }
        }
        // Verse-list continuations in the same chapter.
        for part in parts.dropFirst() {
            let sub = part.split(separator: "—").map(String.init)
            if sub.count == 1, let v = Int(sub[0]) {
                verses.append(v)
            } else if sub.count == 2, let a = Int(sub[0]),
                      let b = Int(sub[1]), b >= a, b - a <= 200 {
                verses.append(contentsOf: a ... b)
            } else {
                return nil
            }
        }
        let books = Versification.kjv.books
        guard overall >= 0, overall < books.count,
              chapter >= 1, chapter <= books[overall].chapters,
              verses.allSatisfy({ $0 >= 1 && $0 <= 200 })
        else { return nil }
        return ScriptureReferenceTarget(
            testament: overall < 39 ? 1 : 2,
            book: overall < 39 ? overall + 1 : overall - 39 + 1,
            chapter: chapter,
            verses: Array(Set(verses)).sorted())
    }

    // MARK: - Reference URLs

    /// The link a reference segment carries ("ref://target?...");
    /// the app's openURL interceptions turn it back into a
    /// target with `target(from:)`.
    public static func url(for target: ScriptureReferenceTarget) -> URL? {
        URL(string: "ref://target?t=\(target.testament)&b=\(target.book)"
            + "&c=\(target.chapter)"
            + "&v=\(target.verses.map(String.init).joined(separator: ","))")
    }

    /// Inverse of `url(for:)`; nil for any other URL. A
    /// chapter-only target carries an empty verse list.
    public static func target(from url: URL) -> ScriptureReferenceTarget? {
        guard url.scheme == "ref",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems
        else { return nil }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value
        }
        guard let t = value("t").flatMap({ Int($0) }),
              let b = value("b").flatMap({ Int($0) }),
              let c = value("c").flatMap({ Int($0) }),
              let v = value("v")
        else { return nil }
        let verses = v.split(separator: ",").compactMap { Int($0) }
        return ScriptureReferenceTarget(testament: t, book: b,
                                        chapter: c, verses: verses)
    }
}
