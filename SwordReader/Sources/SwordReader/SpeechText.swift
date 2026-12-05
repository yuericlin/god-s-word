// SpeechText.swift
// Pure, testable logic for read-aloud (REQ-RA): turning a loaded
// chapter's verses into speakable text, and matching a version's
// language to one of the speech voices installed on the device.

import Foundation

/// Builds the utterances for reading a chapter aloud and picks
/// the voice language for a Bible version.
public enum SpeechText {

    /// One speakable part of a chapter (REQ-RA-3): the text
    /// between two punctuation joints, cut from the chapter's
    /// verse stream. The verse number is not part of the text.
    public struct Utterance: Equatable {
        /// The pause that follows a part: a short breath
        /// after a phrase joint, the reader's own pause after
        /// a sentence end.
        public enum Pause: Equatable {
            case breath, sentence
        }
        /// The verse the part starts in.
        public let verse: Int
        public let text: String
        public let pause: Pause
        public init(verse: Int, text: String,
                    pause: Pause = .sentence) {
            self.verse = verse
            self.text = text
            self.pause = pause
        }
    }

    /// The fixed breath after a phrase joint (REQ-RA-3):
    /// long enough to mark the joint, short enough to keep
    /// the sentence whole in the ear.
    public static let breathPause: TimeInterval = 0.2

    /// Punctuation ending a phrase: a part cut here is
    /// followed by a breath.
    private static let phraseJoints: Set<Character> = [
        "，", "、", "；", "：", ",", ";", ":",
    ]

    /// Punctuation ending a sentence: a part cut here is
    /// followed by the reader's pause.
    private static let sentenceJoints: Set<Character> = [
        "。", "！", "？", ".", "!", "?",
    ]

