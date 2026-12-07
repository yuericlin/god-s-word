// ScriptureReferencesTests.swift
// Tests for the commentary scripture-reference scanner
// (REQ-AP-19). Fixtures are real TSK (Treasury of Scripture
// Knowledge) entry fragments, decoded from the CrossWire module:
// Genesis 1:2, 1:3, and 1:4 entries, the Genesis 1 chapter
// outline entry, and the Genesis 10 and 12 entries below.

import XCTest
@testable import SwordReader

final class ScriptureReferencesTests: XCTestCase {

    private func references(in segments: [ScriptureReferences.Segment])
        -> [(display: String, target: ScriptureReferenceTarget)]
    {
        segments.compactMap { segment in
            if case .reference(let display, let target) = segment {
                return (display, target)
            }
            return nil
        }
    }

    private func target(_ testament: Int, _ book: Int, _ chapter: Int,
                        _ verses: [Int]) -> ScriptureReferenceTarget
    {
        ScriptureReferenceTarget(testament: testament, book: book,
                                 chapter: chapter, verses: verses)
    }

    // TSK on Genesis 1:2: a plain list of book chapter:verse items.
    func testBookChapterVerseList() {
        let segments = ScriptureReferences.segments(
            plain: "Job 26:7; Isa 45:18; Jer 4:23; Na 2:10",
            raw: "<scripRef>Job 26:7; Isa 45:18; Jer 4:23; Na 2:10</scripRef>",
            testament: 1, book: 1, chapter: 1)
        let refs = references(in: segments)
        XCTAssertEqual(refs.map(\.display),
                       ["Job 26:7", "Isa 45:18", "Jer 4:23", "Na 2:10"])
        XCTAssertEqual(refs.map(\.target), [
            target(1, 18, 26, [7]),
            target(1, 23, 45, [18]),
            target(1, 24, 4, [23]),
            target(1, 34, 2, [10]),
        ])
        // The rendered text is unchanged: segments rejoin to plain.
        let rejoined = segments.map { segment -> String in
            switch segment {
            case .text(let s): return s
            case .reference(let display, _): return display
            }
        }.joined()
        XCTAssertEqual(rejoined, "Job 26:7; Isa 45:18; Jer 4:23; Na 2:10")
    }

