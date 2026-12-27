// SwordReaderTests.swift
// Self-contained unit tests (no network, no fixtures).

import XCTest
@testable import SwordReader

final class InflateTests: XCTestCase {
    // "The quick brown fox jumps over the lazy dog. " * 8, zlib level 9.
    let foxZlib: [UInt8] = [
        120, 218, 11, 201, 72, 85, 40, 44, 205, 76, 206, 86, 72, 42, 202, 47, 207, 83, 72, 203, 175,
        80, 200, 42, 205, 45, 40, 86, 200, 47, 75, 45, 82, 40, 1, 74, 231, 36, 86, 85, 42, 164, 228,
        167, 235, 41, 132, 140, 42, 38, 87, 49, 0, 101, 49, 129, 57,
    ]
    let foxPlain = String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 8)

    func testZlibRoundTrip() throws {
        let out = try Inflate.decompressZlib(foxZlib)
        XCTAssertEqual(String(bytes: out, encoding: .utf8), foxPlain)
    }

    func testRawDeflateRoundTrip() throws {
        let raw = Array(foxZlib[2 ..< foxZlib.count - 4])
        let out = try Inflate.decompressRawDeflate(raw)
        XCTAssertEqual(String(bytes: out, encoding: .utf8), foxPlain)
    }

    func testStoredBlock() throws {
        // BFINAL=1, BTYPE=00 (stored), LEN=2, NLEN=0xFFFD, "Hi".
        let stored: [UInt8] = [0x01, 0x02, 0x00, 0xFD, 0xFF, 0x48, 0x69]
        let out = try Inflate.decompressRawDeflate(stored)
        XCTAssertEqual(out, [0x48, 0x69])
    }

    func testBadZlibHeader() {
        XCTAssertThrowsError(try Inflate.decompressZlib([0x00, 0x00, 0x01, 0x02, 0x00, 0x00])) { e in
            XCTAssertEqual(e as? InflateError, .invalidZlibHeader)
        }
    }

    func testAdlerMismatch() {
        var bad = foxZlib
        bad[bad.count - 1] ^= 0xFF
        XCTAssertThrowsError(try Inflate.decompressZlib(bad)) { e in
            XCTAssertEqual(e as? InflateError, .adlerMismatch)
        }
    }

    func testAdler32() {
        XCTAssertEqual(Inflate.adler32([UInt8]("Wikipedia".utf8)), 0x11E60398)
    }

    func testGzip() throws {
        // gzip -9 of the fox string above (mtime=0).
        let gz: [UInt8] = [
            31, 139, 8, 0, 0, 0, 0, 0, 2, 3, 11, 201, 72, 85, 40, 44, 205, 76, 206, 86,
            72, 42, 202, 47, 207, 83, 72, 203, 175, 80, 200, 42, 205, 45, 40, 86, 200, 47, 75, 45,
            82, 40, 1, 74, 231, 36, 86, 85, 42, 164, 228, 167, 235, 41, 132, 140, 42, 38, 87, 49,
            0, 187, 22, 15, 227, 104, 1, 0, 0,
        ]
        let out = try Inflate.decompressGzip(gz)
        XCTAssertEqual(String(bytes: out, encoding: .utf8), foxPlain)
    }

    func testZlibWithPadding() throws {
        // SWORD .bzz blocks are zero-padded after the zlib stream; the
        // decoder must stop at the real stream end like zlib does.
        var padded = foxZlib
        padded.append(contentsOf: [UInt8](repeating: 0, count: 1024))
        let out = try Inflate.decompressZlib(padded)
        XCTAssertEqual(String(bytes: out, encoding: .utf8), foxPlain)
    }

    func testTruncated() {
        XCTAssertThrowsError(try Inflate.decompressRawDeflate([0x01, 0x02])) { e in
            XCTAssertEqual(e as? InflateError, .truncated)
        }
    }

    func testOneBitHuffmanTablesDecode() throws {
        // Regression: a dynamic block whose literal AND distance tables max
        // out at 1-bit codes (a single distance code of one bit is explicitly
        // legal, RFC 1951) used to trap in HuffmanDecoder.init on the range
        // `2 ... maxBits` with maxBits == 1 — hit in the wild by the Clarke
        // commentary package zip, which froze module installs. The stream
        // below decodes to "A" (verified against zlib).
        let stream: [UInt8] = [0x05, 0xC0, 0x81, 0x00, 0x00, 0x00, 0x00, 0x00,
                               0x90, 0x36, 0xFF, 0x53, 0x08]
        let out = try Inflate.decompressRawDeflate(stream)
        XCTAssertEqual(String(bytes: out, encoding: .utf8), "A")
    }
}

