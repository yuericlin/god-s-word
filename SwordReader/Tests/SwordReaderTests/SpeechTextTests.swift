// SpeechTextTests.swift
// REQ-RA: read-aloud text building and voice-language matching.

import XCTest
@testable import SwordReader

final class SpeechTextTests: XCTestCase {

    /// Pilcrows and whitespace runs never reach the synthesizer.
    func testCleanedDropsPilcrowsAndCollapsesWhitespace() {
        XCTAssertEqual(SpeechText.cleaned("¶ In the  beginning\n God"),
                       "In the beginning God")
        XCTAssertEqual(SpeechText.cleaned("   "), "")
    }

    /// Utterances carry no verse numbers, start at the start
    /// verse, stay in verse order, and skip empty verses.
    func testUtterances() {
        let verses = [(verse: 3, text: "Third."),
                      (verse: 1, text: "First."),
                      (verse: 2, text: "¶"),
                      (verse: 4, text: "Fourth.")]
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: nil),
            [SpeechText.Utterance(verse: 1, text: "First."),
             SpeechText.Utterance(verse: 3, text: "Third."),
             SpeechText.Utterance(verse: 4, text: "Fourth.")])
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: 3),
            [SpeechText.Utterance(verse: 3, text: "Third."),
             SpeechText.Utterance(verse: 4, text: "Fourth.")])
    }

    /// Phrase joints end a part followed by a breath; the
    /// sentence end takes the reader's pause (REQ-RA-3).
    func testPartsCutAtPhraseJoints() {
        let verses = [(verse: 16, text: "For God so loved the world, "
                      + "that He gave His only begotten Son, "
                      + "that whoever believes in Him should not perish.")]
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: nil),
            [SpeechText.Utterance(verse: 16,
                                  text: "For God so loved the world,",
                                  pause: .breath),
             SpeechText.Utterance(verse: 16,
                                  text: "that He gave His only begotten Son,",
                                  pause: .breath),
             SpeechText.Utterance(
                verse: 16,
                text: "that whoever believes in Him should not perish.",
                pause: .sentence)])
    }

    /// A sentence running across a verse boundary is cut as
    /// one sentence: no part boundary is forced where the
    /// verse changes (REQ-RA-3, the Ephesians 2:8-9 shape).
    func testSentenceRunsAcrossVerses() {
        let verses = [
            (verse: 8, text: "For by grace you have been saved "
             + "through faith, and that not of yourselves; "
             + "it is the gift of God,"),
            (verse: 9, text: "not of works, lest anyone should boast."),
        ]
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: nil),
            [SpeechText.Utterance(
                verse: 8,
                text: "For by grace you have been saved through faith,",
                pause: .breath),
             SpeechText.Utterance(verse: 8,
                                  text: "and that not of yourselves;",
                                  pause: .breath),
             SpeechText.Utterance(verse: 8,
                                  text: "it is the gift of God,",
                                  pause: .breath),
             SpeechText.Utterance(verse: 9,
                                  text: "not of works,",
                                  pause: .breath),
             SpeechText.Utterance(verse: 9,
                                  text: "lest anyone should boast.",
                                  pause: .sentence)])
    }

    /// Chinese punctuation cuts the same way: ， takes a
    /// breath, 。 takes the reader's pause (REQ-RA-3).
    func testChinesePhraseJoints() {
        let verses = [(verse: 16, text: "神爱世人，甚至将他的独生子赐给他们，"
                      + "叫一切信他的，不至灭亡，反得永生。")]
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: nil),
            [SpeechText.Utterance(verse: 16, text: "神爱世人，",
                                  pause: .breath),
             SpeechText.Utterance(verse: 16, text: "甚至将他的独生子赐给他们，",
                                  pause: .breath),
             SpeechText.Utterance(verse: 16, text: "叫一切信他的，",
                                  pause: .breath),
             SpeechText.Utterance(verse: 16, text: "不至灭亡，",
                                  pause: .breath),
             SpeechText.Utterance(verse: 16, text: "反得永生。",
                                  pause: .sentence)])
    }

    /// A closing quote stranded by a cut is not spoken on its
    /// own: it rides on the part that follows it (REQ-RA-3).
    func testStrandedQuoteRidesOnTheNextPart() {
        let verses = [(verse: 1, text: "The word was \"life.\""),
                      (verse: 2, text: "It remains.")]
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: nil),
            [SpeechText.Utterance(verse: 1, text: "The word was \"life."),
             SpeechText.Utterance(verse: 1, text: "\" It remains.")])
    }

    /// Language codes normalize to their primary subtag,
    /// including the legacy ISO 639-2 codes SWORD modules use.
    func testPrimaryLanguage() {
        XCTAssertEqual(SpeechText.primaryLanguage("zh-Hans"), "zh")
        XCTAssertEqual(SpeechText.primaryLanguage("en_US"), "en")
        XCTAssertEqual(SpeechText.primaryLanguage("CHI"), "zh")
        XCTAssertEqual(SpeechText.primaryLanguage("spa"), "es")
    }

    /// No installed voice for the language -> nil (the button
    /// stays hidden, REQ-RA-1).
    func testVoiceLanguageUnsupported() {
        XCTAssertNil(SpeechText.voiceLanguage(
            for: "ko", available: ["en-US", "zh-CN"]))
        XCTAssertNil(SpeechText.voiceLanguage(
            for: "en", available: []))
    }

    /// An exact code match wins; Chinese otherwise prefers the
    /// mainland voice; a legacy module code still matches.
    func testVoiceLanguageMatching() {
        XCTAssertEqual(SpeechText.voiceLanguage(
            for: "es-ES", available: ["es-MX", "es-ES"]), "es-ES")
        XCTAssertEqual(SpeechText.voiceLanguage(
            for: "zh", available: ["zh-TW", "zh-CN"]), "zh-CN")
        XCTAssertEqual(SpeechText.voiceLanguage(
            for: "spa", available: ["es-ES"]), "es-ES")
        XCTAssertEqual(SpeechText.voiceLanguage(
            for: "en", available: ["en-GB", "en-US"]), "en-GB")
    }

    /// Voice picking (REQ-RA-7/RA-8): a stored pick wins;
    /// otherwise the preferred gender at the best quality;
    /// otherwise the best quality for the language.
    func testPickVoice() {
        let voices = [
            SpeechText.VoiceCandidate(identifier: "sam",
                language: "en-US", gender: .female, quality: 0),
            SpeechText.VoiceCandidate(identifier: "alex",
                language: "en-US", gender: .male, quality: 2),
            SpeechText.VoiceCandidate(identifier: "dan",
                language: "en-GB", gender: .male, quality: 1),
            SpeechText.VoiceCandidate(identifier: "zhf",
                language: "zh-CN", gender: .female, quality: 0),
        ]
        // A stored pick wins over gender and quality.
        XCTAssertEqual(SpeechText.pickVoice(
            for: "en", from: voices, gender: .male,
            pickedIdentifier: "sam")?.identifier, "sam")
        // A pick for another language is ignored.
        XCTAssertEqual(SpeechText.pickVoice(
            for: "en", from: voices, gender: .automatic,
            pickedIdentifier: "zhf")?.identifier, "alex")
        // The gender preference takes its best quality.
        XCTAssertEqual(SpeechText.pickVoice(
            for: "en", from: voices, gender: .male,
            pickedIdentifier: nil)?.identifier, "alex")
        XCTAssertEqual(SpeechText.pickVoice(
            for: "en", from: voices, gender: .female,
            pickedIdentifier: nil)?.identifier, "sam")
        // Automatic takes the best quality overall.
        XCTAssertEqual(SpeechText.pickVoice(
            for: "en", from: voices, gender: .automatic,
            pickedIdentifier: nil)?.identifier, "alex")
        // A gender with no voice for the language falls back
        // to the language's best voice.
        XCTAssertEqual(SpeechText.pickVoice(
            for: "zh", from: voices, gender: .male,
            pickedIdentifier: nil)?.identifier, "zhf")
        // No voice for the language -> nil.
        XCTAssertNil(SpeechText.pickVoice(
            for: "ko", from: voices, gender: .automatic,
            pickedIdentifier: nil))
    }

    /// At equal quality an exact language-code match wins,
    /// then zh-CN for Chinese (the voiceLanguage order).
    func testPickVoiceTieBreaks() {
        let en = [
            SpeechText.VoiceCandidate(identifier: "gb",
                language: "en-GB", gender: .male, quality: 2),
            SpeechText.VoiceCandidate(identifier: "us",
                language: "en-US", gender: .male, quality: 2),
        ]
        XCTAssertEqual(SpeechText.pickVoice(
            for: "en-US", from: en, gender: .automatic,
            pickedIdentifier: nil)?.identifier, "us")
        let zh = [
            SpeechText.VoiceCandidate(identifier: "tw",
                language: "zh-TW", gender: .female, quality: 1),
            SpeechText.VoiceCandidate(identifier: "cn",
                language: "zh-CN", gender: .female, quality: 1),
        ]
        XCTAssertEqual(SpeechText.pickVoice(
            for: "zh", from: zh, gender: .automatic,
            pickedIdentifier: nil)?.identifier, "cn")
    }

    /// The speed percentage maps onto the synthesizer rate
    /// around the iOS default of 0.5 (REQ-RA-7).
    func testRateForSpeedPercent() {
        XCTAssertEqual(SpeechText.rate(forSpeedPercent: 100), 0.5)
        XCTAssertEqual(SpeechText.rate(forSpeedPercent: 78), 0.39,
                       accuracy: 1e-9)
        XCTAssertEqual(SpeechText.rate(forSpeedPercent: 50), 0.25)
        XCTAssertEqual(SpeechText.rate(forSpeedPercent: 150), 0.75)
    }
}
