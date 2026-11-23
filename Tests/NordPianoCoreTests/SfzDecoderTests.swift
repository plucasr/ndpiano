import XCTest
@testable import NordPianoCore

final class SfzDecoderTests: XCTestCase {

    func testKeyNumbers() {
        XCTAssertEqual(sfzKeyNumber("60"), 60)
        XCTAssertEqual(sfzKeyNumber("c4"), 60)
        XCTAssertEqual(sfzKeyNumber("C4"), 60)
        XCTAssertEqual(sfzKeyNumber("c#4"), 61)
        XCTAssertEqual(sfzKeyNumber("db4"), 61)
        XCTAssertEqual(sfzKeyNumber("a4"), 69)
        XCTAssertEqual(sfzKeyNumber("c-1"), 0)
        XCTAssertNil(sfzKeyNumber("h2"))
        XCTAssertNil(sfzKeyNumber("c"))
    }

    func testBasicRegions() {
        let program = SfzParser.parse("""
            <region> sample=kick.wav key=36
            <region> sample=snare.wav lokey=38 hivel=127 lovel=64 hikey=40
            """)
        XCTAssertEqual(program.regions.count, 2)
        let kick = program.regions[0]
        XCTAssertEqual(kick.sample, "kick.wav")
        XCTAssertEqual(kick.loKey, 36)
        XCTAssertEqual(kick.hiKey, 36)
        XCTAssertEqual(kick.rootKey, 36)
        let snare = program.regions[1]
        XCTAssertEqual(snare.loKey, 38)
        XCTAssertEqual(snare.hiKey, 40)
        XCTAssertEqual(snare.loVel, 64)
        XCTAssertEqual(snare.hiVel, 127)
        XCTAssertEqual(snare.rootKey, 60) // default
    }

    func testGroupAndGlobalInheritance() {
        let program = SfzParser.parse("""
            <global> loop_mode=loop_continuous
            <group> lovel=64 hivel=127 tune=-12
            <region> sample=a.wav key=60
            <region> sample=b.wav key=61 tune=5
            """)
        XCTAssertEqual(program.regions.count, 2)
        for r in program.regions {
            XCTAssertEqual(r.loopMode, .continuous)
            XCTAssertEqual(r.loVel, 64)
        }
        XCTAssertEqual(program.regions[0].tuneCents, -12)
        XCTAssertEqual(program.regions[1].tuneCents, 5) // region overrides group
    }

    func testSamplePathWithSpacesAndDefaultPath() {
        let program = SfzParser.parse("""
            <global> default_path=Hammond Samples
            <region> sample=Drawbar 8 C3.wav lokey=c2 hikey=c3 pitch_keycenter=c3 loop_start=100 loop_end=500
            """)
        XCTAssertEqual(program.regions.count, 1)
        let r = program.regions[0]
        XCTAssertEqual(r.sample, "Hammond Samples/Drawbar 8 C3.wav")
        XCTAssertEqual(r.loKey, 36)
        XCTAssertEqual(r.hiKey, 48)
        XCTAssertEqual(r.rootKey, 48)
        XCTAssertEqual(r.loopStart, 100)
        XCTAssertEqual(r.loopEnd, 500)
    }

    func testCommentsAndReleaseTriggerSkipped() {
        let program = SfzParser.parse("""
            // a comment line
            <region> sample=on.wav key=60 // trailing comment
            <region> sample=off.wav key=60 trigger=release
            """)
        XCTAssertEqual(program.regions.count, 1)
        XCTAssertEqual(program.regions[0].sample, "on.wav")
    }

    func testOneShotMode() {
        let program = SfzParser.parse("<region> sample=a.wav key=60 loop_mode=one_shot")
        XCTAssertTrue(program.regions[0].oneShot)
        XCTAssertEqual(program.regions[0].loopMode, .oneShot)
    }