final class OsisPlainTests: XCTestCase {
    func testStripsTagsKeepsText() {
        let osis = #"<verse osisID="Gen.1.1">In the <w lemma="strong:H0430">beginning</w> God created<note>fn</note>.</verse>"#
        XCTAssertEqual(OsisPlain.plainText(from: osis), "In the beginning God created.")
    }

    func testEntities() {
        XCTAssertEqual(OsisPlain.plainText(from: "a &lt; b &amp; c &#65; &#x42;"), "a < b & c A B")
    }

    func testLineBreaks() {
        let osis = "first<lb/>second"
        XCTAssertEqual(OsisPlain.plainText(from: osis), "first second")
    }
}

final class SwordConfTests: XCTestCase {
    let sample = """
        ## comment
        [KJV]

        Description=King James Version
        DataPath=./modules/texts/ztext/kjv/
        ModDrv=zText
        BlockType=BOOK
        Versification=KJV
        Lang=en
        Empty=
        """

    func testParse() {
        let conf = SwordConf(text: sample)
        XCTAssertEqual(conf.moduleID, "KJV")
        XCTAssertEqual(conf.displayName, "King James Version")
        XCTAssertEqual(conf.dataPath, "./modules/texts/ztext/kjv/")
        XCTAssertEqual(conf.driver, "zText")
        XCTAssertEqual(conf.blockType, "BOOK")
        XCTAssertEqual(conf.versification, "KJV")
        XCTAssertEqual(conf.language, "en")
        XCTAssertEqual(conf["Empty"], "")
        XCTAssertNil(conf["Missing"])
    }

    func testBOMAndCRLF() {
        let conf = SwordConf(text: "\u{FEFF}[ChiUns]\r\nDescription=和合本\r\nLang=zh-Hans\r\n")
        XCTAssertEqual(conf.moduleID, "ChiUns")
        XCTAssertEqual(conf.displayName, "和合本")
        XCTAssertEqual(conf.language, "zh-Hans")
    }
}

final class VersificationTests: XCTestCase {
    func testKJVBasics() {
        let v = Versification.kjv
        XCTAssertEqual(v.books.count, 66)
        XCTAssertEqual(v.verseCount(testament: 1, book: 1, chapter: 1), 31)
        XCTAssertEqual(v.verseCount(testament: 1, book: 19, chapter: 119), 176)
        XCTAssertEqual(v.verseCount(testament: 2, book: 27, chapter: 22), 21)
        // Mirrors SWORD: module heading=0, OT heading=1, Gen heading=2, Gen 1 heading=3.
        XCTAssertEqual(v.testamentIndex(testament: 1, book: 1, chapter: 1, verse: 1), 4)
        XCTAssertEqual(v.testamentIndex(testament: 2, book: 1, chapter: 1, verse: 1), 4)
        XCTAssertNil(v.testamentIndex(testament: 1, book: 1, chapter: 1, verse: 32))
        XCTAssertNil(v.testamentIndex(testament: 3, book: 1, chapter: 1, verse: 1))
    }

    func testNRSVExists() {
        XCTAssertEqual(Versification.nrsv.books.count, 66)
        XCTAssertNotNil(Versification.named("nrsv"))
        XCTAssertNil(Versification.named("vulg"))
    }

