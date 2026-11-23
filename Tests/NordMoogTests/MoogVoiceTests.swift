import XCTest
@testable import NordMoog

final class MoogVoiceTests: XCTestCase {
    private func render(_ voice: MoogVoice, seconds: Double) -> [Float] {
        let frames = Int(seconds * voice.sampleRate)
        var buffer = [Float](repeating: 0, count: frames)
        return buffer.withUnsafeMutableBufferPointer { out in
            voice.render(into: out, frames: frames)
            return Array(out)
        }
    }

    private func rms(_ samples: [Float]) -> Double {
        sqrt(samples.reduce(0) { $0 + Double($1) * Double($1) } / Double(samples.count))
    }

    func testNoteOnRendersAudio() {
        let voice = MoogVoice()
        voice.noteOn(note: 69, velocity: 100)
        let audio = render(voice, seconds: 0.5)
        XCTAssertGreaterThan(rms(audio), 0.01, "a held note must produce audible output")
        XCTAssertTrue(audio.allSatisfy { $0.isFinite }, "output must stay finite")
        XCTAssertTrue(audio.allSatisfy { abs($0) < 4 }, "output must not blow up")
    }

    func testNoteOffDecaysToSilence() {
        let voice = MoogVoice()
        voice.noteOn(note: 69, velocity: 100)
        _ = render(voice, seconds: 0.2)
        voice.noteOff(note: 69)
        let tail = render(voice, seconds: 2)
        XCTAssertLessThan(rms(Array(tail.suffix(1000))), 0.001,
                          "after release the voice must decay to silence")
        XCTAssertTrue(voice.isSilent)
    }

    func testGlideApproachesTargetGradually() {
        var patch = MoogPatch.lead
        patch.glideSeconds = 0.5
        let voice = MoogVoice(patch: patch)
        voice.noteOn(note: 69, velocity: 100)
        voice.noteOff(note: 69)
        voice.noteOn(note: 81, velocity: 100)
        var early = [Float](repeating: 0, count: 64)
        early.withUnsafeMutableBufferPointer { voice.render(into: $0, frames: 64) }
        let soon = voice.pitchHz
        _ = render(voice, seconds: 2)
        let settled = voice.pitchHz
        XCTAssertLessThan(soon, settled - 1, "glide on: pitch must start below the target")
        XCTAssertEqual(settled, MoogVoice.noteHz(81), accuracy: 1,
                       "glide must settle at the target note")
    }

    func testNoGlideSnapsToTarget() {
        var patch = MoogPatch.lead
        patch.glideSeconds = 0
        let voice = MoogVoice(patch: patch)
        voice.noteOn(note: 69, velocity: 100)
        voice.noteOff(note: 69)
        voice.noteOn(note: 81, velocity: 100)
        var block = [Float](repeating: 0, count: 64)
        block.withUnsafeMutableBufferPointer { voice.render(into: $0, frames: 64) }
        XCTAssertEqual(voice.pitchHz, MoogVoice.noteHz(81), accuracy: 0.01)
    }

    func testFilterEnvelopeOpensCutoff() {
        // Base cutoff far below the note's fundamental: with no env sweep the
        // note is choked to near silence; a strong positive sweep lets the
        // attack through, so the swept note must be much louder.
        func loudness(_ patch: MoogPatch) -> Double {
            let voice = MoogVoice(patch: patch)
            voice.noteOn(note: 69, velocity: 100)
            return rms(render(voice, seconds: 0.1))
        }
        var swept = MoogPatch.lead
        swept.cutoffHz = 100
        swept.resonance = 0
        swept.keyTrack = 0
        swept.filterEnvOctaves = 4
        var flat = swept
        flat.filterEnvOctaves = 0
        XCTAssertGreaterThan(loudness(swept), loudness(flat) * 3,
                             "a positive env sweep must open the filter")
    }

    func testPatchCodableRoundTrip() throws {
        var patch = MoogPatch.lead
        patch.cutoffHz = 777
        patch.osc3Level = 0.5
        let data = try JSONEncoder().encode(patch)
        XCTAssertEqual(try JSONDecoder().decode(MoogPatch.self, from: data), patch)
    }
}

extension MoogVoiceTests {
    func testPresetDecodeWrappedAndBare() throws {
        let wrapped = #"{"name":"Mini Lead","version":1,"patch":{"cutoffHz":777}}"#.data(using: .utf8)!
        let preset = try MoogPreset.decode(from: wrapped)
        XCTAssertEqual(preset.name, "Mini Lead")
        XCTAssertEqual(preset.patch.cutoffHz, 777)

        let bare = #"{"cutoffHz":555,"glideSeconds":0.1}"#.data(using: .utf8)!
        let barePreset = try MoogPreset.decode(from: bare)
        XCTAssertEqual(barePreset.patch.cutoffHz, 555)
        XCTAssertEqual(barePreset.patch.glideSeconds, 0.1)
    }
}