    // TSK on Genesis 1:3: verse lists ("33:6,9"), a chapter
    // continuation ("148:5" stays in Psalms), and NT books.
    func testVerseListsAndContinuations() {
        let segments = ScriptureReferences.segments(
            plain: "Ps 33:6,9; 148:5; Mt 8:3; Joh 11:43",
            raw: "<scripRef>Ps 33:6,9; 148:5; Mt 8:3; Joh 11:43</scripRef>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 19, 33, [6, 9]),
            target(1, 19, 148, [5]),
            target(2, 1, 8, [3]),
            target(2, 4, 11, [43]),
        ])
    }

    // TSK on Genesis 1:4: a bare verse list takes the entry's own
    // book and chapter; later items move book, then continue in it.
    func testBareVerseListUsesEntryContext() {
        let segments = ScriptureReferences.segments(
            plain: "10,12,18,25,31; Ec 2:13; 11:7",
            raw: "<scripRef>10,12,18,25,31; Ec 2:13; 11:7</scripRef>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 1, 1, [10, 12, 18, 25, 31]),
            target(1, 21, 2, [13]),
            target(1, 21, 11, [7]),
        ])
    }

    // TSK's chapter outline entries carry the reference in the
    // passage attribute; the visible text is just the verse number.
    func testPassageAttribute() {
        let segments = ScriptureReferences.segments(
            plain: "3 the light;",
            raw: "<scripRef passage=\"Ge 1:3\">3</scripRef> the light;",
            testament: 1, book: 1, chapter: 1)
        let refs = references(in: segments)
        XCTAssertEqual(refs.count, 1)
        XCTAssertEqual(refs.first?.display, "3")
        XCTAssertEqual(refs.first?.target, target(1, 1, 1, [3]))
    }

    // TSK on Genesis 10: chapter continuations in the entry's book,
    // and a range crossing chapters ("14:1-21:45" in Joshua covers
    // Joshua 14 to its end — the target is the starting chapter).
    func testCrossChapterRangeTargetsStartChapter() {
        let segments = ScriptureReferences.segments(
            plain: "13:12-17; 15:18-21; Nu 34:2-15; De 32:8; Jos 12:7,8; 14:1-21:45",
            raw: "<scripRef>13:12-17; 15:18-21; Nu 34:2-15; De 32:8; Jos 12:7,8; 14:1-21:45</scripRef>",
            testament: 1, book: 1, chapter: 10)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 1, 13, [12, 13, 14, 15, 16, 17]),
            target(1, 1, 15, [18, 19, 20, 21]),
            target(1, 4, 34, [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]),
            target(1, 5, 32, [8]),
            target(1, 6, 12, [7, 8]),
            target(1, 6, 14, Array(1 ... 15)),
        ])
    }

    // TSK on Genesis 1:28 ("be fruitful and multiply"): a run of
    // continuations — a bare verse of the entry's own chapter,
    // then chapter:verse items — all in the entry's book.
    func testContinuationRun() {
        let segments = ScriptureReferences.segments(
            plain: "22; 8:17; 9:1,7; 17:16,20; 22:17,18",
            raw: "<scripRef>22; 8:17; 9:1,7; 17:16,20; 22:17,18</scripRef>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 1, 1, [22]),
            target(1, 1, 8, [17]),
            target(1, 1, 9, [1, 7]),
            target(1, 1, 17, [16, 20]),
            target(1, 1, 22, [17, 18]),
        ])
    }

    // Lowercase short forms and ranges (the user's "ge 3:1-2").
    func testLowercaseRange() {
        let segments = ScriptureReferences.segments(
            plain: "ge 3:1-2",
            raw: "<scripRef>ge 3:1-2</scripRef>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(references(in: segments).map(\.target),
                       [target(1, 1, 3, [1, 2])])
    }

    // Margin markers and malformed data are not references.
    func testNonReferencesStayText() {
        let marg = ScriptureReferences.segments(
            plain: "*marg:",
            raw: "<scripRef>*marg:</scripRef>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(marg, [.text("*marg:")])

        let malformed = ScriptureReferences.segments(
            plain: "28:17:19",
            raw: "<scripRef>28:17:19</scripRef>",
            testament: 1, book: 19, chapter: 33)
        XCTAssertTrue(references(in: malformed).isEmpty)

        let noMarkup = ScriptureReferences.segments(
            plain: "A plain entry.",
            raw: "A plain entry.",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(noMarkup, [.text("A plain entry.")])
    }

    // Text around a scripRef is preserved verbatim and in order.
    func testSurroundingTextPreserved() {
        let segments = ScriptureReferences.segments(
            plain: "without. Job 26:7 Spirit.",
            raw: "without.<br /><scripRef>Job 26:7</scripRef><br />Spirit.",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(segments, [
            .text("without. "),
            .reference(display: "Job 26:7", target: target(1, 18, 26, [7])),
            .text(" Spirit."),
        ])
    }

    // MARK: - OSIS <reference> elements (MHCC, Clarke)

    // MHCC's Genesis entries carry OSIS reference elements; the
    // second display is a bare chapter:verse whose osisRef
    // carries the full target.
    func testOsisReferenceElements() {
        let segments = ScriptureReferences.segments(
            plain: "Ge 12:3; 22:18",
            raw: "<reference osisRef=\"Gen.12.3\">Ge 12:3</reference>; "
                + "<reference osisRef=\"Gen.22.18\">22:18</reference>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 1, 12, [3]),
            target(1, 1, 22, [18]),
        ])
    }

    // Clarke's Song introduction: a verse range in one element,
    // the book named "Sol" in the osisRef.
    func testOsisRangeElement() {
        let segments = ScriptureReferences.segments(
            plain: "admit him, Sol 5:1-3. She hesitates",
            raw: "admit him, <reference osisRef=\"Sol.5.1-Sol.5.3\">Sol 5:1-3</reference>. She hesitates",
            testament: 1, book: 22, chapter: 5)
        XCTAssertEqual(references(in: segments).map(\.target),
                       [target(1, 22, 5, [1, 2, 3])])
    }

    // Clarke's Matthew 6 chapter outline: the module writes
    // the short OSIS book ids ("Mat", not "Matt") in both the
    // osisRef attribute and the display text. Before the short
    // forms joined the token tables, none of these elements
    // resolved — 10,040 of Clarke's 32,783 reference elements
    // were dead this way (measured on the module itself).
    func testOsisShortBookIDs() {
        let segments = ScriptureReferences.segments(
            plain: "Of alms-giving, Mat 6:1-5. Of prayer, Mat 6:6-8.",
            raw: "Of alms-giving, <reference osisRef=\"Mat.6.1-Mat.6.5\">Mat 6:1-5</reference>. "
                + "Of prayer, <reference osisRef=\"Mat.6.6-Mat.6.8\">Mat 6:6-8</reference>.",
            testament: 2, book: 1, chapter: 6)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(2, 1, 6, [1, 2, 3, 4, 5]),
            target(2, 1, 6, [6, 7, 8]),
        ])
    }

    // More of Clarke's short ids, across both testaments.
    func testOsisShortBookIDsAcrossBooks() {
        let segments = ScriptureReferences.segments(
            plain: "Exo 12:1; Act 2:38; Luk 2:7; Jde 1:3",
            raw: "<reference osisRef=\"Exo.12.1\">Exo 12:1</reference>; "
                + "<reference osisRef=\"Act.2.38\">Act 2:38</reference>; "
                + "<reference osisRef=\"Luk.2.7\">Luk 2:7</reference>; "
                + "<reference osisRef=\"Jde.1.3\">Jde 1:3</reference>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 2, 12, [1]),
            target(2, 5, 2, [38]),
            target(2, 3, 2, [7]),
            target(2, 26, 1, [3]),
        ])
    }

    // The short forms also resolve written as prose, with no
    // markup (commentary running text cites this way too).
    func testProseShortBookForms() {
        let segments = ScriptureReferences.segments(
            plain: "Of alms-giving, Mat 6:1-5, and see Luk 2:7.",
            raw: "Of alms-giving, Mat 6:1-5, and see Luk 2:7.",
            testament: 2, book: 1, chapter: 6)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(2, 1, 6, [1, 2, 3, 4, 5]),
            target(2, 3, 2, [7]),
        ])
    }

    // The added tokens are ordinary words too: with no
    // chapter:verse body after them they stay plain text.
    func testShortFormsWithoutNumbersStayText() {
        let segments = ScriptureReferences.detectReferences(
            in: "an act of kindness, a mat on the floor, a jam jar")
        XCTAssertTrue(references(in: segments).isEmpty)
    }

    // An osisRef naming a book outside the versification
    // (apocrypha) does not parse, and neither does its display.
    func testOsisApocryphaStaysText() {
        let segments = ScriptureReferences.segments(
            plain: "1 Maccabees 3:1",
            raw: "<reference osisRef=\"1Macc.3.1\">1 Maccabees 3:1</reference>",
            testament: 1, book: 1, chapter: 1)
        XCTAssertTrue(references(in: segments).isEmpty)
    }

    // MARK: - Prose detection

    // MHCC's Song 5 chapter entry: the outline references are
    // plain prose in parentheses, no markup at all.
    func testProseOutlineReferences() {
        let plain = "(Song 5:1) The disappointments of the church from "
            + "her own folly. (Song 5:2-8) The excellences of Christ. "
            + "(Song 5:9-16)"
        let segments = ScriptureReferences.segments(
            plain: plain, raw: plain, testament: 1, book: 22, chapter: 5)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 22, 5, [1]),
            target(1, 22, 5, [2, 3, 4, 5, 6, 7, 8]),
            target(1, 22, 5, [9, 10, 11, 12, 13, 14, 15, 16]),
        ])
        let rejoined = segments.map { segment -> String in
            switch segment {
            case .text(let s): return s
            case .reference(let display, _): return display
            }
        }.joined()
        XCTAssertEqual(rejoined, plain)
    }

    // Full names, numbered names and the Song's long name.
    func testProseFullAndNumberedNames() {
        let segments = ScriptureReferences.detectReferences(
            in: "read Genesis 1:1 and 1 Samuel 5:1-3, then Song of Solomon 2:7")
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 1, 1, [1]),
            target(1, 9, 5, [1, 2, 3]),
            target(1, 22, 2, [7]),
        ])
    }

    // Lists and continuations thread the book across items.
    func testProseListsAndContinuations() {
        let segments = ScriptureReferences.detectReferences(
            in: "Ps 33:6,9; 148:5; Mt 8:3")
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 19, 33, [6, 9]),
            target(1, 19, 148, [5]),
            target(2, 1, 8, [3]),
        ])
    }

    // A book and a bare chapter number target the chapter.
    func testProseChapterOnly() {
        let segments = ScriptureReferences.detectReferences(in: "Ps 33")
        XCTAssertEqual(references(in: segments).map(\.target),
                       [target(1, 19, 33, [])])
    }

    // Contextual forms resolve against the entry's passage:
    // "Chapter 5" is the entry's book, chapter 5; "Verse 1" and
    // "ver. 16" are verses of its chapter; a parenthesised
    // chapter:verse continues it.
    func testContextualForms() {
        let segments = ScriptureReferences.segments(
            plain: "Chapter 5 Christ's answer. Verse 1 See how ready "
                + "he is (5:9-16), and ver. 16 applies.",
            raw: "Chapter 5 Christ's answer. Verse 1 See how ready "
                + "he is (5:9-16), and ver. 16 applies.",
            testament: 1, book: 22, chapter: 5)
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 22, 5, []),
            target(1, 22, 5, [1]),
            target(1, 22, 5, [9, 10, 11, 12, 13, 14, 15, 16]),
            target(1, 22, 5, [16]),
        ])
    }

    // Classical and apocryphal citations in the same shape are
    // not Bible references, and out-of-range references do not
    // parse.
    func testNonBibleAndInvalidStayText() {
        for text in ["Aen. 4:1; Iliad 2:5; 1 Maccabees 3:1",
                     "Song 99:1", "Song 5:99", "Gen 1:999"] {
            let segments = ScriptureReferences.detectReferences(in: text)
            XCTAssertTrue(references(in: segments).isEmpty, text)
        }
    }

    // The dictionary-entry detector: an explicit citation links,
    // a bare chapter:verse and a Strong's number do not.
    func testDetectReferencesForDefinitions() {
        let segments = ScriptureReferences.detectReferences(
            in: "from 2986; (2 Sam. 23:20); 25:25 and see Gen 1:1")
        XCTAssertEqual(references(in: segments).map(\.target), [
            target(1, 10, 23, [20]),
            target(1, 1, 1, [1]),
        ])
    }

    // Reference URLs round-trip, including a chapter-only
    // target's empty verse list.
    func testReferenceURLRoundTrip() {
        for target in [target(1, 22, 5, [1, 2, 3]), target(1, 19, 33, [])] {
            let url = ScriptureReferences.url(for: target)
            XCTAssertNotNil(url)
            XCTAssertEqual(url.flatMap { ScriptureReferences.target(from: $0) },
                           target)
        }
    }
}
