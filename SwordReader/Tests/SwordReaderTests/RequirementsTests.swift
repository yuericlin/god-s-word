// RequirementsTests.swift
// Tests verifying the user requirements in docs/requirements.md.
// Each test is tagged with its REQ- ID.

import XCTest
@testable import SwordReader

// MARK: - REQ-CP: Copy format

final class CopyFormatRequirementsTests: XCTestCase {
    let texts = [
        1: "In the beginning God created the heaven and the earth.",
        2: "And the earth was without form, and void.",
        3: "And God said, Let there be light.",
        5: "And God called the light Day.",
    ]

    // REQ-CP-1, CP-2, CP-3: single verse, quoted, no number in text.
    func testSingleVerseCopyFormat() {
        let out = VerseFormatting.copyString(
            selectedVerses: [1], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV")
        XCTAssertEqual(out,
            "\"In the beginning God created the heaven and the earth.\" Genesis 1:1 KJV")
    }

    // REQ-CP-1, CP-2, CP-4: multiple verses, numbers in text.
    func testMultipleVerseCopyFormat() {
        let out = VerseFormatting.copyString(
            selectedVerses: [1, 2], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV")
        XCTAssertEqual(out,
            "\"1 In the beginning God created the heaven and the earth. " +
            "2 And the earth was without form, and void.\" Genesis 1:1-2 KJV")
    }

    // REQ-CP-5: ranges compressed.
    func testVerseListStringCompression() {
        XCTAssertEqual(VerseFormatting.verseListString([1, 2, 3, 5]), "1-3, 5")
        XCTAssertEqual(VerseFormatting.verseListString([1]), "1")
        XCTAssertEqual(VerseFormatting.verseListString([1, 3, 5]), "1, 3, 5")
        XCTAssertEqual(VerseFormatting.verseListString([]), "")
    }

    func testCopyWithRangeCompression() {
        let out = VerseFormatting.copyString(
            selectedVerses: [1, 2, 3, 5], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV")
        XCTAssertTrue(out!.contains("Genesis 1:1-3, 5 KJV"))
        XCTAssertTrue(out!.hasPrefix("\"1 "))
    }

    // REQ-CP-6: an ellipsis marks each gap between non-consecutive
    // copied verses; consecutive verses join with a plain space.
    func testCopyMarksGapsWithEllipsis() {
        let mixed = VerseFormatting.copyString(
            selectedVerses: [1, 2, 5], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV")
        XCTAssertEqual(mixed,
            "\"1 In the beginning God created the heaven and the earth. " +
            "2 And the earth was without form, and void. " +
            "... 5 And God called the light Day.\" Genesis 1:1-2, 5 KJV")
        let gapped = VerseFormatting.copyString(
            selectedVerses: [1, 3, 5], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV")
        XCTAssertEqual(gapped,
            "\"1 In the beginning God created the heaven and the earth. " +
            "... 3 And God said, Let there be light. " +
            "... 5 And God called the light Day.\" Genesis 1:1, 3, 5 KJV")
    }

    func testCopyEmptySelectionReturnsNil() {
        XCTAssertNil(VerseFormatting.copyString(
            selectedVerses: [], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV"))
    }

    func testCopySortsUnorderedSelection() {
        let out = VerseFormatting.copyString(
            selectedVerses: [3, 1], verseTexts: texts,
            bookTitle: "Genesis", chapter: 1, version: "KJV")
        XCTAssertTrue(out!.contains("1:1, 3"))
        XCTAssertTrue(out!.hasPrefix("\"1 In the beginning"))
    }
}

// MARK: - REQ-NT: Notes

final class NoteRequirementsTests: XCTestCase {
    // REQ-NT-11: key format (version-less since REQ-NT-19).
    func testNoteKeyFormat() {
        let key = NoteKey.make(testament: 1, book: 1,
                               chapter: 1, verse: 1)
        XCTAssertEqual(key, "1:1:1:1")
    }

    func testNoteKeyParseRoundTrip() {
        let key = "1:1:1:2"
        let parsed = NoteKey.parse(key)
        XCTAssertEqual(parsed?.testament, 1)
        XCTAssertEqual(parsed?.book, 1)
        XCTAssertEqual(parsed?.chapter, 1)
        XCTAssertEqual(parsed?.verse, 2)
    }

    func testNoteKeyParseInvalid() {
        XCTAssertNil(NoteKey.parse(""))
        XCTAssertNil(NoteKey.parse("1:1:1"))
        XCTAssertNil(NoteKey.parse("1:1:1:x"))
        XCTAssertNil(NoteKey.parse("1:1:1:1:extra"))
        // Legacy per-version keys no longer parse as note keys.
        XCTAssertNil(NoteKey.parse("KJV:1:1:1:1"))
    }

    // REQ-NT-5: one flag per covering note, in scope order; the
    // chapter note flags only its verse 1, the book note only
    // chapter 1 verse 1.
    /// REQ-NT-22: a multi-verse note's key carries its scope; a
    /// plain key reads as its anchor verse alone.
    func testNoteKeyCarriesScope() {
        let plain = NoteKey.make(testament: 1, book: 24, chapter: 25, verse: 24)
        XCTAssertEqual(plain, "1:24:25:24")
        XCTAssertEqual(NoteKey.parse(plain)?.scope, [24])
        let scoped = NoteKey.make(testament: 1, book: 24, chapter: 25,
                                  verse: 24, scope: [24, 29])
        XCTAssertEqual(scoped, "1:24:25:24@24,29")
        let parsed = NoteKey.parse(scoped)
        XCTAssertEqual(parsed?.verse, 24)
        XCTAssertEqual(parsed?.scope, [24, 29])
        // A one-verse scope never gets a suffix.
        XCTAssertEqual(NoteKey.make(testament: 1, book: 24, chapter: 25,
                                    verse: 24, scope: [24]), plain)
    }

    func testNoteFlagsPerCoveringNote() {
        let single = NoteKey.make(testament: 1, book: 24, chapter: 25, verse: 24)
        let scoped = NoteKey.make(testament: 1, book: 24, chapter: 25,
                                  verse: 24, scope: [24, 29])
        // A plain verse note.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: false, isChapterStart: false,
                                           hasBookNote: false, hasChapterNote: false,
                                           verseNoteKeys: [single]), [.verse(key: single)])
        // Verse 1 of a chapter: chapter + verse notes.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: false, isChapterStart: true,
                                           hasBookNote: false, hasChapterNote: true,
                                           verseNoteKeys: [single]),
                       [.chapter, .verse(key: single)])
        // Chapter 1 verse 1 with all three notes.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: true, isChapterStart: true,
                                           hasBookNote: true, hasChapterNote: true,
                                           verseNoteKeys: [single]),
                       [.book, .chapter, .verse(key: single)])
        // A chapter note does not flag the chapter's other verses.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: false, isChapterStart: false,
                                           hasBookNote: false, hasChapterNote: true,
                                           verseNoteKeys: []), [])
        // A book note does not flag verse 1 of later chapters.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: false, isChapterStart: true,
                                           hasBookNote: true, hasChapterNote: false,
                                           verseNoteKeys: []), [])
        // No notes, no flags.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: true, isChapterStart: true,
                                           hasBookNote: false, hasChapterNote: false,
                                           verseNoteKeys: []), [])
        // Two verse notes at one anchor (REQ-NT-22): narrowest
        // scope first.
        XCTAssertEqual(NoteFlagLogic.flags(isBookStart: false, isChapterStart: false,
                                           hasBookNote: false, hasChapterNote: false,
                                           verseNoteKeys: [scoped, single]),
                       [.verse(key: single), .verse(key: scoped)])
    }

    // REQ-NT-19: legacy per-version keys split into module id + the
    // version-less key; current keys and malformed keys do not split.
    func testNoteKeyMigrationSplitLegacy() {
        let verse = NoteKeyMigration.splitLegacy("NASB:1:40:3:5",
                                                 newPartCount: 4)
        XCTAssertEqual(verse?.moduleID, "NASB")
        XCTAssertEqual(verse?.key, "1:40:3:5")
        let book = NoteKeyMigration.splitLegacy("ChiUns:2:1",
                                                newPartCount: 2)
        XCTAssertEqual(book?.moduleID, "ChiUns")
        XCTAssertEqual(book?.key, "2:1")
        XCTAssertNil(NoteKeyMigration.splitLegacy("1:40:3:5",
                                                  newPartCount: 4))
        XCTAssertNil(NoteKeyMigration.splitLegacy("NASB:1:40:3",
                                                  newPartCount: 4))
        XCTAssertNil(NoteKeyMigration.splitLegacy("NASB:1:40:x:5",
                                                  newPartCount: 4))
        XCTAssertNil(NoteKeyMigration.splitLegacy(":1:40:3:5",
                                                  newPartCount: 4))
    }

    // REQ-NT-1, NT-2: anchor at first selected verse.
    func testAnchorAtFirstSelectedVerse() {
        XCTAssertEqual(NoteAnchoring.anchorVerse(selectedVerses: [3, 1, 2]), 1)
        XCTAssertEqual(NoteAnchoring.anchorVerse(selectedVerses: [5]), 5)
    }

    // REQ-NT-1, NT-3: no selection -> chapter note at verse 1.
    func testAnchorDefaultsToVerseOne() {
        XCTAssertEqual(NoteAnchoring.anchorVerse(selectedVerses: []), 1)
    }
}

// MARK: - REQ-BP: Bookmarks panel notes sorting

final class BookmarksPanelRequirementsTests: XCTestCase {
    // REQ-BP-3: notes sorted by (testament, book, chapter, verse).
    func testNoteSortOrder() {
        let keys = [
            "1:2:1:1",   // Exodus
            "1:1:2:1",   // Genesis ch 2
            "1:1:1:3",   // Genesis ch 1 v 3
            "1:1:1:1",   // Genesis ch 1 v 1
        ]
        let sorted = keys.compactMap { NoteKey.parse($0) }.sorted {
            ($0.testament, $0.book, $0.chapter, $0.verse) <
            ($1.testament, $1.book, $1.chapter, $1.verse)
        }
        let result = sorted.map {
            NoteKey.make(testament: $0.testament,
                         book: $0.book, chapter: $0.chapter, verse: $0.verse)
        }
        XCTAssertEqual(result, [
            "1:1:1:1",
            "1:1:1:3",
            "1:1:2:1",
            "1:2:1:1",
        ])
    }
}

// MARK: - REQ-VP: Verse picker selection rules

final class VersePickerRequirementsTests: XCTestCase {
    /// Models REQ-VP-4/5: selection clears on testament/book/chapter change,
    /// kept on version change.
    struct SelectionModel {
        var selected: Set<Int> = []
        mutating func navigate(testamentChanged: Bool, bookChanged: Bool,
                               chapterChanged: Bool, versionChanged: Bool) {
            if testamentChanged || bookChanged || chapterChanged {
                selected = []
            }
            // versionChanged alone: keep selection (REQ-VP-5)
        }
    }

    func testClearsOnChapterChange() {
        var m = SelectionModel(selected: [1, 2])
        m.navigate(testamentChanged: false, bookChanged: false,
                   chapterChanged: true, versionChanged: false)
        XCTAssertTrue(m.selected.isEmpty)
    }

    func testClearsOnBookChange() {
        var m = SelectionModel(selected: [1])
        m.navigate(testamentChanged: false, bookChanged: true,
                   chapterChanged: false, versionChanged: false)
        XCTAssertTrue(m.selected.isEmpty)
    }

    func testKeepsOnVersionChange() {
        var m = SelectionModel(selected: [1, 2])
        m.navigate(testamentChanged: false, bookChanged: false,
                   chapterChanged: false, versionChanged: true)
        XCTAssertEqual(m.selected, [1, 2])
    }
}

// MARK: - REQ-BM: Bookmark palette

final class BookmarkRequirementsTests: XCTestCase {
    // REQ-BM-1: fresh installs start with zero bookmarks (palette empty state).
    // (Enforced by PersonalData default; palette logic tested below.)

    // REQ-BM-2: colors assigned in order, cycling after five.
    func testPaletteOrder() {
        XCTAssertEqual(BookmarkPalette.color(forCount: 0).red, 0.53, accuracy: 0.001)
        XCTAssertEqual(BookmarkPalette.color(forCount: 1).red, 1.00, accuracy: 0.001)
        XCTAssertEqual(BookmarkPalette.color(forCount: 2).red, 0.79, accuracy: 0.001)
        XCTAssertEqual(BookmarkPalette.color(forCount: 3).red, 0.83, accuracy: 0.001)
        XCTAssertEqual(BookmarkPalette.color(forCount: 4).red, 0.56, accuracy: 0.001)
    }

    func testPaletteCyclesAfterFive() {
        let c5 = BookmarkPalette.color(forCount: 5)
        let c0 = BookmarkPalette.color(forCount: 0)
        XCTAssertEqual(c5.red, c0.red)
        XCTAssertEqual(c5.green, c0.green)
        XCTAssertEqual(c5.blue, c0.blue)
    }

    func testPaletteExactValues() {
        // Light sky blue, gold, purple, silver, green (REQ-BM-2).
        let expected: [(Double, Double, Double)] = [
            (0.53, 0.81, 0.98), (1.00, 0.84, 0.40), (0.79, 0.66, 0.91),
            (0.83, 0.83, 0.83), (0.56, 0.93, 0.56),
        ]
        XCTAssertEqual(BookmarkPalette.colors.count, 5)
        for (i, e) in expected.enumerated() {
            let c = BookmarkPalette.colors[i]
            XCTAssertEqual(c.red, e.0, accuracy: 0.001, "bookmark \(i) red")
            XCTAssertEqual(c.green, e.1, accuracy: 0.001, "bookmark \(i) green")
            XCTAssertEqual(c.blue, e.2, accuracy: 0.001, "bookmark \(i) blue")
        }
    }
}

// MARK: - REQ-HI: Reading history log

final class HistoryRequirementsTests: XCTestCase {
    // REQ-HI-3: revisiting dedupes to the front.
    func testDedupeToFront() {
        let log = HistoryLogLogic.insert("Gen1", into: ["Ex1", "Gen1", "Lev1"])
        XCTAssertEqual(log, ["Gen1", "Ex1", "Lev1"])
    }

    // REQ-HI-2: cap at 100 entries.
    func testCapAt100() {
        var log: [Int] = []
        for i in 1...105 { log = HistoryLogLogic.insert(i, into: log) }
        XCTAssertEqual(log.count, 100)
        XCTAssertEqual(log.first, 105)
        XCTAssertEqual(log.last, 6) // 105 - 99
    }

    func testNewEntryAtFront() {
        let log = HistoryLogLogic.insert("New", into: ["A", "B"])
        XCTAssertEqual(log.first, "New")
        XCTAssertEqual(log.count, 3)
    }

    // REQ-HI-9: the list pages through the log in chunks of
    // `displayLimit` — the default limit shows the first chunk, each
    // Load More limit one chunk more, and hasMore holds until the
    // whole log is shown.
    func testVisiblePagesInChunks() {
        let log = (1...45).map { i in
            ReadingHistoryEntry(bookName: "Book \(i)", testament: 1, book: i,
                                chapter: 1, moduleIDs: ["KJV"],
                                timestamps: [Date(timeIntervalSince1970: Double(i))])
        }
        let first = ReadingHistoryLog.visible(log)
        XCTAssertEqual(first.entries.count, 20)
        XCTAssertTrue(first.hasMore)
        XCTAssertEqual(first.entries.map(\.book), log.prefix(20).map(\.book))
        let second = ReadingHistoryLog.visible(log, limit: 40)
        XCTAssertEqual(second.entries.count, 40)
        XCTAssertTrue(second.hasMore)
        let all = ReadingHistoryLog.visible(log, limit: 60)
        XCTAssertEqual(all.entries.count, 45)
        XCTAssertFalse(all.hasMore)
    }

