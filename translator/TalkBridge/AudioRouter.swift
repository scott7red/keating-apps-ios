import AVFoundation
import Speech

/// Sits on the microphone's audio thread. It measures the level, decides when someone starts and
/// stops talking (with a noise floor that adapts to the room), keeps a short pre-roll so the first
/// syllable isn't lost, and feeds audio to whatever speech-recognition requests are open.
final class AudioRouter {
    struct Events {
        var speechStarted: () -> Void
        var speechEnded: (_ voicedSeconds: Double) -> Void
        var level: (_ normalized: Float) -> Void
    }

    private let lock = NSLock()
    private var events: Events?

    // Requests receiving audio for the current utterance.
    private var requests: [SFSpeechAudioBufferRecognitionRequest] = []
    private var preRoll: [AVAudioPCMBuffer] = []
    private var preRollFrames: AVAudioFrameCount = 0

    // Voice-activity detection state.
    private var muted = false
    private var speaking = false
    private var noiseFloorDb: Float = -55
    private var aboveSeconds: Double = 0
    private var belowSeconds: Double = 0
    private var voicedSeconds: Double = 0
    private var utteranceSeconds: Double = 0
    private var lastLevelReport: Double = 0
    private var clock: Double = 0

    var silenceSeconds: Double = 0.7
    let startMarginDb: Float = 10
    let endMarginDb: Float = 6
    let startHoldSeconds: Double = 0.12
    let maxUtteranceSeconds: Double = 25
    let preRollSeconds: Double = 0.6

    func setEvents(_ e: Events) { lock.lock(); events = e; lock.unlock() }

    /// While a translation is being read aloud the microphone is ignored, so the phone never translates itself.
    func setMuted(_ value: Bool) {
        lock.lock()
        muted = value
        if value {
            speaking = false
            aboveSeconds = 0
            belowSeconds = 0
            preRoll.removeAll()
            preRollFrames = 0
        }
        lock.unlock()
    }

    /// Starts sending audio (including the pre-roll) to these requests.
    func begin(_ newRequests: [SFSpeechAudioBufferRecognitionRequest]) {
        lock.lock()
        requests = newRequests
        for buffer in preRoll {
            for request in newRequests { request.append(buffer) }
        }
        preRoll.removeAll()
        preRollFrames = 0
        lock.unlock()
    }

    /// Stops feeding the current requests and returns them so the caller can close them.
    func end() -> [SFSpeechAudioBufferRecognitionRequest] {
        lock.lock()
        let done = requests
        requests = []
        lock.unlock()
        return done
    }

    /// Ends the current utterance now (the switch button). Returns its voiced length, or nil if nobody was talking.
    func forceEnd() -> Double? {
        lock.lock()
        defer { lock.unlock() }
        guard speaking else { return nil }
        speaking = false
        aboveSeconds = 0
        belowSeconds = 0
        return voicedSeconds
    }

    func reset() {
        lock.lock()
        requests = []
        preRoll.removeAll()
        preRollFrames = 0
        speaking = false
        aboveSeconds = 0
        belowSeconds = 0
        voicedSeconds = 0
        utteranceSeconds = 0
        noiseFloorDb = -55
        lock.unlock()
    }

    /// Called for every microphone buffer (audio thread).
    func process(_ buffer: AVAudioPCMBuffer) {
        let seconds = Double(buffer.frameLength) / max(buffer.format.sampleRate, 1)
        let db = Self.rmsDb(buffer)

        lock.lock()
        clock += seconds
        if muted {
            lock.unlock()
            return
        }

        var fireStart = false
        var fireEnd: Double? = nil

        if !speaking {
            // Track the room's noise: fall quickly, rise slowly.
            if db < noiseFloorDb {
                noiseFloorDb = noiseFloorDb * 0.7 + db * 0.3
            } else {
                noiseFloorDb = noiseFloorDb * 0.98 + db * 0.02
            }
            noiseFloorDb = min(max(noiseFloorDb, -80), -20)
            let threshold = max(noiseFloorDb + startMarginDb, -52)
            if db > threshold {
                aboveSeconds += seconds
            } else {
                aboveSeconds = 0
            }
            if aboveSeconds >= startHoldSeconds {
                speaking = true
                belowSeconds = 0
                voicedSeconds = aboveSeconds
                utteranceSeconds = aboveSeconds
                fireStart = true
            }
        } else {
            utteranceSeconds += seconds
            let threshold = max(noiseFloorDb + endMarginDb, -56)
            if db > threshold {
                belowSeconds = 0
                voicedSeconds += seconds
            } else {
                belowSeconds += seconds
            }
            if belowSeconds >= silenceSeconds || utteranceSeconds >= maxUtteranceSeconds {
                speaking = false
                aboveSeconds = 0
                fireEnd = voicedSeconds
            }
        }

        // Route the audio.
        if !requests.isEmpty {
            for request in requests { request.append(buffer) }
        } else if let copy = Self.copy(buffer) {
            preRoll.append(copy)
            preRollFrames += copy.frameLength
            // Outside speech keep only the last moment; once speech has started keep everything until requests open.
            if !speaking {
                let maxFrames = AVAudioFrameCount(preRollSeconds * buffer.format.sampleRate)
                while preRollFrames > maxFrames, let first = preRoll.first {
                    preRollFrames -= first.frameLength
                    preRoll.removeFirst()
                }
            }
        }

        let ev = events
        let reportLevel = clock - lastLevelReport > 0.05
        if reportLevel { lastLevelReport = clock }
        let floorDb = noiseFloorDb
        lock.unlock()

        if reportLevel, let ev {
            let normalized = max(0, min(1, (db - floorDb) / 40))
            ev.level(normalized)
        }
        if fireStart { ev?.speechStarted() }
        if let voiced = fireEnd { ev?.speechEnded(voiced) }
    }

    private static func rmsDb(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return -100 }
        let n = Int(buffer.frameLength)
        let samples = data[0]
        var sum: Float = 0
        for i in 0..<n {
            let s = samples[i]
            sum += s * s
        }
        let rms = sqrt(sum / Float(n))
        return 20 * log10(max(rms, 1e-7))
    }

    private static func copy(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: buffer.frameLength) else { return nil }
        out.frameLength = buffer.frameLength
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)
        if buffer.format.isInterleaved {
            if let src = buffer.floatChannelData, let dst = out.floatChannelData {
                dst[0].update(from: src[0], count: frames * channels)
                return out
            }
            if let src = buffer.int16ChannelData, let dst = out.int16ChannelData {
                dst[0].update(from: src[0], count: frames * channels)
                return out
            }
            return nil
        }
        if let src = buffer.floatChannelData, let dst = out.floatChannelData {
            for c in 0..<channels {
                dst[c].update(from: src[c], count: frames)
            }
            return out
        }
        if let src = buffer.int16ChannelData, let dst = out.int16ChannelData {
            for c in 0..<channels {
                dst[c].update(from: src[c], count: frames)
            }
            return out
        }
        return nil
    }
}
