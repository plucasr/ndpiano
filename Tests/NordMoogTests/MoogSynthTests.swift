import XCTest
@testable import NordMoog

final class MoogSynthTests: XCTestCase {
    private func render(_ synth: MoogSynth, seconds: Double) -> [Float] {
        let frames = Int(seconds * synth.sampleRate)
        var buffer = [Float](repeating: 0, count: frames)
        return buffer.withUnsafeMutableBufferPointer { out in
            var done = 0
            while done < frames {
                let n = min(512, frames - done)
                synth.render(into: UnsafeMutableBufferPointer(rebasing: out[done..<done + n]), frames: n)
                done += n
            }
            return Array(out)
        }
    }

    private func rms(_ x: ArraySlice<Float>) -> Double {
        (x.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot()
    }

    private func synth(_ mode: MoogVoiceMode, _ edit: (inout MoogPatch) -> Void = { _ in }) -> MoogSynth {
        var p = MoogPatch()
        p.voiceMode = mode
        p.ampRelease = 0.05
        edit(&p)
        return MoogSynth(patch: p)
    }

    func testMonoPlaysOneVoiceLikeBefore() {
        let s = synth(.mono)
        for n in [60, 64, 67] { s.noteOn(note: n, velocity: 100) }
        _ = render(s, seconds: 0.1)
        XCTAssertEqual(s.soundingVoices, 1)
    }

    func testPolyPlaysAChordAndReleasesNotesIndependently() {
        let s = synth(.poly)
        for n in [60, 64, 67] { s.noteOn(note: n, velocity: 100) }
        let chord = render(s, seconds: 0.2)
        XCTAssertEqual(s.soundingVoices, 3)
        s.noteOff(note: 64)
        _ = render(s, seconds: 0.5) // past the 50 ms release
        XCTAssertEqual(s.soundingVoices, 2, "the other two keep sounding")
        XCTAssertLessThan(chord.map(abs).max() ?? 0, 1.5, "chord keeps headroom")
    }

    func testPolyStealsTheOldestNoteBeyondEightVoices() {
        let s = synth(.poly)
        for n in 60..<70 { s.noteOn(note: n, velocity: 100) } // 10 keys
        _ = render(s, seconds: 0.1)
        XCTAssertEqual(s.soundingVoices, MoogSynth.polyVoices)
        // The two oldest keys were stolen: releasing them changes nothing,
        // releasing the newest eight silences the synth.
        s.noteOff(note: 60); s.noteOff(note: 61)
        _ = render(s, seconds: 0.5)
        XCTAssertEqual(s.soundingVoices, MoogSynth.polyVoices)
        for n in 62..<70 { s.noteOff(note: n) }
        _ = render(s, seconds: 0.5)
        XCTAssertTrue(s.isSilent)
    }

    func testPolyVoiceStartsOnPitchWithoutGlidingFromPowerOn() {
        let s = synth(.poly) { $0.glideSeconds = 0.3 }
        s.noteOn(note: 48, velocity: 100) // 130.8 Hz
        _ = render(s, seconds: 0.01)
        XCTAssertEqual(s.pitchHz, 130.81, accuracy: 0.5, "no slide down from 440 Hz")
    }

    func testUnisonStacksFourDetunedVoicesAtAboutOneVoiceLevel() {
        let mono = synth(.mono) { $0.glideSeconds = 0 }
        mono.noteOn(note: 57, velocity: 100)
        let one = rms(render(mono, seconds: 0.6)[4800...])
        let uni = synth(.unison) { $0.glideSeconds = 0; $0.unisonDetuneCents = 15 }
        uni.noteOn(note: 57, velocity: 100)
        let stack = render(uni, seconds: 0.6)
        XCTAssertEqual(uni.soundingVoices, MoogSynth.unisonVoices)
        XCTAssertEqual(20 * log10(rms(stack[4800...]) / one), 0, accuracy: 4, "≈ same loudness")
        uni.noteOff(note: 57)
        _ = render(uni, seconds: 0.5)
        XCTAssertTrue(uni.isSilent)
    }

    func testSwitchingModeReleasesEverything() {
        let s = synth(.poly)
        for n in [60, 64] { s.noteOn(note: n, velocity: 100) }
        _ = render(s, seconds: 0.05)
        var p = s.patch
        p.voiceMode = .mono
        s.patch = p
        XCTAssertTrue(s.isSilent, "no stuck poly voices after switching to mono")
    }

    func testVoiceModeRoundTripsAndOldPatchesStayMono() throws {
        let old = try MoogPreset.decode(from: Data(#"{"name":"Old","patch":{"cutoffHz":900}}"#.utf8))
        XCTAssertEqual(old.patch.voiceMode, .mono)
        var p = MoogPatch()
        p.voiceMode = .unison
        p.unisonDetuneCents = 20
        let back = try MoogPreset.decode(from: MoogPreset(name: "U", patch: p).encode())
        XCTAssertEqual(back.patch.voiceMode, .unison)
        XCTAssertEqual(back.patch.unisonDetuneCents, 20)
    }
}