    func testChineseBookNames() {
        XCTAssertEqual(BibleBookNamesZhHans.count, 66)
        XCTAssertEqual(BibleBookNamesZhHans[0], "创世纪")
        XCTAssertEqual(BibleBookNamesZhHans[65], "启示录")
    }
}

final class TarReaderTests: XCTestCase {
    /// Builds a minimal tar in-memory: one file "mods.d/kjv.conf" with 12 bytes.
    func testReadTar() throws {
        var tar = [UInt8]()
        var header = [UInt8](repeating: 0, count: 512)
        let name = Array("mods.d/kjv.conf".utf8)
        header.replaceSubrange(0 ..< name.count, with: name)
        let sizeStr = Array("00000000014".utf8) // 12 in octal
        header.replaceSubrange(124 ..< 124 + sizeStr.count, with: sizeStr)
        header[156] = 48 // '0'
        // checksum (not validated by reader, but fill for realism)
        var csum = 256
        for b in header { csum += Int(b) }
        let csumStr = Array(String(format: "%06o", csum).utf8)
        header.replaceSubrange(148 ..< 148 + csumStr.count, with: csumStr)
        tar.append(contentsOf: header)
        tar.append(contentsOf: Array("hello world!".utf8))
        tar.append(contentsOf: [UInt8](repeating: 0, count: 512 - 12))
        tar.append(contentsOf: [UInt8](repeating: 0, count: 1024))
        let entries = try TarReader.read(tar)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].name, "mods.d/kjv.conf")
        XCTAssertEqual(entries[0].bytes, Array("hello world!".utf8))
    }
}

final class ZipReaderTests: XCTestCase {
    /// Minimal stored-entry zip built in-memory: one file "a.txt" = "hi".
    func testStoredZip() throws {
        var zip = [UInt8]()
        func u16(_ v: Int) { zip.append(UInt8(v & 0xFF)); zip.append(UInt8((v >> 8) & 0xFF)) }
        func u32(_ v: Int) { for s in [0, 8, 16, 24] { zip.append(UInt8((v >> s) & 0xFF)) } }
        func str(_ s: String) { zip.append(contentsOf: s.utf8) }
        let name = "a.txt"
        let content: [UInt8] = [0x68, 0x69]
        let localOff = 0
        u32(0x04034B50); u16(20); u16(0x0800); u16(0); u16(0); u16(0); u32(0)
        u32(content.count); u32(content.count); u16(name.count); u16(0); str(name)
        zip.append(contentsOf: content)
        let cdOff = zip.count
        u32(0x02014B50); u16(20); u16(20); u16(0x0800); u16(0); u16(0); u16(0); u32(0)
        u32(content.count); u32(content.count); u16(name.count)
        u16(0); u16(0); u16(0); u16(0); u32(0); u32(localOff); str(name)
        let cdSize = zip.count - cdOff
        let cdCount = 1
        u32(0x06054B50); u16(0); u16(0); u16(cdCount); u16(cdCount)
        u32(cdSize); u32(cdOff); u16(0)
        let reader = try ZipReader(data: zip)
        XCTAssertEqual(reader.entries.count, 1)
        XCTAssertEqual(reader.entries[0].name, "a.txt")
        XCTAssertEqual(try reader.data(for: reader.entries[0]), content)
    }
}

final class StrongsTests: XCTestCase {
    func testConfCollectsRepeatedKeys() {
        let conf = SwordConf(text: "[KJV]\nGlobalOptionFilter=OSISFootnotes\nGlobalOptionFilter=OSISStrongs\n")
        XCTAssertEqual(conf["GlobalOptionFilter"], "OSISFootnotes") // first wins, unchanged
        XCTAssertEqual(conf.allValues["GlobalOptionFilter"], ["OSISFootnotes", "OSISStrongs"])
    }

    func testSupportsStrongs() {
        let withStrongs = ModuleInfo(conf: SwordConf(text: "[KJV]\nGlobalOptionFilter=OSISStrongs\n"))
        XCTAssertTrue(withStrongs.supportsStrongs)
        let without = ModuleInfo(conf: SwordConf(text: "[ABC]\nGlobalOptionFilter=OSISFootnotes\n"))
        XCTAssertFalse(without.supportsStrongs)
    }

