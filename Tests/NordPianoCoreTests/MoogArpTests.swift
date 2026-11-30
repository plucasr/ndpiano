import XCTest
@testable import NordPianoCore
@testable import NordPianoEngine

/// Arpeggiator on moog layers (headless, no engine.start()): the key joins
/// the pattern instead of playing, the arp clock note-ons the MoogSynth, the
/// gate releases it, and stop/HOLD behave like on sample layers. The clock is
/// a real 1 ms timer once the first key arrives, so assertions poll for
/// states rather than driving ticks.
final class MoogArpTests: XCTestCase {

    private func waitUpTo(_ seconds: Double, _ condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return condition()
    }

    private func arpFX(hold: Bool = false) -> PianoPlayer.LayerFX {
        var fx = PianoPlayer.LayerFX()
        fx.arpOn = true
        fx.arpHold = hold
        return fx
    }

    /// With ARP on, a key must NOT reach the MoogSynth directly — it joins
    /// the pattern and the clock plays it shortly after.
    func testArpKeyJoinsPatternThenClockPlaysMoog() {
        let player = PianoPlayer(midiInput: false)
        defer { player.stop() }
        let id = UUID()
        player.addMoogLayer(id: id)
        player.setLayerFX(arpFX(), id: id)
        player.noteOn(60, velocity: 100)
        XCTAssertTrue(waitUpTo(2) { player.moogSoundingVoices(id: id) > 0 },
                      "the arp clock should start the note on the moog layer")
    }

    /// Releasing the key (no HOLD) empties the pattern: the arp stops and the
    /// moog note's gate is released. (Gate state, not silence — the amp
    /// envelope only advances while rendering, which a headless test isn't.)
    func testArpStopsAndReleasesMoogOnKeyUp() {
        let player = PianoPlayer(midiInput: false)
        defer { player.stop() }
        let id = UUID()
        player.addMoogLayer(id: id)
        player.setLayerFX(arpFX(), id: id)
        player.noteOn(60, velocity: 100)
        XCTAssertTrue(waitUpTo(2) { player.moogSoundingVoices(id: id) > 0 })
        player.noteOff(60)
        XCTAssertTrue(waitUpTo(2) { player.moogHeldVoices(id: id) == 0 },
                      "with no keys held the arp must stop and release the moog gate")
    }

    /// HOLD keeps the pattern latched after key-up; switching ARP off stops
    /// it cleanly (the cleanup path releases the synthesized note).
    func testArpHoldLatchesThenDisablingArpStops() {
        let player = PianoPlayer(midiInput: false)
        defer { player.stop() }
        let id = UUID()
        player.addMoogLayer(id: id)
        player.setLayerFX(arpFX(hold: true), id: id)
        player.noteOn(60, velocity: 100)
        XCTAssertTrue(waitUpTo(2) { player.moogSoundingVoices(id: id) > 0 })
        player.noteOff(60)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertGreaterThan(player.moogHeldVoices(id: id), 0,
                             "HOLD must keep the arp running after key-up")
        var fx = arpFX(hold: true)
        fx.arpOn = false
        player.setLayerFX(fx, id: id)
        XCTAssertTrue(waitUpTo(2) { player.moogHeldVoices(id: id) == 0 },
                      "turning ARP off must stop the pattern and release the moog")
    }
}
