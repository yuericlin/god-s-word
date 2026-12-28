// OsisPlain.swift
// Converts SWORD OSIS verse markup to plain display text:
// drops notes/cross-references, strips tags (keeping inner text),
// decodes entities, collapses whitespace.
// Implemented as a single-pass scanner (no regex) to keep chapter
// rendering fast on device.

import Foundation

/// One speaker label found in a verse entry (REQ-RS-8): the
/// label's text, shown exactly as the version provides it, and
/// the character offset in the verse's plain text (section and
/// scope titles removed) at which the label belongs — the head
/// of the speech it names. An offset equal to the text's length
/// means the label sat after the verse's text: it names the
/// NEXT verse's speech (the module stores it at this entry's
/// tail, marked x-preverse), and the chapter-level reader
/// (`SwordModule.chapterSpeakerLabels`) attributes it there.
public struct SpeakerLabel: Equatable, Sendable {
    public let offset: Int
    public let text: String
    public init(offset: Int, text: String) {
        self.offset = offset
        self.text = text
    }
}

/// A section heading ("subtitle", REQ-RS-5): its text (empty
/// when the version prints only a parallel reference) and the
/// parallel-passage references printed with it, in order.
public struct SectionHeading: Equatable, Sendable {
    public let text: String
    public let parallelRefs: [ParallelReference]
    public init(text: String, parallelRefs: [ParallelReference] = []) {
        self.text = text
        self.parallelRefs = parallelRefs
    }

    public var isEmpty: Bool { text.isEmpty && parallelRefs.isEmpty }

    /// Two headings for one verse as one: texts join with a
    /// newline (each prints on its own line), references
    /// accumulate in order.
    public func merging(_ other: SectionHeading) -> SectionHeading {
        let joined = [text, other.text].filter { !$0.isEmpty }
            .joined(separator: "\n")
        return SectionHeading(text: joined,
                              parallelRefs: parallelRefs + other.parallelRefs)
    }
}

public enum OsisPlain {
    public static func plainText(from osis: String) -> String {
        let withoutNotes = removeNotes(osis)
        // Strip tags, keeping inner text. <lb/> becomes a space.
        var stripped = ""
        stripped.reserveCapacity(withoutNotes.count)
        var i = withoutNotes.startIndex
        let end = withoutNotes.endIndex
        var pendingSpace = false
        while i < end {
            let c = withoutNotes[i]
            if c == "<" {
                guard let close = withoutNotes[i...].firstIndex(of: ">") else { break }
                if isLineBreakTag(withoutNotes[i...close]) { pendingSpace = true }
                i = withoutNotes.index(after: close)
            } else {
                if pendingSpace {
                    if let last = stripped.last, !last.isWhitespace { stripped.append(" ") }
                    pendingSpace = false
                }
                stripped.append(c)
                i = withoutNotes.index(after: i)
            }
        }
        // Decode entities + collapse whitespace + trim, in one pass.
        var out = ""
        out.reserveCapacity(stripped.count)
        i = stripped.startIndex
        let strippedEnd = stripped.endIndex
        var lastWasSpace = true // trims leading whitespace
        while i < strippedEnd {
            let c = stripped[i]
            if c == "&", let (decoded, next) = decodeEntity(at: i, in: stripped) {
                if decoded.isWhitespace {
                    if !lastWasSpace { out.append(" "); lastWasSpace = true }
                } else {
                    out.append(decoded)
                    lastWasSpace = false
                }
                i = next
                continue
            }
            if c.isWhitespace || c == "\u{00A0}" {
                if !lastWasSpace { out.append(" "); lastWasSpace = true }
            } else {
                out.append(c)
                lastWasSpace = false
            }
            i = stripped.index(after: i)
        }
        // Trim one trailing space. (Guard on content, not on lastWasSpace:
        // an empty or all-whitespace input leaves `out` empty, and
        // removeLast() on an empty string is a fatal error.)
        if out.last == " " { out.removeLast() }
        return sanitized(out)
    }

