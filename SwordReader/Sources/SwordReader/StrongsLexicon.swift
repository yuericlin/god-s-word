// StrongsLexicon.swift
// Reader for Strong's lexicon modules: StrongsHebrew (RawLD driver) and
// StrongsGreek (zLD driver). Entries are keyed by their header, NOT by
// record position: StrongsGreek carries lettered inserts (00031A) and
// omits some numbers, so record N is usually not entry N (measured
// Dec 27, 2026: only 123 of G1...G5624 sit at their positional record;
// G1271's record held G1259). A header-to-record map is built once at
// load; a number with no header is absent and reads nil. StrongsHebrew
// headers happen to be positional, so its lookups are unchanged.
//
// RawLD: <base>.idx holds 6-byte records (dataOffset u32 LE, dataSize u16 LE);
//        <base>.dat holds the entry text.
// zLD:   <base>.idx holds 8-byte records (datOffset u32 LE, datSize u32 LE);
//        <base>.dat holds per-entry "NNNNN\r\n" + (block u32 LE, index u32 LE);
//        <base>.zdx holds 8-byte block records (compOffset u32, compSize u32);
//        <base>.zdt holds zlib blocks; each decompressed block starts with
//        [entryCount u32][(dataOffset u32, dataSize u32) x count], then data.

import Foundation

public enum StrongsLexiconError: Error, Equatable {
    case missingFile(String)
    case corruptIndex(String)
}

/// Strong's Hebrew/Greek lexicon.
///
/// Conforms to `Sendable` via `@unchecked`: the backing bytes are immutable
/// after init; the zLD block cache is serialized by `cacheLock`.
public final class StrongsLexicon: @unchecked Sendable {
    private enum Backing: Sendable {
        case rawLD(idx: [UInt8], dat: [UInt8])
        case zLD(idx: [UInt8], dat: [UInt8], zdx: [UInt8], zdt: [UInt8])
    }

    private let backing: Backing
    /// Strong's number -> index record, from the entry headers.
    /// Empty only when no header parses at all; then (and only
    /// then) lookup falls back to the positional record.
    private let recordByNumber: [Int: Int]
    private var blockCache = [Int: [UInt8]]()
    private let cacheLock = NSLock()
    private let maxCachedBlocks = 8

    private init(backing: Backing) {
        self.backing = backing
        self.recordByNumber = Self.headerMap(backing)
    }

    /// Builds the number-to-record map from the entry headers:
    /// zLD records carry "NNNNN\r\n" at the head of their .dat
    /// slice; RawLD entries open with a "NNNNN\\" line. A
    /// lettered header (00031A) is an insert between numbers,
    /// not a numbered entry, so it takes no slot in the map;
    /// the first record wins a duplicated plain number.
    private static func headerMap(_ backing: Backing) -> [Int: Int] {
        var map: [Int: Int] = [:]
        switch backing {
        case .rawLD(let idx, let dat):
            let recSize = 6
            for record in 0 ..< idx.count / recSize {
                let o = record * recSize
                let dataOffset = Int(readU32LE(idx, o))
                let dataSize = Int(readU16LE(idx, o + 4))
                guard dataSize > 0, dataOffset >= 0,
                      dataOffset + dataSize <= dat.count else { continue }
                let slice = dat[dataOffset ..< dataOffset + dataSize]
                let lineEnd = slice.firstIndex(of: 0x0A) ?? slice.endIndex
                var header = slice[..<lineEnd]
                if header.last == 0x0D { header = header.dropLast() }
                if header.last == 0x5C { header = header.dropLast() } // "\"
                if let n = plainNumber(header), map[n] == nil {
                    map[n] = record
                }
            }
        case .zLD(let idx, let dat, _, _):
            let recSize = 8
            for record in 0 ..< idx.count / recSize {
                let o = record * recSize
                let datOffset = Int(readU32LE(idx, o))
                let datSize = Int(readU32LE(idx, o + 4))
                let recEnd = datOffset + datSize
                guard datSize > 0, datOffset >= 0, recEnd <= dat.count
                else { continue }
                var p = datOffset
                while p + 1 < recEnd,
                      !(dat[p] == 0x0D && dat[p + 1] == 0x0A) { p += 1 }
                guard p + 1 < recEnd else { continue }
                if let n = plainNumber(dat[datOffset ..< p]),
                   map[n] == nil {
                    map[n] = record
                }
            }
        }
        return map
    }

