// SpeechService.swift — read-aloud playback (REQ-RA): feeds the
// current chapter's verses to the system speech synthesizer in
// a voice matched to the version's language.

import AVFoundation
import Foundation
import SwordReader

/// Main-actor isolated: every entry point is a SwiftUI control
/// or a delegate callback that hops here — and the isolation is
/// also what keeps the class's mutable observable state clear
/// of the Sendable check Swift 6 applies to delegate-
/// conforming classes (a mutable stored property there warns).
@MainActor
@Observable
final class SpeechService: NSObject, AVSpeechSynthesizerDelegate {
    enum State { case idle, speaking, paused }
    private(set) var state: State = .idle

    private let synthesizer = AVSpeechSynthesizer()
    /// Utterances not yet finished, counting the one speaking.
    /// When the delegate reports the last one done, playback is
    /// over and the controls return to the speaker button.
    private var utterancesRemaining = 0
    /// The reading an audio-session activation is being prepared
    /// for: set before the activation hops off the main thread,
    /// consumed when it lands.
    private var pendingSpeech: (utterances: [SpeechText.Utterance],
                                voiceID: String, rate: Float,
                                pause: TimeInterval)?
    /// The reading in progress, kept so a finished chapter can
    /// start over when repeat is on (REQ-RA-6); set when speech
    /// actually starts, cleared by stop and by a finish that
    /// does not repeat.
    private var activeReading: (utterances: [SpeechText.Utterance],
                                voiceID: String, rate: Float,
                                pause: TimeInterval)?
    /// Whether the reading in progress repeats at the end —
    /// captured when the reading starts, so flipping the
    /// setting mid-reading applies to the next reading.
    private var repeatEnabled = false
    /// Incremented by every speak and stop, so an activation
    /// that lands after the user stopped (or started a newer
    /// reading) does nothing.
    private var speakGeneration = 0

    /// Serial queue for the audio-session calls: setting the
    /// category and activating can block while they round-trip
    /// to the audio server, and Xcode flags them as a hang risk
    /// on the main thread — so they never run there.
    private static let sessionQueue =
        DispatchQueue(label: "godsword.speech.session")

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// System voices, enumerated once: speechVoices() walks
    /// every installed voice, and both the read-aloud button
    /// check and voice picking asked per use. A voice
    /// installed while the app runs appears next launch —
    /// the same trade-off Settings already makes.
    nonisolated static let cachedVoices =
        AVSpeechSynthesisVoice.speechVoices()

    /// Whether iOS has a voice for this language at all
    /// (REQ-RA-1): the read-aloud button appears only then.
    nonisolated static func isSupported(language: String) -> Bool {
        SpeechText.voiceLanguage(
            for: language,
            available: cachedVoices.map(\.language)
        ) != nil
    }

    /// Starts reading the chapter's verses from `startingVerse`
    /// (or the first verse when nil), in the voice the style
    /// settings choose for `language` (REQ-RA-7/RA-8), at the
    /// settings' speed with the settings' pause between
    /// sentences and a short breath at phrase joints
    /// (REQ-RA-3). The style is captured now: changing it
    /// mid-reading applies to the next reading. With
    /// `repeatChapter` the reading starts over each time it
    /// finishes, until stopped (REQ-RA-6). No-op when no
    /// installed voice speaks the language or nothing
    /// speakable remains.
    func speak(verses: [(verse: Int, text: String)],
               startingVerse: Int?, language: String,
               repeatChapter: Bool,
               gender: SpeechText.GenderPreference,
               pickedVoiceID: String?,
               speedPercent: Double, pauseSeconds: Double) {
        guard let pick = SpeechText.pickVoice(
                  for: language, from: Self.candidates(),
                  gender: gender, pickedIdentifier: pickedVoiceID)
        else { return }
        let utterances = SpeechText.utterances(
            verses: verses, startingVerse: startingVerse)
        guard !utterances.isEmpty else { return }
        stop()
        speakGeneration += 1
        let generation = speakGeneration
        pendingSpeech = (utterances, pick.identifier,
                         Float(SpeechText.rate(
                             forSpeedPercent: speedPercent)),
                         pauseSeconds)
        repeatEnabled = repeatChapter
        // The session is configured and activated off the main
        // thread (see sessionQueue); speech starts when that
        // lands, unless a stop or a newer reading superseded
        // this one in the meantime.
        Self.sessionQueue.async { [weak self] in
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .spokenAudio)
            try? session.setActive(true)
            Task { @MainActor in
                guard let self,
                      self.speakGeneration == generation,
                      let pending = self.pendingSpeech
                else { return }
                self.pendingSpeech = nil
                self.activeReading = pending
                self.enqueue(pending)
            }
        }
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
        speakGeneration += 1
        pendingSpeech = nil
        activeReading = nil
        repeatEnabled = false
        if synthesizer.isSpeaking || synthesizer.isPaused {
            utterancesRemaining = 0
            synthesizer.stopSpeaking(at: .immediate)
        }
        state = .idle
    }

    /// The installed voices, reduced to what selection needs
    /// (REQ-RA-7/RA-8).
    private static func candidates() -> [SpeechText.VoiceCandidate] {
        cachedVoices.map { voice in
            SpeechText.VoiceCandidate(
                identifier: voice.identifier,
                language: voice.language,
                gender: gender(of: voice),
                quality: voice.quality.rawValue)
        }
    }

    private static func gender(
        of voice: AVSpeechSynthesisVoice
    ) -> SpeechText.VoiceGender {
        switch voice.gender {
        case .male: return .male
        case .female: return .female
        default: return .unspecified
        }
    }

    /// Queues a reading's utterances at its captured voice,
    /// rate and pauses (REQ-RA-7): the settings' pause after
    /// a sentence end, the fixed breath after a phrase joint
    /// (REQ-RA-3).
    private func enqueue(
        _ reading: (utterances: [SpeechText.Utterance],
                    voiceID: String, rate: Float,
                    pause: TimeInterval)
    ) {
        guard let voice = AVSpeechSynthesisVoice(
            identifier: reading.voiceID) else { return }
        utterancesRemaining = reading.utterances.count
        for u in reading.utterances {
            let utterance = AVSpeechUtterance(string: u.text)
            utterance.voice = voice
            utterance.rate = reading.rate
            utterance.postUtteranceDelay =
                u.pause == .sentence ? reading.pause
                                     : SpeechText.breathPause
            synthesizer.speak(utterance)
        }
        state = .speaking
    }

    // MARK: AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            guard self.utterancesRemaining > 0 else { return }
            self.utterancesRemaining -= 1
            guard self.utterancesRemaining == 0 else { return }
            // Repeat (REQ-RA-6): start the same reading over —
            // same chapter, same starting verse — and keep the
            // session active; anything else ends playback.
            if self.repeatEnabled, let reading = self.activeReading {
                self.enqueue(reading)
                return
            }
            self.activeReading = nil
            self.repeatEnabled = false
            self.state = .idle
            Self.sessionQueue.async {
                try? AVAudioSession.sharedInstance().setActive(
                    false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            if self.utterancesRemaining == 0 { self.state = .idle }
        }
    }
}
