// SpeechText.swift
// Pure, testable logic for read-aloud (REQ-RA): turning a loaded
// chapter's verses into speakable text, and matching a version's
// language to one of the speech voices installed on the device.

import Foundation

/// Builds the utterances for reading a chapter aloud and picks
/// the voice language for a Bible version.
public enum SpeechText {

    /// One verse's speakable text. The verse number is not part
    /// of the text (REQ-RA-3).
    public struct Utterance: Equatable {
        public let verse: Int
        public let text: String
        public init(verse: Int, text: String) {
            self.verse = verse
            self.text = text
        }
    }

    /// Cleans one verse's plain text for speech: section-heading
    /// pilcrows (¶) are dropped and whitespace runs collapse to
    /// single spaces, so nothing unpronounceable reaches the
    /// synthesizer.
    public static func cleaned(_ text: String) -> String {
        text.replacingOccurrences(of: "¶", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// The chapter's utterances from `startingVerse` on (or from
    /// the first verse when nil), in verse order, skipping
    /// verses whose cleaned text is empty.
    public static func utterances(
        verses: [(verse: Int, text: String)], startingVerse: Int?
    ) -> [Utterance] {
        verses
            .filter { startingVerse == nil || $0.verse >= startingVerse! }
            .sorted { $0.verse < $1.verse }
            .map { Utterance(verse: $0.verse, text: cleaned($0.text)) }
            .filter { !$0.text.isEmpty }
    }

    /// ISO 639-2 codes some SWORD modules still carry in their
    /// Lang field, mapped to the 639-1 codes the speech voices
    /// use.
    private static let legacyLanguageCodes: [String: String] = [
        "chi": "zh", "zho": "zh", "ger": "de", "deu": "de",
        "fre": "fr", "fra": "fr", "spa": "es", "eng": "en",
        "kor": "ko", "jpn": "ja", "rus": "ru", "por": "pt",
        "ita": "it", "nld": "nl", "dut": "nl", "ara": "ar",
        "heb": "he", "hin": "hi", "vie": "vi", "tha": "th",
        "ind": "id", "ukr": "uk", "pol": "pl", "ces": "cs",
        "cze": "cs", "dan": "da", "fin": "fi", "nor": "no",
        "swe": "sv", "ell": "el", "gre": "el", "tur": "tr",
        "hun": "hu", "ron": "ro", "rum": "ro", "slk": "sk",
        "slo": "sk", "hrv": "hr", "bul": "bg", "srp": "sr",
        "lav": "lv", "lit": "lt", "est": "et", "fas": "fa",
        "per": "fa", "urd": "ur", "ben": "bn", "tam": "ta",
        "tel": "te", "mar": "mr", "msa": "ms", "may": "ms",
    ]

    /// The primary language subtag of a language code,
    /// lowercased and normalized ("zh-Hans" -> "zh",
    /// "en_US" -> "en", "CHI" -> "zh").
    public static func primaryLanguage(_ code: String) -> String {
        let normalized = code.lowercased()
            .replacingOccurrences(of: "_", with: "-")
        let head = normalized.split(separator: "-").first
            .map(String.init) ?? normalized
        return legacyLanguageCodes[head] ?? head
    }

    /// The installed voice language to speak `language` with,
    /// or nil when no installed voice speaks it (REQ-RA-1).
    /// An exact code match wins; Chinese prefers the mainland
    /// voice (zh-CN), matching the simplified-text modules the
    /// app carries; otherwise the first installed voice for the
    /// language wins.
    public static func voiceLanguage(
        for language: String, available: [String]
    ) -> String? {
        let target = primaryLanguage(language)
        let matches = available.filter { primaryLanguage($0) == target }
        guard !matches.isEmpty else { return nil }
        let wanted = language.lowercased()
            .replacingOccurrences(of: "_", with: "-")
        if let exact = matches.first(where: {
            $0.lowercased().replacingOccurrences(of: "_", with: "-") == wanted
        }) {
            return exact
        }
        if target == "zh",
           let mainland = matches.first(where: {
               $0.lowercased().hasSuffix("-cn")
           }) {
            return mainland
        }
        return matches.first
    }
}