    /// The number a header names, when the header is digits
    /// only ("01271" -> 1271); nil for a lettered insert
    /// ("00031A"), the preamble, or anything else.
    private static func plainNumber(_ header: ArraySlice<UInt8>) -> Int? {
        guard !header.isEmpty,
              header.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 })
        else { return nil }
        return Int(String(bytes: header, encoding: .ascii) ?? "")
    }

    /// Loads a lexicon from its module directory (the DataPath directory,
    /// containing <base>.idx/.dat and, for zLD, <base>.zdx/.zdt).
    public static func load(moduleDir: URL) throws -> StrongsLexicon {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: moduleDir, includingPropertiesForKeys: nil,
                                                 options: .skipsHiddenFiles)) ?? []
        guard let idxURL = files.first(where: { $0.pathExtension.lowercased() == "idx" }) else {
            throw StrongsLexiconError.missingFile("*.idx")
        }
        let base = idxURL.deletingPathExtension()
        func read(_ ext: String) throws -> [UInt8] {
            let url = base.appendingPathExtension(ext)
            guard let d = try? Data(contentsOf: url) else {
                throw StrongsLexiconError.missingFile(url.lastPathComponent)
            }
            return [UInt8](d)
        }
        let idx = try read("idx")
        let dat = try read("dat")
        if fm.fileExists(atPath: base.appendingPathExtension("zdx").path) {
            let zdx = try read("zdx")
            let zdt = try read("zdt")
            return StrongsLexicon(backing: .zLD(idx: idx, dat: dat, zdx: zdx, zdt: zdt))
        } else {
            return StrongsLexicon(backing: .rawLD(idx: idx, dat: dat))
        }
    }

    /// Display-ready definition for "H7225" / "G26" (tags stripped),
    /// or nil when the key is malformed or absent.
    public func definition(for key: String) -> String? {
        guard let n = Self.strongsNumber(from: key), n >= 1 else { return nil }
        let prefix = key.uppercased().hasPrefix("H") ? "H" : "G"
        if let custom = Self.chiUnsExtensionDefinition(for: "\(prefix)\(n)") {
            return custom
        }
        // Keyed by header, never by position (see the file
        // header): a number the module does not carry is
        // absent, not whatever record sits at that index.
        guard let record = recordByNumber[n]
                ?? (recordByNumber.isEmpty ? n : nil)
        else { return nil }
        let raw: String?
        switch backing {
        case .rawLD(let idx, let dat):
            raw = Self.rawLDEntry(record: record, idx: idx, dat: dat)
        case .zLD(let idx, let dat, let zdx, let zdt):
            raw = zLDEntry(record: record, idx: idx, dat: dat,
                           zdx: zdx, zdt: zdt)
        }
        return raw.map { Self.cleanDefinition($0) }
    }

    /// Definitions for ChiUns-specific Strong's extensions. The three
    /// Hebrew inseparable prepositions (לְ בְּ כְּ) are written as prefixes
    /// and carry no standard Strong's number, so ChiUns assigns 9001-9003
    /// (verified against the module: H9001=לְ "to/for", H9002=בְּ "in/with",
    /// H9003=כְּ "as/like"; H9004 appears once, a variant of בְּ).
    static func chiUnsExtensionDefinition(for normalizedKey: String) -> String? {
        switch normalizedKey {
        case "H9001":
            return """
                לְ (lamed)
                和合本特有编号：希伯来文不可分介系词，作前缀用，意为「向、给、为、到」。标准史特朗希伯来文编号只到 H8674，介系词本身无独立编号。

                ChiUns-specific number for the Hebrew inseparable preposition lamed ("to, for"). No standard Strong's entry.
                """
        case "H9002":
            return """
                בְּ (bet)
                和合本特有编号：希伯来文不可分介系词，作前缀用，意为「在…里、用、藉着」。标准史特朗编号无此条。

                ChiUns-specific number for the Hebrew inseparable preposition bet ("in, with, by"). No standard Strong's entry.
                """
        case "H9003", "H9004":
            return """
                כְּ (kaf)
                和合本特有编号：希伯来文不可分介系词，作前缀用，意为「像、如、按照」。标准史特朗编号无此条。

                ChiUns-specific number for the Hebrew inseparable preposition kaf ("as, like, according to"). No standard Strong's entry.
                """
        default:
            return nil
        }
    }

    /// "H07225" -> 7225, "G26" -> 26, nil for anything else.
    static func strongsNumber(from key: String) -> Int? {
        let k = key.uppercased()
        guard (k.hasPrefix("H") || k.hasPrefix("G")), k.count > 1 else { return nil }
        let digits = k.dropFirst().drop(while: { $0 == "0" })
        guard !digits.isEmpty, let n = Int(digits) else { return nil }
        return n
    }

    private static func rawLDEntry(record: Int, idx: [UInt8], dat: [UInt8]) -> String? {
        let recSize = 6
        guard record >= 0, (record + 1) * recSize <= idx.count else { return nil }
        let o = record * recSize
        let dataOffset = Int(readU32LE(idx, o))
        let dataSize = Int(readU16LE(idx, o + 4))
        guard dataSize > 0, dataOffset >= 0, dataOffset + dataSize <= dat.count else { return nil }
        return decodeEntry(dat[dataOffset ..< dataOffset + dataSize])
    }

    private func zLDEntry(record: Int, idx: [UInt8], dat: [UInt8], zdx: [UInt8], zdt: [UInt8]) -> String? {
        let recSize = 8
        guard record >= 0, (record + 1) * recSize <= idx.count else { return nil }
        let o = record * recSize
        let datOffset = Int(readU32LE(idx, o))
        let datSize = Int(readU32LE(idx, o + 4))
        let recEnd = datOffset + datSize
        guard datSize > 0, datOffset >= 0, recEnd <= dat.count else { return nil }
        // dat record: "NNNNN\r\n" header, then block u32 + entry-index u32.
        var hs: Int? = nil
        var p = datOffset
        while p + 1 < recEnd {
            if dat[p] == 0x0D && dat[p + 1] == 0x0A { hs = p + 2; break }
            p += 1
        }
        guard let headerEnd = hs, headerEnd + 8 <= recEnd else { return nil }
        let blockNum = Int(readU32LE(dat, headerEnd))
        let entryIdx = Int(readU32LE(dat, headerEnd + 4))
        guard let block = decompressedZLDBlock(blockNum, zdx: zdx, zdt: zdt),
              block.count >= 4
        else { return nil }
        let count = Int(readU32LE(block, 0))
        guard entryIdx >= 0, entryIdx < count else { return nil }
        let eo = 4 + entryIdx * 8
        guard eo + 8 <= block.count else { return nil }
        let dataOffset = Int(readU32LE(block, eo))
        let dataSize = Int(readU32LE(block, eo + 4))
        guard dataSize > 0, dataOffset >= 0, dataOffset + dataSize <= block.count else { return nil }
        return decodeEntry(block[dataOffset ..< dataOffset + dataSize])
    }

    private func decompressedZLDBlock(_ block: Int, zdx: [UInt8], zdt: [UInt8]) -> [UInt8]? {
        if let hit = cacheLock.withLock({ blockCache[block] }) { return hit }
        guard block >= 0, (block + 1) * 8 <= zdx.count else { return nil }
        let o = block * 8
        let compOffset = Int(readU32LE(zdx, o))
        let compSize = Int(readU32LE(zdx, o + 4))
        guard compSize > 0, compOffset >= 0, compOffset + compSize <= zdt.count else { return nil }
        guard let dec = try? Inflate.decompressZlib(Array(zdt[compOffset ..< compOffset + compSize]))
        else { return nil }
        cacheLock.withLock {
            if blockCache.count >= maxCachedBlocks { blockCache.removeAll() }
            blockCache[block] = dec
        }
        return dec
    }

    /// Drops the RawLD "00001\" header line, then strips tags/entities.
    static func cleanDefinition(_ raw: String) -> String {
        var s = raw
        if let nl = s.firstIndex(of: "\n") {
            let first = s[..<nl].trimmingCharacters(in: .whitespacesAndNewlines)
            let isHeader = !first.isEmpty && first.dropLast().allSatisfy({ $0.isNumber })
                && first.hasSuffix("\\")
            if isHeader { s = String(s[s.index(after: nl)...]) }
        }
        return OsisPlain.plainText(from: s)
    }
}