    // REQ-HI-3: the log is ordered by each entry's first read
    // time (its earliest visit), most recent first — the time
    // its row shows (REQ-HI-8). Revisiting a chapter combines
    // into its entry without moving it.
    func testRecordingKeepsFirstReadOrder() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        var log: [ReadingHistoryEntry] = []
        log = ReadingHistoryLog.recording(
            moduleID: "ChiUns", bookName: "Luke", testament: 2,
            book: 3, chapter: 13, at: t0, into: log)
        log = ReadingHistoryLog.recording(
            moduleID: "ChiUns", bookName: "Acts", testament: 2,
            book: 5, chapter: 21, at: t0.addingTimeInterval(600),
            into: log)
        log = ReadingHistoryLog.recording(
            moduleID: "ChiUns", bookName: "Matthew", testament: 2,
            book: 1, chapter: 7, at: t0.addingTimeInterval(3600),
            into: log)
        XCTAssertEqual(log.map(\.chapter), [7, 21, 13])
        // Re-reading Luke 13 two hours later joins its entry
        // (within the merge window) but does not move it.
        log = ReadingHistoryLog.recording(
            moduleID: "ChiUns", bookName: "Luke", testament: 2,
            book: 3, chapter: 13, at: t0.addingTimeInterval(7200),
            into: log)
        XCTAssertEqual(log.map(\.chapter), [7, 21, 13])
        XCTAssertEqual(log.last?.timestamps.count, 2)
        XCTAssertEqual(log.last?.earliest, t0)
    }

    // REQ-HI-3: combined() orders by first read time too, not
    // by last visit: an entry re-read long after a newer entry
    // started still sorts behind it.
    func testCombinedOrdersByFirstRead() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let older = ReadingHistoryEntry(
            bookName: "Luke", testament: 2, book: 3, chapter: 13,
            moduleIDs: ["ChiUns"],
            timestamps: [t0, t0.addingTimeInterval(26 * 3600)])
        let newer = ReadingHistoryEntry(
            bookName: "Matthew", testament: 2, book: 1, chapter: 7,
            moduleIDs: ["ChiUns"],
            timestamps: [t0.addingTimeInterval(3600)])
        let out = ReadingHistoryLog.combined([older, newer])
        XCTAssertEqual(out.map(\.chapter), [7, 13])
    }
}


// MARK: - REQ-CM: Compare versions

final class CompareRequirementsTests: XCTestCase {
    let available = ["KJV", "ChiUns", "ASV", "WEB"]

    // REQ-CM-3: nil or empty setting -> only the current version.
    func testNilOrEmptySettingShowsOnlyCurrent() {
        XCTAssertEqual(CompareVersions.ids(current: "KJV", configured: nil,
                                           available: available), ["KJV"])
        XCTAssertEqual(CompareVersions.ids(current: "KJV", configured: [],
                                           available: available), ["KJV"])
    }

    // REQ-CM-4: configured versions union the current one, current first.
    func testConfiguredUnionCurrent() {
        XCTAssertEqual(CompareVersions.ids(current: "KJV",
                                           configured: ["ChiUns", "ASV"],
                                           available: available),
                       ["KJV", "ChiUns", "ASV"])
    }

    // REQ-CM-4: after the current version, the order follows the library
    // (available) order, not the order the versions were chosen in.
    func testOrderFollowsAvailableNotSetting() {
        XCTAssertEqual(CompareVersions.ids(current: "KJV",
                                           configured: ["ASV", "ChiUns"],
                                           available: available),
                       ["KJV", "ChiUns", "ASV"])
    }

    // REQ-CM-4: the current version is never duplicated, wherever it sits
    // in the setting, and a current version outside the setting is added.
    func testCurrentNotDuplicated() {
        XCTAssertEqual(CompareVersions.ids(current: "ASV",
                                           configured: ["KJV", "ASV", "ChiUns"],
                                           available: available),
                       ["ASV", "KJV", "ChiUns"])
        XCTAssertEqual(CompareVersions.ids(current: "KJV",
                                           configured: ["KJV"],
                                           available: available), ["KJV"])
    }

    // REQ-CM-5: versions that are no longer installed are skipped, and
    // duplicate ids in the setting collapse.
    func testUnavailableAndDuplicateIdsSkipped() {
        XCTAssertEqual(CompareVersions.ids(current: "KJV",
                                           configured: ["Gone", "ASV", "ASV"],
                                           available: available),
                       ["KJV", "ASV"])
    }

    // REQ-CM-3: a setting that only names uninstalled versions behaves as
    // empty.
    func testOnlyUnavailableSettingShowsOnlyCurrent() {
        XCTAssertEqual(CompareVersions.ids(current: "KJV", configured: ["Gone"],
                                           available: available), ["KJV"])
    }

    // The current version is always shown, even if (oddly) it isn't in the
    // available list.
    func testCurrentAlwaysIncluded() {
        XCTAssertEqual(CompareVersions.ids(current: "Odd", configured: ["ASV"],
                                           available: available), ["Odd", "ASV"])
    }
}

// MARK: - REQ-BM-8: book location math (assign bookmark)

final class BookLocationRequirementsTests: XCTestCase {
    func testOverallIndexBoundaries() {
        XCTAssertEqual(BookLocation.overallIndex(testament: 1, book: 1), 0)
        XCTAssertEqual(BookLocation.overallIndex(testament: 1, book: 39), 38)
        XCTAssertEqual(BookLocation.overallIndex(testament: 2, book: 1), 39)
        XCTAssertEqual(BookLocation.overallIndex(testament: 2, book: 27), 65)
    }

    func testOverallIndexRejectsOutsideTheBible() {
        XCTAssertNil(BookLocation.overallIndex(testament: 1, book: 0))
        XCTAssertNil(BookLocation.overallIndex(testament: 1, book: 40))
        XCTAssertNil(BookLocation.overallIndex(testament: 2, book: 0))
        XCTAssertNil(BookLocation.overallIndex(testament: 2, book: 28))
        XCTAssertNil(BookLocation.overallIndex(testament: 0, book: 1))
        XCTAssertNil(BookLocation.overallIndex(testament: 3, book: 1))
    }

    func testTestamentAndBookBoundaries() {
        let first = BookLocation.testamentAndBook(overall: 0)
        XCTAssertEqual(first?.testament, 1)
        XCTAssertEqual(first?.book, 1)
        let lastOT = BookLocation.testamentAndBook(overall: 38)
        XCTAssertEqual(lastOT?.testament, 1)
        XCTAssertEqual(lastOT?.book, 39)
        let firstNT = BookLocation.testamentAndBook(overall: 39)
        XCTAssertEqual(firstNT?.testament, 2)
        XCTAssertEqual(firstNT?.book, 1)
        let last = BookLocation.testamentAndBook(overall: 65)
        XCTAssertEqual(last?.testament, 2)
        XCTAssertEqual(last?.book, 27)
        XCTAssertNil(BookLocation.testamentAndBook(overall: -1))
        XCTAssertNil(BookLocation.testamentAndBook(overall: 66))
    }

    func testRoundTripAllSixtySixBooks() {
        for overall in 0..<BookLocation.bookCount {
            let loc = BookLocation.testamentAndBook(overall: overall)
            XCTAssertNotNil(loc, "overall \(overall)")
            if let loc {
                XCTAssertEqual(
                    BookLocation.overallIndex(testament: loc.testament, book: loc.book),
                    overall)
            }
        }
    }

    // REQ-GS-1: chapter turns cross book boundaries via the
    // adjacent book, wrapping around the Bible's ends.
    func testAdjacentBookCrossesAndWraps() {
        // Within a testament.
        XCTAssertEqual(BookLocation.adjacentBook(testament: 1, book: 5, step: 1)?.book, 6)
        XCTAssertEqual(BookLocation.adjacentBook(testament: 1, book: 5, step: -1)?.book, 4)
        // Malachi -> Matthew, and back.
        let toNT = BookLocation.adjacentBook(testament: 1, book: 39, step: 1)
        XCTAssertEqual(toNT?.testament, 2)
        XCTAssertEqual(toNT?.book, 1)
        let toOT = BookLocation.adjacentBook(testament: 2, book: 1, step: -1)
        XCTAssertEqual(toOT?.testament, 1)
        XCTAssertEqual(toOT?.book, 39)
        // The Bible wraps: Revelation -> Genesis, Genesis -> Revelation.
        let wrapForward = BookLocation.adjacentBook(testament: 2, book: 27, step: 1)
        XCTAssertEqual(wrapForward?.testament, 1)
        XCTAssertEqual(wrapForward?.book, 1)
        let wrapBackward = BookLocation.adjacentBook(testament: 1, book: 1, step: -1)
        XCTAssertEqual(wrapBackward?.testament, 2)
        XCTAssertEqual(wrapBackward?.book, 27)
        // Outside the Bible there is no adjacent book.
        XCTAssertNil(BookLocation.adjacentBook(testament: 1, book: 40, step: 1))
        XCTAssertNil(BookLocation.adjacentBook(testament: 3, book: 1, step: -1))
    }
}

// MARK: - REQ-PK-5: version pick keeps the position

final class VersionPickPositionRequirementsTests: XCTestCase {
    // Within range: unchanged, so picking a version doesn't move the reader.
    func testChapterWithinRangeIsKept() {
        XCTAssertEqual(BookLocation.clampedChapter(1, chapterCount: 50), 1)
        XCTAssertEqual(BookLocation.clampedChapter(23, chapterCount: 50), 23)
        XCTAssertEqual(BookLocation.clampedChapter(50, chapterCount: 50), 50)
    }

    // A version with fewer chapters clamps to its last chapter.
    func testChapterPastTheEndIsClamped() {
        XCTAssertEqual(BookLocation.clampedChapter(150, chapterCount: 66), 66)
    }

    func testChapterBelowOneIsClampedToOne() {
        XCTAssertEqual(BookLocation.clampedChapter(0, chapterCount: 10), 1)
        XCTAssertEqual(BookLocation.clampedChapter(-3, chapterCount: 10), 1)
    }

    // A version that lacks the book has no chapters: the caller falls back.
    func testNoChaptersReturnsNil() {
        XCTAssertNil(BookLocation.clampedChapter(1, chapterCount: 0))
        XCTAssertNil(BookLocation.clampedChapter(5, chapterCount: -1))
    }
}

// MARK: - REQ-AP: Auxiliary panel

final class AuxiliaryPanelRequirementsTests: XCTestCase {
    private func conf(_ text: String) -> ModuleInfo {
        ModuleInfo(conf: SwordConf(text: text))
    }

    func testShortLabelUsesAbbreviation() {
        XCTAssertEqual(conf("[cmnCUs889eb]\nAbbreviation=CUVs\nDescription=x").shortLabel, "CUVs")
        XCTAssertEqual(conf("[KJV]\nDescription=x").shortLabel, "KJV")
        XCTAssertEqual(conf("[TR]\nAbbreviation=Textus Receptus\nDescription=x").shortLabel, "TR")
    }

    // REQ-AP-4: an OSIS zCom commentary (MHCC's conf shape) is a
    // commentary and is renderable by the panel.
    func testOSISCommentaryIsRenderable() {
        let info = conf("""
            [MHCC]
            Description=Matthew Henry's Concise Commentary on the Whole Bible
            DataPath=./modules/comments/zcom/mhcc/
            ModDrv=zCom
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Category=Commentaries
            Lang=en
            """)
        XCTAssertTrue(info.isCommentary)
        XCTAssertTrue(info.isCommentaryRenderable)
        XCTAssertFalse(info.isRenderable)
    }

    // REQ-AP-4 originally excluded ThML commentaries; REQ-AP-14
    // supersedes that: a ThML commentary (TSK's conf shape) IS
    // renderable — see LegacyConfRequirementsTests for the details.
    func testThMLCommentaryIsRenderable() {
        let info = conf("""
            [TSK]
            DataPath=./modules/comments/zcom/tsk/
            ModDrv=zCom
            BlockType=BOOK
            CompressType=ZIP
            SourceType=ThML
            Lang=en
            """)
        XCTAssertTrue(info.isCommentary)
        XCTAssertTrue(info.isCommentaryRenderable)
    }

    // REQ-AP-4: a Bible is not a commentary.
    func testBibleIsNotCommentary() {
        let info = conf("""
            [KJV]
            DataPath=./modules/texts/ztext/kjv/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Category=Biblical Texts
            Lang=en
            """)
        XCTAssertFalse(info.isCommentary)
        XCTAssertTrue(info.isRenderable)
    }

    // REQ-SRC-6 (regression, Oct 29, 2026): the "Add Bible" download
    // list showed commentaries — its filter admitted every
    // panel-renderable commentary alongside the Bibles. A Bible is
    // admitted to the list...
    func testAddBibleListAdmitsBible() {
        let info = conf("""
            [KJV]
            DataPath=./modules/texts/ztext/kjv/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Category=Biblical Texts
            Lang=en
            """)
        XCTAssertTrue(info.isDownloadableBible)
    }

    // ...a commentary the panel can read (MHCC's conf shape) is
    // not, even though it is downloadable elsewhere...
    func testAddBibleListExcludesPanelCommentary() {
        let info = conf("""
            [MHCC]
            Description=Matthew Henry's Concise Commentary on the Whole Bible
            DataPath=./modules/comments/zcom/mhcc/
            ModDrv=zCom
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Category=Commentaries
            Lang=en
            """)
        XCTAssertTrue(info.isCommentaryRenderable)
        XCTAssertFalse(info.isDownloadableBible)
    }

    // ...and neither is a commentary riding a zText driver: it
    // satisfies isRenderable, but its Category gives it away, so
    // the Bible checks alone are not enough.
    func testAddBibleListExcludesZTextCommentary() {
        let info = conf("""
            [ZTextCom]
            DataPath=./modules/comments/ztext/ztextcom/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Category=Commentaries
            Lang=en
            """)
        XCTAssertTrue(info.isRenderable)
        XCTAssertTrue(info.isCommentary)
        XCTAssertFalse(info.isDownloadableBible)
    }

    // ...and a dictionary (StrongsGreek's conf shape) is excluded
    // too; it has its own download list.
    func testAddBibleListExcludesDictionary() {
        let info = conf("""
            [StrongsGreek]
            DataPath=./modules/lexdict/zld/strongsgreek/strongsgreek
            ModDrv=zLD
            SourceType=TEI
            Encoding=UTF-8
            CompressType=ZIP
            Lang=en
            """)
        XCTAssertTrue(info.isDictionary)
        XCTAssertFalse(info.isDownloadableBible)
    }

    // REQ-AP-18: swipe-to-collapse fires only on a committed
    // swipe along the collapse axis (down below the reader,
    // right beside it, REQ-IP-3) — enough travel AND a
    // predicted end well past it (a flick). Scroll drags inside
    // the panel, slow drags, and swipes against the axis never
    // collapse it.
    func testPanelCollapseGesture() {
        // Header limit at 50: swipes starting at or above it may
        // collapse; the travel rules are the committed-swipe ones.
        XCTAssertTrue(PanelCollapseGesture.shouldCollapse(
            translation: 60, predictedEnd: 200, start: 10, headerLimit: 50))
        XCTAssertTrue(PanelCollapseGesture.shouldCollapse(
            translation: 50, predictedEnd: 110, start: 50, headerLimit: 50))
        // Too little travel, however hard the flick.
        XCTAssertFalse(PanelCollapseGesture.shouldCollapse(
            translation: 49, predictedEnd: 300, start: 10, headerLimit: 50))
        // A long but slow drag (predicted end close to the travel).
        XCTAssertFalse(PanelCollapseGesture.shouldCollapse(
            translation: 120, predictedEnd: 100, start: 10, headerLimit: 50))
        // Swipes against the axis and taps never collapse.
        XCTAssertFalse(PanelCollapseGesture.shouldCollapse(
            translation: -80, predictedEnd: -300, start: 10, headerLimit: 50))
        XCTAssertFalse(PanelCollapseGesture.shouldCollapse(
            translation: 0, predictedEnd: 0, start: 10, headerLimit: 50))
        // A committed swipe that starts below the tab bar is the
        // content's scrolling — it never collapses the panel.
        XCTAssertFalse(PanelCollapseGesture.shouldCollapse(
            translation: 60, predictedEnd: 200, start: 51, headerLimit: 50))
        XCTAssertFalse(PanelCollapseGesture.shouldCollapse(
            translation: 200, predictedEnd: 400, start: 120, headerLimit: 50))
    }

    func testSettingsCloseGesture() {
        // Committed leftward, horizontally dominant: closes.
        XCTAssertTrue(SettingsCloseGesture.shouldClose(
            translationWidth: -51, translationHeight: 0))
        XCTAssertTrue(SettingsCloseGesture.shouldClose(
            translationWidth: -120, translationHeight: 40))
        XCTAssertTrue(SettingsCloseGesture.shouldClose(
            translationWidth: -120, translationHeight: -40))
        // At or short of the threshold: never closes (a short
        // swipe-to-delete reveal must not close the panel).
        XCTAssertFalse(SettingsCloseGesture.shouldClose(
            translationWidth: -50, translationHeight: 0))
        XCTAssertFalse(SettingsCloseGesture.shouldClose(
            translationWidth: -30, translationHeight: 0))
        // Rightward and vertical-dominant drags never close.
        XCTAssertFalse(SettingsCloseGesture.shouldClose(
            translationWidth: 120, translationHeight: 0))
        XCTAssertFalse(SettingsCloseGesture.shouldClose(
            translationWidth: -60, translationHeight: 60))
        XCTAssertFalse(SettingsCloseGesture.shouldClose(
            translationWidth: -60, translationHeight: 90))
        XCTAssertFalse(SettingsCloseGesture.shouldClose(
            translationWidth: 0, translationHeight: 0))
    }