    /// Cleans one verse's plain text for speech: section-heading
    /// pilcrows (¶) are dropped and whitespace runs collapse to
    /// single spaces, so nothing unpronounceable reaches the
    /// synthesizer.
    public static func cleaned(_ text: String) -> String {
        text.replacingOccurrences(of: "¶", with: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// The chapter's speakable parts from `startingVerse` on
    /// (or from the first verse when nil), cut under
    /// REQ-RA-3: the verses form one stream — a sentence
    /// running across a verse boundary is cut as one
    /// sentence — and the stream is cut at its punctuation
    /// joints. A phrase joint (，、；：, ; :) ends a part
    /// followed by a breath; a sentence end (。！？. ! ?)
    /// ends a part followed by the reader's pause. A part
    /// never cuts where the punctuation does not separate,
    /// so a tight word group is never split. Verses whose
    /// cleaned text is empty are skipped.
    public static func utterances(
        verses: [(verse: Int, text: String)], startingVerse: Int?
    ) -> [Utterance] {
        let stream = verses
            .filter { startingVerse == nil || $0.verse >= startingVerse! }
            .sorted { $0.verse < $1.verse }
            .map { (verse: $0.verse, text: cleaned($0.text)) }
            .filter { !$0.text.isEmpty }
        // Join the verses into one stream, remembering where
        // each verse's text begins so a part can name the
        // verse it starts in.
        var joined = ""
        var verseStarts: [(offset: Int, verse: Int)] = []
        for entry in stream {
            if !joined.isEmpty { joined += " " }
            verseStarts.append((offset: joined.count, verse: entry.verse))
            joined += entry.text
        }
        let chars = Array(joined)
        func verse(at index: Int) -> Int {
            var v = verseStarts.first?.verse ?? 0
            for s in verseStarts {
                if s.offset <= index { v = s.verse } else { break }
            }
            return v
        }
        var parts: [Utterance] = []
        var partStart = 0
        /// Emits the slice from `partStart` to `end` as one
        /// part. Returns false only when the slice is left in
        /// place to ride on the next part (see below), so the
        /// caller keeps `partStart` where it is.
        @discardableResult
        func emit(end: Int, pause: Utterance.Pause) -> Bool {
            let text = String(chars[partStart..<end])
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return true }
            // A slice with no letter or number (a closing
            // quote or bracket stranded by a cut) is not
            // spoken on its own: it rides on the part before
            // it, or — at the very start, when there is no
            // part yet — on the part that follows.
            guard text.contains(where: { $0.isLetter || $0.isNumber })
            else {
                if let last = parts.indices.last {
                    parts[last] = Utterance(
                        verse: parts[last].verse,
                        text: parts[last].text + text,
                        pause: parts[last].pause)
                    return true
                }
                return false
            }
            var first = partStart
            while first < end, chars[first] == " " { first += 1 }
            parts.append(Utterance(verse: verse(at: first),
                                   text: text, pause: pause))
            return true
        }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if sentenceJoints.contains(c) {
                if emit(end: i + 1, pause: .sentence) {
                    partStart = i + 1
                }
            } else if phraseJoints.contains(c) {
                if emit(end: i + 1, pause: .breath) {
                    partStart = i + 1
                }
            }
            i += 1
        }
        emit(end: chars.count, pause: .sentence)
        return parts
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

    /// A speech voice's sex, as the gender preference and the
    /// voice picker speak of it (REQ-RA-7/RA-8).
    public enum VoiceGender: String, Equatable {
        case unspecified, female, male
    }

    /// The user's voice-gender preference (REQ-RA-7):
    /// automatic follows the language's own best voice.
    public enum GenderPreference: String, Equatable {
        case automatic, female, male
    }

    /// An installed speech voice, reduced to what selection
    /// needs. Quality ranks the system tiers (default <
    /// enhanced < premium) by the system's own raw values.
    public struct VoiceCandidate: Equatable {
        public let identifier: String
        public let language: String
        public let gender: VoiceGender
        public let quality: Int
        public init(identifier: String, language: String,
                    gender: VoiceGender, quality: Int) {
            self.identifier = identifier
            self.language = language
            self.gender = gender
            self.quality = quality
        }
    }

    /// Picks the installed voice to read `language` aloud
    /// (REQ-RA-7/RA-8): the voice picked for the language
    /// wins; else the best-quality voice of the preferred
    /// gender; else the best-quality voice for the language.
    /// Quality ties break toward an exact language-code
    /// match, then zh-CN for Chinese, then list order — the
    /// order `voiceLanguage` has always used. Nil when no
    /// installed voice speaks the language (REQ-RA-1).
    public static func pickVoice(
        for language: String,
        from candidates: [VoiceCandidate],
        gender: GenderPreference,
        pickedIdentifier: String?
    ) -> VoiceCandidate? {
        let target = primaryLanguage(language)
        let matches = candidates.filter {
            primaryLanguage($0.language) == target
        }
        guard !matches.isEmpty else { return nil }
        if let pickedIdentifier,
           let picked = matches.first(where: {
               $0.identifier == pickedIdentifier
           }) {
            return picked
        }
        let wanted = language.lowercased()
            .replacingOccurrences(of: "_", with: "-")
        func rank(_ c: VoiceCandidate) -> (Int, Int, Int) {
            let code = c.language.lowercased()
                .replacingOccurrences(of: "_", with: "-")
            let exact = code == wanted ? 0 : 1
            let mainland = target == "zh" && code.hasSuffix("-cn") ? 0 : 1
            return (-c.quality, exact, mainland)
        }
        if gender != .automatic {
            let wantedGender: VoiceGender =
                gender == .female ? .female : .male
            let ofGender = matches.filter { $0.gender == wantedGender }
            if let best = ofGender.min(by: { rank($0) < rank($1) }) {
                return best
            }
        }
        return matches.min(by: { rank($0) < rank($1) })
    }

    /// The synthesizer rate for a speed percentage of the
    /// iOS default rate (REQ-RA-7): 100% is the default 0.5,
    /// so the slider's 50–150% spans 0.25–0.75.
    public static func rate(forSpeedPercent percent: Double) -> Double {
        min(max(percent, 0), 200) / 100 * 0.5
    }
}
