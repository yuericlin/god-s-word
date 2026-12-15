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

    // REQ-SE-3: a segmented run scores by the higher of
    // its Gestalt likeness and its words' average
    // likeness — segmentation adds, never gates.
    func testSegmentedRunScoring() {
        let deut = "是耶和华你神所眷顾的；从岁首到年终，"
            + "耶和华你神的眼目时常看顾那地。"
        // Both words present across the inserted 到:
        // 1.0, where the run's Gestalt likeness is 3/4.
        let inserted = FuzzyMatch.score(
            elements: [.segmentedRun(run: "岁首年终",
                                     words: ["岁首", "年终"])],
            verseText: deut)
        XCTAssertEqual(inserted ?? 0, 1.0, accuracy: 0.001)
        // Words in the other order still match in full.
        let reordered = FuzzyMatch.score(
            elements: [.segmentedRun(run: "年终岁首",
                                     words: ["年终", "岁首"])],
            verseText: deut)
        XCTAssertEqual(reordered ?? 0, 1.0, accuracy: 0.001)
        // A substituted character poisons its word
        // （真实 against 实在： word average 0.75), so the
        // run's Gestalt likeness (0.8) carries it.
        let substituted = FuzzyMatch.score(
            elements: [.segmentedRun(run: "真实的果效",
                                     words: ["真实", "果效"])],
            verseText: "恶人经营，得虚浮的工价；撒义种的，得实在的果效。")
        XCTAssertEqual(substituted ?? 0, 0.8, accuracy: 0.001)
        // A word sharing no character with the verse
        // accounts for none of its characters; the
        // length-weighted likeness is 2 of 4.
        let absentWord = FuzzyMatch.score(
            elements: [.segmentedRun(run: "岁首年终",
                                     words: ["岁首", "年终"])],
            verseText: "岁首之时，万物更新")
        XCTAssertEqual(absentWord ?? 0, 0.5, accuracy: 0.001)
        // Nothing dropped: 恩慈领悔改 segmented as
        // 恩慈/领/悔改 scores Rom 2:4 in full, while a
        // verse holding only 悔改 (Jer 8:6) accounts
        // for two of the run's five characters.
        let rom = "还是你藐视他丰富的恩慈、宽容、忍耐，"
            + "不晓得他的恩慈是领你悔改呢？"
        let full = FuzzyMatch.score(
            elements: [.segmentedRun(run: "恩慈领悔改",
                                     words: ["恩慈", "领", "悔改"])],
            verseText: rom)
        XCTAssertEqual(full ?? 0, 1.0, accuracy: 0.001)
        let onlyRepent = FuzzyMatch.score(
            elements: [.segmentedRun(run: "恩慈领悔改",
                                     words: ["恩慈", "领", "悔改"])],
            verseText: "我留心听，听见他们说不正直的话。"
                + "无人悔改恶行，说：我做的是甚么呢？")
        XCTAssertEqual(onlyRepent ?? 0, 0.4, accuracy: 0.001)
        // Neither likeness matches: no match.
        XCTAssertNil(FuzzyMatch.score(
            elements: [.segmentedRun(run: "岁首年终",
                                     words: ["岁首", "年终"])],
            verseText: "天地之间，万物生长"))
    }

    // REQ-SE-3: the segmented likeness is
    // length-weighted — the share of the run's
    // characters accounted for — and an absent word
    // accounts for none of its characters instead of
    // failing the whole likeness. 律法下做律法 against
    // 1 Cor 9:20, which reads 作 where the query has
    // 做： five of six characters.
    func testSegmentedLengthWeighted() {
        let cor = "向犹太人，我就作犹太人，为要得犹太人；"
            + "向律法以下的人，我虽不在律法以下，"
            + "还是作律法以下的人，为要得律法以下的人。"
        let score = FuzzyMatch.score(
            elements: [.segmentedRun(
                run: "律法下做律法",
                words: ["律法", "下", "做", "律法"])],
            verseText: cor)
        XCTAssertEqual(score ?? 0, 5.0 / 6.0, accuracy: 0.001)
    }

    // REQ-SE-3: the subsequence likeness needs no
    // segmentation — a coarse cut of 律法下做律法 into
    // one word still scores 1 Cor 9:20 at five of six
    // characters in order — while characters present
    // in the wrong order do not score in full.
    func testSegmentedSubsequenceLikeness() {
        let cor = "向犹太人，我就作犹太人，为要得犹太人；"
            + "向律法以下的人，我虽不在律法以下，"
            + "还是作律法以下的人，为要得律法以下的人。"
        let coarse = FuzzyMatch.score(
            elements: [.segmentedRun(
                run: "律法下做律法", words: ["律法下做律法"])],
            verseText: cor)
        XCTAssertEqual(coarse ?? 0, 5.0 / 6.0, accuracy: 0.001)
        // 神/爱/万/人 all present but in reverse order:
        // no false 100% — the subsequence is one
        // character, and no other likeness reaches the
        // display floor either.
        let scattered = FuzzyMatch.score(
            elements: [.segmentedRun(
                run: "神爱万人", words: ["神爱万人"])],
            verseText: "人人都说万物有灵，爱神的人有福了")
        XCTAssertLessThan(scattered ?? 0, 0.75)
    }

    // REQ-SE-3: the BM25 second-order correction is
    // bounded and never demotes — it raises a score
    // toward 1 by at most alpha of the remaining
    // distance, so a verse the likeness showed cannot
    // be pushed under a display floor, and verses
    // tied on likeness separate by matched-word
    // rarity and concentration.
    func testBM25CorrectionBounded() {
        // No matched word: no correction.
        let none = FuzzyMatch.normalizedBM25(
            terms: [(idf: 5, frequency: 0)],
            verseLength: 30, averageVerseLength: 30)
        XCTAssertEqual(none, 0, accuracy: 0.001)
        XCTAssertEqual(
            FuzzyMatch.correctedScore(0.75, normalizedBM25: none),
            0.75, accuracy: 0.001)
        // A rare word matched repeatedly in a short
        // verse outweighs the same word once in a long
        // verse; both stay inside 0...1.
        let concentrated = FuzzyMatch.normalizedBM25(
            terms: [(idf: 5, frequency: 3)],
            verseLength: 20, averageVerseLength: 30)
        let scattered = FuzzyMatch.normalizedBM25(
            terms: [(idf: 5, frequency: 1)],
            verseLength: 60, averageVerseLength: 30)
        XCTAssertGreaterThan(concentrated, scattered)
        XCTAssertLessThanOrEqual(concentrated, 1)
        // The correction's bound: at most alpha of the
        // distance to 1, never below the likeness.
        let corrected = FuzzyMatch.correctedScore(
            0.75, normalizedBM25: 1)
        XCTAssertEqual(corrected, 0.775, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(
            FuzzyMatch.correctedScore(0.5, normalizedBM25: 0.3),
            0.5)
        // A full likeness stays full.
        XCTAssertEqual(
            FuzzyMatch.correctedScore(1, normalizedBM25: 1),
            1, accuracy: 0.001)
    }

    func testReversePartialCounts() {
        // The verse's word inside the query word:
        // "kingdoms" against "kingdom" (7/8).
        let score = FuzzyMatch.score(elements: [.word("kingdoms")],
                                     verseText: "the kingdom of heaven")
        XCTAssertEqual(score ?? 0, 0.75 + 0.25 * 7.0 / 8.0, accuracy: 0.001)
    }
}