    // REQ-GS-2: a reader swipe's action is decided by where it
    // starts — the 20pt edge zones belong to the drawer (left) and
    // the edge navigation (right); only the middle turns chapters.
    func testReaderSwipeZones() {
        // In a 400pt-wide view the left zone is x <= 20.
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 0, viewWidth: 400), .leftEdge)
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 20, viewWidth: 400), .leftEdge)
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 21, viewWidth: 400), .middle)
        // The middle runs up to the right zone at x >= 380.
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 200, viewWidth: 400), .middle)
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 379, viewWidth: 400), .middle)
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 380, viewWidth: 400), .rightEdge)
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 400, viewWidth: 400), .rightEdge)
        // An unmeasured view treats every start as middle, matching
        // the chapter gesture's old no-width behavior.
        XCTAssertEqual(ReaderSwipeZones.zone(startX: 0, viewWidth: 0), .middle)
    }

    // REQ-GS-2 (cont.): one action decision for every reader swipe.
    // Regression: the system's edge-pan recognizer used to open the
    // drawer itself, and its edge zone is wider than the app's
    // 20pt — middle swipes brought the drawer out. The decision now
    // lives here, in the reader's own drag gesture.
    func testReaderSwipeAction() {
        // Left edge: only a predominantly horizontal rightward pull
        // of more than 60pt opens the drawer.
        XCTAssertEqual(ReaderSwipeZones.action(startX: 10, viewWidth: 400,
                                               translationWidth: 70,
                                               translationHeight: 10),
                       .openDrawer)
        XCTAssertEqual(ReaderSwipeZones.action(startX: 10, viewWidth: 400,
                                               translationWidth: 70,
                                               translationHeight: 90),
                       .none)
        XCTAssertEqual(ReaderSwipeZones.action(startX: 10, viewWidth: 400,
                                               translationWidth: 30,
                                               translationHeight: 0),
                       .none)
        XCTAssertEqual(ReaderSwipeZones.action(startX: 10, viewWidth: 400,
                                               translationWidth: -70,
                                               translationHeight: 0),
                       .none)
        // Middle: past 60pt either way turns a chapter — including
        // the rightward swipe that used to open the drawer.
        XCTAssertEqual(ReaderSwipeZones.action(startX: 200, viewWidth: 400,
                                               translationWidth: 70,
                                               translationHeight: 0),
                       .turnChapter(forward: false))
        XCTAssertEqual(ReaderSwipeZones.action(startX: 200, viewWidth: 400,
                                               translationWidth: -70,
                                               translationHeight: 0),
                       .turnChapter(forward: true))
        XCTAssertEqual(ReaderSwipeZones.action(startX: 200, viewWidth: 400,
                                               translationWidth: 30,
                                               translationHeight: 0),
                       .none)
        XCTAssertEqual(ReaderSwipeZones.action(startX: 21, viewWidth: 400,
                                               translationWidth: 70,
                                               translationHeight: 0),
                       .turnChapter(forward: false))
        // Right edge: the navigation overlay owns these starts.
        XCTAssertEqual(ReaderSwipeZones.action(startX: 395, viewWidth: 400,
                                               translationWidth: 70,
                                               translationHeight: 0),
                       .none)
        XCTAssertEqual(ReaderSwipeZones.action(startX: 395, viewWidth: 400,
                                               translationWidth: -70,
                                               translationHeight: 0),
                       .none)
    }

    // REQ-AP-5: consecutive verses sharing one entry collapse into a
    // range; a repeated text later starts a new entry; empties skip.
    func testCommentaryGrouping() {
        let grouped = CommentaryGrouping.group([
            (verse: 1, text: "intro and verses 1-2"),
            (verse: 2, text: "intro and verses 1-2"),
            (verse: 3, text: "verses 3-5"),
            (verse: 4, text: ""),
            (verse: 5, text: "verses 3-5"),
            (verse: 6, text: "intro and verses 1-2"),
        ])
        XCTAssertEqual(grouped, [
            CommentaryGrouping.Entry(startVerse: 1, endVerse: 2,
                                     text: "intro and verses 1-2"),
            CommentaryGrouping.Entry(startVerse: 3, endVerse: 3,
                                     text: "verses 3-5"),
            CommentaryGrouping.Entry(startVerse: 5, endVerse: 5,
                                     text: "verses 3-5"),
            CommentaryGrouping.Entry(startVerse: 6, endVerse: 6,
                                     text: "intro and verses 1-2"),
        ])
        XCTAssertEqual(CommentaryGrouping.entry(in: grouped, covering: 2)?.text,
                       "intro and verses 1-2")
        XCTAssertNil(CommentaryGrouping.entry(in: grouped, covering: 4))
    }

    // REQ-AP-5 regression (Dec 28, 2026): MHC Matthew 27 took
    // too long in Verse scope because reference detection ran
    // once per verse row — 66 times over 6 unique range
    // entries. Analysis must run once per unique raw entry,
    // including a raw entry repeated non-consecutively.
    func testCommentaryDedupeAnalyzesUniqueEntriesOnce() {
        let rows: [(verse: Int, text: String, raw: String)] = [
            (verse: 1, text: "entry A", raw: "<p>A</p>"),
            (verse: 2, text: "entry A", raw: "<p>A</p>"),
            (verse: 3, text: "entry A", raw: "<p>A</p>"),
            (verse: 4, text: "entry B", raw: "<p>B</p>"),
            (verse: 5, text: "entry B", raw: "<p>B</p>"),
            (verse: 6, text: "entry A", raw: "<p>A</p>"),
        ]
        var analyzed: [String] = []
        let results = CommentaryDedupe.mapUnique(rows) { row in
            analyzed.append(row.raw)
            return row.text.uppercased()
        }
        XCTAssertEqual(analyzed, ["<p>A</p>", "<p>B</p>"])
        XCTAssertEqual(results, ["ENTRY A", "ENTRY A", "ENTRY A",
                                 "ENTRY B", "ENTRY B", "ENTRY A"])
    }

    // REQ-NT-14: book/chapter note keys round-trip and reject bad shapes
    // (version-less since REQ-NT-19).
    func testScopedNoteKeys() {
        let bookKey = BookNoteKey.make(testament: 1, book: 1)
        XCTAssertEqual(bookKey, "1:1")
        XCTAssertEqual(BookNoteKey.parse(bookKey),
                       BookNoteKey.Parsed(testament: 1, book: 1))
        XCTAssertNil(BookNoteKey.parse("1"))
        XCTAssertNil(BookNoteKey.parse("1:1:1"))
        XCTAssertNil(BookNoteKey.parse("KJV:1:1"))

        let chapterKey = ChapterNoteKey.make(testament: 2,
                                             book: 1, chapter: 3)
        XCTAssertEqual(chapterKey, "2:1:3")
        XCTAssertEqual(ChapterNoteKey.parse(chapterKey),
                       ChapterNoteKey.Parsed(testament: 2,
                                              book: 1, chapter: 3))
        XCTAssertNil(ChapterNoteKey.parse("2:1"))
        XCTAssertNil(ChapterNoteKey.parse("2:x:3"))
        XCTAssertNil(ChapterNoteKey.parse("KJV:2:1:3"))
    }

    // REQ-AP-8: the module's DistributionLicense is exposed for the
    // panel's commentary info (commentaries are often copyrighted).
    func testModuleDistributionLicense() {
        let licensed = conf("""
            [Licensed]
            DataPath=./modules/comments/zcom/licensed/
            ModDrv=zCom
            DistributionLicense=Copyrighted; Free for non-commercial use
            Lang=en
            """)
        XCTAssertEqual(licensed.distributionLicense,
                       "Copyrighted; Free for non-commercial use")

        let silent = conf("""
            [Silent]
            DataPath=./modules/comments/zcom/silent/
            ModDrv=zCom
            Lang=en
            """)
        XCTAssertEqual(silent.distributionLicense, "")
    }

    // REQ-AP-7: the Strong's verse source resolution order.
    func testStrongsVerseSourceResolution() {
        // Current version carries Strong's: it wins over any fallback.
        XCTAssertEqual(StrongsVerseSource.resolve(
            currentID: "KJV", currentSupportsStrongs: true,
            fallbackID: "ChiUns", strongsVersionIDs: ["KJV", "ChiUns"]), "KJV")
        // Otherwise the configured fallback, when installed.
        XCTAssertEqual(StrongsVerseSource.resolve(
            currentID: "ASV", currentSupportsStrongs: false,
            fallbackID: "ChiUns", strongsVersionIDs: ["KJV", "ChiUns"]), "ChiUns")
        // Fallback not installed (or unset): first Strong's version.
        XCTAssertEqual(StrongsVerseSource.resolve(
            currentID: "ASV", currentSupportsStrongs: false,
            fallbackID: "Gone", strongsVersionIDs: ["KJV", "ChiUns"]), "KJV")
        XCTAssertEqual(StrongsVerseSource.resolve(
            currentID: "ASV", currentSupportsStrongs: false,
            fallbackID: nil, strongsVersionIDs: ["KJV"]), "KJV")
        // No Strong's version at all.
        XCTAssertNil(StrongsVerseSource.resolve(
            currentID: "ASV", currentSupportsStrongs: false,
            fallbackID: nil, strongsVersionIDs: []))
    }
}

// MARK: - REQ-SRC: Module sources

final class ModuleSourceRequirementsTests: XCTestCase {
    private func conf(_ text: String) -> ModuleInfo {
        ModuleInfo(conf: SwordConf(text: text))
    }

    // REQ-SRC-4: a Bible with no Versification line (NASB1995's conf
    // shape) uses the SWORD default, KJV: renderable, and resolves to
    // the KJV versification so the reader can open it.
    func testBibleWithoutVersificationIsRenderableAsKJV() {
        let info = conf("""
            [NASB1995]
            Description=New American Standard Bible - NASB 1995
            DataPath=./modules/texts/ztext/nasb1995/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Lang=en
            """)
        XCTAssertTrue(info.isRenderable)
        XCTAssertEqual(info.versification?.name, "KJV")
    }

    // REQ-SRC-4: the same default applies to commentaries.
    func testCommentaryWithoutVersificationIsRenderable() {
        let info = conf("""
            [SomeCommentary]
            DataPath=./modules/comments/zcom/somecommentary/
            ModDrv=zCom
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Category=Commentaries
            Lang=en
            """)
        XCTAssertTrue(info.isCommentaryRenderable)
    }

    // REQ-SRC-4: an empty CipherKey= line (the NET Bible's and
    // NA28's conf shape) means not enciphered, so the module is
    // renderable; a real key still locks it out.
    func testEmptyCipherKeyIsNotLocked() {
        let unlocked = conf("""
            [NET]
            DataPath=./modules/texts/ztext/net/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            CipherKey=
            Lang=en
            """)
        XCTAssertTrue(unlocked.isRenderable)

        let locked = conf("""
            [Locked]
            DataPath=./modules/texts/ztext/locked/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            CipherKey=somekey
            Lang=en
            """)
        XCTAssertFalse(locked.isRenderable)
    }

    // REQ-SRC-4: conf values match case-insensitively, as in SWORD —
    // the NET Bible writes BlockType=Book and would otherwise be
    // hidden despite meeting every other condition.
    func testConfValuesMatchCaseInsensitively() {
        let info = conf("""
            [NET]
            DataPath=./modules/texts/ztext/net/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=Book
            CipherKey=
            Lang=en
            """)
        XCTAssertTrue(info.isRenderable)
    }

    // REQ-SRC-4: an explicitly unsupported versification stays
    // unrenderable and unresolved (only the absent line defaults).
    func testOtherVersificationIsNotRenderable() {
        let info = conf("""
            [LXX]
            DataPath=./modules/texts/ztext/lxx/
            ModDrv=zText
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=LXX
            Lang=grc
            """)
        XCTAssertFalse(info.isRenderable)
        XCTAssertNil(info.versification)
    }
}

// MARK: - REQ-NT-18: Notes sub-tabs

final class NotesSubTabRequirementsTests: XCTestCase {
    private func availability(_ recents: Bool, _ book: Bool,
                              _ chapter: Bool)
        -> NotesTabLogic.Availability
    {
        NotesTabLogic.Availability(recents: recents, book: book,
                                   chapter: chapter)
    }

    // The bar has exactly three sub-tabs, Recents, Book and
    // Chapter — the Verse sub-tab was removed (Nov 21, 2026).
    func testSubTabSetIsRecentsBookChapter() {
        XCTAssertEqual(NotesSubTab.allCases, [.recents, .book, .chapter])
        XCTAssertEqual(NotesSubTab.allCases.map(\.label),
                       ["Recents", "Book", "Chapter"])
    }

    // Only sub-tabs with notes are visible, in bar order.
    func testVisibleTabsFilterAndOrder() {
        XCTAssertEqual(NotesTabLogic.visibleTabs(availability(true, true, true)),
                       [.recents, .book, .chapter])
        XCTAssertEqual(NotesTabLogic.visibleTabs(availability(true, false, true)),
                       [.recents, .chapter])
        XCTAssertEqual(NotesTabLogic.visibleTabs(availability(false, false, true)),
                       [.chapter])
        XCTAssertEqual(NotesTabLogic.visibleTabs(availability(false, false, false)),
                       [])
    }

    // A visible selection resolves to itself.
    func testResolvedKeepsVisibleSelection() {
        let a = availability(true, false, true)
        XCTAssertEqual(NotesTabLogic.resolved(selected: .recents, availability: a), .recents)
        XCTAssertEqual(NotesTabLogic.resolved(selected: .chapter, availability: a), .chapter)
    }

    // A hidden selection falls back to the nearest visible sub-tab.
    func testResolvedFallsBackToNearest() {
        // Chapter selected, chapter empty: book (distance 1).
        XCTAssertEqual(NotesTabLogic.resolved(
            selected: .chapter, availability: availability(true, true, false)), .book)
        // Book selected, the whole book is empty: recents remains.
        XCTAssertEqual(NotesTabLogic.resolved(
            selected: .book, availability: availability(true, false, false)), .recents)
    }

    // Equidistant fallbacks go to the earlier sub-tab in the bar.
    func testResolvedTieGoesToEarlierTab() {
        // Book selected; recents and chapter visible (both
        // distance 1): recents wins.
        XCTAssertEqual(NotesTabLogic.resolved(
            selected: .book, availability: availability(true, false, true)), .recents)
    }

    // No notes at all: nothing is visible and nothing resolves.
    func testResolvedNilWhenNoNotes() {
        let a = availability(false, false, false)
        for tab in NotesSubTab.allCases {
            XCTAssertNil(NotesTabLogic.resolved(selected: tab, availability: a))
        }
    }
}

// REQ-LG-1 / REQ-DC-1: dictionary detection + renderability from real
// catalog conf shapes, and the download-list language filter.
final class DictionaryAndLanguageRequirementsTests: XCTestCase {
    private func conf(_ text: String) -> ModuleInfo {
        ModuleInfo(conf: SwordConf(text: text))
    }

    private var strongsGreek: ModuleInfo {
        conf("""
            [StrongsGreek]
            DataPath=./modules/lexdict/zld/strongsgreek/strongsgreek
            ModDrv=zLD
            SourceType=TEI
            Encoding=UTF-8
            CompressType=ZIP
            Lang=en
            """)
    }

    // REQ-DC-1: the canonical Strong's pair is dictionary-renderable —
    // StrongsGreek (zLD/ZIP) and StrongsHebrew (RawLD, which declares
    // no SourceType, Encoding, or CompressType at all).
    func testStrongsPairIsDictionaryRenderable() {
        XCTAssertTrue(strongsGreek.isDictionary)
        XCTAssertTrue(strongsGreek.isDictionaryRenderable)
        let hebrew = conf("""
            [StrongsHebrew]
            DataPath=./modules/lexdict/rawld/strongshebrew/strongshebrew
            ModDrv=RawLD
            Lang=en
            """)
        XCTAssertTrue(hebrew.isDictionary)
        XCTAssertTrue(hebrew.isDictionaryRenderable)
    }

