// SpeechService.swift — read-aloud playback (REQ-RA): feeds the
// current chapter's verses to the system speech synthesizer in
// a voice matched to the version's language.

import AVFoundation
import Foundation
import SwordReader

@Observable
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    enum State { case idle, speaking, paused }
    private(set) var state: State = .idle

    private let synthesizer = AVSpeechSynthesizer()
    /// Utterances not yet finished, counting the one speaking.
    /// When the delegate reports the last one done, playback is
    /// over and the controls return to the speaker button.
    private var utterancesRemaining = 0

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Whether iOS has a voice for this language at all
    /// (REQ-RA-1): the read-aloud button appears only then.
    static func isSupported(language: String) -> Bool {
        SpeechText.voiceLanguage(
            for: language,
            available: AVSpeechSynthesisVoice.speechVoices().map(\.language)
        ) != nil
    }

    /// Starts reading the chapter's verses from `startingVerse`
    /// (or the first verse when nil), in a voice for `language`
    /// at the iOS default rate. No-op when no installed voice
    /// speaks the language or nothing speakable remains.
    func speak(verses: [(verse: Int, text: String)],
               startingVerse: Int?, language: String) {
        let available = AVSpeechSynthesisVoice.speechVoices().map(\.language)
        guard let voiceCode = SpeechText.voiceLanguage(
                  for: language, available: available),
              let voice = AVSpeechSynthesisVoice(language: voiceCode)
        else { return }
        let utterances = SpeechText.utterances(
            verses: verses, startingVerse: startingVerse)
        guard !utterances.isEmpty else { return }
        stop()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        utterancesRemaining = utterances.count
        for u in utterances {
            let utterance = AVSpeechUtterance(string: u.text)
            utterance.voice = voice
            synthesizer.speak(utterance)
        }
        state = .speaking
    }

    func pause() {
        guard state == .speaking else { return }
        synthesizer.pauseSpeaking(at: .word)
        state = .paused
    }

    func resume() {
        guard state == .paused else { return }
        synthesizer.continueSpeaking()
        state = .speaking
    }

    /// Stops playback and returns the controls to the speaker
    /// button (REQ-RA-5).
    func stop() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            utterancesRemaining = 0
            synthesizer.stopSpeaking(at: .immediate)
        }
        state = .idle
    }

    // MARK: AVSpeechSynthesizerDelegate

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.utterancesRemaining > 0 else { return }
            self.utterancesRemaining -= 1
            if self.utterancesRemaining == 0 {
                self.state = .idle
                try? AVAudioSession.sharedInstance().setActive(
                    false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                           didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            if self.utterancesRemaining == 0 { self.state = .idle }
        }
    }
}
