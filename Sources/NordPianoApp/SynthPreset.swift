import Foundation
import NordPianoEngine

/// A `.synth` file: a synth *configuration* — a reference to a sample already
/// in the library plus the full per-layer FX state, as JSON. No audio: the
/// sample is identified by the same MurmurHash2 name hash NW2 programs use
/// (`soundId` of the library name), with the plain name as a human-readable
/// fallback, so configs travel between libraries that have the sample.
struct SynthPreset: Codable {
    struct SampleRef: Codable {
        /// MurmurHash2 of the sample's library name (file name minus
        /// extension), as stored in a nw2p program's `smpNameHash`.
        var hash: UInt32?
        /// Library name of the sample (fallback match + display).
        var name: String
    }

    var name: String
    /// Optional so hand-written `{name, sample, fx}` files still decode.
    var version: Int?
    var sample: SampleRef
    /// Missing keys (or a missing `fx` object) fall back to neutral defaults
    /// via LayerFX's own decoder.
    var fx: PianoPlayer.LayerFX

    init(name: String, sample: SampleRef, fx: PianoPlayer.LayerFX) {
        self.name = name
        self.version = 1
        self.sample = sample
        self.fx = fx
    }

    /// Authoring-friendly decoding: `version` and `fx` are optional (missing
    /// FX = the neutral default layer), so hand-written configs stay small.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(Int.self, forKey: .version)
        sample = try c.decode(SampleRef.self, forKey: .sample)
        fx = try c.decodeIfPresent(PianoPlayer.LayerFX.self, forKey: .fx) ?? PianoPlayer.LayerFX()
    }

    static func decode(from data: Data) throws -> SynthPreset {
        try JSONDecoder().decode(SynthPreset.self, from: data)
    }

    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