    // REQ-DC-1: glossaries and daily devotionals use the LD drivers
    // too but are not dictionaries; Bibles are not either.
    func testNonDictionariesExcluded() {
        let devotional = conf("""
            [DBD]
            DataPath=./modules/lexdict/zld/dbd/dbd
            ModDrv=zLD
            Category=Daily Devotional
            CompressType=ZIP
            Lang=en
            """)
        XCTAssertFalse(devotional.isDictionary)
        let glossary = conf("""
            [BR_EN]
            DataPath=./modules/lexdict/rawld/br_en/br_en
            ModDrv=RawLD
            Category=Glossaries
            Lang=br
            """)
        XCTAssertFalse(glossary.isDictionary)
        let bible = conf("""
            [KJV]
            DataPath=./modules/texts/ztext/kjv/
            ModDrv=zText
            CompressType=ZIP
            BlockType=BOOK
            SourceType=OSIS
            Encoding=UTF-8
            Lang=en
            """)
        XCTAssertFalse(bible.isDictionary)
    }

    // REQ-DC-1: a zLD with no ZIP compression (or a cipher key) can't
    // be read, so it isn't renderable even though it is a dictionary.
    func testUncompressedOrLockedLDNotRenderable() {
        let noComp = conf("""
            [RusCarsaDict]
            DataPath=./modules/lexdict/zld/ruscarsadict/ruscarsadict
            ModDrv=zLD
            SourceType=TEI
            Encoding=UTF-8
            Lang=ru
            """)
        XCTAssertTrue(noComp.isDictionary)
        XCTAssertFalse(noComp.isDictionaryRenderable)
        let locked = conf("""
            [LockedDict]
            DataPath=./modules/lexdict/zld/lockeddict/lockeddict
            ModDrv=zLD
            CompressType=ZIP
            Encoding=UTF-8
            CipherKey=secret
            Lang=en
            """)
        XCTAssertFalse(locked.isDictionaryRenderable)
    }

    // REQ-LG-1: an empty selection passes everything.
    func testEmptyLanguageSelectionPassesAll() {
        XCTAssertTrue(strongsGreek.isInLanguages([]))
    }

    // REQ-LG-1: matching is by primary subtag, case-insensitive:
    // "zh" covers zh-Hans and zh-Hant modules; a zh-Hans selection
    // covers a plain "zh" module.
    func testLanguageMatchByPrimarySubtag() {
        let hans = conf("""
            [ChiSstrongsGreek]
            DataPath=./modules/lexdict/zld/chisstrongsgreek/chisstrongsgreek
            ModDrv=zLD
            CompressType=ZIP
            Encoding=UTF-8
            Lang=zh-Hans
            """)
        XCTAssertTrue(hans.isInLanguages(["zh"]))
        XCTAssertTrue(hans.isInLanguages(["ZH", "en"]))
        XCTAssertFalse(hans.isInLanguages(["en", "fr"]))
        XCTAssertFalse(strongsGreek.isInLanguages(["zh"]))
        XCTAssertTrue(strongsGreek.isInLanguages(["en"]))
    }

    // REQ-LG-1: a module with no declared language passes only an
    // empty filter.
    func testLanguagelessModuleFilteredOut() {
        let noLang = conf("""
            [NoLang]
            DataPath=./modules/lexdict/rawld/nolang/nolang
            ModDrv=RawLD
            """)
        XCTAssertFalse(noLang.isInLanguages(["en"]))
        XCTAssertTrue(noLang.isInLanguages([]))
    }
}

// REQ-AP-14: legacy-encoded confs decode tolerantly, and ThML
// commentaries are renderable.
final class LegacyConfRequirementsTests: XCTestCase {
    private func conf(_ text: String) -> ModuleInfo {
        ModuleInfo(conf: SwordConf(text: text))
    }

    // A conf carrying Windows-1252 bytes (0xAE = ®, 0x93/0x94 =
    // smart quotes — NETnotes' actual conf bytes) decodes with the
    // right characters and parses normally, instead of being
    // rejected as invalid UTF-8.
    func testWindows1252ConfDecodes() {
        var bytes = [UInt8]("[NETnotes]\nDescription=NET Bible Footnotes\nAbout=The NET Bible".utf8)
        bytes.append(0xAE)
        bytes.append(contentsOf: [UInt8](", ".utf8))
        bytes.append(0x93)
        bytes.append(contentsOf: [UInt8]("quoted".utf8))
        bytes.append(0x94)
        let parsed = SwordConf(text: SwordConf.decodeText(bytes))
        XCTAssertEqual(parsed.moduleID, "NETnotes")
        XCTAssertEqual(parsed["About"], "The NET Bible®, \u{201C}quoted\u{201D}")
    }

    // Valid UTF-8 still decodes as UTF-8 (the 2-byte ® must not
    // come back as the cp1252 mojibake "Â®").
    func testUTF8ConfDecodesAsUTF8() {
        let text = SwordConf.decodeText([UInt8]("[X]\nAbout=Bible®".utf8))
        XCTAssertEqual(SwordConf(text: text)["About"], "Bible®")
    }

    // REQ-AP-14: a ThML commentary with the zCom storage the reader
    // handles (ZIP, whole-book blocks) is renderable — TSK's actual
    // conf shape, which also declares no Encoding line at all.
    func testThMLCommentaryRenderable() {
        let tsk = conf("""
            [TSK]
            DataPath=./modules/comments/zcom/tsk/
            ModDrv=zCom
            SourceType=ThML
            CompressType=ZIP
            BlockType=BOOK
            Category=Commentaries
            Lang=en
            """)
        XCTAssertTrue(tsk.isCommentaryRenderable)
    }