    func testWavLoopParsing() {
        // Minimal WAV: RIFF/WAVE + smpl chunk with one forward loop 100…499.
        var bytes: [UInt8] = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVE".utf8)
        var smpl = [UInt8](repeating: 0, count: 36) // 9 u32 header fields
        func put32(_ v: Int, into a: inout [UInt8], at i: Int) {
            a[i] = UInt8(v & 0xFF); a[i + 1] = UInt8((v >> 8) & 0xFF)
            a[i + 2] = UInt8((v >> 16) & 0xFF); a[i + 3] = UInt8((v >> 24) & 0xFF)
        }
        put32(1, into: &smpl, at: 28) // one loop
        var loopRec = [UInt8](repeating: 0, count: 24)
        put32(0, into: &loopRec, at: 4) // type: forward
        put32(100, into: &loopRec, at: 8)
        put32(499, into: &loopRec, at: 12)
        let body = smpl + loopRec
        var size = [UInt8](repeating: 0, count: 4)
        put32(body.count, into: &size, at: 0)
        bytes += Array("smpl".utf8) + size + body
        let loop = readWavLoop(bytes)
        XCTAssertEqual(loop?.start, 100)
        XCTAssertEqual(loop?.length, 400)
    }

    func testWavLoopAbsent() {
        let bytes = Array("RIFF".utf8) + [0, 0, 0, 0] + Array("WAVE".utf8)
        XCTAssertNil(readWavLoop(bytes))
        XCTAssertNil(readWavLoop([1, 2, 3]))
    }

    // MARK: - Drawbar-organ features (HamOrg-style programs)

    func testMasterScopeGatesCombineWithGroupGates() {
        let program = SfzParser.parse("""
            <master> locc19=0 hicc19=0
            <group> locc21=1 hicc21=127
            <region> sample=normal.wav key=60
            <master> locc19=1 hicc19=64
            <group> locc21=1 hicc21=127
            <region> sample=vibrato.wav key=60
            """)
        XCTAssertEqual(program.regions.count, 2)
        let normal = program.regions[0]
        XCTAssertEqual(normal.gates.map(\.cc), [19, 21])
        XCTAssertTrue(normal.gatesPass([19: 0, 21: 100]))
        XCTAssertFalse(normal.gatesPass([19: 0, 21: 0]), "drawbar pushed in")
        XCTAssertFalse(program.regions[1].gatesPass([19: 0, 21: 100]), "other vibrato mode")
        XCTAssertTrue(program.regions[1].gatesPass([19: 30, 21: 100]))
    }

    func testGroupResetsButGlobalPersists() {
        let program = SfzParser.parse("""
            <global> amp_veltrack=0
            <master> volume=-5
            <group> tune=3
            <region> sample=a.wav key=60
            <group>
            <region> sample=b.wav key=61
            <master>
            <region> sample=c.wav key=62
            """)
        XCTAssertEqual(program.regions.map(\.ampVelTrack), [0, 0, 0])
        XCTAssertEqual(program.regions.map(\.volumeDb), [-5, -5, 0])
        XCTAssertEqual(program.regions.map(\.tuneCents), [3, 0, 0])
    }

    func testCrossfadeGivesDrawbarLevel() {
        let program = SfzParser.parse("""
            <group> xfin_locc21=0 xfin_hicc21=127
            <region> sample=power.wav key=60
            <group> xfin_locc21=0 xfin_hicc21=127 xf_cccurve=gain
            <region> sample=linear.wav key=60
            """)
        let power = program.regions[0], linear = program.regions[1]
        XCTAssertEqual(power.crossfadeGain([21: 127]), 1, accuracy: 1e-9)
        XCTAssertEqual(power.crossfadeGain([21: 0]), 0, accuracy: 1e-9)
        XCTAssertEqual(power.crossfadeGain([21: 127 / 4]), (31.0 / 127).squareRoot(), accuracy: 1e-6)
        XCTAssertEqual(linear.crossfadeGain([21: 127 / 4]), 31.0 / 127, accuracy: 1e-6)
        XCTAssertEqual(power.crossfadeGain([:]), 0, accuracy: 1e-9, "unset controller = 0")
    }

