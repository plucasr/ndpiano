import XCTest
@testable import NordTonewheel

final class TonewheelOrganTests: XCTestCase {
    let rate = 48_000.0

    /// Render `seconds` of audio; returns the left channel.
    private func render(_ organ: TonewheelOrgan, seconds: Double) -> [Float] {
        let frames = Int(seconds * rate)
        var l = [Float](repeating: 0, count: frames)
        var r = [Float](repeating: 0, count: frames)
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                var done = 0
                while done < frames { // host-sized blocks
                    let n = min(512, frames - done)
                    organ.render(left: lp.baseAddress! + done, right: rp.baseAddress! + done, frames: n)
                    done += n
                }
            }
        }
        return l
    }

    /// A dry organ (no Leslie / scanner / drive) so measurements see the wheels.
    private func dry(_ edit: (inout OrganPatch) -> Void = { _ in }) -> TonewheelOrgan {
        var p = OrganPatch()
        p.leslieOn = false
        p.vibratoOn = false
        p.drive = 0
        p.keyClick = 0
        edit(&p)
        return TonewheelOrgan(patch: p, sampleRate: rate)
    }

    private func crossingsPerSecond(_ x: ArraySlice<Float>) -> Double {
        var n = 0
        var prev = x.first ?? 0
        for s in x.dropFirst() { if prev <= 0 && s > 0 { n += 1 }; prev = s }
        return Double(n) / (Double(x.count) / rate)
    }

    private func rms(_ x: ArraySlice<Float>) -> Double {
        (x.reduce(0) { $0 + Double($1 * $1) } / Double(max(1, x.count))).squareRoot()
    }

    func testWheelPitchesFollowGearRatios() {
        XCTAssertEqual(TonewheelOrgan.wheelFrequency(46), 440, accuracy: 1e-9, "A on wheel 46")
        XCTAssertEqual(TonewheelOrgan.wheelFrequency(1), 32.69, accuracy: 0.01)
        // Gear ratios sit within ~1 cent of equal temperament.
        for w in 1...TonewheelOrgan.wheelCount {
            let et = 440 * pow(2, Double(w - 46) / 12)
            let cents = 1200 * log2(TonewheelOrgan.wheelFrequency(w) / et)
            XCTAssertLessThan(abs(cents), 1.5, "wheel \(w) off by \(cents) cents")
        }
    }

    func testDrawbarWheelMappingAndFoldback() {
        // Middle C: 8′ is wheel 37 (261.6 Hz), 16′ an octave below, 1′ three above.
        XCTAssertEqual(TonewheelOrgan.wheel(forNote: 60, drawbar: 2), 37)
        XCTAssertEqual(TonewheelOrgan.wheel(forNote: 60, drawbar: 0), 25)
        XCTAssertEqual(TonewheelOrgan.wheel(forNote: 60, drawbar: 8), 73)
        // Top key's 1′ would be wheel 109 — folds back into the generator.
        XCTAssertLessThanOrEqual(TonewheelOrgan.wheel(forNote: 96, drawbar: 8), 91)
        // Below the manual folds up.
        XCTAssertGreaterThanOrEqual(TonewheelOrgan.wheel(forNote: 21, drawbar: 0), 1)
    }

    func testEightFootPlaysTheKeyPitchAndFourFootTheOctave() {
        let eight = dry { $0.drawbars = [0, 0, 8, 0, 0, 0, 0, 0, 0] }
        eight.noteOn(note: 69)
        let a = render(eight, seconds: 0.5)
        XCTAssertEqual(crossingsPerSecond(a[4800...]), 440, accuracy: 6)

        let four = dry { $0.drawbars = [0, 0, 0, 8, 0, 0, 0, 0, 0] }
        four.noteOn(note: 69)
        let b = render(four, seconds: 0.5)
        XCTAssertEqual(crossingsPerSecond(b[4800...]), 880, accuracy: 10)
    }

    func testDrawbarStepsAreAboutThreeDecibels() {
        func level(_ bar: Int) -> Double {
            let o = dry { $0.drawbars = [0, 0, bar, 0, 0, 0, 0, 0, 0] }
            o.noteOn(note: 60)
            return rms(render(o, seconds: 0.3)[4800...])
        }
        let full = level(8), half = level(4)
        XCTAssertEqual(20 * log10(full / half), 12, accuracy: 0.5)
        XCTAssertEqual(level(0), 0, accuracy: 1e-9)
    }

    func testSilentWithoutKeysAndAfterRelease() {
        let o = dry()
        XCTAssertEqual(rms(render(o, seconds: 0.1)[...]), 0, accuracy: 1e-9)
        o.noteOn(note: 60)
        XCTAssertGreaterThan(rms(render(o, seconds: 0.2)[...]), 0.01)
        o.noteOff(note: 60)
        let tail = render(o, seconds: 0.2)
        XCTAssertLessThan(rms(tail[2400...]), 1e-5, "no sustain once the key opens")
    }

    func testPercussionIsSingleTriggerAndDecays() {
        // Drawbars all in: only the percussion sounds.
        let o = dry {
            $0.drawbars = [0, 0, 0, 0, 0, 0, 0, 0, 0]
            $0.percussionOn = true
            $0.percussionFast = true
        }
        o.noteOn(note: 60)
        let first = render(o, seconds: 1.0)
        let attack = rms(first[480..<4800])
        XCTAssertGreaterThan(attack, 0.01, "percussion strikes")
        XCTAssertLessThan(rms(first[43200...]), attack * 0.01, "and decays fast")
        // A second key while the first is held: no new strike.
        o.noteOn(note: 64)
        XCTAssertLessThan(rms(render(o, seconds: 0.1)[...]), attack * 0.01)
        // Release everything, play again: it re-triggers.
        o.noteOff(note: 60); o.noteOff(note: 64)
        _ = render(o, seconds: 0.05)
        o.noteOn(note: 67)
        XCTAssertGreaterThan(rms(render(o, seconds: 0.1)[480...]), 0.01)
    }

    func testPercussionThirdUsesTwoAndTwoThirds() {
        let o = dry {
            $0.drawbars = [0, 0, 0, 0, 0, 0, 0, 0, 0]
            $0.percussionOn = true
            $0.percussionThird = true
            $0.percussionFast = false
        }
        o.noteOn(note: 57) // A3 = 220 Hz → 2⅔′ ≈ 660 Hz
        let x = render(o, seconds: 0.3)
        XCTAssertEqual(crossingsPerSecond(x[2400...]), 660, accuracy: 10)
    }

    func testLeslieSpinsUpWithInertiaAndModWheelForcesFast() {
        var p = OrganPatch()
        p.leslieSpeed = .slow
        let o = TonewheelOrgan(patch: p, sampleRate: rate)
        XCTAssertEqual(o.hornHz, 0.83, accuracy: 0.01)
        o.modWheel = 1 // lever up → fast
        _ = render(o, seconds: 0.3)
        XCTAssertGreaterThan(o.hornHz, 2, "horn is quick")
        XCTAssertLessThan(o.drumHz, 2.5, "drum is heavy")
        _ = render(o, seconds: 3)
        XCTAssertEqual(o.hornHz, 6.75, accuracy: 0.1)
        XCTAssertLessThan(o.drumHz, 5.6, "drum still winding up after ~3 s")
        _ = render(o, seconds: 4)
        XCTAssertEqual(o.drumHz, 5.9, accuracy: 0.2)
        o.modWheel = 0
        _ = render(o, seconds: 6)
        XCTAssertEqual(o.hornHz, 0.83, accuracy: 0.05)
    }

    func testFullChordWithEverythingStaysBoundedAndFinite() {
        var p = OrganPatch()
        p.drawbars = Array(repeating: 8, count: 9)
        p.drive = 1
        p.vibratoOn = true
        p.keyClick = 1
        p.leslieSpeed = .fast
        let o = TonewheelOrgan(patch: p, sampleRate: rate)
        for n in [36, 48, 55, 60, 64, 67, 72, 76, 79, 84] { o.noteOn(note: n) }
        let x = render(o, seconds: 1)
        XCTAssertTrue(x.allSatisfy { $0.isFinite })
        XCTAssertLessThan(x.map(abs).max() ?? 0, 1.6)
        XCTAssertGreaterThan(rms(x[...]), 0.05)
    }

    func testPatchDecodesPartialJSONAndClampsDrawbars() throws {
        let data = Data(#"{"name":"X","patch":{"drawbars":[8,8,12,-1],"percussionOn":true}}"#.utf8)
        let preset = try OrganPreset.decode(from: data)
        XCTAssertEqual(preset.patch.drawbars, [8, 8, 8, 0, 0, 0, 0, 0, 0])
        XCTAssertTrue(preset.patch.percussionOn)
        XCTAssertEqual(preset.patch.leslieSpeed, .slow, "missing keys use defaults")
        let round = try OrganPreset.decode(from: preset.encode())
        XCTAssertEqual(round.patch, preset.patch)
        XCTAssertEqual(OrganFactory.presets.count, 7)
        XCTAssertTrue(OrganFactory.presets.allSatisfy { $0.patch.drawbars.count == 9 })
    }

    // MARK: - Leakage, split manuals, pedals

    func testLeakageAddsAFaintHaloOnly() {
        func take(_ leak: Double) -> [Float] {
            let o = dry { $0.drawbars = [0, 0, 8, 0, 0, 0, 0, 0, 0]; $0.leakage = leak }
            o.noteOn(note: 69)
            return render(o, seconds: 0.3)
        }
        let clean = take(0), leaky = take(1)
        // Same wheel phases (deterministic seed) → the difference is the leak.
        let diff = zip(clean, leaky).map { $0.1 - $0.0 }
        let ratio = rms(diff[4800...]) / rms(clean[4800...])
        XCTAssertGreaterThan(ratio, 0.003, "leakage audible in the halo")
        XCTAssertLessThan(ratio, 0.05, "but well below the note (≈ −30 dB or less)")
        XCTAssertEqual(rms(take(0)[4800...]), rms(clean[4800...]), accuracy: 1e-9)
    }

    func testSplitPlaysTheLowerRegistrationBelowTheSplit() {
        let o = dry {
            $0.drawbars = [0, 0, 0, 8, 0, 0, 0, 0, 0]       // upper: 4′ only
            $0.lowerDrawbars = [0, 0, 8, 0, 0, 0, 0, 0, 0]  // lower: 8′ only
            $0.splitOn = true
            $0.splitKey = 60
            $0.leakage = 0
        }
        o.noteOn(note: 57) // A3, below the split → lower 8′ = 220 Hz
        let low = render(o, seconds: 0.4)
        XCTAssertEqual(crossingsPerSecond(low[4800...]), 220, accuracy: 5)
        o.noteOff(note: 57)
        _ = render(o, seconds: 0.05)
        o.noteOn(note: 69) // A4, above → upper 4′ = 880 Hz
        let high = render(o, seconds: 0.4)
        XCTAssertEqual(crossingsPerSecond(high[4800...]), 880, accuracy: 10)
    }

    func testPedalsPlaySixteenFootBelowThePedalSplit() {
        let o = dry {
            $0.drawbars = [0, 0, 0, 0, 0, 0, 0, 0, 0]
            $0.pedalsOn = true
            $0.pedalSplitKey = 48
            $0.pedalDrawbars = [8, 0] // 16′ only
            $0.leakage = 0
        }
        o.noteOn(note: 45) // A2 key → 16′ = 55 Hz
        let x = render(o, seconds: 1.0)
        XCTAssertEqual(crossingsPerSecond(x[9600...]), 55, accuracy: 2)
        XCTAssertEqual(o.heldNotes, [45])
    }

    func testPercussionOnlyStrikesOnTheUpperManual() {
        let o = dry {
            $0.drawbars = [0, 0, 0, 0, 0, 0, 0, 0, 0]
            $0.lowerDrawbars = [0, 0, 0, 0, 0, 0, 0, 0, 0]
            $0.percussionOn = true
            $0.splitOn = true
            $0.splitKey = 60
            $0.leakage = 0
        }
        o.noteOn(note: 48) // lower manual: silent registration, no percussion
        XCTAssertLessThan(rms(render(o, seconds: 0.1)[...]), 1e-6)
        o.noteOn(note: 72) // upper key while a lower key is held: still strikes
        XCTAssertGreaterThan(rms(render(o, seconds: 0.1)[480...]), 0.01)
    }

    func testNewPatchFieldsDecodeWithDefaults() throws {
        let old = try OrganPreset.decode(from: Data(#"{"name":"Old","patch":{"drawbars":[8,8,8]}}"#.utf8))
        XCTAssertFalse(old.patch.splitOn)
        XCTAssertEqual(old.patch.lowerRegistration, "008800000")
        XCTAssertEqual(old.patch.pedalRegistration, "84")
        XCTAssertEqual(old.patch.leakage, 0.3)
        var p = OrganPatch()
        p.splitOn = true; p.pedalsOn = true
        XCTAssertEqual(p.section(for: 40), .pedal)
        XCTAssertEqual(p.section(for: 50), .lower)
        XCTAssertEqual(p.section(for: 60), .upper)
    }
}