    // REQ-AP-15: a module with only NT files opens; the OT reads
    // as empty. (Zero-size verse entries need no compressed
    // blocks, so the fixture is just the index files.)
    func testNTOnlyModuleOpens() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nt-only-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // One zero-size verse entry; no blocks at all.
        try Data([UInt8](repeating: 0, count: 10)).write(to: dir.appendingPathComponent("nt.bzv"))
        try Data().write(to: dir.appendingPathComponent("nt.bzs"))
        try Data().write(to: dir.appendingPathComponent("nt.bzz"))
        let module = try SwordModule(moduleDir: dir, versification: .kjv)
        XCTAssertEqual(module.chapter(testament: 1, book: 1, chapter: 1).count, 0)
        XCTAssertEqual(module.chapter(testament: 2, book: 1, chapter: 1).count, 0)
        XCTAssertNil(module.verse(testament: 2, book: 1, chapter: 1, verse: 1))
    }

    // REQ-AP-15: a directory with no testament data at all still
    // fails, and a partial file set (index without its data
    // files) still fails as corrupt/missing.
    func testEmptyAndPartialModulesStillFail() throws {
        let fm = FileManager.default
        let empty = fm.temporaryDirectory
            .appendingPathComponent("empty-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: empty) }
        XCTAssertThrowsError(try SwordModule(moduleDir: empty, versification: .kjv))

        let partial = fm.temporaryDirectory
            .appendingPathComponent("partial-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: partial) }
        try Data([UInt8](repeating: 0, count: 10)).write(to: partial.appendingPathComponent("nt.bzv"))
        XCTAssertThrowsError(try SwordModule(moduleDir: partial, versification: .kjv))
    }

    // REQ-AP-14: ThML alone isn't enough — a CHAPTER-block module
    // (NETnotes' shape, .cz* storage) stays excluded.
    func testChapterBlockThMLStillExcluded() {
        let netnotes = conf("""
            [NETnotes]
            DataPath=./modules/comments/zcom/netnotes/
            ModDrv=zCom
            SourceType=ThML
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=CHAPTER
            Category=Commentaries
            Lang=en
            """)
        XCTAssertFalse(netnotes.isCommentaryRenderable)
    }
}

// MARK: - REQ-AP-16: "4"-driver storage (zText4 / zCom4)

final class V4StorageRequirementsTests: XCTestCase {
    private func conf(_ text: String) -> ModuleInfo {
        ModuleInfo(conf: SwordConf(text: text))
    }

    // REQ-AP-16: TDavid's real conf shape — zCom4, no Category line —
    // is a renderable commentary in the v4 storage format.
    func testTDavidShapeIsRenderableCommentary() {
        let tdavid = conf("""
            [TDavid]
            DataPath=./modules/comments/zcom/tdavid/
            ModDrv=zCom4
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Lang=en
            """)
        XCTAssertTrue(tdavid.isCommentary)
        XCTAssertTrue(tdavid.isCommentaryRenderable)
        XCTAssertTrue(tdavid.usesV4Storage)
    }

    // REQ-AP-16: a zText4 Bible is renderable; a classic zCom
    // commentary is not v4 storage.
    func testZText4BibleRenderableAndV1IsNotV4() {
        let bible = conf("""
            [KTuvB]
            DataPath=./modules/texts/ztext4/ktuvb/
            ModDrv=zText4
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Versification=KJV
            Category=Biblical Texts
            Lang=sw
            """)
        XCTAssertTrue(bible.isRenderable)
        XCTAssertTrue(bible.usesV4Storage)

        let mhcc = conf("""
            [MHCC]
            DataPath=./modules/comments/zcom/mhcc/
            ModDrv=zCom
            SourceType=OSIS
            Encoding=UTF-8
            CompressType=ZIP
            BlockType=BOOK
            Category=Commentaries
            Lang=en
            """)
        XCTAssertTrue(mhcc.isCommentaryRenderable)
        XCTAssertFalse(mhcc.usesV4Storage)
    }

    /// A zlib stream holding `data` in one stored (uncompressed)
    /// block — enough for Inflate to decompress in fixtures.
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

    private func u32le(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    // REQ-AP-16: a zVerse4 module (12-byte index entries, 32-bit
    // sizes, same heading-slot numbering as zVerse) opens and its
    // verses read back. OT-only fixture: 24,115 KJV OT slots.
    func testV4ModuleReadsVerses() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v4-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let v1 = "In the beginning God created the heaven and the earth."
        let v2 = "And the earth was without form, and void."
        let block = [UInt8]((v1 + v2).utf8)
        let stream = storedZlib(block)

        var bzv = [UInt8](repeating: 0, count: 24_115 * 12)
        // Genesis 1:1 is testament index 4 (slots 0-3 are the
        // module, testament, book and chapter headings); 1:2 is 5.
        for (slot, start, size) in [(4, 0, v1.count), (5, v1.count, v2.count)] {
            let o = slot * 12
            bzv.replaceSubrange(o ..< o + 4, with: u32le(0))
            bzv.replaceSubrange(o + 4 ..< o + 8, with: u32le(UInt32(start)))
            bzv.replaceSubrange(o + 8 ..< o + 12, with: u32le(UInt32(size)))
        }
        try Data(bzv).write(to: dir.appendingPathComponent("ot.bzv"))
        try Data(u32le(0) + u32le(UInt32(stream.count)) + u32le(UInt32(block.count)))
            .write(to: dir.appendingPathComponent("ot.bzs"))
        try Data(stream).write(to: dir.appendingPathComponent("ot.bzz"))

        let module = try SwordModule(moduleDir: dir, versification: .kjv,
                                     format: .zVerse4)
        XCTAssertEqual(module.verse(testament: 1, book: 1, chapter: 1, verse: 1), v1)
        XCTAssertEqual(module.verse(testament: 1, book: 1, chapter: 1, verse: 2), v2)
        XCTAssertEqual(module.chapter(testament: 1, book: 1, chapter: 1).count, 2)
        XCTAssertEqual(module.chapter(testament: 2, book: 1, chapter: 1).count, 0)
    }

    // REQ-AP-16: a classic-width index opened as v4 is corrupt
    // (its byte count isn't a multiple of the 12-byte stride).
    func testV1WidthIndexRejectedAsV4() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("v4-bad-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data([UInt8](repeating: 0, count: 241_150))
            .write(to: dir.appendingPathComponent("ot.bzv"))
        XCTAssertThrowsError(try SwordModule(moduleDir: dir, versification: .kjv,
                                             format: .zVerse4))
    }
}

// MARK: - REQ-RS-5: section headings ("subtitles")

final class SectionHeadingRequirementsTests: XCTestCase {
    // NASB's Luke 10:1 entry shape: a preverse section title, then
    // the verse text.
    private let luke10_1 = """
        <div type="x-milestone" subType="x-preverse" sID="pv1806"/><title subType="x-preverse" type="section">The Seventy Sent Out</title> <div type="x-milestone" subType="x-preverse" eID="pv1806"/>Now after this the Lord appointed seventy others
        """

    func testSectionTitleExtracted() {
        XCTAssertEqual(OsisPlain.sectionHeadings(from: luke10_1).here?.text,
                       "The Seventy Sent Out")
    }

    func testSectionTitleRemovedFromVerseText() {
        let cleaned = OsisPlain.plainText(from: OsisPlain.removingSectionTitles(luke10_1))
        XCTAssertEqual(cleaned, "Now after this the Lord appointed seventy others")
    }

    // NASB Psalm 3:1 carries TWO preverse titles: the section
    // heading and the canonical psalm title. Only the section
    // heading is a subtitle; the psalm title is scripture text
    // and stays in the verse.
    func testCanonicalPsalmTitleStaysInText() {
        let ps3_1 = """
            <title subType="x-preverse" type="section">Morning Prayer of Trust in God.</title> <title canonical="true" subType="x-preverse" type="psalm">A Psalm of David, when he fled from Absalom his son.</title> O Lord, how many are my foes!
            """
        XCTAssertEqual(OsisPlain.sectionHeadings(from: ps3_1).here?.text,
                       "Morning Prayer of Trust in God.")
        let cleaned = OsisPlain.plainText(from: OsisPlain.removingSectionTitles(ps3_1))
        XCTAssertEqual(cleaned, "A Psalm of David, when he fled from Absalom his son. O Lord, how many are my foes!")
    }

    // A title that isn't a preverse section title (TDavid's
    // "Psalm 1 OVERVIEW" shape) is not a heading and is untouched.
    func testNonSectionTitleUntouched() {
        let raw = "<title type=\"x-s\">Psalm 1 OVERVIEW</title> Blessed is the man"
        XCTAssertNil(OsisPlain.sectionHeadings(from: raw).here)
        XCTAssertEqual(OsisPlain.removingSectionTitles(raw), raw)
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

    private func u32le(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    private func u16le(_ v: UInt16) -> [UInt8] {
        [UInt8(v & 0xff), UInt8(v >> 8)]
    }

    // End to end through SwordModule: Genesis 1:1 with a "The
    // Creation" heading reads as clean verse text plus a heading.
    func testModuleSeparatesHeadingFromVerse() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let raw = "<title subType=\"x-preverse\" type=\"section\">The Creation</title> In the beginning God created the heaven and the earth."
        let block = [UInt8](raw.utf8)
        let stream = storedZlib(block)
        var bzv = [UInt8](repeating: 0, count: 24_115 * 10)
        // Genesis 1:1 is testament index 4 in the classic format.
        let o = 4 * 10
        bzv.replaceSubrange(o ..< o + 4, with: u32le(0))
        bzv.replaceSubrange(o + 4 ..< o + 8, with: u32le(0))
        bzv.replaceSubrange(o + 8 ..< o + 10, with: u16le(UInt16(block.count)))
        try Data(bzv).write(to: dir.appendingPathComponent("ot.bzv"))
        try Data(u32le(0) + u32le(UInt32(stream.count)) + u32le(UInt32(block.count)))
            .write(to: dir.appendingPathComponent("ot.bzs"))
        try Data(stream).write(to: dir.appendingPathComponent("ot.bzz"))

        let module = try SwordModule(moduleDir: dir, versification: .kjv)
        XCTAssertEqual(module.verse(testament: 1, book: 1, chapter: 1, verse: 1),
                       "In the beginning God created the heaven and the earth.")
        XCTAssertEqual(module.heading(testament: 1, book: 1, chapter: 1, verse: 1),
                       SectionHeading(text: "The Creation"))
        XCTAssertEqual(module.chapterHeadings(testament: 1, book: 1, chapter: 1),
                       [1: SectionHeading(text: "The Creation")])
    }

    // Single-parse chapter bundle: identical to composing the
    // per-piece chapter readers, with tokens/spans gated off
    // when not requested.
    func testChapterBundleMatchesPerPieceReaders() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("bundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let entries = [
            "<title subType=\"x-preverse\" type=\"section\">The Creation</title> <title subType=\"x-preverse\" type=\"scope\">The Groom</title> In the <w lemma=\"strong:H7225\">beginning</w> God created. <title subType=\"x-preverse\" type=\"scope\">The Bride</title>",
            "And <q who=\"Jesus\">let there be <w lemma=\"strong:H216\">light</w></q> today.",
        ]
        var block = [UInt8]()
        var offsets: [(start: Int, size: Int)] = []
        for entry in entries {
            let bytes = [UInt8](entry.utf8)
            offsets.append((start: block.count, size: bytes.count))
            block += bytes
        }
        let stream = storedZlib(block)
        var bzv = [UInt8](repeating: 0, count: 24_115 * 10)
        for (i, offset) in offsets.enumerated() {
            let o = (4 + i) * 10
            bzv.replaceSubrange(o ..< o + 4, with: u32le(0))
            bzv.replaceSubrange(o + 4 ..< o + 8, with: u32le(UInt32(offset.start)))
            bzv.replaceSubrange(o + 8 ..< o + 10, with: u16le(UInt16(offset.size)))
        }
        try Data(bzv).write(to: dir.appendingPathComponent("ot.bzv"))
        try Data(u32le(0) + u32le(UInt32(stream.count)) + u32le(UInt32(block.count)))
            .write(to: dir.appendingPathComponent("ot.bzs"))
        try Data(stream).write(to: dir.appendingPathComponent("ot.bzz"))

        let module = try SwordModule(moduleDir: dir, versification: .kjv)
        let bundle = module.chapterBundle(testament: 1, book: 1, chapter: 1,
                                          includeTokens: true,
                                          includeJesusSpans: true)
        XCTAssertEqual(bundle.verses.map { $0.verse },
                       module.chapter(testament: 1, book: 1, chapter: 1).map { $0.verse })
        XCTAssertEqual(bundle.verses.map { $0.text },
                       module.chapter(testament: 1, book: 1, chapter: 1).map { $0.text })
        XCTAssertEqual(bundle.headings,
                       module.chapterHeadings(testament: 1, book: 1, chapter: 1))
        let labels = module.chapterSpeakerLabels(testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(bundle.speakerLabels.keys.sorted(), labels.keys.sorted())
        for verse in labels.keys {
            XCTAssertEqual(bundle.speakerLabels[verse]?.map { $0.text },
                           labels[verse]?.map { $0.text })
            XCTAssertEqual(bundle.speakerLabels[verse]?.map { $0.offset },
                           labels[verse]?.map { $0.offset })
        }
        let tokens = module.chapterTokensWithJesus(testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(bundle.tokens.map { $0.verse }, tokens.map { $0.verse })
        for (bundled, expected) in zip(bundle.tokens, tokens) {
            XCTAssertEqual(bundled.tokens.map { $0.text }, expected.tokens.map { $0.text })
            XCTAssertEqual(bundled.tokens.map { $0.strongs }, expected.tokens.map { $0.strongs })
            XCTAssertEqual(bundled.tokens.map { $0.isJesusSpeech },
                           expected.tokens.map { $0.isJesusSpeech })
        }
        let spans = module.chapterJesusSpans(testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(bundle.jesusSpans.keys.sorted(), spans.keys.sorted())
        for verse in spans.keys {
            XCTAssertEqual(bundle.jesusSpans[verse]?.map { $0.start },
                           spans[verse]?.map { $0.start })
            XCTAssertEqual(bundle.jesusSpans[verse]?.map { $0.end },
                           spans[verse]?.map { $0.end })
        }
        let gated = module.chapterBundle(testament: 1, book: 1, chapter: 1,
                                         includeTokens: false,
                                         includeJesusSpans: false)
        XCTAssertTrue(gated.tokens.isEmpty)
        XCTAssertTrue(gated.jesusSpans.isEmpty)
        XCTAssertEqual(gated.verses.map { $0.text }, bundle.verses.map { $0.text })

        // Commentary single parse: plain+raw rows equal
        // composing chapter(...) and chapterRaw(...).
        let rows = module.chapterPlainAndRaw(testament: 1, book: 1, chapter: 1)
        XCTAssertEqual(rows.map { $0.verse },
                       module.chapter(testament: 1, book: 1, chapter: 1).map { $0.verse })
        XCTAssertEqual(rows.map { $0.text },
                       module.chapter(testament: 1, book: 1, chapter: 1).map { $0.text })
        XCTAssertEqual(rows.map { $0.raw },
                       module.chapterRaw(testament: 1, book: 1, chapter: 1).map { $0.raw })
    }
    // LEB's form (2,437 in the module): an x-s title inside an
    // x-preverse milestone, no subType on the title itself.
    func testLEBPreverseXSTitleIsHeading() {
        let raw = "<div type=\"x-milestone\" subType=\"x-preverse\" sID=\"pv1\"/><title type=\"x-s\">The Creation</title> <div type=\"x-milestone\" subType=\"x-preverse\" eID=\"pv1\"/>In the beginning, God created"
        XCTAssertEqual(OsisPlain.sectionHeadings(from: raw).here?.text,
                       "The Creation")
        XCTAssertEqual(
            OsisPlain.plainText(from: OsisPlain.removingSectionTitles(raw)),
            "In the beginning, God created")
    }

    // A title inside a preverse milestone is a heading whatever
    // its type (or lack of one) — the milestone is the marker.
    func testPreverseTitleAnyTypeIsHeading() {
        let raw = "<div type=\"x-milestone\" subType=\"x-preverse\" sID=\"pv1\"/><title>十童女的比喻</title> <div type=\"x-milestone\" subType=\"x-preverse\" eID=\"pv1\"/>那时，天国好比十个童女"
        XCTAssertEqual(OsisPlain.sectionHeadings(from: raw).here?.text,
                       "十童女的比喻")
    }

    // ISV's ThML sechead (913), its trailing scripRef becoming
    // the heading's parallel reference.
    func testSecheadWithScripRef() {
        let raw = "<div class=\"sechead\">The Ancestry of Jesus Christ <scripRef>Luke 3:23-28</scripRef></div>This is a record of the birth"
        let heading = OsisPlain.sectionHeadings(from: raw).here
        XCTAssertEqual(heading?.text, "The Ancestry of Jesus Christ")
        XCTAssertEqual(heading?.parallelRefs.count, 1)
        XCTAssertEqual(heading?.parallelRefs.first?.display, "Luke 3:23-28")
        XCTAssertEqual(heading?.parallelRefs.first?.target,
                       ScriptureReferenceTarget(testament: 2, book: 3,
                                               chapter: 3,
                                               verses: Array(23 ... 28)))
        XCTAssertEqual(
            OsisPlain.plainText(from: OsisPlain.removingSectionTitles(raw)),
            "This is a record of the birth")
    }

    // Canonical acrostic letters are scripture text, even
    // inside a preverse milestone (KJV Psalm 119).
    func testCanonicalAcrosticStaysInText() {
        let raw = "<div type=\"x-milestone\" subType=\"x-preverse\" sID=\"pv94\"/><title canonical=\"true\" type=\"acrostic\">א ALEPH.</title> <div type=\"x-milestone\" subType=\"x-preverse\" eID=\"pv94\"/>Blessed are the undefiled"
        XCTAssertNil(OsisPlain.sectionHeadings(from: raw).here)
        XCTAssertEqual(
            OsisPlain.plainText(from: OsisPlain.removingSectionTitles(raw)),
            "א ALEPH. Blessed are the undefiled")
    }

    // The cmn parallel title beside a heading: the reference
    // parses to Luke 19:11-27 and keeps its printed form.
    func testChineseParallelReference() {
        let raw = "<div type=\"x-milestone\" subType=\"x-preverse\" sID=\"pv1\"/><title type=\"section\">按才干接受托付的比喻</title> <title type=\"parallel\">（路19·11—27） </title> <div type=\"x-milestone\" subType=\"x-preverse\" eID=\"pv1\"/>有一个贵胄往远方去"
        let heading = OsisPlain.sectionHeadings(
            from: raw, testament: 2, book: 1).here
        XCTAssertEqual(heading?.text, "按才干接受托付的比喻")
        XCTAssertEqual(heading?.parallelRefs.first?.display, "（路19·11—27）")
        XCTAssertEqual(heading?.parallelRefs.first?.target,
                       ScriptureReferenceTarget(testament: 2, book: 3,
                                               chapter: 19,
                                               verses: Array(11 ... 27)))
        let cleaned = OsisPlain.plainText(
            from: OsisPlain.removingSectionTitles(raw))
        XCTAssertEqual(cleaned, "有一个贵胄往远方去")
    }

    // A parallel title with no heading text still surfaces,
    // as a reference-only heading.
    func testParallelTitleAlone() {
        let raw = "<div type=\"x-milestone\" subType=\"x-preverse\" sID=\"pv1\"/><title type=\"parallel\">（太4·1—11；可1·12—13） </title> <div type=\"x-milestone\" subType=\"x-preverse\" eID=\"pv1\"/>当下，耶稣被圣灵引到旷野"
        let heading = OsisPlain.sectionHeadings(
            from: raw, testament: 2, book: 3).here
        XCTAssertEqual(heading?.text, "")
        XCTAssertEqual(heading?.parallelRefs.map(\.display),
                       ["（太4·1—11", "；可1·12—13）"])
        XCTAssertEqual(heading?.parallelRefs.last?.target?.book, 2)
    }

    // Chinese grammar: continuations inherit the book, a
    // bookless first item names the heading's own book, and a
    // cross-chapter range targets its starting verse.
    func testChineseParallelGrammar() {
        let refs = ScriptureReferences.parallelReferences(
            in: "（代上1·1—4；2·1—2）", contextOverallBook: 0)
        XCTAssertEqual(refs.count, 2)
        XCTAssertEqual(refs.last?.target?.overallBook, 12)
        XCTAssertEqual(refs.last?.target?.chapter, 2)
        let own = ScriptureReferences.parallelReferences(
            in: "（4·1—14·22）", contextOverallBook: 17)
        XCTAssertEqual(own.first?.target?.overallBook, 17)
        XCTAssertEqual(own.first?.target?.chapter, 4)
        XCTAssertEqual(own.first?.target?.verses, [1])
        let english = ScriptureReferences.parallelReferences(
            in: "(Luke 19:11-27)", contextOverallBook: 39)
        XCTAssertEqual(english.first?.target,
                       ScriptureReferenceTarget(testament: 2, book: 3,
                                               chapter: 19,
                                               verses: Array(11 ... 27)))
        // Chapter-only and verse-only continuations, as the
        // cmn titles write them ("（诗18）", "；21—22").
        let chapterOnly = ScriptureReferences.parallelReferences(
            in: "（诗18）", contextOverallBook: 9)
        XCTAssertEqual(chapterOnly.first?.target?.overallBook, 18)
        XCTAssertEqual(chapterOnly.first?.target?.chapter, 18)
        XCTAssertEqual(chapterOnly.first?.target?.verses, [])
        let continuation = ScriptureReferences.parallelReferences(
            in: "（赛38·1—8；21—22）", contextOverallBook: 11)
        XCTAssertEqual(continuation.last?.target?.chapter, 38)
        XCTAssertEqual(continuation.last?.target?.verses, [21, 22])
        // ISV scripRef comma continuations.
        let isv = ScriptureReferences.parallelReferences(
            in: "Luke 6:27-28, 32-36", contextOverallBook: 39)
        XCTAssertEqual(isv.first?.target?.verses,
                       [27, 28, 32, 33, 34, 35, 36])
        let unparsed = ScriptureReferences.parallelReferences(
            in: "（某处）", contextOverallBook: 0)
        XCTAssertEqual(unparsed.first?.display, "（某处）")
        XCTAssertNil(unparsed.first?.target)
    }

    // Several headings for one verse join, none is lost.
    func testMultipleHeadingsJoin() {
        let raw = "<div class=\"sechead\">First</div><div class=\"sechead\">Second</div>Verse text"
        XCTAssertEqual(OsisPlain.sectionHeadings(from: raw).here?.text,
                       "First\nSecond")
    }

    // A bracketed sub title inside a preverse milestone is a
    // speaker label (the cmn Song's 〔新娘〕), not a heading.
    func testBracketedSubTitleIsSpeakerLabel() {
        let raw = "<div type=\"x-milestone\" subType=\"x-preverse\" sID=\"pv1\"/><title canonical=\"false\" type=\"sub\">〔新娘〕 </title> <div type=\"x-milestone\" subType=\"x-preverse\" eID=\"pv1\"/>愿他用口与我亲嘴"
        XCTAssertNil(OsisPlain.sectionHeadings(from: raw).here)
        XCTAssertEqual(OsisPlain.speakerLabels(from: raw),
                       [SpeakerLabel(offset: 0, text: "〔新娘〕")])
        XCTAssertEqual(
            OsisPlain.plainText(from: OsisPlain.removingSpeakerLabels(
                OsisPlain.removingSectionTitles(raw))),
            "愿他用口与我亲嘴")
    }

    // An x-s title at an entry's tail heads the NEXT verse
    // (LEB stores 185 there), through the module reader.
    func testTrailingHeadingHeadsNextVerse() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("hdg2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let entries = [
            "In the beginning God created. <title type=\"x-s\">The Second Day</title>",
            "And God said, Let there be a firmament.",
        ]
        var block = [UInt8]()
        var offsets: [(start: Int, size: Int)] = []
        for entry in entries {
            let bytes = [UInt8](entry.utf8)
            offsets.append((start: block.count, size: bytes.count))
            block += bytes
        }
        let stream = storedZlib(block)
        var bzv = [UInt8](repeating: 0, count: 24_115 * 10)
        for (i, offset) in offsets.enumerated() {
            let o = (4 + i) * 10
            bzv.replaceSubrange(o ..< o + 4, with: u32le(0))
            bzv.replaceSubrange(o + 4 ..< o + 8, with: u32le(UInt32(offset.start)))
            bzv.replaceSubrange(o + 8 ..< o + 10, with: u16le(UInt16(offset.size)))
        }
        try Data(bzv).write(to: dir.appendingPathComponent("ot.bzv"))
        try Data(u32le(0) + u32le(UInt32(stream.count)) + u32le(UInt32(block.count)))
            .write(to: dir.appendingPathComponent("ot.bzs"))
        try Data(stream).write(to: dir.appendingPathComponent("ot.bzz"))
        let module = try SwordModule(moduleDir: dir, versification: .kjv)
        XCTAssertEqual(module.chapterHeadings(testament: 1, book: 1, chapter: 1),
                       [2: SectionHeading(text: "The Second Day")])
        XCTAssertEqual(module.verse(testament: 1, book: 1, chapter: 1, verse: 1),
                       "In the beginning God created.")
    }

}

// MARK: - REQ-RS-8: speaker labels

final class SpeakerLabelRequirementsTests: XCTestCase {
    // NASB's Song 5:1 entry shape: a preverse block holding the
    // section title and the scope (speaker) title side by side,
    // the verse text, and the NEXT verse's scope title stored
    // at this entry's tail.
    private let song5_1 = """
        <div type="x-milestone" subType="x-preverse" sID="pv1179"/><title subType="x-preverse" type="section">The Torment of Separation</title> <title subType="x-preverse" type="scope">The Groom</title> <div type="x-milestone" subType="x-preverse" eID="pv1179"/>“I have come into my garden, my sister, my bride.” <title subType="x-preverse" type="scope">The Bride</title>
        """

    func testScopeTitleIsNotASectionHeading() {
        XCTAssertEqual(OsisPlain.sectionHeadings(from: song5_1).here?.text,
                       "The Torment of Separation")
    }

    func testSpeakerLabelsExtractedWithOffsets() {
        let text = OsisPlain.plainText(from: OsisPlain.removingSpeakerLabels(
            OsisPlain.removingSectionTitles(song5_1)))
        XCTAssertEqual(text, "“I have come into my garden, my sister, my bride.”")
        // "The Groom" heads this verse; "The Bride" sat after
        // its text and heads the next verse's speech.
        XCTAssertEqual(OsisPlain.speakerLabels(from: song5_1), [
            SpeakerLabel(offset: 0, text: "The Groom"),
            SpeakerLabel(offset: text.count, text: "The Bride"),
        ])
    }

    func testSpeakerLabelsRemovedFromVerseText() {
        let cleaned = OsisPlain.plainText(from: OsisPlain.removingSpeakerLabels(
            OsisPlain.removingSectionTitles(song5_1)))
        XCTAssertFalse(cleaned.contains("The Groom"))
        XCTAssertFalse(cleaned.contains("The Bride"))
    }

    func testMidVerseSpeakerLabelOffset() {
        // A speaker change inside a verse: the label sits
        // between the two speeches, and its offset points at
        // the speech that follows it.
        let raw = "He answered, <title subType=\"x-preverse\" type=\"scope\">The Bride</title> “I am yours.”"
        let text = OsisPlain.plainText(from: OsisPlain.removingSpeakerLabels(raw))
        XCTAssertEqual(text, "He answered, “I am yours.”")
        XCTAssertEqual(OsisPlain.speakerLabels(from: raw),
                       [SpeakerLabel(offset: 13, text: "The Bride")])
    }

    // Private versions: two leading "¶…¶" segments are the
    // heading and the label, in that order.
    func testPrivateTwoSegmentsAreHeadingAndLabel() {
        let split = PrivateBible.splitPreamble(
            "¶A Section Title¶ ¶The Speaker¶ The verse text.",
            singleSegmentIsLabel: false)
        XCTAssertEqual(split.heading, "A Section Title")
        XCTAssertEqual(split.label, "The Speaker")
        XCTAssertEqual(split.text, "The verse text.")
    }

    func testPrivateLoneSegmentIsLabelWhenAllowed() {
        let split = PrivateBible.splitPreamble(
            "¶The Speaker¶ The verse text.", singleSegmentIsLabel: true)
        XCTAssertNil(split.heading)
        XCTAssertEqual(split.label, "The Speaker")
        XCTAssertEqual(split.text, "The verse text.")
    }

    func testPrivateLoneSegmentIsHeadingWhenNotAllowed() {
        let split = PrivateBible.splitPreamble(
            "¶A Section Title¶ The verse text.", singleSegmentIsLabel: false)
        XCTAssertEqual(split.heading, "A Section Title")
        XCTAssertNil(split.label)
        XCTAssertEqual(split.text, "The verse text.")
    }

    func testPrivateNoSegmentsUnchanged() {
        let split = PrivateBible.splitPreamble("Plain text.",
                                               singleSegmentIsLabel: true)
        XCTAssertNil(split.heading)
        XCTAssertNil(split.label)
        XCTAssertEqual(split.text, "Plain text.")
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

    private func u32le(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    private func u16le(_ v: UInt16) -> [UInt8] {
        [UInt8(v & 0xff), UInt8(v >> 8)]
    }

    /// A synthetic module whose OT block 0 holds the given
    /// entries back to back, indexed at the given testament
    /// indices (Genesis 1:1 is index 4 in the classic format).
    private func makeModule(entries: [(index: Int, raw: String)]) throws -> SwordModule {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spk-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var block = [UInt8]()
        var bzv = [UInt8](repeating: 0, count: 24_115 * 10)
        for entry in entries {
            let bytes = [UInt8](entry.raw.utf8)
            let o = entry.index * 10
            bzv.replaceSubrange(o ..< o + 4, with: u32le(0))
            bzv.replaceSubrange(o + 4 ..< o + 8, with: u32le(UInt32(block.count)))
            bzv.replaceSubrange(o + 8 ..< o + 10, with: u16le(UInt16(bytes.count)))
            block += bytes
        }
        let stream = storedZlib(block)
        try Data(bzv).write(to: dir.appendingPathComponent("ot.bzv"))
        try Data(u32le(0) + u32le(UInt32(stream.count)) + u32le(UInt32(block.count)))
            .write(to: dir.appendingPathComponent("ot.bzs"))
        try Data(stream).write(to: dir.appendingPathComponent("ot.bzz"))
        return try SwordModule(moduleDir: dir, versification: .kjv)
    }

    // End to end through SwordModule: a label at an entry's
    // tail is attributed to the next verse, and labels leave
    // the verse text.
    func testModuleAttributesTrailingLabelToNextVerse() throws {
        let module = try makeModule(entries: [
            (4, "<title subType=\"x-preverse\" type=\"scope\">The Groom</title> First verse text. <title subType=\"x-preverse\" type=\"scope\">The Bride</title>"),
            (5, "Second verse text."),
        ])
        XCTAssertEqual(module.verse(testament: 1, book: 1, chapter: 1, verse: 1),
                       "First verse text.")
        XCTAssertEqual(module.chapterSpeakerLabels(testament: 1, book: 1, chapter: 1),
                       [1: [SpeakerLabel(offset: 0, text: "The Groom")],
                        2: [SpeakerLabel(offset: 0, text: "The Bride")]])
    }

    // A label trailing the last verse of a chapter heads the
    // next chapter's first verse (the Psalms' "BOOK 3" shape).
    func testModuleCarriesLabelAcrossChapterBoundary() throws {
        let module = try makeModule(entries: [
            (34, "Last verse text. <title subType=\"x-preverse\" type=\"scope\">The Chorus</title>"),
            (36, "Next chapter text."),
        ])
        XCTAssertEqual(module.chapterSpeakerLabels(testament: 1, book: 1, chapter: 1),
                       [:])
        XCTAssertEqual(module.chapterSpeakerLabels(testament: 1, book: 1, chapter: 2),
                       [1: [SpeakerLabel(offset: 0, text: "The Chorus")]])
    }
}

// MARK: - REQ-AP-17: raw drivers (RawCom)

final class RawComRequirementsTests: XCTestCase {
    private func conf(_ text: String) -> ModuleInfo {
        ModuleInfo(conf: SwordConf(text: text))
    }

    // REQ-AP-17: DTN's real conf shape — RawCom, GBF source, no
    // Category / Encoding / Versification / compression lines —
    // is a renderable commentary in the raw storage format.
    func testDTNShapeIsRenderableCommentary() {
        let dtn = conf("""
            [DTN]
            DataPath=./modules/comments/rawcom/dtn/
            ModDrv=RawCom
            SourceType=GBF
            Lang=en
            Description=Darby Translation Notes
            """)
        XCTAssertTrue(dtn.isCommentary)
        XCTAssertTrue(dtn.isCommentaryRenderable)
        XCTAssertTrue(dtn.usesRawStorage)
        XCTAssertFalse(dtn.usesV4Storage)
        XCTAssertFalse(dtn.isRenderable)
    }

    // REQ-AP-17: the raw path's guards — GBF is admitted only for
    // RawCom (a zCom GBF module stays excluded), an enciphered
    // RawCom stays excluded, and a RawText Bible is raw storage
    // but not yet a listed Bible.
    func testRawComGuards() {
        let zcomGbf = conf("""
            [X]
            ModDrv=zCom
            SourceType=GBF
            CompressType=ZIP
            BlockType=BOOK
            Category=Commentaries
            Lang=en
            """)
        XCTAssertFalse(zcomGbf.isCommentaryRenderable)

        let locked = conf("""
            [Y]
            ModDrv=RawCom
            SourceType=OSIS
            CipherKey=secret
            Lang=en
            """)
        XCTAssertTrue(locked.isCommentary)
        XCTAssertFalse(locked.isCommentaryRenderable)

        let rawBible = conf("""
            [Z]
            ModDrv=RawText
            SourceType=OSIS
            Encoding=UTF-8
            Category=Biblical Texts
            Lang=en
            """)
        XCTAssertTrue(rawBible.usesRawStorage)
        XCTAssertFalse(rawBible.isRenderable)
    }

    private func u32le(_ v: UInt32) -> [UInt8] {
        [UInt8(v & 0xff), UInt8((v >> 8) & 0xff),
         UInt8((v >> 16) & 0xff), UInt8((v >> 24) & 0xff)]
    }

    private func u16le(_ v: UInt16) -> [UInt8] {
        [UInt8(v & 0xff), UInt8(v >> 8)]
    }

    /// A .vss index with `records` 6-byte entries; `filled` maps
    /// slot -> (offset, size).
    private func vss(records: Int, filled: [Int: (Int, Int)]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: records * 6)
        for (slot, range) in filled {
            out.replaceSubrange(slot * 6 ..< slot * 6 + 4, with: u32le(UInt32(range.0)))
            out.replaceSubrange(slot * 6 + 4 ..< slot * 6 + 6, with: u16le(UInt16(range.1)))
        }
        return out
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("raw-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // REQ-AP-17: a raw module opens and its entries read back —
    // rawVerse verbatim, verse() with GBF tags stripped; verses
    // without an entry (and slots past the index) read as absent.
    func testRawModuleReadsEntries() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e1 = "1:1\n  God (a-4)\n  Heb. <FI>Elohim<Fi>, the plural."
        let e2 = "1:2\n  waste (b-5)\n  See Isa. 34.11; 45.18."
        let data = [UInt8]((e1 + e2).utf8)
        // Slots 0-3 are the heading slots; Genesis 1:1 is slot 4.
        try Data(vss(records: 6, filled: [4: (0, e1.count), 5: (e1.count, e2.count)]))
            .write(to: dir.appendingPathComponent("ot.vss"))
        try Data(data).write(to: dir.appendingPathComponent("ot"))

        let module = try SwordModule(moduleDir: dir, versification: .kjv, format: .raw)
        XCTAssertEqual(module.rawVerse(testament: 1, book: 1, chapter: 1, verse: 1), e1)
        XCTAssertEqual(module.rawVerse(testament: 1, book: 1, chapter: 1, verse: 2), e2)
        let plain = module.verse(testament: 1, book: 1, chapter: 1, verse: 1)
        XCTAssertTrue(plain?.contains("Elohim") ?? false)
        XCTAssertFalse(plain?.contains("<FI>") ?? true)
        XCTAssertNil(module.verse(testament: 1, book: 1, chapter: 1, verse: 3))
        XCTAssertEqual(module.chapter(testament: 1, book: 1, chapter: 1).count, 2)
        XCTAssertEqual(module.chapter(testament: 2, book: 1, chapter: 1).count, 0)
    }

    // REQ-AP-17 + REQ-AP-15: an NT-only raw module opens with
    // the OT reading as empty.
    func testRawNTOnlyModuleOpens() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let e = "1:11\n  away (a-14) In those days conquerors transported conquered nations."
        // Matthew 1:11 is NT slot 14.
        try Data(vss(records: 15, filled: [14: (0, e.count)]))
            .write(to: dir.appendingPathComponent("nt.vss"))
        try Data([UInt8](e.utf8)).write(to: dir.appendingPathComponent("nt"))

        let module = try SwordModule(moduleDir: dir, versification: .kjv, format: .raw)
        XCTAssertEqual(module.rawVerse(testament: 2, book: 1, chapter: 1, verse: 11), e)
        XCTAssertNil(module.rawVerse(testament: 1, book: 1, chapter: 1, verse: 1))
    }

    // REQ-AP-17: a half-present testament (index without data)
    // is corruption, and a .vss whose size isn't a multiple of
    // the 6-byte stride is a corrupt index.
    func testRawCorruptShapesThrow() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(vss(records: 6, filled: [:])).write(to: dir.appendingPathComponent("ot.vss"))
        XCTAssertThrowsError(try SwordModule(moduleDir: dir, versification: .kjv, format: .raw))

        let dir2 = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir2) }
        try Data([UInt8](repeating: 0, count: 7)).write(to: dir2.appendingPathComponent("ot.vss"))
        try Data().write(to: dir2.appendingPathComponent("ot"))
        XCTAssertThrowsError(try SwordModule(moduleDir: dir2, versification: .kjv, format: .raw))
    }
}

// MARK: - REQ-BK-6: module packages for manual backup

final class ModulePackageBackupRequirementsTests: XCTestCase {
    // The standard CRC-32 check value.
    func testCRC32CheckValue() {
        XCTAssertEqual(ZipWriter.crc32(Array("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(ZipWriter.crc32([]), 0)
    }

    // What the writer produces, the reader (used by ModuleStore.install)
    // reads back, byte for byte.
    func testWriterOutputIsReadByZipReader() throws {
        var w = ZipWriter()
        let conf = Array("[KJV]\nDataPath=./modules/texts/ztext/kjv/\n".utf8)
        let blob = (0 ..< 5000).map { UInt8(truncatingIfNeeded: $0 &* 31) }
        try w.add(name: "mods.d/kjv.conf", data: conf)
        try w.add(name: "modules/texts/ztext/kjv/ot.bzs", data: blob)
        try w.add(name: "modules/texts/ztext/kjv/empty", data: [])
        let zip = try w.finish()
        let reader = try ZipReader(data: zip)
        XCTAssertEqual(reader.entries.map { $0.name },
                       ["mods.d/kjv.conf", "modules/texts/ztext/kjv/ot.bzs",
                        "modules/texts/ztext/kjv/empty"])
        XCTAssertEqual(try reader.data(for: reader.entry(named: "mods.d/kjv.conf")!), conf)
        XCTAssertEqual(try reader.data(for: reader.entry(named: "modules/texts/ztext/kjv/ot.bzs")!), blob)
        XCTAssertEqual(try reader.data(for: reader.entry(named: "modules/texts/ztext/kjv/empty")!), [])
    }

    func testNonASCIINamesSurvive() throws {
        var w = ZipWriter()
        try w.add(name: "mods.d/和合本.conf", data: [1, 2, 3])
        let reader = try ZipReader(data: try w.finish())
        XCTAssertEqual(reader.entries.first?.name, "mods.d/和合本.conf")
    }

    func testEmptyArchiveIsValid() throws {
        let reader = try ZipReader(data: try ZipWriter().finish())
        XCTAssertTrue(reader.entries.isEmpty)
    }

    func testEmptyNameIsRejected() {
        var w = ZipWriter()
        XCTAssertThrowsError(try w.add(name: "", data: [1])) {
            XCTAssertEqual($0 as? ZipWriteError, .emptyName)
        }
    }

    // A module folder packs with paths relative to it (the layout of a
    // CrossWire package), sorted, and unpacks to the same files.
    func testArchiveOfAModuleFolderUsesRelativePaths() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory
            .appendingPathComponent("zipw-\(UUID().uuidString)", isDirectory: true)
        let mod = root.appendingPathComponent("KJV", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let files: [String: [UInt8]] = [
            "mods.d/kjv.conf": Array("[KJV]\n".utf8),
            "modules/texts/ztext/kjv/ot.bzv": [9, 8, 7],
            "modules/texts/ztext/kjv/nt.bzs": [6, 5],
        ]
        for (path, bytes) in files {
            let url = mod.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(),
                                   withIntermediateDirectories: true)
            try Data(bytes).write(to: url)
        }
        let zip = try ZipWriter.archive(directory: mod)
        let reader = try ZipReader(data: zip)
        XCTAssertEqual(reader.entries.map { $0.name },
                       files.keys.sorted())
        for entry in reader.entries {
            XCTAssertEqual(try reader.data(for: entry), files[entry.name])
        }
    }

    func testArchiveOfAMissingFolderIsEmpty() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-such-\(UUID().uuidString)")
        let reader = try ZipReader(data: try ZipWriter.archive(directory: missing))
        XCTAssertTrue(reader.entries.isEmpty)
    }
}

// MARK: - REQ-HL: Highlights

final class HighlightRequirementsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000)
    private let t1 = Date(timeIntervalSince1970: 2_000)
    private let t2 = Date(timeIntervalSince1970: 3_000)

    private func highlight(_ start: Int, _ end: Int,
                           chapter: Int = 3, version: String = "KJV",
                           at time: Date) -> Highlight {
        Highlight(testament: 2, book: 1, chapter: chapter,
                  startVerse: start, endVerse: end,
                  version: version, createdAt: time)
    }

    // REQ-HL-3: a highlight records its passage, the version it
    // was made in, and its time; a reversed range normalizes.
    func testHighlightRecord() {
        let h = Highlight(testament: 1, book: 40, chapter: 28,
                          startVerse: 20, endVerse: 18,
                          version: "ChiUns", createdAt: t0)
        XCTAssertEqual(h.startVerse, 18)
        XCTAssertEqual(h.endVerse, 20)
        XCTAssertEqual(h.verses, 18 ... 20)
        XCTAssertEqual(h.version, "ChiUns")
        XCTAssertEqual(h.createdAt, t0)
        XCTAssertTrue(h.isAt(testament: 1, book: 40, chapter: 28))
        XCTAssertFalse(h.isAt(testament: 1, book: 40, chapter: 27))
        XCTAssertTrue(h.covers(19))
        XCTAssertFalse(h.covers(21))
    }

    // REQ-HL-3: adding to an empty list and adding apart ranges
    // keeps separate entries.
    func testAddingSeparateRanges() {
        var list = HighlightLogic.adding(highlight(1, 2, at: t0), to: [])
        XCTAssertEqual(list.count, 1)
        list = HighlightLogic.adding(highlight(5, 5, at: t1), to: list)
        XCTAssertEqual(list.count, 2)
        // A different chapter never merges.
        list = HighlightLogic.adding(highlight(1, 2, chapter: 4, at: t2),
                                     to: list)
        XCTAssertEqual(list.count, 3)
    }

    // REQ-HL-3: overlapping and touching ranges merge into one
    // span that keeps the earliest entry's time and version.
    func testAddingMergesOverlapAndTouch() {
        var list = HighlightLogic.adding(
            highlight(3, 5, version: "KJV", at: t0), to: [])
        list = HighlightLogic.adding(
            highlight(5, 8, version: "ASV", at: t1), to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].verses, 3 ... 8)
        XCTAssertEqual(list[0].createdAt, t0)
        XCTAssertEqual(list[0].version, "KJV")
        // Adjacent (touching) ranges merge too.
        list = HighlightLogic.adding(highlight(9, 9, at: t2), to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].verses, 3 ... 9)
    }

    // REQ-HL-3: a new range bridging two spans folds all three
    // into one.
    func testAddingBridgesTwoSpans() {
        var list = HighlightLogic.adding(highlight(1, 2, at: t0), to: [])
        list = HighlightLogic.adding(highlight(6, 7, at: t1), to: list)
        list = HighlightLogic.adding(highlight(3, 5, at: t2), to: list)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].verses, 1 ... 7)
        XCTAssertEqual(list[0].createdAt, t0)
    }

    // REQ-HL-2: the highlighted verses of a chapter are the union
    // of its highlights, whatever version they were made in;
    // other chapters contribute nothing.
    func testHighlightedVerses() {
        let list = [highlight(2, 3, version: "KJV", at: t0),
                    highlight(5, 5, version: "ChiUns", at: t1),
                    highlight(9, 10, chapter: 4, at: t2)]
        XCTAssertEqual(
            HighlightLogic.highlightedVerses(in: list, testament: 2,
                                             book: 1, chapter: 3),
            [2, 3, 5])
        XCTAssertTrue(
            HighlightLogic.highlightedVerses(in: [], testament: 2,
                                             book: 1, chapter: 3).isEmpty)
    }

    // REQ-HL-2: a highlighted verse's number prefix takes the
    // Jesus-speech background only when the verse's first
    // character is Jesus speech (a span starting at offset 0);
    // a verse opening in narration keeps the yellow head, and
    // an empty span at 0 is not speech.
    func testNumberPrefixUsesSpeechBackground() {
        XCTAssertTrue(HighlightLogic.numberPrefixUsesSpeechBackground(
            spans: [(start: 0, end: 12), (start: 20, end: 25)]))
        XCTAssertFalse(HighlightLogic.numberPrefixUsesSpeechBackground(
            spans: [(start: 6, end: 12)]))
        XCTAssertFalse(HighlightLogic.numberPrefixUsesSpeechBackground(
            spans: []))
        XCTAssertFalse(HighlightLogic.numberPrefixUsesSpeechBackground(
            spans: [(start: 0, end: 0)]))
    }

    // REQ-HL-4: removal is by id; unknown ids change nothing.
    func testRemoving() {
        let a = highlight(1, 1, at: t0)
        let b = highlight(3, 3, at: t1)
        XCTAssertEqual(HighlightLogic.removing(id: a.id, from: [a, b]), [b])
        XCTAssertEqual(HighlightLogic.removing(id: UUID(), from: [a, b]),
                       [a, b])
    }

    // REQ-HL-1: unhighlighting removes exactly the chosen verses:
    // a covered span disappears, an edge overlap shrinks the span,
    // a middle cut splits it in two, and other chapters and
    // untouched spans are left alone.
    func testSubtractingVerses() {
        // Full coverage removes the highlight.
        XCTAssertEqual(
            HighlightLogic.subtracting(verses: [2, 3], testament: 2,
                                       book: 1, chapter: 3,
                                       from: [highlight(2, 3, at: t0)]),
            [])
        // Edge overlaps shrink.
        var out = HighlightLogic.subtracting(
            verses: [1, 2], testament: 2, book: 1, chapter: 3,
            from: [highlight(1, 4, at: t0)])
        XCTAssertEqual(out.map { $0.verses }, [3 ... 4])
        out = HighlightLogic.subtracting(
            verses: [4, 5], testament: 2, book: 1, chapter: 3,
            from: [highlight(1, 4, at: t0)])
        XCTAssertEqual(out.map { $0.verses }, [1 ... 3])
        // A middle cut splits; both pieces keep version and time,
        // and the earlier piece keeps the original id.
        let original = highlight(1, 5, version: "ChiUns", at: t0)
        out = HighlightLogic.subtracting(
            verses: [3], testament: 2, book: 1, chapter: 3,
            from: [original])
        XCTAssertEqual(out.map { $0.verses }, [1 ... 2, 4 ... 5])
        XCTAssertEqual(out[0].id, original.id)
        XCTAssertTrue(out.allSatisfy {
            $0.version == "ChiUns" && $0.createdAt == t0
        })
        // No overlap and an empty removal set change nothing; a
        // removal aimed at another chapter leaves this one alone
        // and shrinks only its own target.
        let other = highlight(7, 8, chapter: 4, at: t0)
        let list = [original, other]
        XCTAssertEqual(
            HighlightLogic.subtracting(verses: [10], testament: 2,
                                       book: 1, chapter: 3, from: list),
            list)
        XCTAssertEqual(
            HighlightLogic.subtracting(verses: [], testament: 2,
                                       book: 1, chapter: 3, from: list),
            list)
        XCTAssertEqual(
            HighlightLogic.subtracting(verses: [8], testament: 2,
                                       book: 1, chapter: 4, from: list)
                .map { $0.verses },
            [1 ... 5, 7 ... 7])
    }

    // REQ-HL-1: a selection becomes one highlight per contiguous
    // run.
    func testRunsOfSelection() {
        XCTAssertEqual(HighlightLogic.runs(of: [5, 1, 3, 2]),
                       [1 ... 3, 5 ... 5])
        XCTAssertEqual(HighlightLogic.runs(of: [7]), [7 ... 7])
        XCTAssertEqual(HighlightLogic.runs(of: []), [])
    }

    // REQ-HL-4 (Book sub-tab): the active book's highlights,
    // grouped by chapter ascending and ordered by verse within
    // a chapter; other books contribute nothing.
    func testBookGroups() {
        let list = [highlight(10, 10, chapter: 5, at: t0),
                    highlight(2, 3, chapter: 5, at: t1),
                    highlight(7, 7, chapter: 2, at: t2),
                    Highlight(testament: 2, book: 2, chapter: 1,
                              startVerse: 1, endVerse: 1,
                              version: "KJV", createdAt: t0)]
        let groups = HighlightLogic.bookGroups(in: list,
                                               testament: 2, book: 1)
        XCTAssertEqual(groups.map(\.chapter), [2, 5])
        XCTAssertEqual(groups[0].highlights.map(\.startVerse), [7])
        XCTAssertEqual(groups[1].highlights.map(\.startVerse), [2, 10])
    }

    private func availability(_ recents: Bool, _ book: Bool)
        -> HighlightsTabLogic.Availability {
        HighlightsTabLogic.Availability(recents: recents, book: book)
    }

    // REQ-HL-4: the bar has exactly two sub-tabs, Recents and
    // Book — the Chapter sub-tab was removed (Nov 21, 2026).
    func testHighlightsSubTabSetIsRecentsAndBook() {
        XCTAssertEqual(HighlightsSubTab.allCases, [.recents, .book])
        XCTAssertEqual(HighlightsSubTab.allCases.map(\.label),
                       ["Recents", "Book"])
    }

    // REQ-HL-4: the sub-tab bar shows exactly the sub-tabs that
    // have highlights.
    func testHighlightsVisibleTabs() {
        XCTAssertEqual(
            HighlightsTabLogic.visibleTabs(availability(true, true)),
            [.recents, .book])
        XCTAssertEqual(
            HighlightsTabLogic.visibleTabs(availability(true, false)),
            [.recents])
        XCTAssertEqual(
            HighlightsTabLogic.visibleTabs(availability(false, false)),
            [])
    }

    // REQ-HL-4: a hidden selection falls back to the nearest
    // visible sub-tab; nothing visible resolves to nil.
    func testHighlightsResolvedTab() {
        let a = availability(true, false)
        XCTAssertEqual(
            HighlightsTabLogic.resolved(selected: .recents, availability: a),
            .recents)
        XCTAssertEqual(
            HighlightsTabLogic.resolved(selected: .book, availability: a),
            .recents)
        XCTAssertNil(HighlightsTabLogic.resolved(
            selected: .recents, availability: availability(false, false)))
    }
}