    func testNormalizeStrongs() {
        XCTAssertEqual(OsisTokens.normalizeStrongs("strong:H07225"), "H7225")
        XCTAssertEqual(OsisTokens.normalizeStrongs("strong:G26"), "G26")
        XCTAssertEqual(OsisTokens.normalizeStrongs("strong:H00001"), "H1")
        XCTAssertEqual(OsisTokens.normalizeStrongs("strong:H09001"), "H9001")
        XCTAssertNil(OsisTokens.normalizeStrongs("x-lemma:H1"))
        XCTAssertNil(OsisTokens.normalizeStrongs("strong:H0"))
        // Morphology codes in ChiUns lemmas are not Strong's numbers.
        XCTAssertNil(OsisTokens.normalizeStrongs("strong:H8804"))
        XCTAssertNil(OsisTokens.normalizeStrongs("strong:H8675"))
        XCTAssertNil(OsisTokens.normalizeStrongs("strong:G5656"))
        XCTAssertNil(OsisTokens.normalizeStrongs("strong:G5773"))
        // Boundary: real maxima pass.
        XCTAssertEqual(OsisTokens.normalizeStrongs("strong:H8674"), "H8674")
        XCTAssertEqual(OsisTokens.normalizeStrongs("strong:G5624"), "G5624")
    }

    func testTokensFromKJVGen1v1() {
        // Real KJV Genesis 1:1 raw markup (verified against CrossWire).
        // Segments split at <w> boundaries; concatenating reproduces plain.
        let raw = #"<w lemma="strong:H07225">In the beginning</w> <w lemma="strong:H0430">God</w> <w lemma="strong:H0853 strong:H01254" morph="strongMorph:TH8804">created</w> <w lemma="strong:H08064">the heaven</w> <w lemma="strong:H0853">and</w> <w lemma="strong:H0776">the earth</w>."#
        let tokens = OsisTokens.tokensWithStrongs(from: raw)
        let texts = tokens.map { $0.text }
        XCTAssertEqual(texts, ["In the beginning", " ", "God", " ", "created",
                               " ", "the heaven", " ", "and", " ", "the earth", "."])
        XCTAssertEqual(tokens[0].strongs, ["H7225"])
        XCTAssertEqual(tokens[2].strongs, ["H430"])
        XCTAssertEqual(tokens[4].strongs, ["H853", "H1254"])
        XCTAssertEqual(tokens[10].strongs, ["H776"])
        XCTAssertEqual(texts.joined(), OsisPlain.plainText(from: raw))
    }

    func testStrongsNumberParsing() {
        XCTAssertEqual(StrongsLexicon.strongsNumber(from: "H07225"), 7225)
        XCTAssertEqual(StrongsLexicon.strongsNumber(from: "G26"), 26)
        XCTAssertEqual(StrongsLexicon.strongsNumber(from: "h1"), 1)
        XCTAssertNil(StrongsLexicon.strongsNumber(from: "7225"))
        XCTAssertNil(StrongsLexicon.strongsNumber(from: "X12"))
    }

    func testCleanDefinition() {
        let raw = "00001\\\n 1  'ab  awb\r\n\r\n a primitive word; father."
        XCTAssertEqual(StrongsLexicon.cleanDefinition(raw), "1 'ab awb a primitive word; father.")
        let xml = "<entryFree><orth>x</orth> <def>hello <b>world</b></def>"
        XCTAssertEqual(StrongsLexicon.cleanDefinition(xml), "x hello world")
    }