    /// Whitespace cleanup for display (REQ-RS-6): collapses runs to
    /// a single space and trims, then removes spaces that are never
    /// wanted in print — between CJK letters and around CJK
    /// punctuation, and before closing punctuation. One space is
    /// sacred: the reverence space the Chinese text sets before
    /// 神 (God's name) always prints — in ChiUns it is in fact the
    /// ONLY space the module contains (all 3,841 occurrences,
    /// measured). Latin word spacing is otherwise untouched.
    /// Applied to every verse the reader shows: `plainText` ends
    /// here, and private versions are sanitized by the caller.
    public static func sanitized(_ text: String) -> String {
        var chars: [Character] = []
        chars.reserveCapacity(text.count)
        var lastWasSpace = true // trims leading whitespace
        for c in text {
            if c.isWhitespace || c == "\u{00A0}" {
                if !lastWasSpace { chars.append(" "); lastWasSpace = true }
            } else {
                chars.append(c)
                lastWasSpace = false
            }
        }
        if chars.last == " " { chars.removeLast() }
        var out = ""
        out.reserveCapacity(chars.count)
        for idx in chars.indices {
            let c = chars[idx]
            if c == " ", idx > 0, idx + 1 < chars.count,
               dropsSpace(prev: chars[idx - 1], next: chars[idx + 1],
                          afterNext: idx + 2 < chars.count ? chars[idx + 2] : nil) {
                continue
            }
            out.append(c)
        }
        return out
    }

    /// True when the single space between `prev` and `next` should
    /// not print. `afterNext` disambiguates quotes: a closing quote
    /// (at the end, or followed by space/punctuation) takes no
    /// space before it, while an opening quote keeps its space.
    private static func dropsSpace(prev: Character, next: Character, afterNext: Character?) -> Bool {
        // The reverence space before 神 always prints (REQ-RS-6).
        if next == "神" { return false }
        if isCJKPunctuation(prev) || isCJKPunctuation(next) { return true }
        if isCJKLetter(prev), isCJKLetter(next) { return true }
        if next == "," || next == "." || next == ")" || next == "]" { return true }
        if next == "\"" || next == "'" {
            guard let a = afterNext else { return true }
            return a == " " || a == "," || a == "." || a == ";" || a == ":"
                || a == "!" || a == "?" || a == ")" || a == "]"
        }
        return false
    }

