import AVFoundation
import NaturalLanguage
import Speech
import UIKit

struct ConversationLine: Identifiable, Equatable {
    let id = UUID()
    var speaker: Int
    var language: AppLanguage
    var original: String
    var translation: String?
    var targetLanguage: AppLanguage?
    var note: String?
}

/// Two-way conversation translation.
///
/// How it works: the microphone runs with Apple's voice processing (noise suppression and echo
/// cancellation). When someone starts talking, speech recognizers for the candidate languages listen
/// to the same audio. When they stop, the transcript that is most confident (and that reads like its
/// language) wins. The first language heard becomes Speaker 1, the next different language becomes
/// Speaker 2, and from then on every turn is translated into the other speaker's language and read
/// aloud. While a translation is being read, the microphone is ignored.
@MainActor
final class ConversationEngine: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    enum Phase: Equatable { case idle, listening, hearing, working, speaking }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var speakers: [AppLanguage?] = [nil, nil]
    @Published private(set) var pinned: [Bool] = [false, false]
    @Published private(set) var lines: [ConversationLine] = []
    @Published private(set) var liveText = ""
    @Published private(set) var level: Float = 0
    @Published var message: String?
    /// Whose turn it is when speakers are switched with the button (the default).
    @Published private(set) var activeSpeaker = 0

    var isRunning: Bool { phase != .idle }
    private var openSpeaker = 0

    private let audioEngine = AVAudioEngine()
    private let router = AudioRouter()
    private let synthesizer = AVSpeechSynthesizer()
    private var recognizerCache: [AppLanguage: SFSpeechRecognizer] = [:]
    private var tapInstalled = false
    private var speakDone: CheckedContinuation<Void, Never>?
    private var interruptionObserver: NSObjectProtocol?

    private final class Attempt {
        let language: AppLanguage
        let request: SFSpeechAudioBufferRecognitionRequest
        var task: SFSpeechRecognitionTask?
        var latest: SFSpeechRecognitionResult?
        var finished = false
        init(language: AppLanguage, request: SFSpeechAudioBufferRecognitionRequest) {
            self.language = language
            self.request = request
        }
    }

    private var openAttempts: [Attempt] = []

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: Speakers

    func setSpeaker(_ index: Int, to language: AppLanguage?) {
        guard speakers.indices.contains(index) else { return }
        speakers[index] = language
        pinned[index] = language != nil
        retranslateWaitingLines()
    }

    func swapSpeakers() {
        speakers.swapAt(0, 1)
        pinned.swapAt(0, 1)
        for i in lines.indices { lines[i].speaker = 1 - lines[i].speaker }
    }

    func clear() {
        lines.removeAll()
        liveText = ""
        activeSpeaker = 0
        for i in 0..<2 where !pinned[i] { speakers[i] = nil }
    }

    /// The big switch button: finish what the current person was saying (translate it now) and
    /// listen for the other person.
    func switchSpeaker() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        if !openAttempts.isEmpty {
            let voiced = router.forceEnd() ?? 1
            speechEnded(voicedSeconds: voiced)
        }
        activeSpeaker = 1 - activeSpeaker
        liveText = ""
    }

    // MARK: Start and stop

    func start() async {
        guard phase == .idle else { return }
        message = nil

        guard await Self.requestSpeechPermission() else {
            message = "Speech recognition is turned off for TalkBridge. Turn it on in Settings > Privacy & Security > Speech Recognition."
            return
        }
        guard await Self.requestMicrophonePermission() else {
            message = "TalkBridge can't use the microphone. Turn it on in Settings > Privacy & Security > Microphone."
            return
        }

        do {
            try configureSession()
            try startAudio(noiseReduction: Prefs.noiseReduction)
        } catch {
            // Some audio routes refuse voice processing; try again without it.
            stopAudio()
            do {
                try startAudio(noiseReduction: false)
            } catch {
                message = "The microphone couldn't start: \(error.localizedDescription)"
                stopAudio()
                return
            }
        }

        phase = .listening
        UIApplication.shared.isIdleTimerDisabled = true
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.stop() }
        }
        Task { await TranslationBroker.shared.loadSupportedLanguages() }
    }

    func stop() {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
            interruptionObserver = nil
        }
        for attempt in openAttempts { attempt.task?.cancel() }
        openAttempts = []
        _ = router.end()
        stopAudio()
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        speakDone?.resume()
        speakDone = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        phase = .idle
        level = 0
        liveText = ""
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    private func startAudio(noiseReduction: Bool) throws {
        let input = audioEngine.inputNode
        if input.isVoiceProcessingEnabled != noiseReduction {
            try input.setVoiceProcessingEnabled(noiseReduction)
        }
        if noiseReduction {
            // Keep the translation voice at full volume while the microphone is processed.
            input.voiceProcessingOtherAudioDuckingConfiguration =
                AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "TalkBridge", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone input is available."])
        }

        router.reset()
        router.silenceSeconds = Prefs.silenceSeconds
        router.setEvents(AudioRouter.Events(
            speechStarted: { [weak self] in
                Task { @MainActor in self?.speechStarted() }
            },
            speechEnded: { [weak self] voiced in
                Task { @MainActor in self?.speechEnded(voicedSeconds: voiced) }
            },
            level: { [weak self] value in
                Task { @MainActor in self?.level = value }
            }
        ))

        let router = self.router
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            router.process(buffer)
        }
        tapInstalled = true
        audioEngine.prepare()
        try audioEngine.start()
    }

    private func stopAudio() {
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    // MARK: Utterances

    private func candidateLanguages() -> [AppLanguage] {
        if !Prefs.autoSwitch {
            // Manual turns: listen only in the current person's language once it is known.
            if let lang = speakers[activeSpeaker] { return [lang] }
            let other = speakers[1 - activeSpeaker]
            return AppLanguage.detectionCandidates(mandarin: Prefs.mandarin)
                .filter { $0.spokenFamily != other?.spokenFamily }
        }
        let known = speakers.compactMap { $0 }
        if known.count == 2 { return known }
        var list = known
        for lang in AppLanguage.detectionCandidates(mandarin: Prefs.mandarin)
        where !list.contains(where: { $0.spokenFamily == lang.spokenFamily }) {
            list.append(lang)
        }
        return list
    }

    private func recognizer(for lang: AppLanguage) -> SFSpeechRecognizer? {
        if let cached = recognizerCache[lang] { return cached }
        for locale in [lang.speechLocale] + lang.speechLocaleFallbacks {
            if let r = SFSpeechRecognizer(locale: locale) {
                r.defaultTaskHint = .dictation
                recognizerCache[lang] = r
                return r
            }
        }
        return nil
    }

    private func speechStarted() {
        guard phase == .listening || phase == .working else { return }
        for attempt in openAttempts { attempt.task?.cancel() }
        openAttempts = []

        var attempts: [Attempt] = []
        for lang in candidateLanguages() {
            guard let recognizer = recognizer(for: lang), recognizer.isAvailable else { continue }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            request.taskHint = .dictation
            if recognizer.supportsOnDeviceRecognition { request.requiresOnDeviceRecognition = true }
            let attempt = Attempt(language: lang, request: request)
            attempt.task = recognizer.recognitionTask(with: request) { [weak self, weak attempt] result, error in
                Task { @MainActor in
                    guard let self, let attempt else { return }
                    if let result {
                        attempt.latest = result
                        if result.isFinal { attempt.finished = true }
                        self.updateLiveText()
                    }
                    if error != nil { attempt.finished = true }
                }
            }
            attempts.append(attempt)
        }
        guard !attempts.isEmpty else {
            message = "Speech recognition isn't available right now. Check your internet connection or download the languages in Settings > General > Keyboard > Dictation Languages."
            return
        }
        openAttempts = attempts
        openSpeaker = activeSpeaker
        router.begin(attempts.map { $0.request })
        if phase == .listening { phase = .hearing }
        liveText = ""
    }

    private func speechEnded(voicedSeconds: Double) {
        let group = openAttempts
        openAttempts = []
        for request in router.end() { request.endAudio() }
        guard !group.isEmpty else { return }

        // A cough, a door, a clink: too short to be words.
        if voicedSeconds < 0.3 {
            for attempt in group { attempt.task?.cancel() }
            if phase == .hearing { phase = .listening }
            liveText = ""
            return
        }
        if phase == .hearing { phase = .working }
        let speaker = openSpeaker
        Task { await finish(group, turnOf: speaker) }
    }

    private func updateLiveText() {
        let candidates = openAttempts.compactMap { attempt -> (String, Double)? in
            guard let text = attempt.latest?.bestTranscription.formattedString, !text.isEmpty else { return nil }
            return (text, Self.languageMatch(text, for: attempt.language, among: openAttempts.map { $0.language }))
        }
        if let best = candidates.max(by: { $0.1 < $1.1 }) { liveText = best.0 }
    }

    private func finish(_ group: [Attempt], turnOf turnSpeaker: Int) async {
        // Wait for the recognizers' final answers (usually a few hundred milliseconds).
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline, group.contains(where: { !$0.finished }) {
            try? await Task.sleep(nanoseconds: 40_000_000)
        }
        for attempt in group where !attempt.finished { attempt.task?.finish() }

        let languages = group.map { $0.language }
        var best: (attempt: Attempt, text: String, score: Double)?
        for attempt in group {
            guard let result = attempt.latest else { continue }
            let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let segments = result.bestTranscription.segments
            let confidence = segments.isEmpty ? 0 : segments.map { Double($0.confidence) }.reduce(0, +) / Double(segments.count)
            let match = Self.languageMatch(text, for: attempt.language, among: languages)
            let score = confidence * 0.6 + match * 0.4
            if best == nil || score > best!.score { best = (attempt, text, score) }
        }
        liveText = ""

        let minimumScore = group.count == 1 ? -0.5 : 0.12
        guard let winner = best, winner.score > minimumScore else {
            if phase == .working || phase == .hearing { phase = .listening }
            return
        }

        let speakerIndex: Int
        if Prefs.autoSwitch {
            speakerIndex = assignSpeaker(for: winner.attempt.language)
        } else {
            speakerIndex = turnSpeaker
            if speakers[turnSpeaker] == nil {
                speakers[turnSpeaker] = winner.attempt.language
                retranslateWaitingLines()
            }
        }
        let language = speakers[speakerIndex] ?? winner.attempt.language
        let target = speakers[1 - speakerIndex]
        var line = ConversationLine(speaker: speakerIndex, language: language, original: winner.text,
                                    translation: nil, targetLanguage: target, note: nil)
        if target == nil { line.note = "Waiting for the other person to speak…" }
        lines.append(line)
        let lineID = line.id

        guard let target else {
            if phase == .working { phase = .listening }
            return
        }

        do {
            let translated = try await TranslationBroker.shared.translate(winner.text, from: language, to: target)
            if let i = lines.firstIndex(where: { $0.id == lineID }) {
                lines[i].translation = translated
                lines[i].note = nil
            }
            if Prefs.speakTranslations && phase != .idle {
                await speak(translated, in: target)
            }
        } catch {
            if let i = lines.firstIndex(where: { $0.id == lineID }) {
                lines[i].note = "Couldn't translate: \(error.localizedDescription)"
            }
        }
        if phase == .working || phase == .speaking { phase = .listening }
    }

    private func assignSpeaker(for lang: AppLanguage) -> Int {
        for i in 0..<2 {
            if let known = speakers[i], known.spokenFamily == lang.spokenFamily { return i }
        }
        for i in 0..<2 where speakers[i] == nil {
            speakers[i] = lang
            if i == 1 { retranslateWaitingLines() }
            return i
        }
        return 0
    }

    /// Once both languages are known, translate the lines that were waiting (shown, not read aloud).
    private func retranslateWaitingLines() {
        for line in lines where line.translation == nil {
            guard let target = speakers[1 - line.speaker], let source = speakers[line.speaker] else { continue }
            let id = line.id
            if let i = lines.firstIndex(where: { $0.id == id }) {
                lines[i].targetLanguage = target
                lines[i].note = "Translating…"
            }
            Task {
                let text = try? await TranslationBroker.shared.translate(line.original, from: source, to: target)
                if let i = lines.firstIndex(where: { $0.id == id }) {
                    lines[i].translation = text
                    lines[i].note = text == nil ? "Couldn't translate this line." : nil
                }
            }
        }
    }

    /// How much a piece of text reads like the given language (0…1).
    private static func languageMatch(_ text: String, for lang: AppLanguage, among languages: [AppLanguage]) -> Double {
        let recognizer = NLLanguageRecognizer()
        var constraints = Array(Set(languages.map { $0.nlLanguage }))
        if constraints.contains(.simplifiedChinese) || constraints.contains(.traditionalChinese) {
            constraints.append(contentsOf: [.simplifiedChinese, .traditionalChinese])
        }
        recognizer.languageConstraints = Array(Set(constraints))
        recognizer.processString(text)
        let hypotheses = recognizer.languageHypotheses(withMaximum: 6)
        if lang.isChinese {
            return (hypotheses[.simplifiedChinese] ?? 0) + (hypotheses[.traditionalChinese] ?? 0)
        }
        return hypotheses[lang.nlLanguage] ?? 0
    }

    // MARK: Speaking

    private func speak(_ text: String, in lang: AppLanguage) async {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.bestVoice(for: lang)
        utterance.rate = Prefs.speechRate
        router.setMuted(true)
        phase = .speaking
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            speakDone?.resume()
            speakDone = continuation
            synthesizer.speak(utterance)
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        router.setMuted(false)
    }

    static func bestVoice(for lang: AppLanguage) -> AVSpeechSynthesisVoice? {
        let code = lang.voiceLanguage
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language == code }
        if let best = voices.max(by: { $0.quality.rawValue < $1.quality.rawValue }) { return best }
        if let exact = AVSpeechSynthesisVoice(language: code) { return exact }
        let prefix = String(code.prefix(2))
        return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(prefix) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speakDone?.resume()
            self.speakDone = nil
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            self.speakDone?.resume()
            self.speakDone = nil
        }
    }

    // MARK: Permissions

    static func requestSpeechPermission() async -> Bool {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .authorized { return true }
        if status != .notDetermined { return false }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { newStatus in
                continuation.resume(returning: newStatus == .authorized)
            }
        }
    }

    static func requestMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default:
            return await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }
    }
}
