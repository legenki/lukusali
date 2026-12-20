import Foundation
import AVFoundation
import NaturalLanguage
import MediaPlayer

/// Text-to-speech reader that walks through the book unit by unit.
@Observable
@MainActor final class SpeechController: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = SpeechController()

    var isActive = false
    var isPaused = false
    var currentSentence = ""
    var sleepEndsAt: Date?
    var bookTitle = ""

    @ObservationIgnored private weak var engine: (any ReaderEngine)?
    @ObservationIgnored private let synth = AVSpeechSynthesizer()
    @ObservationIgnored private var sentences: [(text: String, range: NSRange)] = []
    @ObservationIgnored private var index = 0
    @ObservationIgnored private var base = 0
    @ObservationIgnored private var current: AVSpeechUtterance?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var language: String?
    @ObservationIgnored private var remoteConfigured = false

    override init() {
        super.init()
        synth.delegate = self
    }

    static var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().sorted {
            ($0.language, $1.quality.rawValue, $0.name) < ($1.language, $0.quality.rawValue, $1.name)
        }
    }

    func start(engine: any ReaderEngine, language: String?, title: String) async {
        stop()
        self.engine = engine
        self.language = language
        bookTitle = title
        configureAudioSession()
        configureRemoteCommands()
        isActive = true
        isPaused = false
        await loadUnit(fromVisible: true)
    }

    private func loadUnit(fromVisible: Bool) async {
        guard isActive, let engine else { return }
        var unit = await engine.speechUnit(fromVisible: fromVisible)
        // Skip empty units (blank pages, image-only chapters).
        var guardCount = 0
        while let u = unit, u.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, guardCount < 30 {
            guard await engine.advanceForSpeech() else { unit = nil; break }
            unit = await engine.speechUnit(fromVisible: false)
            guardCount += 1
        }
        guard let unit, isActive else { stop(); return }
        base = unit.baseOffset
        sentences = Self.split(unit.text, language: language)
        index = 0
        speakCurrent()
    }

    static func split(_ text: String, language: String?) -> [(text: String, range: NSRange)] {
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        if let language { tokenizer.setLanguage(NLLanguage(rawValue: String(language.prefix(2)))) }
        var out: [(String, NSRange)] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { r, _ in
            let s = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !s.isEmpty {
                // Long sentences are cut so that pausing and highlighting stay responsive.
                if s.count > 600 {
                    let ns = NSRange(r, in: text)
                    var loc = ns.location
                    let full = text as NSString
                    while loc < ns.location + ns.length {
                        let len = min(400, ns.location + ns.length - loc)
                        out.append((full.substring(with: NSRange(location: loc, length: len)), NSRange(location: loc, length: len)))
                        loc += len
                    }
                } else {
                    out.append((s, NSRange(r, in: text)))
                }
            }
            return true
        }
        return out
    }

    private func speakCurrent() {
        guard isActive else { return }
        guard index < sentences.count else {
            Task {
                if let engine, await engine.advanceForSpeech() { await loadUnit(fromVisible: false) } else { stop() }
            }
            return
        }
        let item = sentences[index]
        currentSentence = item.text
        let s = SettingsStore.shared.reader
        let u = AVSpeechUtterance(string: item.text)
        let min = AVSpeechUtteranceMinimumSpeechRate, max = AVSpeechUtteranceMaximumSpeechRate
        u.rate = Float(Double(min) + (Double(max) - Double(min)) * s.ttsRate)
        u.pitchMultiplier = Float(s.ttsPitch)
        if let id = s.ttsVoiceID, let v = AVSpeechSynthesisVoice(identifier: id) {
            u.voice = v
        } else if let lang = language ?? NLLanguageRecognizer.dominantLanguage(for: item.text)?.rawValue {
            u.voice = AVSpeechSynthesisVoice(language: lang)
        }
        current = u
        engine?.highlightSpeech(range: NSRange(location: base + item.range.location, length: item.range.length))
        synth.speak(u)
        updateNowPlaying()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(id) }
    }

    private func finished(_ id: ObjectIdentifier) {
        guard isActive, let current, ObjectIdentifier(current) == id else { return }
        index += 1
        speakCurrent()
    }

    func togglePause() {
        guard isActive else { return }
        if isPaused {
            if !synth.continueSpeaking() { speakCurrent() }
            isPaused = false
        } else {
            synth.pauseSpeaking(at: .word)
            isPaused = true
        }
        updateNowPlaying()
    }

    func skip(_ delta: Int) {
        guard isActive else { return }
        current = nil
        synth.stopSpeaking(at: .immediate)
        index = max(0, min(sentences.count, index + delta))
        isPaused = false
        speakCurrent()
    }

    /// Applies rate / voice changes to the next sentence immediately.
    func restartSentence() {
        guard isActive, !isPaused else { return }
        skip(0)
    }

    func stop() {
        current = nil
        synth.stopSpeaking(at: .immediate)
        engine?.highlightSpeech(range: nil)
        isActive = false
        isPaused = false
        currentSentence = ""
        sleepTask?.cancel()
        sleepEndsAt = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        guard let minutes else { sleepEndsAt = nil; return }
        sleepEndsAt = Date.now.addingTimeInterval(Double(minutes) * 60)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes) * 60))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    private func configureAudioSession() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
    }

    private func configureRemoteCommands() {
        guard !remoteConfigured else { return }
        remoteConfigured = true
        let c = MPRemoteCommandCenter.shared()
        c.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in SpeechController.shared.togglePause() }
            return .success
        }
        c.playCommand.addTarget { _ in
            Task { @MainActor in if SpeechController.shared.isPaused { SpeechController.shared.togglePause() } }
            return .success
        }
        c.pauseCommand.addTarget { _ in
            Task { @MainActor in if !SpeechController.shared.isPaused { SpeechController.shared.togglePause() } }
            return .success
        }
        c.nextTrackCommand.addTarget { _ in
            Task { @MainActor in SpeechController.shared.skip(1) }
            return .success
        }
        c.previousTrackCommand.addTarget { _ in
            Task { @MainActor in SpeechController.shared.skip(-1) }
            return .success
        }
    }

    private func updateNowPlaying() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: bookTitle,
            MPMediaItemPropertyArtist: "Lukusali",
            MPNowPlayingInfoPropertyPlaybackRate: isPaused ? 0.0 : 1.0,
        ]
    }
}

/// Renders text to an audio file with the system voices ("TTS recording").
nonisolated final class SpeechRecorder: @unchecked Sendable {
    private let synth = AVSpeechSynthesizer()
    private var file: AVAudioFile?
    private var finished = false

    func record(text: String, voiceID: String?, language: String?, rate: Double, pitch: Double, to url: URL) async throws {
        let u = AVSpeechUtterance(string: text)
        let min = AVSpeechUtteranceMinimumSpeechRate, max = AVSpeechUtteranceMaximumSpeechRate
        u.rate = Float(Double(min) + (Double(max) - Double(min)) * rate)
        u.pitchMultiplier = Float(pitch)
        if let voiceID, let v = AVSpeechSynthesisVoice(identifier: voiceID) { u.voice = v }
        else if let language { u.voice = AVSpeechSynthesisVoice(language: language) }
        try? FileManager.default.removeItem(at: url)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            finished = false
            synth.write(u) { [self] buffer in
                guard !self.finished else { return }
                guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                if pcm.frameLength == 0 {
                    self.finished = true
                    self.file = nil
                    cont.resume()
                    return
                }
                do {
                    if self.file == nil {
                        self.file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                                    commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                    }
                    try self.file?.write(from: pcm)
                } catch {
                    self.finished = true
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
