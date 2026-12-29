// SwordModule.swift
// Reader for SWORD zText Bible modules (BlockType=BOOK, CompressType=ZIP).
// File layout mirrors zVerse: per testament, ot.bzv (10-byte verse index),
// ot.bzs (12-byte block index), ot.bzz (concatenated zlib blocks).
// All integers are little-endian (sysdata.h: no swap when !WORDS_BIGENDIAN).

import Foundation

public enum SwordModuleError: Error, Equatable {
    case missingFile(String)
    case corruptIndex(String)
    case decompressionFailed
}

/// On-disk verse-index format of a zText/zCom module. The "4"
/// drivers (zText4 / zCom4) keep the same heading-slot index
/// layout as the classic drivers — module, testament, book and
/// chapter heading slots included in the numbering — but each
/// .bzv entry is 12 bytes with a 32-bit verse size instead of
/// 10 bytes with a 16-bit size (REQ-AP-16). Everything else
/// (.bzs block index, .bzz compressed blocks) is identical.
/// The raw drivers (RawText / RawCom) store no compressed
/// blocks at all: per testament an uncompressed data file
/// (ot / nt) plus a .vss index of 6-byte records (32-bit
/// offset, 16-bit size) over the same heading-slot ordinals
/// (REQ-AP-17).
public enum SwordStorageFormat: Sendable {
    case zVerse
    case zVerse4
    case raw
}

/// One verse-index entry: which compressed block holds the verse, and the
/// byte range of the verse within the decompressed block.
private struct VerseIndexEntry {
    let block: UInt32
    let start: UInt32
    let size: UInt32
}

private struct BlockIndexEntry {
    let compOffset: UInt32
    let compSize: UInt32
}

/// One raw verse-index entry (.vss): the byte range of the
/// verse's entry in the testament's uncompressed data file.
private struct RawIndexEntry {
    let start: UInt32
    let size: UInt32
}

private func readU16LE(_ d: [UInt8], _ o: Int) -> UInt16 {
    UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
}

private func readU32LE(_ d: [UInt8], _ o: Int) -> UInt32 {
    UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
}

/// An installed zText Bible module.
///
/// Conforms to `Sendable` via `@unchecked`: every stored property is immutable
/// after init except `blockCache`, whose access is serialized by `cacheLock`.
public final class SwordModule: @unchecked Sendable {
    public let versification: Versification
    private let format: SwordStorageFormat
    private let otVerseIndex: [VerseIndexEntry]
    private let ntVerseIndex: [VerseIndexEntry]
    private let otBlockIndex: [BlockIndexEntry]
    private let ntBlockIndex: [BlockIndexEntry]
    private let otData: [UInt8]
    private let ntData: [UInt8]
    /// Raw-format storage (.vss index + uncompressed text per
    /// testament); empty unless the format is .raw.
    private let otRawIndex: [RawIndexEntry]
    private let ntRawIndex: [RawIndexEntry]
    private let otRawText: [UInt8]
    private let ntRawText: [UInt8]
    /// Cache of decompressed blocks, keyed by testament * 1_000_000 + block.
    /// Guarded by cacheLock: readers may hop across actors (ModuleLoader is an
    /// actor; call sites are main-actor), so unsynchronized mutation is a data race.
    private var blockCache = LRUCache<Int, [UInt8]>(capacity: 12)
    private let cacheLock = NSLock()

