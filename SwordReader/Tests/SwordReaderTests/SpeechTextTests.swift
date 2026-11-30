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
        let verses = [(verse: 3, text: "third"),
                      (verse: 1, text: "first"),
                      (verse: 2, text: "¶"),
                      (verse: 4, text: "fourth")]
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: nil),
            [SpeechText.Utterance(verse: 1, text: "first"),
             SpeechText.Utterance(verse: 3, text: "third"),
             SpeechText.Utterance(verse: 4, text: "fourth")])
        XCTAssertEqual(
            SpeechText.utterances(verses: verses, startingVerse: 3),
            [SpeechText.Utterance(verse: 3, text: "third"),
             SpeechText.Utterance(verse: 4, text: "fourth")])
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
