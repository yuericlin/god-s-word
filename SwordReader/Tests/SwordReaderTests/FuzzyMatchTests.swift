// FuzzyMatchTests.swift
// Tests for the fuzzy scoring core (REQ-SE-3): word
// tokenisation, whole and partial word likeness,
// scattered matches, corrections, the one-letter guard,
// correction eligibility, and character-run matching for
// scripts without word units.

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

    func testElementsSplitting() {
        XCTAssertEqual(FuzzyMatch.elements(in: "god is love"),
                       [.word("god"), .word("is"), .word("love")])
        XCTAssertEqual(FuzzyMatch.elements(in: "Psalm 23"),
                       [.word("psalm"), .word("23")])
        XCTAssertEqual(FuzzyMatch.elements(in: "θεος και вера"),
                       [.word("θεος"), .word("και"), .word("вера")])
        // A script without word units breaks into a
        // character run, split at punctuation.
        XCTAssertEqual(FuzzyMatch.elements(in: "真实的果效"),
                       [.charRun("真实的果效")])
        XCTAssertEqual(FuzzyMatch.elements(in: "神爱世人，甚至将他的独生子"),
                       [.charRun("神爱世人"), .charRun("甚至将他的独生子")])
        XCTAssertEqual(FuzzyMatch.elements(in: "jesus 爱世人"),
                       [.word("jesus"), .charRun("爱世人")])
        XCTAssertEqual(FuzzyMatch.elements(in: ""), [])
    }

    func testWholeWordsScoreOneInAnyOrder() {
        XCTAssertEqual(FuzzyMatch.score(
            elements: [.word("god"), .word("loved")],
            verseText: john316), 1.0)
        XCTAssertEqual(FuzzyMatch.score(
            elements: [.word("world"), .word("god")],
            verseText: john316), 1.0)
    }

    func testPartialWordScore() {
        // "king" inside "kingdom": 0.75 + 0.25 x 4/7.
        let score = FuzzyMatch.score(elements: [.word("king")],
                                     verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, 0.75 + 0.25 * 4.0 / 7.0, accuracy: 0.001)
    }

    func testPartialScoresAverage() {
        // "king" in "kingdom" (0.8929) and "hea" in
        // "heaven" (0.75 + 0.25 x 3/6 = 0.875), averaged.
        let score = FuzzyMatch.score(
            elements: [.word("king"), .word("hea")],
            verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, (0.8929 + 0.875) / 2, accuracy: 0.001)
    }

    func testMissingWordMatchesNothing() {
        XCTAssertNil(FuzzyMatch.score(
            elements: [.word("god"), .word("zebra")],
            verseText: john316))
        XCTAssertNil(FuzzyMatch.score(elements: [], verseText: john316))
        XCTAssertNil(FuzzyMatch.score(elements: [.word("god")],
                                      verseText: ""))
    }

    func testCorrectionMultipliesItsLikeness() {
        let score = FuzzyMatch.score(
            elements: [.word("jerusalm")],
            verseText: "they came into jerusalem",
            corrections: ["jerusalm": (word: "jerusalem", likeness: 0.8889)])
        XCTAssertEqual(score ?? 0, 0.8889, accuracy: 0.001)
    }

    func testCorrectionToAPartialMatchMultipliesBoth() {
        // Corrected to "kingdom" (likeness 0.9), present
        // as a whole word: 0.9 x 1.
        let whole = FuzzyMatch.score(
            elements: [.word("kingdm")],
            verseText: "the kingdom of heaven",
            corrections: ["kingdm": (word: "kingdom", likeness: 0.9)])
        XCTAssertEqual(whole ?? 0, 0.9, accuracy: 0.001)
        // An uncorrected word is not helped by another
        // word's correction.
        XCTAssertNil(FuzzyMatch.score(
            elements: [.word("kingdm"), .word("zebra")],
            verseText: "the kingdom of heaven",
            corrections: ["kingdm": (word: "kingdom", likeness: 0.9)]))
    }

    func testOneLetterWordCannotStandInForALongerOne() {
        // The verse has the pronoun "i" but no "is": the
        // one-letter partial must not count.
        XCTAssertNil(FuzzyMatch.score(elements: [.word("is")],
                                      verseText: "i am he"))
        XCTAssertEqual(FuzzyMatch.score(elements: [.word("is")],
                                        verseText: "it is written"), 1.0)
        // A one-letter query word still matches as a
        // whole word.
        XCTAssertEqual(FuzzyMatch.score(elements: [.word("a")],
                                        verseText: "a certain man"), 1.0)
    }

    func testCorrectionEligibility() {
        // Words in the Latin, Greek and Cyrillic scripts
        // can be spelling-corrected — the scripts
        // spellfix's letter costs cover. Words in any
        // other script cannot: spellfix reports
        // unrelated words there as identical (distance
        // 0), which once "corrected" a Chinese query to
        // an unrelated phrase at 100%.
        XCTAssertTrue(FuzzyMatch.correctionEligible("jerusalm"))
        XCTAssertTrue(FuzzyMatch.correctionEligible("psalm23"))
        XCTAssertTrue(FuzzyMatch.correctionEligible("séance"))
        XCTAssertTrue(FuzzyMatch.correctionEligible("tanrı"))
        XCTAssertTrue(FuzzyMatch.correctionEligible("θεος"))
        XCTAssertTrue(FuzzyMatch.correctionEligible("вера"))
        XCTAssertFalse(FuzzyMatch.correctionEligible("真实的果效"))
        XCTAssertFalse(FuzzyMatch.correctionEligible("我是耶和华"))
        XCTAssertFalse(FuzzyMatch.correctionEligible("하나님"))
        XCTAssertFalse(FuzzyMatch.correctionEligible("שלום"))
        XCTAssertFalse(FuzzyMatch.correctionEligible("abc神"))
        XCTAssertFalse(FuzzyMatch.correctionEligible(""))
    }

    func testCharRunScoring() {
        let query = FuzzyMatch.elements(in: "真实的果效")
        // Gestalt likeness to the best window: 真实的果子
        // matches the block 真实的果 — 4 of 5.
        let near = FuzzyMatch.score(elements: query,
                                    verseText: "他看见真实的果子就欢喜")
        XCTAssertEqual(near ?? 0, 0.8, accuracy: 0.001)
        // One character substituted in place (Proverbs
        // 11:18's own wording): the blocks 的果效 and 实
        // match — 4 of 5.
        let prov = FuzzyMatch.score(
            elements: query,
            verseText: "恶人经营，得虚浮的工价；撒义种的，得实在的果效。")
        XCTAssertEqual(prov ?? 0, 0.8, accuracy: 0.001)
        // A contiguous three-character block and nothing
        // else in any window — 3 of 5.
        let blocked = FuzzyMatch.score(
            elements: query,
            verseText: "真实的敬拜，使人结出果子，得着功效")
        XCTAssertEqual(blocked ?? 0, 0.6, accuracy: 0.001)
        // The characters reversed: only the block 真实
        // survives in order — 2 of 5.
        let reversed = FuzzyMatch.score(
            elements: query,
            verseText: "他所说的效验果的真实，众人不解")
        XCTAssertEqual(reversed ?? 0, 0.4, accuracy: 0.001)
        // A single character in some window — 1 of 5.
        let sparse = FuzzyMatch.score(elements: query,
                                      verseText: "他行事诚实，又多结果子")
        XCTAssertEqual(sparse ?? 0, 0.2, accuracy: 0.001)
        // No character at all: no match.
        XCTAssertNil(FuzzyMatch.score(elements: query,
                                      verseText: "天地之间，万物生长"))
    }

    func testSingleCharacterRun() {
        let query = FuzzyMatch.elements(in: "爱")
        XCTAssertEqual(query, [.charRun("爱")])
        XCTAssertEqual(FuzzyMatch.score(elements: query,
                                         verseText: "神爱世人"), 1.0)
        XCTAssertNil(FuzzyMatch.score(elements: query,
                                      verseText: "世人蒙恩"))
    }

    func testMixedElementsAverage() {
        // A word element at 1.0 and the run above at
        // 0.8 average to 0.9.
        let score = FuzzyMatch.score(
            elements: FuzzyMatch.elements(in: "god 真实的果效"),
            verseText: "god 看见真实的果子")
        XCTAssertEqual(score ?? 0, 0.9, accuracy: 0.001)
    }

    func testReversePartialCounts() {
        // The verse's word inside the query word:
        // "kingdoms" against "kingdom" (7/8).
        let score = FuzzyMatch.score(elements: [.word("kingdoms")],
                                     verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, 0.75 + 0.25 * 7.0 / 8.0, accuracy: 0.001)
    }
}