/// Splits a cleaned lexicon definition into plain-text and
/// cross-reference segments (REQ-ST-7), so the entry view can
/// make the references tappable. Two reference forms occur in
/// the Strong's texts:
///
/// - "see HEBREW for 02986" / "see GREEK for 427" — an explicit
///   cross-reference, possibly to the other lexicon (Greek
///   entries cite "see HEBREW for 0175"). The words "HEBREW for"
///   are consumed; the segment displays the canonical key.
/// - A bare number in the body ("from 2986", "a contraction of
///   260") — the source's convention for a same-lexicon entry
///   reference.
///
/// Either way a reference displays as its canonical key — the
/// lexicon letter plus the number zero-padded to four digits:
/// "HEBREW 0166" becomes "H0166", "GREEK 427" becomes "G0427".
///
/// Numbers that are not references stay text: the entry's own
/// header number (a Hebrew entry's first token), numbers inside
/// a parenthesised scripture citation ("(2 Sam. 23:20)"), the
/// chapter:verse of a citation, digits glued to a word (the
/// 8674 in "H8674"), and numbers outside the lexicon's range
/// (H 1...8674, G 1...5624).
public enum StrongsReferences {
    public enum Segment: Equatable {
        case text(String)
        case reference(key: String, display: String)
    }

    public static func segments(in definition: String,
                                currentKey: String) -> [Segment] {
        let prefix = currentKey.uppercased().hasPrefix("H") ? "H" : "G"
        let maxNumber = prefix == "H" ? 8674 : 5624
        let ownNumber = StrongsLexicon.strongsNumber(from: currentKey)
        let chars = Array(definition)
        let cited = citationRanges(chars)
        var segments: [Segment] = []
        var text = ""
        func flushText() {
            if !text.isEmpty {
                segments.append(.text(text))
                text = ""
            }
        }
        var i = 0
        while i < chars.count {
            if let see = seeReference(chars, at: i) {
                flushText()
                segments.append(.reference(key: see.key, display: see.display))
                i = see.end
                continue
            }
            if chars[i].isNumber {
                var j = i
                while j < chars.count, chars[j].isNumber { j += 1 }
                let digits = String(chars[i..<j])
                if isReference(chars, from: i, to: j, digits: digits,
                               prefix: prefix, ownNumber: ownNumber,
                               maxNumber: maxNumber, cited: cited) {
                    flushText()
                    let n = Int(digits)!
                    segments.append(.reference(key: "\(prefix)\(n)",
                                               display: canonicalKey(prefix, n)))
                } else {
                    text += digits
                }
                i = j
                continue
            }
            text.append(chars[i])
            i += 1
        }
        flushText()
        return segments
    }