// MARK: - Red letters (REQ-RL-1)

final class RedLetterRequirementsTests: XCTestCase {

    private func spanText(_ osis: String, _ span: (start: Int, end: Int)) -> String {
        let plain = OsisPlain.plainText(from: osis)
        let a = plain.index(plain.startIndex, offsetBy: span.start)
        let b = plain.index(plain.startIndex, offsetBy: span.end)
        return String(plain[a ..< b])
    }

    /// REQ-RL-1: a <q who="Jesus"> span is located in the verse's
    /// plain text, exactly covering the spoken words.
    func testJesusSpanFromTags() {
        let osis = """
            <verse osisID="Matt.3.15">But <w lemma="strong:G2424">Jesus</w> answering \
            said unto him, <q marker="" who="Jesus"><w lemma="strong:G863">Suffer</w> \
            it to be so now: for thus it becometh us to fulfil all \
            righteousness.</q> Then he suffered him.</verse>
            """
        let spans = OsisRedLetter.jesusSpans(in: osis)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spanText(osis, spans[0]),
                       "Suffer it to be so now: for thus it becometh us to fulfil all righteousness.")
    }

    /// REQ-RL-1: another speaker's untagged quotation in the same
    /// verse is not marked; only Jesus's is.
    func testOnlyJesusQuoteIsMarked() {
        let osis = """
            <verse osisID="Matt.4.4">And the tempter said, <q marker="">If thou be \
            the Son of God, command that these stones be made bread.</q> But he \
            answered and said, <q marker="" who="Jesus">It is written, Man shall \
            not live by bread alone.</q></verse>
            """
        let spans = OsisRedLetter.jesusSpans(in: osis)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spanText(osis, spans[0]),
                       "It is written, Man shall not live by bread alone.")
    }

    /// REQ-RL-1: a quotation nested inside Jesus's words (the
    /// Scripture he cites) stays part of his speech — one span.
    func testNestedQuoteStaysInsideJesusSpan() {
        let osis = """
            <verse osisID="Matt.4.7">Jesus said unto him, <q marker="" who="Jesus">It \
            is written again, <q marker="">Thou shalt not tempt the Lord thy \
            God.</q></q></verse>
            """
        let spans = OsisRedLetter.jesusSpans(in: osis)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spanText(osis, spans[0]),
                       "It is written again, Thou shalt not tempt the Lord thy God.")
    }

    /// REQ-RL-1: no speaker tags (the ChiUns shape) — no spans,
    /// even though the text itself contains speech.
    func testNoSpeechTagsYieldNoSpans() {
        let osis = """
            <verse osisID="Matt.3.15">耶穌回答說、你們暫且容許我吧。</verse>
            """
        XCTAssertEqual(OsisRedLetter.jesusSpans(in: osis).count, 0)
    }

    /// REQ-RL-1: a speech covering the whole verse spans it fully.
    func testWholeVerseSpeech() {
        let osis = """
            <verse osisID="Matt.5.3"><q marker="" who="Jesus">Blessed are the poor \
            in spirit: for theirs is the kingdom of heaven.</q></verse>
            """
        let plain = OsisPlain.plainText(from: osis)
        let spans = OsisRedLetter.jesusSpans(in: osis)
        XCTAssertEqual(spans.count, 1)
        XCTAssertEqual(spans[0].start, 0)
        XCTAssertEqual(spans[0].end, plain.count)
    }

    /// REQ-RL-1: in Strong's mode the tokens inside the speech
    /// carry the Jesus flag; narration tokens do not; the plain
    /// tokenizer never flags.
    func testTokensFlagJesusSpeech() {
        let osis = """
            <verse osisID="Matt.3.15">But <w lemma="strong:G2424">Jesus</w> answering \
            said unto him, <q marker="" who="Jesus"><w lemma="strong:G863">Suffer</w> \
            it to be so now.</q> Then he suffered him.</verse>
            """
        let tokens = OsisTokens.tokensWithStrongsAndJesus(from: osis)
        XCTAssertEqual(tokens.map(\.text).joined(), OsisPlain.plainText(from: osis))
        let suffer = tokens.first { $0.text.contains("Suffer") }
        XCTAssertEqual(suffer?.isJesusSpeech, true)
        XCTAssertEqual(suffer?.strongs, ["G863"])
        let jesusName = tokens.first { $0.text.contains("Jesus") }
        XCTAssertEqual(jesusName?.isJesusSpeech, false)
        let plainTokens = OsisTokens.tokensWithStrongs(from: osis)
        XCTAssertTrue(plainTokens.allSatisfy { !$0.isJesusSpeech })
    }
}