    private static func isCJKLetter(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3400 ... 0x4DBF).contains(v) || (0x4E00 ... 0x9FFF).contains(v)
            || (0xF900 ... 0xFAFF).contains(v) || (0x3040 ... 0x30FF).contains(v)
            || (0xAC00 ... 0xD7AF).contains(v)
    }

    private static func isCJKPunctuation(_ c: Character) -> Bool {
        // Only the CJK punctuation blocks: characters shared with
        // Latin typography (—, …, ·) are deliberately excluded, so
        // an English em dash keeps its spaces.
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3000 ... 0x303F).contains(v) || (0xFF01 ... 0xFF5E).contains(v)
    }

    /// A `<title>` element found in an entry: its full range, its
    /// attributes, its inner markup, and whether it sits inside
    /// an x-preverse milestone (the osis2mod wrapper that marks
    /// material printed before the verse).
    private struct TitleElement {
        let range: Range<String.Index>
        let attrs: String
        let inner: String
        let inPreverse: Bool

        /// The title's type attribute, lowercased ("" when absent).
        var type: String {
            let a = attrs.lowercased()
            // " type=" with its leading space, so subType's
            // tail cannot false-match.
            guard let start = a.range(of: " type=\"") else { return "" }
            let rest = a[start.upperBound...]
            guard let end = rest.firstIndex(of: "\"") else { return "" }
            return String(rest[..<end])
        }

        var isCanonical: Bool {
            attrs.lowercased().contains("canonical=\"true\"")
        }

        /// Marked preverse by the milestone wrapper or by its
        /// own subType attribute.
        var isPreverse: Bool {
            inPreverse || attrs.lowercased().contains("x-preverse")
        }
    }

    /// The x-preverse milestone spans of an entry: from each
    /// `<div type="x-milestone" subType="x-preverse" sID=.../>`
    /// to its matching eID div.
    private static func preverseSpans(in s: String) -> [Range<String.Index>] {
        var spans: [Range<String.Index>] = []
        var open: String.Index? = nil
        var i = s.startIndex
        while i < s.endIndex,
              let found = s[i...].range(of: "<div", options: .caseInsensitive),
              let tagEnd = s[found.lowerBound...].firstIndex(of: ">") {
            let tag = s[found.lowerBound ... tagEnd].lowercased()
            if tag.contains("x-preverse") {
                if tag.contains("sid=") {
                    open = s.index(after: tagEnd)
                } else if tag.contains("eid="), let start = open {
                    spans.append(start ..< found.lowerBound)
                    open = nil
                }
            }
            i = s.index(after: tagEnd)
        }
        if let start = open { spans.append(start ..< s.endIndex) }
        return spans
    }

    /// All <title>...</title> elements in the entry, in order.
    private static func titleElements(in s: String) -> [TitleElement] {
        let spans = preverseSpans(in: s)
        var out: [TitleElement] = []
        var i = s.startIndex
        let end = s.endIndex
        while i < end, let found = s[i...].range(of: "<title", options: .caseInsensitive) {
            // The character after "<title" must end the tag name
            // (space, "/" or ">"), so "<titles>" can't false-match.
            let after = found.upperBound
            guard after < end, s[after] == " " || s[after] == "/" || s[after] == ">"
            else { i = after; continue }
            guard let tagEnd = s[found.lowerBound...].firstIndex(of: ">") else { break }
            let tag = s[found.lowerBound ... tagEnd]
            if tag.hasSuffix("/>") {
                i = s.index(after: tagEnd)
                continue
            }
            guard let close = s.range(of: "</title>", options: .caseInsensitive,
                                      range: s.index(after: tagEnd) ..< end) else { break }
            out.append(TitleElement(
                range: found.lowerBound ..< close.upperBound,
                attrs: String(tag),
                inner: String(s[s.index(after: tagEnd) ..< close.lowerBound]),
                inPreverse: spans.contains { $0.contains(found.lowerBound) }))
            i = close.upperBound
        }
        return out
    }

    /// ThML section headings: ISV's `<div class="sechead">`
    /// (913 in the NT module, census Dec 26, 2026), each often
    /// ending in a `<scripRef>` parallel reference.
    private static func secheadElements(
        in s: String
    ) -> [(range: Range<String.Index>, inner: String)] {
        var out: [(range: Range<String.Index>, inner: String)] = []
        var i = s.startIndex
        let end = s.endIndex
        while i < end, let found = s[i...].range(of: "<div", options: .caseInsensitive),
              let tagEnd = s[found.lowerBound...].firstIndex(of: ">") {
            let tag = s[found.lowerBound ... tagEnd].lowercased()
            i = s.index(after: tagEnd)
            guard tag.contains("sechead") else { continue }
            guard let close = s.range(of: "</div>", options: .caseInsensitive,
                                      range: i ..< end) else { break }
            out.append((range: found.lowerBound ..< close.upperBound,
                        inner: String(s[i ..< close.lowerBound])))
            i = close.upperBound
        }
        return out
    }

    /// What one heading-ish element of an entry is.
    private enum HeadingKind {
        case heading(SectionHeading)
        case label(String)
    }

    private struct HeadingElement {
        let range: Range<String.Index>
        let kind: HeadingKind
        /// No verse text follows it in the entry: it heads the
        /// NEXT verse (LEB stores 185 headings at the previous
        /// entry's tail, outside any preverse milestone).
        let trailing: Bool
    }

    /// Every heading, parallel reference and speaker label an
    /// entry carries, in document order. Recognition, broadened
    /// Dec 27, 2026 from the module census (REQ-RS-5):
    ///
    /// - A non-canonical title inside an x-preverse milestone
    ///   (or carrying subType="x-preverse" itself) is a section
    ///   heading whatever its type — NASB's section/subsection,
    ///   LEB's x-s (2,437) — except the types that mean
    ///   something else: scope (speaker label), parallel (the
    ///   heading's cross-reference), chapter/main (book and
    ///   chapter titles), and a bracketed sub title (the cmn
    ///   Song's 〔新娘〕 speaker labels).
    /// - A type="parallel" title is the heading's parallel
    ///   reference, wherever it sits.
    /// - An x-s title at an entry's tail, outside any milestone,
    ///   heads the next verse.
    /// - A ThML sechead div is a heading; its scripRef is the
    ///   parallel reference.
    /// - Canonical titles (psalm superscriptions, acrostic
    ///   letters) are scripture text and never appear here.
    private static func headingElements(
        in osis: String, contextOverallBook: Int
    ) -> [HeadingElement] {
        // First pass: classify, keeping ranges so trailing can
        // be judged against the text that remains.
        var found: [(range: Range<String.Index>, kind: HeadingKind)] = []
        for el in titleElements(in: osis) {
            if el.isCanonical { continue }
            let text = plainText(from: el.inner)
            switch el.type {
            case "parallel":
                let refs = ScriptureReferences.parallelReferences(
                    in: text, contextOverallBook: contextOverallBook)
                if !refs.isEmpty {
                    found.append((el.range, .heading(
                        SectionHeading(text: "", parallelRefs: refs))))
                }
            case "scope" where el.isPreverse:
                if !text.isEmpty { found.append((el.range, .label(text))) }
            case "sub" where el.isPreverse && isBracketed(text):
                if !text.isEmpty { found.append((el.range, .label(text))) }
            case "chapter", "main", "psalm", "acrostic":
                continue
            default:
                if el.isPreverse {
                    let heading = heading(fromInner: el.inner,
                                          contextOverallBook: contextOverallBook)
                    if !heading.isEmpty {
                        found.append((el.range, .heading(heading)))
                    }
                } else if isSectionType(el.type) {
                    // Outside a milestone only a trailing x-s
                    // counts (it heads the next verse); an x-s
                    // at an entry's head with text after it
                    // (TDavid's "Psalm 1 OVERVIEW") stays text.
                    let after = plainText(from: String(osis[el.range.upperBound...]))
                    let before = plainText(from: String(osis[..<el.range.lowerBound]))
                    if after.isEmpty, !before.isEmpty {
                        let heading = heading(
                            fromInner: el.inner,
                            contextOverallBook: contextOverallBook)
                        if !heading.isEmpty {
                            found.append((el.range, .heading(heading)))
                        }
                    }
                }
            }
        }
        for el in secheadElements(in: osis) {
            let heading = heading(fromInner: el.inner,
                                  contextOverallBook: contextOverallBook)
            if !heading.isEmpty {
                found.append((el.range, .heading(heading)))
            }
        }
        found.sort { $0.range.lowerBound < $1.range.lowerBound }
        // Trailing: no verse text after the element once every
        // later heading/label element is taken out, and some
        // verse text before it (a heading in an otherwise
        // empty entry heads its own verse).
        return found.map { item in
            var tail = ""
            var cursor = item.range.upperBound
            for later in found where later.range.lowerBound >= cursor {
                tail += osis[cursor ..< later.range.lowerBound]
                cursor = later.range.upperBound
            }
            tail += osis[cursor...]
            var head = ""
            var headCursor = osis.startIndex
            for earlier in found where earlier.range.upperBound <= item.range.lowerBound {
                head += osis[headCursor ..< earlier.range.lowerBound]
                headCursor = earlier.range.upperBound
            }
            head += osis[headCursor ..< item.range.lowerBound]
            let before = plainText(from: head)
            return HeadingElement(
                range: item.range, kind: item.kind,
                trailing: plainText(from: tail).isEmpty && !before.isEmpty)
        }
    }

    /// section / subsection / x-s / x-s1... heading types.
    private static func isSectionType(_ type: String) -> Bool {
        if type == "section" || type == "subsection" { return true }
        guard type.hasPrefix("x-s") else { return false }
        return type.dropFirst(3).allSatisfy { $0.isNumber }
    }

    /// 〔新娘〕 / [The Bride] — a bracketed sub title is a
    /// speaker label, not a heading.
    private static func isBracketed(_ text: String) -> Bool {
        (text.hasPrefix("〔") && text.hasSuffix("〕"))
            || (text.hasPrefix("[") && text.hasSuffix("]"))
    }

    /// A heading from an element's inner markup: any scripRef /
    /// reference element inside it is the parallel reference,
    /// the rest is the heading text.
    private static func heading(
        fromInner inner: String, contextOverallBook: Int
    ) -> SectionHeading {
        var refs: [ParallelReference] = []
        var text = inner
        for tag in ["scripRef", "reference"] {
            while let open = text.range(of: "<\(tag)", options: .caseInsensitive),
                  let tagEnd = text[open.lowerBound...].firstIndex(of: ">"),
                  let close = text.range(of: "</\(tag)>", options: .caseInsensitive,
                                         range: text.index(after: tagEnd) ..< text.endIndex) {
                let content = plainText(from: String(
                    text[text.index(after: tagEnd) ..< close.lowerBound]))
                refs.append(contentsOf: ScriptureReferences.parallelReferences(
                    in: content, contextOverallBook: contextOverallBook))
                text.removeSubrange(open.lowerBound ..< close.upperBound)
            }
        }
        return SectionHeading(text: plainText(from: text), parallelRefs: refs)
    }

    private static func removingRanges(
        _ ranges: [Range<String.Index>], from s: String
    ) -> String {
        guard !ranges.isEmpty else { return s }
        var out = ""
        var cursor = s.startIndex
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if range.lowerBound > cursor {
                out += s[cursor ..< range.lowerBound]
            }
            cursor = max(cursor, range.upperBound)
        }
        out += s[cursor...]
        return out
    }

    /// The entry's section heading, split by where it belongs:
    /// `here` heads this verse, `trailing` heads the next (a
    /// heading stored at this entry's tail). Several headings
    /// for one verse join with a newline; parallel references
    /// accumulate in order. Nil when the entry carries none.
    public static func sectionHeadings(
        from osis: String, testament: Int = 1, book: Int = 1
    ) -> (here: SectionHeading?, trailing: SectionHeading?) {
        let overall = testament == 1 ? book - 1 : 39 + book - 1
        var here: SectionHeading? = nil
        var trailing: SectionHeading? = nil
        for el in headingElements(in: osis, contextOverallBook: overall) {
            guard case .heading(let heading) = el.kind else { continue }
            if el.trailing {
                trailing = trailing.map { $0.merging(heading) } ?? heading
            } else {
                here = here.map { $0.merging(heading) } ?? heading
            }
        }
        return (here, trailing)
    }

    /// The entry with its section headings and parallel
    /// references removed, so neither also appears inline in
    /// the verse text. Everything else — including canonical
    /// psalm titles and speaker labels — is untouched.
    public static func removingSectionTitles(_ osis: String) -> String {
        let ranges = headingElements(in: osis, contextOverallBook: 0)
            .filter { if case .heading = $0.kind { return true }; return false }
            .map(\.range)
        return removingRanges(ranges, from: osis)
    }

    /// The entry with its speaker labels removed, so a label
    /// does not also appear inline in the verse text (REQ-RS-8).
    /// Everything else — including canonical psalm titles — is
    /// untouched.
    public static func removingSpeakerLabels(_ osis: String) -> String {
        let ranges = headingElements(in: osis, contextOverallBook: 0)
            .filter { if case .label = $0.kind { return true }; return false }
            .map(\.range)
        return removingRanges(ranges, from: osis)
    }

    /// The speaker labels an entry carries (REQ-RS-8), in
    /// order, each with the character offset in the verse's
    /// plain text (section headings and labels removed) at
    /// which it belongs. A label that sat after the verse's
    /// text gets an offset equal to the text's length — it
    /// names the next verse's speech; see `SpeakerLabel`.
    public static func speakerLabels(from osis: String) -> [SpeakerLabel] {
        let text = plainText(from: removingSpeakerLabels(removingSectionTitles(osis)))
        var out: [SpeakerLabel] = []
        for el in headingElements(in: osis, contextOverallBook: 0) {
            guard case .label(let label) = el.kind else { continue }
            let prefix = String(osis[..<el.range.lowerBound])
            var offset = plainText(
                from: removingSpeakerLabels(removingSectionTitles(prefix))).count
            // The label heads the speech that follows it: when a
            // separator space stands at the computed offset in
            // the text, the label sits after it.
            if offset < text.count,
               text[text.index(text.startIndex, offsetBy: offset)] == " " {
                offset += 1
            }
            out.append(SpeakerLabel(offset: offset, text: label))
        }
        return out
    }

    /// Removes <note ...>...</note> blocks (footnotes, cross-references).
    static func removeNotes(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        var i = s.startIndex
        let end = s.endIndex
        while i < end {
            if s[i] == "<",
                let tagEnd = s[i...].firstIndex(of: ">"),
                s[i...tagEnd].lowercased().hasPrefix("<note"),
                let closeRange = s.range(of: "</note>", options: .caseInsensitive,
                                         range: tagEnd ..< end)
            {
                i = closeRange.upperBound
            } else {
                out.append(s[i])
                i = s.index(after: i)
            }
        }
        return out
    }

    private static func isLineBreakTag(_ tag: Substring) -> Bool {
        // tag starts with '<'; check for "<lb" (OSIS) or
        // "<br" (ThML, e.g. TSK) case-insensitively, with
        // a tag-name boundary after it so "<break>" can't
        // false-match. Either becomes a space in plain
        // text — without it TSK entries glue words
        // together ("father.The", census Dec 23, 2026).
        let name = tag.dropFirst().prefix {
            !$0.isWhitespace && $0 != "/" && $0 != ">"
        }.lowercased()
        return name == "lb" || name == "br"
    }

    /// Decodes one entity starting at `i` (which points at '&').
    /// Returns the decoded character and the index after ';', or nil.
    private static func decodeEntity(at i: String.Index, in s: String) -> (Character, String.Index)? {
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
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                guard let v = UInt32(entity.dropFirst(2), radix: 16),
                      let scalar = UnicodeScalar(v) else { return nil }
                decoded = Character(scalar)
            } else if entity.hasPrefix("#") {
                guard let v = UInt32(entity.dropFirst()),
                      let scalar = UnicodeScalar(v) else { return nil }
                decoded = Character(scalar)
            } else {
                return nil
            }
        }
        return (decoded!, s.index(after: semi))
    }
}