    /// - Parameter moduleDir: directory containing ot.bzv/.bzs/.bzz and nt.*.
    /// - Parameter format: the module's verse-index format, from its
    ///   driver (zText4/zCom4 → .zVerse4); the classic format by default.
    public init(moduleDir: URL, versification: Versification,
                format: SwordStorageFormat = .zVerse) throws {
        self.versification = versification
        self.format = format
        func read(_ name: String) throws -> [UInt8] {
            let url = moduleDir.appendingPathComponent(name)
            guard let d = try? Data(contentsOf: url) else {
                throw SwordModuleError.missingFile(name)
            }
            return [UInt8](d)
        }
        func parseVerseIndex(_ bytes: [UInt8], _ name: String) throws -> [VerseIndexEntry] {
            let stride = format == .zVerse4 ? 12 : 10
            guard bytes.count % stride == 0 else { throw SwordModuleError.corruptIndex(name) }
            var out = [VerseIndexEntry]()
            out.reserveCapacity(bytes.count / stride)
            var o = 0
            while o < bytes.count {
                out.append(VerseIndexEntry(block: readU32LE(bytes, o),
                                          start: readU32LE(bytes, o + 4),
                                          size: format == .zVerse4
                                              ? readU32LE(bytes, o + 8)
                                              : UInt32(readU16LE(bytes, o + 8))))
                o += stride
            }
            return out
        }
        func parseBlockIndex(_ bytes: [UInt8], _ name: String) throws -> [BlockIndexEntry] {
            guard bytes.count % 12 == 0 else { throw SwordModuleError.corruptIndex(name) }
            var out = [BlockIndexEntry]()
            out.reserveCapacity(bytes.count / 12)
            var o = 0
            while o < bytes.count {
                out.append(BlockIndexEntry(compOffset: readU32LE(bytes, o),
                                           compSize: readU32LE(bytes, o + 4)))
                o += 12
            }
            return out
        }
        // A module may legitimately cover one testament only —
        // NT-only commentaries (PNT, Lightfoot) and some NT-only
        // Bibles ship just the nt.* files. An absent testament
        // reads as empty instead of failing the whole module
        // (REQ-AP-15). A partial file set (index present, data
        // missing) is corruption and still throws, as does a
        // directory with no testament data at all.
        func loadTestament(_ prefix: String) throws
            -> (verse: [VerseIndexEntry], block: [BlockIndexEntry], data: [UInt8])?
        {
            let bzvURL = moduleDir.appendingPathComponent("\(prefix).bzv")
            guard let bzv = try? Data(contentsOf: bzvURL) else { return nil }
            return (try parseVerseIndex([UInt8](bzv), "\(prefix).bzv"),
                    try parseBlockIndex(read("\(prefix).bzs"), "\(prefix).bzs"),
                    try read("\(prefix).bzz"))
        }
        if format == .raw {
            // Raw drivers (REQ-AP-17): per testament a .vss
            // index + an uncompressed data file. The same
            // one-testament rule as the compressed drivers
            // applies (REQ-AP-15): an absent testament reads
            // as empty; a half-present one (index without
            // data or vice versa) is corruption and throws.
            func loadRawTestament(_ prefix: String) throws
                -> (index: [RawIndexEntry], text: [UInt8])?
            {
                let hasIndex = FileManager.default.fileExists(
                    atPath: moduleDir.appendingPathComponent("\(prefix).vss").path)
                let hasText = FileManager.default.fileExists(
                    atPath: moduleDir.appendingPathComponent(prefix).path)
                guard hasIndex || hasText else { return nil }
                let vss = try read("\(prefix).vss")
                guard vss.count % 6 == 0 else {
                    throw SwordModuleError.corruptIndex("\(prefix).vss")
                }
                var idx = [RawIndexEntry]()
                idx.reserveCapacity(vss.count / 6)
                var o = 0
                while o < vss.count {
                    idx.append(RawIndexEntry(start: readU32LE(vss, o),
                                             size: UInt32(readU16LE(vss, o + 4))))
                    o += 6
                }
                return (idx, try read(prefix))
            }
            let otR = try loadRawTestament("ot")
            let ntR = try loadRawTestament("nt")
            guard otR != nil || ntR != nil else {
                throw SwordModuleError.missingFile("ot")
            }
            otRawIndex = otR?.index ?? []
            otRawText = otR?.text ?? []
            ntRawIndex = ntR?.index ?? []
            ntRawText = ntR?.text ?? []
            otVerseIndex = []
            otBlockIndex = []
            otData = []
            ntVerseIndex = []
            ntBlockIndex = []
            ntData = []
        } else {
            let ot = try loadTestament("ot")
            let nt = try loadTestament("nt")
            guard ot != nil || nt != nil else {
                throw SwordModuleError.missingFile("ot.bzv")
            }
            otVerseIndex = ot?.verse ?? []
            otBlockIndex = ot?.block ?? []
            otData = ot?.data ?? []
            ntVerseIndex = nt?.verse ?? []
            ntBlockIndex = nt?.block ?? []
            ntData = nt?.data ?? []
            otRawIndex = []
            otRawText = []
            ntRawIndex = []
            ntRawText = []
        }
    }