// MARK: - Whitespace sanitization (REQ-RS-6)

final class WhitespaceSanitizationTests: XCTestCase {

    /// REQ-RS-6: a space between two CJK letters never prints,
    /// except the reverence space before 神 (next test).
    func testSpaceBetweenCJKLettersRemoved() {
        XCTAssertEqual(OsisPlain.sanitized("耶稣 基督 的 家谱"),
                       "耶稣基督的家谱")
        XCTAssertEqual(OsisPlain.sanitized("看见 神的灵 彷佛鸽子降下"),
                       "看见 神的灵彷佛鸽子降下")
    }

    /// REQ-RS-6: the single space before 神 is correct and always
    /// prints — between letters (Matt 3:16's real shape) and after
    /// punctuation alike. In ChiUns every space in the Bible
    /// (3,841, measured) is this space.
    func testReverenceSpaceBeforeShenPreserved() {
        let matt316 = "他就看见 神的灵彷佛鸽子降下，落在他身上。"
        XCTAssertEqual(OsisPlain.sanitized(matt316), matt316)
        XCTAssertEqual(OsisPlain.sanitized("因为 神爱世人"), "因为 神爱世人")
        XCTAssertEqual(OsisPlain.sanitized("起初， 神创造天地。"), "起初， 神创造天地。")
    }

    /// REQ-RS-6: no space next to CJK punctuation either.
    func testSpacesAroundCJKPunctuationRemoved() {
        XCTAssertEqual(OsisPlain.sanitized("耶稣回答说： 「你暂且许我。」 于是约翰许了他。"),
                       "耶稣回答说：「你暂且许我。」于是约翰许了他。")
        XCTAssertEqual(OsisPlain.sanitized("尽诸般的义 。"), "尽诸般的义。")
    }

    /// REQ-RS-6: runs collapse and the ends trim, in any script.
    func testCollapseAndTrim() {
        XCTAssertEqual(OsisPlain.sanitized("  In   the\tbeginning  "),
                       "In the beginning")
        XCTAssertEqual(OsisPlain.sanitized("  耶稣  基督  "), "耶稣基督")
    }

    /// REQ-RS-6: Latin text is otherwise untouched — word spaces,
    /// an opening quote's space, and French-style space before
    /// ';' all stay.
    func testLatinSpacingUntouched() {
        let genesis = "In the beginning God created the heavens and the earth."
        XCTAssertEqual(OsisPlain.sanitized(genesis), genesis)
        let speech = "But he answered and said, \"It is written, Man shall not live by bread alone.\""
        XCTAssertEqual(OsisPlain.sanitized(speech), speech)
        XCTAssertEqual(OsisPlain.sanitized("mot ; mot"), "mot ; mot")
        // Characters shared with Latin typography keep their spaces.
        XCTAssertEqual(OsisPlain.sanitized("a word — another"), "a word — another")
    }

    /// REQ-RS-6: no space before closing punctuation; a closing
    /// quote hugs the word before it.
    func testSpaceBeforeClosingPunctuationRemoved() {
        XCTAssertEqual(OsisPlain.sanitized("fulfil all righteousness . \" Then"),
                       "fulfil all righteousness.\" Then")
        XCTAssertEqual(OsisPlain.sanitized("word , word"), "word, word")
        XCTAssertEqual(OsisPlain.sanitized("(word )"), "(word)")
    }