    func testKeyswitchesAndTriggerAndEnvelope() {
        let program = SfzParser.parse("""
            <global> sw_lokey=e7 sw_hikey=a#7 sw_default=e7 trigger=first ampeg_sustain=0
            <group> sw_last=f7 ampeg_decay=1.5
            <region> sample=perc.wav lokey=c2 hikey=c7
            """)
        let r = program.regions[0]
        XCTAssertEqual(r.trigger, .first)
        XCTAssertEqual(r.ampegSustain, 0)
        XCTAssertEqual(r.ampegDecay, 1.5)
        XCTAssertTrue(r.isKeyswitch(sfzKeyNumber("e7")!))
        XCTAssertFalse(r.isKeyswitch(60))
        XCTAssertFalse(r.keyswitchPasses(nil), "default switch e7 = percussion off")
        XCTAssertTrue(r.keyswitchPasses(sfzKeyNumber("f7")!))
    }

    func testControlLabelsPickDrawbars() {
        let program = SfzParser.parse("""
            <control> set_cc21=64 label_cc21=Drawbar 1 label_cc19=Vibrato/Chorus set_cc19=0
            <master> locc19=0 hicc19=0
            <group> locc21=1 hicc21=127 xfin_locc21=0 xfin_hicc21=127
            <region> sample=a.wav key=60
            """)
        XCTAssertEqual(program.controlDefaults[21], 64)
        XCTAssertEqual(program.ccLabels[21], "Drawbar 1")
        XCTAssertEqual(program.drawbarCCs, [21], "the vibrato switch isn't a drawbar")
    }

    func testIncludeIsTextual() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("Data"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try "<master> locc19=0 hicc19=0\n<group> locc21=1\n<region> sample=Data/a.wav key=60\n"
            .write(to: dir.appendingPathComponent("Data/inc.sfz"), atomically: true, encoding: .utf8)
        try "<control>\nset_cc21=100\n#include \"Data/inc.sfz\"\n"
            .write(to: dir.appendingPathComponent("top.sfz"), atomically: true, encoding: .utf8)
        let program = SfzParser.parseFile(dir.appendingPathComponent("top.sfz"))
        XCTAssertEqual(program.regions.count, 1)
        XCTAssertEqual(program.regions[0].sample, "Data/a.wav")
        XCTAssertEqual(program.regions[0].gates.map(\.cc), [19, 21])
        XCTAssertEqual(program.controlDefaults[21], 100)
    }

    /// The real HamOrg program (skipped when not on this machine): with the
    /// 888 registration, a key must play exactly the three pulled drawbars of
    /// the "normal" vibrato section — not every section plus every percussion.
    func testHamOrgPlaysOneSectionPerKey() throws {
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Downloads/full-nord-samples/nord-wave/open-source-hammond/HamOrg v3.0.1 (Free Version)/SFZ/HamOrg (Free Version).sfz")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path))
        let start = Date()
        let program = SfzParser.parseFile(url)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5, "parse must stay fast")
        XCTAssertEqual(program.drawbarCCs, Array(21...29))
        var cc = program.controlDefaults
        for d in 21...23 { cc[d] = 127 } // 888000000
        for d in 24...29 { cc[d] = 0 }
        let playing = program.regions.filter {
            $0.matches(note: 60, velocity: 100) && $0.gatesPass(cc) && $0.keyswitchPasses(nil)
                && $0.crossfadeGain(cc) > 0
        }
        XCTAssertEqual(playing.count, 3, playing.map(\.sample).joined(separator: ", "))
        // Selecting a percussion (2nd harmonic, slow) adds exactly one decaying voice.
        let perc = program.regions.filter {
            $0.matches(note: 60, velocity: 100) && $0.gatesPass(cc)
                && $0.keyswitchPasses(sfzKeyNumber("f7")) && $0.swLast != nil
        }
        XCTAssertEqual(perc.count, 1)
        XCTAssertEqual(perc.first?.trigger, .first)
        XCTAssertEqual(perc.first?.ampegSustain, 0)
        // Percussion picker: "Off" (the default switch) plus the six types.
        let switches = program.keyswitches
        XCTAssertEqual(switches.count, 7, switches.map(\.label).joined(separator: ", "))
        XCTAssertEqual(switches.first?.key, sfzKeyNumber("e7"))
        XCTAssertEqual(switches.first?.label, "Off")
        XCTAssertEqual(program.defaultKeyswitch, sfzKeyNumber("e7"))
    }
}