    private func decompressedBlock(testament: Int, block: UInt32) throws -> [UInt8] {
        let key = testament * 1_000_000 + Int(block)
        if let hit = cacheLock.withLock({ blockCache.value(forKey: key) }) {
            return hit
        }
        let (index, data): ([BlockIndexEntry], [UInt8]) =
            testament == 1 ? (otBlockIndex, otData) : (ntBlockIndex, ntData)
        guard Int(block) < index.count else { throw SwordModuleError.corruptIndex("block") }
        let entry = index[Int(block)]
        let start = Int(entry.compOffset), end = start + Int(entry.compSize)
        guard start >= 0 && end <= data.count else { throw SwordModuleError.corruptIndex("block range") }
        let decompressed: [UInt8]
        do {
            decompressed = try Inflate.decompressZlib(Array(data[start ..< end]))
        } catch {
            throw SwordModuleError.decompressionFailed
        }
        cacheLock.withLock { blockCache.set(decompressed, forKey: key) }
        return decompressed
    }

    /// Raw (still OSIS-marked-up) verse text, or nil when the module has no
    /// entry for the verse (mirrors zText::hasEntry).
    public func rawVerse(testament: Int, book: Int, chapter: Int, verse: Int) -> String? {
        if format == .raw {
            return rawRawVerse(testament: testament, book: book, chapter: chapter, verse: verse)
        }
        guard let ti = versification.testamentIndex(testament: testament, book: book,
                                                    chapter: chapter, verse: verse) else { return nil }
        let index = testament == 1 ? otVerseIndex : ntVerseIndex
        guard ti >= 0 && ti < index.count else { return nil }
        let entry = index[ti]
        guard entry.size > 0 else { return nil }
        guard let block = try? decompressedBlock(testament: testament, block: entry.block) else { return nil }
        let start = Int(entry.start), end = start + Int(entry.size)
        guard start >= 0 && end <= block.count else { return nil }
        return String(bytes: block[start ..< end], encoding: .utf8)
    }

    /// One entry of a raw-format module: the verse's slice of
    /// the testament's uncompressed data file, per its .vss
    /// record (REQ-AP-17).
    private func rawRawVerse(testament: Int, book: Int, chapter: Int, verse: Int) -> String? {
        guard let ti = versification.testamentIndex(testament: testament, book: book,
                                                    chapter: chapter, verse: verse) else { return nil }
        let (index, text) = testament == 1 ? (otRawIndex, otRawText) : (ntRawIndex, ntRawText)
        guard ti >= 0 && ti < index.count else { return nil }
        let entry = index[ti]
        guard entry.size > 0 else { return nil }
        let start = Int(entry.start), end = start + Int(entry.size)
        guard start >= 0 && end <= text.count else { return nil }
        return String(bytes: text[start ..< end], encoding: .utf8)
    }

    /// Plain-text verse for display. A section heading the entry
    /// carries (REQ-RS-5) is not part of the verse text — read it
    /// via `heading(...)` / `chapterHeadings(...)` — and neither
    /// is a speaker label (REQ-RS-8), read via
    /// `chapterSpeakerLabels(...)`.
    public func verse(testament: Int, book: Int, chapter: Int, verse: Int) -> String? {
        rawVerse(testament: testament, book: book, chapter: chapter, verse: verse)
            .map { OsisPlain.plainText(
                from: OsisPlain.removingSpeakerLabels(OsisPlain.removingSectionTitles($0))) }
    }

    /// The section heading ("subtitle") printed before this verse,
    /// if the module carries one there — e.g. NASB's "The Seventy
    /// Sent Out" at Luke 10:1 (REQ-RS-5), with any parallel
    /// reference printed with it.
    public func heading(testament: Int, book: Int, chapter: Int, verse: Int)
        -> SectionHeading?
    {
        chapterHeadings(testament: testament, book: book, chapter: chapter)[verse]
    }

    /// The entry before a chapter's first verse (the previous
    /// chapter's or book's last verse), whose trailing heading
    /// and speaker labels belong to this chapter's first verse.
    private func previousEntry(testament: Int, book: Int, chapter: Int)
        -> (book: Int, chapter: Int, verse: Int)?
    {
        if chapter > 1 {
            return versification.verseCount(testament: testament, book: book,
                                            chapter: chapter - 1)
                .map { (book: book, chapter: chapter - 1, verse: $0) }
        }
        if book > 1,
           let chapters = versification.book(testament: testament,
                                             book: book - 1)?.chapters,
           chapters > 0 {
            return versification.verseCount(testament: testament, book: book - 1,
                                            chapter: chapters)
                .map { (book: book - 1, chapter: chapters, verse: $0) }
        }
        return nil
    }