    /// Matches "HEBREW for 02986" / "GREEK for 427" at `i` (the
    /// word must not be glued to a preceding letter). Returns the
    /// target key, the display number, and the index past the
    /// digits.
    private static func seeReference(_ chars: [Character], at i: Int)
        -> (key: String, display: String, end: Int)?
    {
        guard i == 0 || !chars[i - 1].isLetter else { return nil }
        for (word, prefix) in [("HEBREW", "H"), ("GREEK", "G")] {
            let w = Array(word)
            guard i + w.count < chars.count,
                  Array(chars[i ..< i + w.count]) == w else { continue }
            var j = i + w.count
            guard skipSpaces(chars, &j), matchWord(chars, &j, "for"),
                  skipSpaces(chars, &j) else { continue }
            let start = j
            while j < chars.count, chars[j].isNumber { j += 1 }
            guard j > start, let n = Int(String(chars[start..<j])), n >= 1
            else { continue }
            return ("\(prefix)\(n)", canonicalKey(prefix, n), j)
        }
        return nil
    }

    /// The display form of a reference: the lexicon letter plus
    /// the number zero-padded to four digits ("H0166", "G0427").
    private static func canonicalKey(_ prefix: String, _ n: Int) -> String {
        let digits = String(n)
        return prefix + String(repeating: "0",
                               count: max(0, 4 - digits.count)) + digits
    }

