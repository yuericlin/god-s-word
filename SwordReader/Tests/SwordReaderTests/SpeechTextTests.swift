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
}