    /// REQ-RS-6: sanitizing is idempotent, and plain text from
    /// markup comes out sanitized (the reader's funnel).
    func testIdempotentAndAppliedInPlainText() {
        let messy = "看见 神 。 \"Suffer it . \" Then"
        let once = OsisPlain.sanitized(messy)
        XCTAssertEqual(OsisPlain.sanitized(once), once)
        let osis = "<verse osisID=\"Matt.3.16\">他就看见 <w>神的灵</w> 彷佛鸽子降下</verse>"
        XCTAssertEqual(OsisPlain.plainText(from: osis), "他就看见 神的灵彷佛鸽子降下")
        let english = "<verse osisID=\"Gen.1.1\">In the beginning God created the heaven and the earth.</verse>"
        XCTAssertEqual(OsisPlain.plainText(from: english),
                       "In the beginning God created the heaven and the earth.")
    }

    // MARK: - REQ-BK-7: manual export/import carries private versions

    private func bk7Bible(id: String, name: String, verse: String) -> PrivateBible {
        PrivateBible(id: id, name: name, language: "en",
                     books: [PrivateBible.PrivateBook(name: "Genesis",
                                                      chapters: [[verse]])])
    }

    private func bk7Dir(_ label: String) -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gw-bk7-\(label)-\(UUID().uuidString)",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
        return dir
    }

    /// Export writes the private version as a plain .json that loads
    /// back with its text intact.
    func testExportCopiesIncludePrivateVersions() throws {
        let source = bk7Dir("src"), dest = bk7Dir("dst")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: dest)
        }
        try PrivateBibleStore.save(
            bk7Bible(id: "TestVer", name: "Test Version", verse: "In the beginning"),
            into: source)
        let count = try PrivateBibleStore.exportCopies(from: source, to: dest)
        XCTAssertEqual(count, 1)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dest.appendingPathComponent("TestVer.json").path))
        let restored = PrivateBibleStore.loadAll(in: dest)
        XCTAssertEqual(restored.map { $0.id }, ["TestVer"])
        XCTAssertEqual(restored.first?.verse(book: 1, chapter: 1, verse: 1),
                       "In the beginning")
    }

    /// Restore installs a version once; a second restore of the same
    /// file skips it as already installed.
    func testRestoreCopiesSkipsInstalledVersions() throws {
        let exportDir = bk7Dir("exp"), home = bk7Dir("home")
        defer {
            try? FileManager.default.removeItem(at: exportDir)
            try? FileManager.default.removeItem(at: home)
        }
        try PrivateBibleStore.save(
            bk7Bible(id: "TestVer", name: "Test Version", verse: "v1"),
            into: exportDir)
        let file = exportDir.appendingPathComponent("TestVer.json")
        let first = PrivateBibleStore.restoreCopies(from: [file], into: home)
        XCTAssertEqual(first.restored, 1)
        XCTAssertEqual(first.skipped, 0)
        XCTAssertEqual(PrivateBibleStore.loadAll(in: home).map { $0.id },
                       ["TestVer"])
        let second = PrivateBibleStore.restoreCopies(from: [file], into: home)
        XCTAssertEqual(second.restored, 0)
        XCTAssertEqual(second.skipped, 1)
    }

    /// With a stale .json.gz shadow beside a newer .json of the same
    /// version, the export carries the newest copy, not the shadow.
    func testExportCopiesUseNewestShadowCopy() throws {
        let source = bk7Dir("src"), dest = bk7Dir("dst")
        defer {
            try? FileManager.default.removeItem(at: source)
            try? FileManager.default.removeItem(at: dest)
        }
        let oldData = try JSONEncoder().encode(
            bk7Bible(id: "TestVer", name: "Old Name", verse: "old text"))
        let gz = try XCTUnwrap(PrivateBibleStore.zlibCompressed(oldData))
        let gzURL = source.appendingPathComponent("TestVer.json.gz")
        try gz.write(to: gzURL)
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -3600)],
            ofItemAtPath: gzURL.path)
        try PrivateBibleStore.save(
            bk7Bible(id: "TestVer", name: "New Name", verse: "new text"),
            into: source)
        let count = try PrivateBibleStore.exportCopies(from: source, to: dest)
        XCTAssertEqual(count, 1)
        let restored = PrivateBibleStore.loadAll(in: dest)
        XCTAssertEqual(restored.first?.name, "New Name")
        XCTAssertEqual(restored.first?.verse(book: 1, chapter: 1, verse: 1),
                       "new text")
    }

    /// The zlib helpers round-trip on every platform: bytes written
    /// by `zlibCompressed` load back through the .json.gz path. (On
    /// Linux this exercises the stored-block writer and Inflate;
    /// NSData's compression API does not exist there.)
    func testZlibCompressedPrivateBibleLoadsBack() throws {
        let dir = bk7Dir("gz")
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = try JSONEncoder().encode(
            bk7Bible(id: "GzVer", name: "Gz Version", verse: "gz text"))
        let gz = try XCTUnwrap(PrivateBibleStore.zlibCompressed(data))
        XCTAssertEqual(PrivateBibleStore.zlibDecompressed(gz), data)
        try gz.write(to: dir.appendingPathComponent("GzVer.json.gz"))
        let loaded = PrivateBibleStore.loadAll(in: dir)
        XCTAssertEqual(loaded.map { $0.id }, ["GzVer"])
        XCTAssertEqual(loaded.first?.verse(book: 1, chapter: 1, verse: 1),
                       "gz text")
    }

    /// loadAll caches decoded Bibles per folder, but any
    /// file change (replace, delete) invalidates by
    /// fingerprint — never a stale copy.
    func testLoadAllCacheInvalidatesOnChange() throws {
        let dir = bk7Dir("cache")
        defer { try? FileManager.default.removeItem(at: dir) }
        try PrivateBibleStore.save(
            bk7Bible(id: "CacheVer", name: "First", verse: "one"),
            into: dir)
        XCTAssertEqual(PrivateBibleStore.loadAll(in: dir).first?.name,
                       "First")
        XCTAssertEqual(PrivateBibleStore.loadAll(in: dir).first?.name,
                       "First")
        try PrivateBibleStore.save(
            bk7Bible(id: "CacheVer", name: "Second Longer",
                     verse: "two two"),
            into: dir)
        XCTAssertEqual(PrivateBibleStore.loadAll(in: dir).first?.name,
                       "Second Longer")
        try FileManager.default.removeItem(
            at: dir.appendingPathComponent("CacheVer.json"))
        XCTAssertTrue(PrivateBibleStore.loadAll(in: dir).isEmpty)
    }
}

// MARK: - LRUCache (review P2/P3)

final class LRUCacheTests: XCTestCase {
    func testEvictsLeastRecentlyUsedOnly() {
        var cache = LRUCache<String, Int>(capacity: 3)
        cache.set(1, forKey: "a")
        cache.set(2, forKey: "b")
        cache.set(3, forKey: "c")
        XCTAssertEqual(cache.value(forKey: "a"), 1) // a now newest
        cache.set(4, forKey: "d") // evicts b, not everything
        XCTAssertEqual(cache.count, 3)
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.value(forKey: "a"), 1)
        XCTAssertEqual(cache.value(forKey: "c"), 3)
        XCTAssertEqual(cache.value(forKey: "d"), 4)
    }

    func testUpdateRefreshesRecencyAndRemoveWorks() {
        var cache = LRUCache<String, Int>(capacity: 2)
        cache.set(1, forKey: "a")
        cache.set(2, forKey: "b")
        cache.set(10, forKey: "a")
        cache.set(3, forKey: "c") // evicts b
        XCTAssertNil(cache.value(forKey: "b"))
        XCTAssertEqual(cache.value(forKey: "a"), 10)
        cache.removeValue(forKey: "a")
        XCTAssertNil(cache.value(forKey: "a"))
        XCTAssertEqual(cache.count, 1)
    }
}

// MARK: - Bookmark target (Dec 23, 2026 regression)

final class BookmarkTargetTests: XCTestCase {
    func testEmptySelectionTargetsChapter() {
        XCTAssertNil(BookmarkTargetLogic.bookmarkTarget(
            selectedVerses: []))
    }

    func testSingleSelectionTargetsThatVerse() {
        XCTAssertEqual(BookmarkTargetLogic.bookmarkTarget(
            selectedVerses: [6]), 6)
    }

    func testMultipleSelectionTargetsFirstVerse() {
        XCTAssertEqual(BookmarkTargetLogic.bookmarkTarget(
            selectedVerses: [9, 6]), 6)
    }
}

// MARK: - Commentary formatting (Dec 23, 2026)

final class CommentaryFormattingTests: XCTestCase {
    func testMHCQuoteNoteAndPoints() {
        let text = "6 In the house of the righteous is much "
            + "treasure: but in the revenues of the wicked is "
            + "trouble. Note, 1. Where righteousness is riches "
            + "are. 2. God blesses the habitation of the just."
        let plan = CommentaryFormatting.plan(for: text)
        XCTAssertEqual(plan.italic?.lowerBound, 0)
        XCTAssertEqual(plan.bold.count, 3) // Note, 1. 2.
        XCTAssertEqual(plan.breaks.count, 3)
        let chars = Array(text)
        XCTAssertEqual(String(chars[plan.bold[0]]), "Note,")
        XCTAssertEqual(String(chars[plan.bold[1]]), "1.")
        XCTAssertEqual(String(chars[plan.bold[2]]), "2.")
    }

    func testNonSequentialNumbersIgnored() {
        let text = "Verse 6. Treasure. See Proverbs 15:6. "
            + "Compare 3. Something else entirely here."
        let plan = CommentaryFormatting.plan(for: text)
        XCTAssertTrue(plan.bold.isEmpty)
        XCTAssertNil(plan.italic)
    }

    func testRangeEntryHeadingAndVerses() {
        let text = "The Parable of the Marriage Feast. "
            + "1 And Jesus answered and spake unto them "
            + "again by parables, and said, 2 The kingdom "
            + "of heaven is like unto a certain king, "
            + "3 And sent forth his servants to call them. "
            + "Note, The feast is prepared."
        let plan = CommentaryFormatting.plan(for: text)
        let chars = Array(text)
        XCTAssertEqual(
            String(chars[plan.bold[0]]),
            "The Parable of the Marriage Feast.")
        // Breaks before 1, 2, 3 and Note.
        XCTAssertEqual(plan.breaks.count, 4)
        XCTAssertEqual(
            plan.italic.map { String(chars[$0].prefix(1)) }, "1")
    }

    func testRomanSectionsAndPointRestart() {
        let text = "I. The feast is prepared. 1. First "
            + "point here. 2. Second point here. "
            + "II. Gospel calls are represented by an "
            + "invitation, Prov. ix. 4, 5. Now, 1. The "
            + "guests are called. 2. They are bidden."
        let plan = CommentaryFormatting.plan(for: text)
        let chars = Array(text)
        let bolded = plan.bold.map { String(chars[$0]) }
        XCTAssertEqual(
            bolded, ["I.", "1.", "2.", "II.", "1.", "2."])
        XCTAssertEqual(plan.breaks.count, 5)
    }

    func testParenthesizedPoints() {
        let text = "Observe here (1) The call is gracious. "
            + "(2) The refusal is sinful. (3) The judgment "
            + "is sure."
        let plan = CommentaryFormatting.plan(for: text)
        let chars = Array(text)
        XCTAssertEqual(
            plan.bold.map { String(chars[$0]) },
            ["(1)", "(2)", "(3)"])
        XCTAssertEqual(plan.breaks.count, 3)
    }

    // MHC's actual parenthesized form carries the period
    // inside: (1.) (2.) — 14,730 occurrences (census
    // Dec 23, 2026), previously zero hits.
    func testParenthesizedPointsWithPeriod() {
        let text = "Note, here, (1.) We were none of us "
            + "sent into the world to be idle. (2.) We "
            + "were sent to work. (3.) The work is sure."
        let plan = CommentaryFormatting.plan(for: text)
        let chars = Array(text)
        XCTAssertEqual(
            plan.bold.map { String(chars[$0]) },
            ["(1.)", "(2.)", "(3.)"])
        XCTAssertEqual(plan.breaks.count, 3)
    }

    // Markup plan from a real MHC excerpt (Matt 22 range
    // entry): title heading bold on its own line,
    // superscript verse numbers, italic supplied words,
    // paragraph break at the x-p milestone.
    func testMarkupPlanMHCExcerpt() {
        let raw = "<title type=\"x-s3\">The Parable of "
            + "the Marriage Feast.</title> "
            + "<div sID=\"gen23279\" type=\"x-p\"/> "
            + "<hi type=\"super\">1</hi> And Jesus "
            + "answered and spake unto them again by "
            + "parables, and said, "
            + "<hi type=\"super\">2</hi> The kingdom of "
            + "heaven is like unto a certain king, which "
            + "made a marriage for his son, "
            + "<hi type=\"super\">3</hi> And sent forth "
            + "his servants. <div eID=\"gen23279\" "
            + "type=\"x-p\"/> <div sID=\"gen23280\" "
            + "type=\"x-p\"/> Note, The feast is "
            + "<hi type=\"italic\">prepared</hi>."
        let plain = OsisPlain.plainText(from: raw)
        let plan = CommentaryFormatting.markupPlan(
            raw: raw, plain: plain)
        let unwrapped = try! XCTUnwrap(plan)
        let chars = Array(plain)
        XCTAssertEqual(
            unwrapped.bold.map { String(chars[$0]) },
            ["The Parable of the Marriage Feast."])
        XCTAssertEqual(
            unwrapped.superscript.map { String(chars[$0]) },
            ["1", "2", "3"])
        XCTAssertEqual(
            unwrapped.italicRanges.map { String(chars[$0]) },
            ["prepared"])
        // Breaks before the quoted verses and before Note.
        XCTAssertEqual(unwrapped.breaks.count, 2)
        XCTAssertEqual(
            String(chars[unwrapped.breaks[0]...].prefix(1)),
            "1")
        XCTAssertEqual(
            String(chars[unwrapped.breaks[1]...].prefix(4)),
            "Note")
    }

    // MHCC excerpt: bold "Verses 1-2" heading paragraph,
    // then the comment paragraph.
    func testMarkupPlanMHCCExcerpt() {
        let raw = "<div sID=\"gen10487\" type=\"x-p\"/>"
            + "<hi type=\"bold\">Verses 1-2</hi> "
            + "<div eID=\"gen10487\" type=\"x-p\"/> "
            + "<div sID=\"gen10488\" type=\"introduction\"/> "
            + "<div sID=\"gen10489\" type=\"x-p\"/> None "
            + "will find happiness in this world or the "
            + "next, who do not seek it from Christ."
        let plain = OsisPlain.plainText(from: raw)
        let plan = try! XCTUnwrap(
            CommentaryFormatting.markupPlan(
                raw: raw, plain: plain))
        let chars = Array(plain)
        XCTAssertEqual(
            plan.bold.map { String(chars[$0]) },
            ["Verses 1-2"])
        XCTAssertEqual(plan.breaks.count, 1)
        XCTAssertEqual(
            String(chars[plan.breaks[0]...].prefix(4)),
            "None")
    }

    // TSK excerpt (ThML): <br/> line breaks, scripRef
    // inner text kept, and plain text gains the space
    // that used to glue words ("father.The").
    func testMarkupPlanTSKExcerpt() {
        let raw = "that loveth father.<br />"
            + "<scripRef>22:37; De 33:9</scripRef><br />"
            + "not.<br /><scripRef>22:8</scripRef>"
        let plain = OsisPlain.plainText(from: raw)
        XCTAssertEqual(
            plain, "that loveth father. 22:37; De 33:9 not. 22:8")
        let plan = try! XCTUnwrap(
            CommentaryFormatting.markupPlan(
                raw: raw, plain: plain))
        let chars = Array(plain)
        XCTAssertEqual(plan.lineBreaks.count, 3)
        XCTAssertEqual(
            String(chars[plan.lineBreaks[0]...].prefix(5)),
            "22:37")
        XCTAssertEqual(
            String(chars[plan.lineBreaks[1]...].prefix(3)),
            "not")
    }

    // No structure in the markup, or a plain text the
    // markup doesn't re-render to: nil, so the caller
    // falls back to the pattern plan.
    func testMarkupPlanFallsBack() {
        XCTAssertNil(CommentaryFormatting.markupPlan(
            raw: "A simple remark.",
            plain: "A simple remark."))
        XCTAssertNil(CommentaryFormatting.markupPlan(
            raw: "<div sID=\"a\" type=\"x-p\"/>One. "
                + "<div sID=\"b\" type=\"x-p\"/>Two.",
            plain: "Something else entirely."))
    }

    func testPlainEntryUnchanged() {
        let plan = CommentaryFormatting.plan(
            for: "A simple remark without structure.")
        XCTAssertTrue(plan.breaks.isEmpty)
        XCTAssertTrue(plan.bold.isEmpty)
        XCTAssertNil(plan.italic)
    }
}