    /// Whether the digit run chars[from..<to] is a same-lexicon
    /// entry reference (see the type's doc comment for the rules).
    private static func isReference(_ chars: [Character], from i: Int,
                                    to j: Int, digits: String,
                                    prefix: String, ownNumber: Int?,
                                    maxNumber: Int,
                                    cited: [Range<Int>]) -> Bool {
        // Glued to a word on either side ("H8674", "abc123").
        if i > 0, chars[i - 1].isLetter || chars[i - 1].isNumber { return false }
        if j < chars.count, chars[j].isLetter || chars[j].isNumber { return false }
        // A scripture citation's chapter or verse ("25:25").
        if j + 1 < chars.count, chars[j] == ":", chars[j + 1].isNumber { return false }
        if i > 0, chars[i - 1] == ":" { return false }
        // Inside a parenthesised citation ("(2 Sam. 23:20)").
        if cited.contains(where: { $0.contains(i) }) { return false }
        guard let n = Int(digits), (1...maxNumber).contains(n) else { return false }
        // The entry's own header number (a Hebrew entry's first token).
        if i == 0, n == ownNumber { return false }
        return true
    }

    /// Index ranges of "(...)" spans that contain a ":" — the
    /// scripture citations whose numbers are not references.
    private static func citationRanges(_ chars: [Character]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var i = 0
        while i < chars.count {
            if chars[i] == "(", let close = chars[i...].firstIndex(of: ")") {
                if chars[i...close].contains(":") {
                    ranges.append(i..<(close + 1))
                }
                i = close + 1
            } else {
                i += 1
            }
        }
        return ranges
    }

    private static func skipSpaces(_ chars: [Character], _ j: inout Int) -> Bool {
        guard j < chars.count, chars[j] == " " else { return false }
        while j < chars.count, chars[j] == " " { j += 1 }
        return j < chars.count
    }

    private static func matchWord(_ chars: [Character], _ j: inout Int,
                                  _ word: String) -> Bool {
        let w = Array(word)
        guard j + w.count <= chars.count,
              Array(chars[j ..< j + w.count]) == w else { return false }
        j += w.count
        return true
    }
}

private func readU16LE(_ d: [UInt8], _ o: Int) -> UInt16 {
    UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
}

private func readU32LE(_ d: [UInt8], _ o: Int) -> UInt32 {
    UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
}

/// Entry bytes as text: UTF-8, with a Windows-1252 fallback
/// for the handful of StrongsHebrew entries carrying a stray
/// 0x8A byte (H2040 and kin), which strict UTF-8 decoding
/// turned into a missing definition.
private func decodeEntry(_ bytes: ArraySlice<UInt8>) -> String? {
    String(bytes: bytes, encoding: .utf8)
        ?? String(bytes: bytes, encoding: .windowsCP1252)
}
