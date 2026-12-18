import Foundation
import Testing
@testable import FreefallCore

@Suite("HandsFreeGateTests")
struct HandsFreeGateTests {
    private func chunk(_ sample: Int16, frames: Int = 960) -> Data {
        var data = Data(capacity: frames * 2)
        let u = UInt16(bitPattern: sample)
        let lo = UInt8(u & 0xFF)
        let hi = UInt8(u >> 8)
        for _ in 0..<frames {
            data.append(lo)
            data.append(hi)
        }
        return data
    }

    @Test func silenceNeverCommitsAndSingleClickIsIgnored() {
        var gate = HandsFreeGate()
        let quiet = chunk(0)
        let click = chunk(8000)
        var t = 0.0
        for _ in 0..<20 {
            #expect(gate.push(pcm: quiet, now: t, muted: false) == .none)
            t += 0.04
        }
        #expect(gate.push(pcm: click, now: t, muted: false) == .none)
        t += 0.04
        for _ in 0..<40 {
            #expect(gate.push(pcm: quiet, now: t, muted: false) == .none)
            t += 0.04
        }
    }

    @Test func speechWithPreRollCommitsAfterPause() {
        var gate = HandsFreeGate(preRollChunks: 3, minOnsetFrames: 2, minSpeechDuration: 0.2, silenceDuration: 0.2)
        let quiet = chunk(10)
        let voice = chunk(6000)
        var t = 0.0
        for _ in 0..<5 {
            #expect(gate.push(pcm: quiet, now: t, muted: false) == .none)
            t += 0.04
        }
        #expect(gate.push(pcm: voice, now: t, muted: false) == .none)
        t += 0.04
        #expect(gate.push(pcm: voice, now: t, muted: false) == .speechStarted)
        t += 0.04
        for _ in 0..<6 {
            #expect(gate.push(pcm: voice, now: t, muted: false) == .none)
            t += 0.04
        }
        var committed: [Data]?
        for _ in 0..<10 {
            if case .commit(let chunks) = gate.push(pcm: quiet, now: t, muted: false) {
                committed = chunks
                break
            }
            t += 0.04
        }
        #expect(committed != nil)
        #expect((committed?.count ?? 0) >= 11)
        #expect(committed?.first == quiet)
    }

    @Test func mutedWhileSpeakingDropsAudioAndAppliesCooldown() {
        var gate = HandsFreeGate(minOnsetFrames: 2, minSpeechDuration: 0.1, silenceDuration: 0.12, unmuteCooldown: 0.2)
        let voice = chunk(9000)
        let quiet = chunk(0)
        #expect(gate.push(pcm: voice, now: 0.0, muted: true) == .none)
        #expect(gate.push(pcm: voice, now: 0.04, muted: true) == .none)
        #expect(gate.push(pcm: voice, now: 0.08, muted: false) == .none)
        #expect(gate.push(pcm: voice, now: 0.12, muted: false) == .none)
        #expect(gate.push(pcm: voice, now: 0.30, muted: false) == .none)
        #expect(gate.push(pcm: voice, now: 0.34, muted: false) == .speechStarted)
        #expect(gate.push(pcm: voice, now: 0.38, muted: false) == .none)
        #expect(gate.push(pcm: voice, now: 0.42, muted: false) == .none)
        var committed = false
        var t = 0.46
        for _ in 0..<8 {
            if case .commit = gate.push(pcm: quiet, now: t, muted: false) {
                committed = true
                break
            }
            t += 0.04
        }
        #expect(committed)
    }

    @Test func shortNoiseBelowMinSpeechIsDiscarded() {
        var gate = HandsFreeGate(minOnsetFrames: 2, minSpeechDuration: 0.3, silenceDuration: 0.12)
        let voice = chunk(8000)
        let quiet = chunk(0)
        #expect(gate.push(pcm: voice, now: 0.0, muted: false) == .none)
        #expect(gate.push(pcm: voice, now: 0.04, muted: false) == .speechStarted)
        var t = 0.08
        for _ in 0..<10 {
            #expect(gate.push(pcm: quiet, now: t, muted: false) == .none)
            t += 0.04
        }
    }

    @Test func defaultPausePreservesMidSentenceThinkingPause() {
        var gate = HandsFreeGate()
        let voice = chunk(7000)
        let quiet = chunk(0)
        var t = 0.0
        for _ in 0..<10 {
            _ = gate.push(pcm: voice, now: t, muted: false)
            t += 0.04
        }
        for _ in 0..<30 {
            #expect(gate.push(pcm: quiet, now: t, muted: false) == .none)
            t += 0.04
        }
        for _ in 0..<10 {
            #expect(gate.push(pcm: voice, now: t, muted: false) == .none)
            t += 0.04
        }
        var committed = false
        for _ in 0..<60 {
            if case .commit = gate.push(pcm: quiet, now: t, muted: false) {
                committed = true
                break
            }
            t += 0.04
        }
        #expect(committed)
    }
}
