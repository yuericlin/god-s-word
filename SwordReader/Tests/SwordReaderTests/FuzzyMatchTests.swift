// FuzzyMatchTests.swift
// Tests for the fuzzy scoring core (REQ-SE-3): word
// tokenisation, whole and partial word likeness,
// scattered matches, corrections, and the one-letter
// guard.

import XCTest
@testable import SwordReader

final class FuzzyMatchTests: XCTestCase {

    private let john316 = "For God so loved the world, that he gave his "
        + "only begotten Son, that whosoever believeth in him should not "
        + "perish, but have everlasting life."

    func testWordsTokenisation() {
        XCTAssertEqual(FuzzyMatch.words(in: "For God so loved"),
                       ["for", "god", "so", "loved"])
        XCTAssertEqual(FuzzyMatch.words(in: "don't"), ["don", "t"])
        XCTAssertEqual(FuzzyMatch.words(in: "Psalm 23:1"),
                       ["psalm", "23", "1"])
        XCTAssertEqual(FuzzyMatch.words(in: ""), [])
    }

    func testWordsSplitChineseRunsAtPunctuation() {
        XCTAssertEqual(FuzzyMatch.words(in: "神爱世人，甚至将他的独生子赐给他们"),
                       ["神爱世人", "甚至将他的独生子赐给他们"])
    }

    func testWholeWordsScoreOneInAnyOrder() {
        XCTAssertEqual(FuzzyMatch.score(queryWords: ["god", "loved"],
                                        verseText: john316), 1.0)
        XCTAssertEqual(FuzzyMatch.score(queryWords: ["world", "god"],
                                        verseText: john316), 1.0)
    }

    func testPartialWordScore() {
        // "king" inside "kingdom": 0.75 + 0.25 x 4/7.
        let score = FuzzyMatch.score(queryWords: ["king"],
                                     verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, 0.75 + 0.25 * 4.0 / 7.0, accuracy: 0.001)
    }

    func testPartialScoresAverage() {
        // "king" in "kingdom" (0.8929) and "hea" in
        // "heaven" (0.75 + 0.25 x 3/6 = 0.875), averaged.
        let score = FuzzyMatch.score(queryWords: ["king", "hea"],
                                     verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, (0.8929 + 0.875) / 2, accuracy: 0.001)
    }

    func testMissingWordMatchesNothing() {
        XCTAssertNil(FuzzyMatch.score(queryWords: ["god", "zebra"],
                                      verseText: john316))
        XCTAssertNil(FuzzyMatch.score(queryWords: [], verseText: john316))
        XCTAssertNil(FuzzyMatch.score(queryWords: ["god"], verseText: ""))
    }

    func testCorrectionMultipliesItsLikeness() {
        let score = FuzzyMatch.score(
            queryWords: ["jerusalm"],
            verseText: "they came into jerusalem",
            corrections: ["jerusalm": (word: "jerusalem", likeness: 0.8889)])
        XCTAssertEqual(score ?? 0, 0.8889, accuracy: 0.001)
    }

    func testCorrectionToAPartialMatchMultipliesBoth() {
        // Corrected to "kingdom" (likeness 0.9), present
        // as a whole word: 0.9 x 1.
        let whole = FuzzyMatch.score(
            queryWords: ["kingdm"],
            verseText: "the kingdom of heaven",
            corrections: ["kingdm": (word: "kingdom", likeness: 0.9)])
        XCTAssertEqual(whole ?? 0, 0.9, accuracy: 0.001)
        // An uncorrected word is not helped by another
        // word's correction.
        XCTAssertNil(FuzzyMatch.score(
            queryWords: ["kingdm", "zebra"],
            verseText: "the kingdom of heaven",
            corrections: ["kingdm": (word: "kingdom", likeness: 0.9)]))
    }

    func testOneLetterWordCannotStandInForALongerOne() {
        // The verse has the pronoun "i" but no "is": the
        // one-letter partial must not count.
        XCTAssertNil(FuzzyMatch.score(queryWords: ["is"],
                                      verseText: "i am he"))
        XCTAssertEqual(FuzzyMatch.score(queryWords: ["is"],
                                        verseText: "it is written"), 1.0)
        // A one-letter query word still matches as a
        // whole word.
        XCTAssertEqual(FuzzyMatch.score(queryWords: ["a"],
                                        verseText: "a certain man"), 1.0)
    }

    func testReversePartialCounts() {
        // The verse's word inside the query word:
        // "kingdoms" against "kingdom" (7/8).
        let score = FuzzyMatch.score(queryWords: ["kingdoms"],
                                     verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, 0.75 + 0.25 * 7.0 / 8.0, accuracy: 0.001)
    }
}
