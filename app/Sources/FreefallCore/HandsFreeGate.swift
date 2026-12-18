import Foundation

public struct HandsFreeGate: Sendable {
    public enum Action: Equatable, Sendable {
        case none
        case speechStarted
        case commit([Data])
    }

    public var speechThreshold: Double
    public var onsetMargin: Double
    public var continueMargin: Double
    public var preRollChunks: Int
    public var minOnsetFrames: Int
    public var minSpeechDuration: TimeInterval
    public var silenceDuration: TimeInterval
    public var maxUtteranceDuration: TimeInterval
    public var unmuteCooldown: TimeInterval

    private var noiseFloor: Double = 0.08
    private var preRoll: [Data] = []
    private var onsetChunks: [Data] = []
    private var onsetStart: TimeInterval?
    private var activeChunks: [Data] = []
    private var speechStart: TimeInterval?
    private var lastVoiceAt: TimeInterval?
    private var voicedDuration: TimeInterval = 0
    private var lastChunkAt: TimeInterval?
    private var mutedUntil: TimeInterval = 0
    private var wasMuted = false

    public init(
        speechThreshold: Double = 0.24,
        onsetMargin: Double = 0.14,
        continueMargin: Double = 0.08,
        preRollChunks: Int = 6,
        minOnsetFrames: Int = 2,
        minSpeechDuration: TimeInterval = 0.25,
        silenceDuration: TimeInterval = 1.85,
        maxUtteranceDuration: TimeInterval = 30.0,
        unmuteCooldown: TimeInterval = 0.5
    ) {
        self.speechThreshold = speechThreshold
        self.onsetMargin = onsetMargin
        self.continueMargin = continueMargin
        self.preRollChunks = max(0, preRollChunks)
        self.minOnsetFrames = max(1, minOnsetFrames)
        self.minSpeechDuration = minSpeechDuration
        self.silenceDuration = silenceDuration
        self.maxUtteranceDuration = maxUtteranceDuration
        self.unmuteCooldown = unmuteCooldown
    }

    public mutating func reset() {
        preRoll.removeAll()
        onsetChunks.removeAll()
        onsetStart = nil
        activeChunks.removeAll()
        speechStart = nil
        lastVoiceAt = nil
        voicedDuration = 0
        lastChunkAt = nil
        mutedUntil = 0
        wasMuted = false
    }

    public static func pcmLevel(_ pcm: Data) -> Double {
        let count = pcm.count / 2
        guard count > 0 else { return 0 }
        var sum = 0.0
        pcm.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for i in 0..<count {
                let lo = UInt16(bytes[i * 2])
                let hi = UInt16(bytes[i * 2 + 1]) << 8
                let sample = Int16(bitPattern: lo | hi)
                let f = Double(sample) / 32768.0
                sum += f * f
            }
        }
        let rms = (sum / Double(count)).squareRoot()
        guard rms > 0 else { return 0 }
        let db = 20.0 * log10(rms)
        return min(1.0, max(0.0, (db + 50.0) / 50.0))
    }

    public mutating func push(pcm: Data, now: TimeInterval, muted: Bool, level overrideLevel: Double? = nil) -> Action {
        let dt: TimeInterval
        if let prev = lastChunkAt, now >= prev {
            dt = min(0.2, now - prev)
        } else {
            dt = 0.04
        }
        lastChunkAt = now

        if muted {
            wasMuted = true
            clearSpeech()
            preRoll.removeAll()
            return .none
        }
        if wasMuted {
            wasMuted = false
            mutedUntil = now + unmuteCooldown
        }
        if now < mutedUntil {
            clearSpeech()
            preRoll.removeAll()
            return .none
        }

        let level = overrideLevel ?? Self.pcmLevel(pcm)
        let onsetCut = max(speechThreshold, noiseFloor + onsetMargin)
        let continueCut = max(speechThreshold * 0.75, noiseFloor + continueMargin)

        if speechStart == nil {
            if level >= onsetCut {
                if onsetStart == nil { onsetStart = now }
                onsetChunks.append(pcm)
                if onsetChunks.count >= minOnsetFrames {
                    speechStart = onsetStart ?? now
                    lastVoiceAt = now
                    voicedDuration = Double(onsetChunks.count) * max(dt, 0.02)
                    activeChunks = preRoll + onsetChunks
                    preRoll.removeAll()
                    onsetChunks.removeAll()
                    onsetStart = nil
                    return .speechStarted
                }
                return .none
            }
            if !onsetChunks.isEmpty {
                for chunk in onsetChunks { appendPreRoll(chunk) }
                onsetChunks.removeAll()
                onsetStart = nil
            }
            noiseFloor = min(0.30, max(0.0, noiseFloor * 0.95 + level * 0.05))
            appendPreRoll(pcm)
            return .none
        }

        activeChunks.append(pcm)
        if level >= continueCut {
            lastVoiceAt = now
            voicedDuration += max(dt, 0.02)
        }

        let start = speechStart ?? now
        let lastVoice = lastVoiceAt ?? start
        if now - start >= maxUtteranceDuration {
            let committed = activeChunks
            clearSpeech()
            return voicedDuration >= minSpeechDuration ? .commit(committed) : .none
        }
        if now - lastVoice >= silenceDuration {
            let committed = activeChunks
            let enoughSpeech = voicedDuration >= minSpeechDuration
            clearSpeech()
            return enoughSpeech ? .commit(committed) : .none
        }
        return .none
    }

    private mutating func appendPreRoll(_ pcm: Data) {
        guard preRollChunks > 0 else { return }
        preRoll.append(pcm)
        if preRoll.count > preRollChunks {
            preRoll.removeFirst(preRoll.count - preRollChunks)
        }
    }

    private mutating func clearSpeech() {
        onsetChunks.removeAll()
        onsetStart = nil
        activeChunks.removeAll()
        speechStart = nil
        lastVoiceAt = nil
        voicedDuration = 0
    }
}