    /// All section headings of a chapter, keyed by verse number.
    /// A heading stored at an entry's tail heads the next verse,
    /// across the chapter boundary too (LEB's trailing x-s
    /// titles, REQ-RS-5).
    public func chapterHeadings(testament: Int, book: Int, chapter: Int)
        -> [Int: SectionHeading]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [:] }
        var pending: SectionHeading? = nil
        if let prev = previousEntry(testament: testament, book: book,
                                    chapter: chapter),
           let raw = rawVerse(testament: testament, book: prev.book,
                              chapter: prev.chapter, verse: prev.verse) {
            pending = OsisPlain.sectionHeadings(
                from: raw, testament: testament, book: prev.book).trailing
        }
        var out = [Int: SectionHeading]()
        for v in 1 ... count {
            guard let raw = rawVerse(testament: testament, book: book,
                                     chapter: chapter, verse: v)
            else { continue }
            let parts = OsisPlain.sectionHeadings(
                from: raw, testament: testament, book: book)
            var mine = pending
            pending = parts.trailing
            if let here = parts.here {
                mine = mine.map { $0.merging(here) } ?? here
            }
            if let mine { out[v] = mine }
        }
        return out
    }

    /// All speaker labels of a chapter, keyed by the verse
    /// whose speech they head (REQ-RS-8). A label stored at an
    /// entry's tail names the following verse's speech, so it
    /// is attributed to the next verse — across the chapter
    /// boundary too: the chapter's first verse inherits any
    /// label trailing the previous chapter's (or book's) last
    /// entry.
    public func chapterSpeakerLabels(testament: Int, book: Int, chapter: Int)
        -> [Int: [SpeakerLabel]]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [:] }
        var pending: [SpeakerLabel] = []
        let previous = previousEntry(testament: testament, book: book,
                                     chapter: chapter)
        if let p = previous,
           let raw = rawVerse(testament: testament, book: p.book,
                              chapter: p.chapter, verse: p.verse) {
            let textLength = verse(testament: testament, book: p.book,
                                   chapter: p.chapter, verse: p.verse)?.count ?? 0
            pending = OsisPlain.speakerLabels(from: raw)
                .filter { $0.offset > 0 && $0.offset >= textLength }
                .map { SpeakerLabel(offset: 0, text: $0.text) }
        }
        var out = [Int: [SpeakerLabel]]()
        for v in 1 ... count {
            guard let raw = rawVerse(testament: testament, book: book,
                                     chapter: chapter, verse: v)
            else { continue }
            let textLength = verse(testament: testament, book: book,
                                   chapter: chapter, verse: v)?.count ?? 0
            var mine = pending
            pending = []
            for label in OsisPlain.speakerLabels(from: raw) {
                if label.offset > 0, label.offset >= textLength {
                    pending.append(SpeakerLabel(offset: 0, text: label.text))
                } else {
                    mine.append(label)
                }
            }
            if !mine.isEmpty { out[v] = mine }
        }
        return out
    }

    /// All verses of a chapter as (verseNumber, plainText), skipping empty entries.
    public func chapter(testament: Int, book: Int, chapter: Int) -> [(verse: Int, text: String)] {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [] }
        var out = [(verse: Int, text: String)]()
        out.reserveCapacity(count)
        for v in 1 ... count {
            if let t = verse(testament: testament, book: book, chapter: chapter, verse: v) {
                out.append((verse: v, text: t))
            }
        }
        return out
    }

    /// All verses of a chapter as (verseNumber, rawMarkup), skipping
    /// empty entries — the same entries `chapter(...)` renders, before
    /// plain-text conversion, for callers that need the markup (the
    /// commentary reference scanner, REQ-AP-19).
    public func chapterRaw(testament: Int, book: Int, chapter: Int)
        -> [(verse: Int, raw: String)]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [] }
        var out = [(verse: Int, raw: String)]()
        out.reserveCapacity(count)
        for v in 1 ... count {
            if let r = rawVerse(testament: testament, book: book, chapter: chapter, verse: v),
               !r.isEmpty
            {
                out.append((verse: v, raw: r))
            }
        }
        return out
    }

    /// All verses of a chapter as (verseNumber, plainText,
    /// rawMarkup) in one walk — `chapter(...)` and
    /// `chapterRaw(...)` composed, for callers that need
    /// both (the commentary reference scanner, REQ-AP-19).
    /// Rows match `chapter(...)`: an entry whose plain text
    /// is empty still appears, with its raw markup.
    public func chapterPlainAndRaw(testament: Int, book: Int, chapter: Int)
        -> [(verse: Int, text: String, raw: String)]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [] }
        var out = [(verse: Int, text: String, raw: String)]()
        out.reserveCapacity(count)
        // A commentary range entry repeats identically at
        // every verse it covers; convert each unique raw
        // entry to plain text once per chapter.
        var plainCache: [String: String] = [:]
        for v in 1 ... count {
            guard let raw = rawVerse(testament: testament, book: book,
                                     chapter: chapter, verse: v)
            else { continue }
            let text: String
            if let cached = plainCache[raw] {
                text = cached
            } else {
                text = OsisPlain.plainText(
                    from: OsisPlain.removingSpeakerLabels(
                        OsisPlain.removingSectionTitles(raw)))
                plainCache[raw] = text
            }
            out.append((verse: v, text: text, raw: raw))
        }
        return out
    }

    /// Word tokens with Strong's numbers for one verse, or nil when the
    /// module has no entry for the verse. Section headings and
    /// speaker labels are excluded from the tokens, as in
    /// `verse(...)` (REQ-RS-5, REQ-RS-8).
    public func verseTokens(testament: Int, book: Int, chapter: Int, verse: Int) -> [WordToken]? {
        rawVerse(testament: testament, book: book, chapter: chapter, verse: verse)
            .map { OsisTokens.tokensWithStrongs(
                from: OsisPlain.removingSpeakerLabels(OsisPlain.removingSectionTitles($0))) }
    }

    /// All verses of a chapter as (verseNumber, word tokens), skipping empty entries.
    public func chapterTokens(testament: Int, book: Int, chapter: Int)
        -> [(verse: Int, tokens: [WordToken])]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [] }
        var out = [(verse: Int, tokens: [WordToken])]()
        out.reserveCapacity(count)
        for v in 1 ... count {
            if let t = verseTokens(testament: testament, book: book, chapter: chapter, verse: v) {
                out.append((verse: v, tokens: t))
            }
        }
        return out
    }

    /// Character-offset spans of Jesus's speech in one verse's plain
    /// text (REQ-RL-1), from the module's `<q who="Jesus">` markup;
    /// empty when the module carries no such tags for the verse.
    public func verseJesusSpans(testament: Int, book: Int, chapter: Int, verse: Int)
        -> [(start: Int, end: Int)]
    {
        rawVerse(testament: testament, book: book, chapter: chapter, verse: verse)
            .map { OsisRedLetter.jesusSpans(
                in: OsisPlain.removingSpeakerLabels(OsisPlain.removingSectionTitles($0))) } ?? []
    }

    /// Jesus-speech spans for a whole chapter, keyed by verse number
    /// (verses without spans are absent).
    public func chapterJesusSpans(testament: Int, book: Int, chapter: Int)
        -> [Int: [(start: Int, end: Int)]]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [:] }
        var out = [Int: [(start: Int, end: Int)]]()
        for v in 1 ... count {
            let spans = verseJesusSpans(testament: testament, book: book, chapter: chapter, verse: v)
            if !spans.isEmpty { out[v] = spans }
        }
        return out
    }

    /// Word tokens for one verse, with Jesus-speech flags from the
    /// module markup (REQ-RL-1); otherwise like `verseTokens`.
    public func verseTokensWithJesus(testament: Int, book: Int, chapter: Int, verse: Int) -> [WordToken]? {
        rawVerse(testament: testament, book: book, chapter: chapter, verse: verse)
            .map { OsisTokens.tokensWithStrongsAndJesus(
                from: OsisPlain.removingSpeakerLabels(OsisPlain.removingSectionTitles($0))) }
    }

    /// All verses of a chapter as (verseNumber, word tokens with
    /// Jesus-speech flags), skipping empty entries.
    public func chapterTokensWithJesus(testament: Int, book: Int, chapter: Int)
        -> [(verse: Int, tokens: [WordToken])]
    {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else { return [] }
        var out = [(verse: Int, tokens: [WordToken])]()
        out.reserveCapacity(count)
        for v in 1 ... count {
            if let t = verseTokensWithJesus(testament: testament, book: book, chapter: chapter, verse: v) {
                out.append((verse: v, tokens: t))
            }
        }
        return out
    }

    /// Everything the reader renders for one chapter, parsed
    /// in a single walk over the chapter's entries: verse
    /// text, headings, speaker labels, and — only when asked
    /// — Strong's tokens and Jesus-speech spans. Each entry
    /// is read and cleaned once; the per-piece chapter
    /// readers above each re-walked the chapter. Results are
    /// identical to composing `chapter`, `chapterHeadings`,
    /// `chapterSpeakerLabels`, `chapterTokensWithJesus`, and
    /// `chapterJesusSpans` (tokens/spans empty when not
    /// requested).
    public struct ChapterBundle {
        public let verses: [(verse: Int, text: String)]
        public let tokens: [(verse: Int, tokens: [WordToken])]
        public let jesusSpans: [Int: [(start: Int, end: Int)]]
        public let headings: [Int: SectionHeading]
        public let speakerLabels: [Int: [SpeakerLabel]]
    }

    public func chapterBundle(testament: Int, book: Int, chapter: Int,
                              includeTokens: Bool,
                              includeJesusSpans: Bool) -> ChapterBundle {
        guard let count = versification.verseCount(testament: testament, book: book, chapter: chapter)
        else {
            return ChapterBundle(verses: [], tokens: [], jesusSpans: [:],
                                 headings: [:], speakerLabels: [:])
        }
        // A label or heading trailing the entry before this
        // chapter names this chapter's first verse (see
        // chapterSpeakerLabels / chapterHeadings).
        var pending: [SpeakerLabel] = []
        var pendingHeading: SectionHeading? = nil
        if let prev = previousEntry(testament: testament, book: book,
                                    chapter: chapter),
           let raw = rawVerse(testament: testament, book: prev.book,
                              chapter: prev.chapter, verse: prev.verse) {
            let textLength = OsisPlain.plainText(
                from: OsisPlain.removingSpeakerLabels(
                    OsisPlain.removingSectionTitles(raw))).count
            pending = OsisPlain.speakerLabels(from: raw)
                .filter { $0.offset > 0 && $0.offset >= textLength }
                .map { SpeakerLabel(offset: 0, text: $0.text) }
            pendingHeading = OsisPlain.sectionHeadings(
                from: raw, testament: testament, book: prev.book).trailing
        }
        var verses = [(verse: Int, text: String)]()
        var tokens = [(verse: Int, tokens: [WordToken])]()
        var spans = [Int: [(start: Int, end: Int)]]()
        var headings = [Int: SectionHeading]()
        var labels = [Int: [SpeakerLabel]]()
        verses.reserveCapacity(count)
        if includeTokens { tokens.reserveCapacity(count) }
        for v in 1 ... count {
            guard let raw = rawVerse(testament: testament, book: book,
                                     chapter: chapter, verse: v)
            else {
                // chapterSpeakerLabels skips a missing entry
                // without consuming the pending label; match it.
                continue
            }
            let cleaned = OsisPlain.removingSpeakerLabels(
                OsisPlain.removingSectionTitles(raw))
            let text = OsisPlain.plainText(from: cleaned)
            verses.append((verse: v, text: text))
            let headingParts = OsisPlain.sectionHeadings(
                from: raw, testament: testament, book: book)
            var mineHeading = pendingHeading
            pendingHeading = headingParts.trailing
            if let here = headingParts.here {
                mineHeading = mineHeading.map { $0.merging(here) } ?? here
            }
            if let mineHeading { headings[v] = mineHeading }
            var mine = pending
            pending = []
            for label in OsisPlain.speakerLabels(from: raw) {
                if label.offset > 0, label.offset >= text.count {
                    pending.append(SpeakerLabel(offset: 0, text: label.text))
                } else {
                    mine.append(label)
                }
            }
            if !mine.isEmpty { labels[v] = mine }
            if includeTokens {
                tokens.append((verse: v, tokens: OsisTokens.tokensWithStrongsAndJesus(from: cleaned)))
            }
            if includeJesusSpans {
                let verseSpans = OsisRedLetter.jesusSpans(in: cleaned)
                if !verseSpans.isEmpty { spans[v] = verseSpans }
            }
        }
        return ChapterBundle(verses: verses, tokens: tokens,
                             jesusSpans: spans, headings: headings,
                             speakerLabels: labels)
    }
}