extension MoogVoiceTests {
    /// Every factory preset must render audible, finite output and round-trip
    /// through the .moog file encoding.
    func testFactoryPresetsRender() throws {
        XCTAssertFalse(MoogFactory.presets.isEmpty)
        for (name, patch) in MoogFactory.presets {
            let data = try MoogPreset(name: name, patch: patch).encode()
            let decoded = try MoogPreset.decode(from: data)
            XCTAssertEqual(decoded.patch, patch, name)
            let voice = MoogVoice(patch: patch)
            voice.noteOn(note: 57, velocity: 110)
            let audio = render(voice, seconds: 0.3)
            XCTAssertTrue(audio.allSatisfy { $0.isFinite }, name)
            XCTAssertGreaterThan(rms(audio), 0.005, "\(name) must be audible")
        }
    }
}

extension MoogVoiceTests {
    private func crossings(_ samples: [Float]) -> Int {
        var n = 0, prev: Float = 0
        for s in samples { if prev <= 0 && s > 0 { n += 1 }; prev = s }
        return n
    }

    /// +12 semitones of bend ≈ doubles the pitch (zero-crossing proxy), and
    /// vibrato ≈ leaves the average pitch unchanged.
    func testBendAndVibratoAffectPitch() {
        var patch = MoogPatch.lead
        patch.filterEnvOctaves = 0
        patch.resonance = 0
        let base = MoogVoice(patch: patch)
        base.noteOn(note: 69, velocity: 100)
        let baseCrossings = crossings(render(base, seconds: 0.3))

        let bent = MoogVoice(patch: patch)
        bent.bendSemis = 12
        bent.noteOn(note: 69, velocity: 100)
        let bentCrossings = crossings(render(bent, seconds: 0.3))
        XCTAssertEqual(Double(bentCrossings), Double(baseCrossings) * 2, accuracy: Double(baseCrossings) * 0.5,
                       "+12st bend must roughly double the pitch (base \(baseCrossings), bent \(bentCrossings))")

        let vib = MoogVoice(patch: patch)
        vib.vibratoSemis = 0.5
        vib.noteOn(note: 69, velocity: 100)
        let vibCrossings = crossings(render(vib, seconds: 1))
        XCTAssertEqual(Double(vibCrossings), Double(baseCrossings) * 10.0 / 3.0, accuracy: Double(baseCrossings),
                       "vibrato must not move the average pitch much")
    }
}

extension MoogVoiceTests {
    /// Osc 2's semitone interval: +12 alone doubles the pitch.
    func testOsc2SemisShiftsPitch() {
        var p = MoogPatch()
        p.osc1Level = 0
        p.osc3Level = 0
        p.osc2DetuneCents = 0
        p.cutoffHz = 12_000
        p.filterEnvOctaves = 0
        p.glideSeconds = 0
        let plain = MoogVoice(patch: p)
        plain.noteOn(note: 57, velocity: 100)
        let base = crossingsPerTake(render(plain, seconds: 0.5))
        p.osc2Semis = 12
        let up = MoogVoice(patch: p)
        up.noteOn(note: 57, velocity: 100)
        XCTAssertEqual(Double(crossingsPerTake(render(up, seconds: 0.5))) / Double(base), 2, accuracy: 0.05)
    }

    private func crossingsPerTake(_ samples: [Float]) -> Int {
        var n = 0, prev: Float = 0
        for s in samples.dropFirst(2400) { if prev <= 0 && s > 0 { n += 1 }; prev = s }
        return n
    }

    /// The lead presets sit within a comfortable loudness window of each
    /// other (switching presets mid-set shouldn't jump ±10 dB) and never
    /// clip hard, low or high on the keyboard.
    func testLeadPresetsAreLevelMatched() {
        let leads = ["Mini Lead", "Prog Lead", "Square Lead", "Fat Saw Lead", "Fifths Lead",
                     "Octave Stack", "Screamer", "Nasal Pulse", "Soft Sine Lead", "Brass Lead",
                     "Portamento Lead", "Squelch Lead", "Bright Unison", "Breathy Lead", "Hollow Square"]
        var levels: [String: Double] = [:]
        for name in leads {
            guard let patch = MoogFactory.presets.first(where: { $0.name == name })?.patch else {
                XCTFail("missing \(name)"); continue
            }
            var total = 0.0
            for note in [55, 67, 79] {
                let v = MoogVoice(patch: patch)
                v.noteOn(note: note, velocity: 100)
                let audio = render(v, seconds: 0.8)
                XCTAssertLessThan(audio.map(abs).max() ?? 0, 1.5, "\(name) @\(note) clips")
                total += rms(Array(audio.dropFirst(4800)))
            }
            levels[name] = 20 * log10(total / 3)
        }
        let ref = levels["Mini Lead"] ?? 0
        for (name, db) in levels.sorted(by: { $0.key < $1.key }) {
            print(String(format: "  %-16@ %+.1f dB vs Mini Lead", name as NSString, db - ref))
            XCTAssertEqual(db, ref, accuracy: 9, "\(name) level")
        }
    }
}
