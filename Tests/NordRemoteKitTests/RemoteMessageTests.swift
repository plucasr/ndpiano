import XCTest
@testable import NordRemoteKit

final class RemoteMessageTests: XCTestCase {
    private var fxDTO: LayerFXDTO {
        var fx = LayerFXDTO()
        fx.eqLow = -0.5; fx.eqMid = 0.25; fx.eqHigh = 1
        fx.filterOn = true; fx.filterNorm = 0.7; fx.filterRes = 0.4
        fx.compOn = true; fx.compAmount = 0.6
        fx.driveOn = true; fx.driveNorm = 0.5; fx.driveMix = 0.3
        fx.delayOn = true; fx.delayTime = 0.8; fx.delayFeedback = 0.45; fx.delayMix = 0.35
        fx.reverbOn = true; fx.reverbMix = 0.25; fx.reverbSize = 0.6
        fx.chorusOn = true; fx.chorusRate = 0.5; fx.chorusDepth = 0.9
        fx.pan = -0.4; fx.attackNorm = 0.1; fx.releaseTimeNorm = 0.55
        return fx
    }

    func testRoundTrip() throws {
        let id = UUID()
        let messages: [RemoteMessage] = [
            .hello(protocolVersion: RemoteProtocol.version, deviceName: "Lucas's iPhone"),
            .ping(id: 42),
            .pong(id: 42),
            .sceneList([SceneSummary(id: id, name: "Intro", collection: "Gig", order: 0),
                        SceneSummary(id: UUID(), name: "Verse", collection: nil, order: 1)]),
            .activeScene(id: id, loading: true),
            .activeScene(id: nil, loading: false),
            .recallScene(id: id),
            .stepScene(delta: -1),
            .mixerSnapshot(channels: [ChannelMixState(id: id, name: "Piano", gain: 0.8, muted: false),
                                      ChannelMixState(id: UUID(), name: "Moog", gain: 1.5, muted: true,
                                                      fx: fxDTO)],
                           masterVolume: 0.75),
            .setChannelGain(id: id, value: 0.5),
            .setChannelMuted(id: id, muted: true),
            .setMasterVolume(value: 0.9),
            .setChannelFX(id: id, fx: fxDTO),
            .stepChannelSound(id: id, delta: 1),
        ]
        for message in messages {
            let decoded = try RemoteMessage.decoded(from: message.encoded())
            switch (message, decoded) {
            case (.hello(let av, let an), .hello(let bv, let bn)):
                XCTAssertEqual(av, bv); XCTAssertEqual(an, bn)
            case (.ping(let a), .ping(let b)):
                XCTAssertEqual(a, b)
            case (.pong(let a), .pong(let b)):
                XCTAssertEqual(a, b)
            case (.sceneList(let a), .sceneList(let b)):
                XCTAssertEqual(a, b)
            case (.activeScene(let ai, let al), .activeScene(let bi, let bl)):
                XCTAssertEqual(ai, bi); XCTAssertEqual(al, bl)
            case (.recallScene(let a), .recallScene(let b)):
                XCTAssertEqual(a, b)
            case (.stepScene(let a), .stepScene(let b)):
                XCTAssertEqual(a, b)
            case (.mixerSnapshot(let ac, let am), .mixerSnapshot(let bc, let bm)):
                XCTAssertEqual(ac, bc); XCTAssertEqual(am, bm)
            case (.setChannelGain(let ai, let av), .setChannelGain(let bi, let bv)):
                XCTAssertEqual(ai, bi); XCTAssertEqual(av, bv)
            case (.setChannelMuted(let ai, let av), .setChannelMuted(let bi, let bv)):
                XCTAssertEqual(ai, bi); XCTAssertEqual(av, bv)
            case (.setMasterVolume(let a), .setMasterVolume(let b)):
                XCTAssertEqual(a, b)
            case (.setChannelFX(let ai, let af), .setChannelFX(let bi, let bf)):
                XCTAssertEqual(ai, bi); XCTAssertEqual(af, bf)
            case (.stepChannelSound(let ai, let ad), .stepChannelSound(let bi, let bd)):
                XCTAssertEqual(ai, bi); XCTAssertEqual(ad, bd)
            default:
                XCTFail("decoded case mismatch: \(decoded)")
            }
        }
    }
}