    // MARK: - Lexicon fixtures

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Tiny RawLD lexicon: records 0..2 -> preamble, H1, H2.
    func testRawLDLookup() throws {
        let dir = try tempDir()
        let parts = ["preamble", "00001\\\n 1 'ab -- father.", "00002\\\n 2 'ab -- aramaic father."]
        var dat = Data()
        var idx = Data()
        for p in parts {
            let bytes = [UInt8](p.utf8)
            var off = UInt32(dat.count).littleEndian
            var size = UInt16(bytes.count).littleEndian
            idx.append(Data(bytes: &off, count: 4))
            idx.append(Data(bytes: &size, count: 2))
            dat.append(contentsOf: bytes)
        }
        try idx.write(to: dir.appendingPathComponent("test.idx"))
        try dat.write(to: dir.appendingPathComponent("test.dat"))
        let lex = try StrongsLexicon.load(moduleDir: dir)
        XCTAssertEqual(lex.definition(for: "H1"), "1 'ab -- father.")
        XCTAssertEqual(lex.definition(for: "H00002"), "2 'ab -- aramaic father.")
        XCTAssertNil(lex.definition(for: "H3"))
        // H/G routing happens in StrongsService: a lexicon only knows its own numbers.
    }

    /// Tiny zLD lexicon (base64 fixture): records 0..2 -> preamble, G1, G2.
    func testZLDLookup() throws {
        let dir = try tempDir()
        let files = [
            ("g.idx", "AAAAAA8AAAAPAAAADwAAAB4AAAAPAAAA"),
            ("g.dat", "MDAwMDANCgAAAAAAAAAAMDAwMDENCgAAAAABAAAAMDAwMDINCgAAAAACAAAA"),
            ("g.zdx", "AAAAAGgAAAA="),
            ("g.zdt", "eJxjZmBgkAFiDiBWAWJrII6H0gVFqYm5STmpNql5JUWVbkWpqQp5tkqGSnY2+UUlGXaJOQUZiTb6YLaCTUpqml1aZlFxiUJOaklJapGNPkgEVasRTGtSagmqzuLU5Py8FBStAKuhLWg="),
        ]
        for (name, b64) in files {
            try Data(base64Encoded: b64)!.write(to: dir.appendingPathComponent(name))
        }
        let lex = try StrongsLexicon.load(moduleDir: dir)
        XCTAssertEqual(lex.definition(for: "G1"), "alpha first letter")
        XCTAssertEqual(lex.definition(for: "G2"), "beta second letter")
        XCTAssertNil(lex.definition(for: "G3"))
        // H/G routing happens in StrongsService: a lexicon only knows its own numbers.
    }

/// A zlib stream holding `data` in one stored block.
    private func storedZlib(_ data: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01, 0x01]
        let len = UInt16(data.count)
        out += [UInt8(len & 0xff), UInt8(len >> 8)]
        let nlen = ~len
        out += [UInt8(nlen & 0xff), UInt8(nlen >> 8)]
        out += data
        var a: UInt32 = 1, b: UInt32 = 0
        for byte in data { a = (a + UInt32(byte)) % 65521; b = (b + a) % 65521 }
        let adler = (b << 16) | a
        out += [UInt8(adler >> 24), UInt8((adler >> 16) & 0xff),
                UInt8((adler >> 8) & 0xff), UInt8(adler & 0xff)]
        return out
    }

    private func u32leBytes(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    // Regression (Dec 27, 2026): StrongsGreek is keyed by
    // header, not position — lettered inserts and missing
    // numbers shift the records, so positional lookup showed
    // G1259's entry for G1271. Fixture records: preamble,
    // 00001, 00002, 00002A (insert), 00004 (00003 absent).
    // Positional lookup returns the insert for G3 and entry 4
    // only by accident; keyed lookup returns entry 4 for G4
    // and nil for the absent G3.
    func testZLDKeyedByHeaderNotPosition() throws {
        let dir = try tempDir()
        let headers = ["00000", "00001", "00002", "00002A", "00004"]
        let texts = ["preamble", "alpha one", "beta two",
                     "beta insert", "delta four"]
        // One compressed block: [count][(offset,size)...][data]
        var block = u32leBytes(UInt32(texts.count))
        var dataStart = 4 + texts.count * 8
        var payload = [UInt8]()
        for text in texts {
            let bytes = [UInt8](text.utf8)
            block += u32leBytes(UInt32(dataStart + payload.count))
            block += u32leBytes(UInt32(bytes.count))
            payload += bytes
        }
        block += payload
        let stream = storedZlib(block)
        var idx = [UInt8]()
        var dat = [UInt8]()
        for (i, header) in headers.enumerated() {
            let record = [UInt8]((header + "\r\n").utf8)
                + u32leBytes(0) + u32leBytes(UInt32(i))
            idx += u32leBytes(UInt32(dat.count))
            idx += u32leBytes(UInt32(record.count))
            dat += record
        }
        try Data(idx).write(to: dir.appendingPathComponent("g.idx"))
        try Data(dat).write(to: dir.appendingPathComponent("g.dat"))
        try Data(u32leBytes(0) + u32leBytes(UInt32(stream.count)))
            .write(to: dir.appendingPathComponent("g.zdx"))
        try Data(stream).write(to: dir.appendingPathComponent("g.zdt"))
        let lex = try StrongsLexicon.load(moduleDir: dir)
        XCTAssertEqual(lex.definition(for: "G1"), "alpha one")
        XCTAssertEqual(lex.definition(for: "G2"), "beta two")
        XCTAssertNil(lex.definition(for: "G3"))
        XCTAssertEqual(lex.definition(for: "G4"), "delta four")
    }

    // The same keying for RawLD: a lettered insert and a gap
    // must not shift or invent entries.
    func testRawLDKeyedByHeaderNotPosition() throws {
        let dir = try tempDir()
        let parts = ["preamble",
                     "00001\\\n 1 one.",
                     "00002\\\n 2 two.",
                     "00002A\\\n 2a insert.",
                     "00004\\\n 4 four."]
        var dat = Data()
        var idx = Data()
        for part in parts {
            let bytes = [UInt8](part.utf8)
            var off = UInt32(dat.count).littleEndian
            var size = UInt16(bytes.count).littleEndian
            idx.append(Data(bytes: &off, count: 4))
            idx.append(Data(bytes: &size, count: 2))
            dat.append(contentsOf: bytes)
        }
        try idx.write(to: dir.appendingPathComponent("test.idx"))
        try dat.write(to: dir.appendingPathComponent("test.dat"))
        let lex = try StrongsLexicon.load(moduleDir: dir)
        XCTAssertEqual(lex.definition(for: "H2"), "2 two.")
        XCTAssertNil(lex.definition(for: "H3"))
        XCTAssertEqual(lex.definition(for: "H4"), "4 four.")
    }

    func testLexiconMissingIdx() throws {
        let dir = try tempDir()
        XCTAssertThrowsError(try StrongsLexicon.load(moduleDir: dir))
    }

    // MARK: - Crash regressions (Oct 19, 2026)

    /// plainText must survive empty / whitespace-only input instead of
    /// fatal-erroring in removeLast(). Triggered by the tokenizer's
    /// flushTextRun on verses starting with <w>.
    func testPlainTextEmptyAndBlank() {
        XCTAssertEqual(OsisPlain.plainText(from: ""), "")
        XCTAssertEqual(OsisPlain.plainText(from: "   "), "")
        XCTAssertEqual(OsisPlain.plainText(from: "  a  "), "a")
        XCTAssertEqual(OsisPlain.plainText(from: "<w>x</w>"), "x")
    }

    /// Verse starting with a <w> tag: no leading segment.
    func testTokensVerseStartingWithW() {
        let tokens = OsisTokens.tokensWithStrongs(
            from: "<w lemma=\"strong:H07225\">In</w> <w lemma=\"strong:H0430\">God</w>")
        XCTAssertEqual(tokens.map(\.text), ["In", " ", "God"])
        XCTAssertEqual(tokens[0].strongs, ["H7225"])
        XCTAssertEqual(tokens[2].strongs, ["H430"])
    }

    /// Leading whitespace and empty <w></w> pairs must not crash either.
    func testTokensBlankRuns() {
        let tokens = OsisTokens.tokensWithStrongs(
            from: " <w lemma=\"strong:H07225\"></w><w lemma=\"strong:H0430\">God</w>")
        XCTAssertEqual(tokens.map(\.text), ["God"])
        XCTAssertEqual(tokens[0].strongs, ["H430"])
    }

    /// Self-closing <w/> carries no word: skipped, and must not swallow
    /// the following <w>...</w> into its (empty) range.
    func testTokensSelfClosingW() {
        let raw = #"<w lemma="strong:G3588" src="18"/><w lemma="strong:G1161">de</w> <w lemma="strong:G2424">Jesus</w>"#
        let tokens = OsisTokens.tokensWithStrongs(from: raw)
        XCTAssertEqual(tokens.map(\.text), ["de", " ", "Jesus"])
        XCTAssertEqual(tokens[0].strongs, ["G1161"])
        XCTAssertEqual(tokens[2].strongs, ["G2424"])
    }

    /// Punctuation glued to words in the plain text stays glued, with the
    /// number staying on the word it belongs to.
    func testTokensPunctuationGlue() {
        let raw = #"<w lemma="strong:H06625">And Pathrusim</w>, (<w lemma="strong:H03695">and Casluhim</w>)"#
        let tokens = OsisTokens.tokensWithStrongs(from: raw)
        let texts = tokens.map { $0.text }
        XCTAssertEqual(texts, ["And Pathrusim", ", (", "and Casluhim", ")"])
        XCTAssertEqual(tokens[0].strongs, ["H6625"])
        XCTAssertEqual(tokens[2].strongs, ["H3695"])
        XCTAssertEqual(texts.joined(), OsisPlain.plainText(from: raw))
    }

    /// Chinese (no spaces): numbers distribute to each <w> word instead of
    /// piling onto one space-separated "word". Real ChiUns Gen 1:1 markup.
    func testTokensChineseDistributes() {
        let raw = #"<w lemma="strong:H09002 strong:H07225">起初</w>，　<w lemma="strong:H0430">神</w><w lemma="strong:H01254 strong:H8804 strong:H0853">创造</w><w lemma="strong:H08064 strong:H0853">天</w><w lemma="strong:H0776">地</w>。"#
        let tokens = OsisTokens.tokensWithStrongs(from: raw)
        let texts = tokens.map { $0.text }
        XCTAssertEqual(texts.joined(), OsisPlain.plainText(from: raw))
        XCTAssertEqual(texts, ["起初", "， ", "神", "创造", "天", "地", "。"])
        XCTAssertEqual(tokens[0].strongs, ["H9002", "H7225"])
        XCTAssertEqual(tokens[2].strongs, ["H430"])
        XCTAssertEqual(tokens[3].strongs, ["H1254", "H853"])  // H8804 is morphology: filtered
        XCTAssertEqual(tokens[4].strongs, ["H8064", "H853"])
        XCTAssertEqual(tokens[5].strongs, ["H776"])
    }

    /// ChiUns-specific extensions (Hebrew inseparable prepositions) resolve
    /// to built-in definitions; anything else falls through to nil.
    func testChiUnsExtensionDefinitions() {
        XCTAssertNotNil(StrongsLexicon.chiUnsExtensionDefinition(for: "H9001"))
        XCTAssertNotNil(StrongsLexicon.chiUnsExtensionDefinition(for: "H9002"))
        XCTAssertNotNil(StrongsLexicon.chiUnsExtensionDefinition(for: "H9003"))
        XCTAssertTrue(StrongsLexicon.chiUnsExtensionDefinition(for: "H9001")!.contains("לְ"))
        XCTAssertTrue(StrongsLexicon.chiUnsExtensionDefinition(for: "H9002")!.contains("בְּ"))
        XCTAssertTrue(StrongsLexicon.chiUnsExtensionDefinition(for: "H9003")!.contains("כְּ"))
        XCTAssertNil(StrongsLexicon.chiUnsExtensionDefinition(for: "H7225"))
        XCTAssertNil(StrongsLexicon.chiUnsExtensionDefinition(for: "G26"))
    }
}
