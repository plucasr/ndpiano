import Foundation

/// The factory preset bank: seeded into the catalog on first launch so the
/// MOOG panel has playable starting points. Values are tuned for the
/// MoogVoice engine (see MoogPatch for units).
public enum MoogFactory {

    /// (name, patch) pairs, in panel order.
    public static let presets: [(name: String, patch: MoogPatch)] = [
        ("Mini Lead", miniLead),
        ("Prog Lead", progLead),
        ("Square Lead", squareLead),
        ("Soft Flute", softFlute),
        ("Pulse Bass", pulseBass),
        ("Sub Bass", subBass),
        ("Reso Sweep", resoSweep),
        // Lead bank 2
        ("Fat Saw Lead", fatSawLead),
        ("Fifths Lead", fifthsLead),
        ("Octave Stack", octaveStack),
        ("Screamer", screamer),
        ("Nasal Pulse", nasalPulse),
        ("Soft Sine Lead", softSineLead),
        ("Brass Lead", brassLead),
        ("Portamento Lead", portamentoLead),
        ("Squelch Lead", squelchLead),
        ("Bright Unison", brightUnison),
        ("Breathy Lead", breathyLead),
        ("Hollow Square", hollowSquare),
        // Poly / unison bank
        ("Poly Brass", polyBrass),
        ("Poly Pad", polyPad),
        ("Poly Strings", polyStrings),
        ("Poly Stab", polyStab),
        ("Unison Lead", unisonLead),
        // Arp bank
        ("Arp Pluck", arpPluck),
        // Classic covers
        ("Jump Brass", jumpBrass),
    ]

    /// The classic: three detuned saws, a touch of glide, mid-open filter.
    public static var miniLead: MoogPatch {
        var p = MoogPatch()
        p.cutoffHz = 2400
        p.resonance = 0.18
        p.filterEnvOctaves = 1.5
        p.filterSustain = 0.45
        p.keyTrack = 0.4
        p.osc2DetuneCents = 8
        p.osc3DetuneCents = -8
        p.osc3Level = 0.7
        p.glideSeconds = 0.06
        p.ampRelease = 0.12
        return p
    }

    /// Faster, harder lead: more drive through the mixer, snappier contour,
    /// a little longer glide — the prog-rock mono line.
    public static var progLead: MoogPatch {
        var p = MoogPatch()
        p.osc2Pulse = true
        p.osc2DetuneCents = 5
        p.osc3DetuneCents = -5
        p.osc3Level = 0.8
        p.cutoffHz = 3200
        p.resonance = 0.3
        p.filterEnvOctaves = 2.2
        p.filterAttack = 0.002
        p.filterDecay = 0.09
        p.filterSustain = 0.55
        p.keyTrack = 0.5
        p.ampAttack = 0.002
        p.ampRelease = 0.09
        p.glideSeconds = 0.045
        return p
    }

    /// Hollow pulse lead, medium width — the "square wave" voice.
    public static var squareLead: MoogPatch {
        var p = MoogPatch()
        p.osc1Pulse = true
        p.osc2Pulse = true
        p.osc2DetuneCents = 3
        p.osc3Pulse = true
        p.osc3Level = 0.5
        p.pulseWidth = 0.4
        p.cutoffHz = 1800
        p.resonance = 0.12
        p.filterEnvOctaves = 1
        p.filterSustain = 0.6
        p.glideSeconds = 0.08
        p.ampRelease = 0.15
        return p
    }

    /// Mellow flute-ish: low cutoff, no resonance, slowish attack, vibrato-free.
    public static var softFlute: MoogPatch {
        var p = MoogPatch()
        p.osc2Level = 0.3
        p.osc2DetuneCents = 4
        p.cutoffHz = 900
        p.resonance = 0
        p.filterEnvOctaves = 0.6
        p.filterSustain = 0.7
        p.keyTrack = 0.6
        p.ampAttack = 0.04
        p.ampRelease = 0.25
        p.glideSeconds = 0.09
        return p
    }

    /// Snappy pulse bass with a sub octave underneath.
    public static var pulseBass: MoogPatch {
        var p = MoogPatch()
        p.osc1Pulse = true
        p.osc1Level = 0.9
        p.osc2DetuneCents = -1200
        p.osc2Level = 0.7
        p.cutoffHz = 500
        p.resonance = 0.3
        p.filterEnvOctaves = 2.5
        p.filterAttack = 0.002
        p.filterDecay = 0.12
        p.filterSustain = 0.2
        p.keyTrack = 0.2
        p.ampAttack = 0.002
        p.ampDecay = 0.25
        p.ampSustain = 0.85
        p.ampRelease = 0.08
        p.pulseWidth = 0.4
        return p
    }

    /// Deep sine-adjacent sub: third osc one octave down does the weight.
    public static var subBass: MoogPatch {
        var p = MoogPatch()
        p.osc1Level = 0.6
        p.osc2Level = 0.2
        p.osc3Octave = -1
        p.osc3Level = 1
        p.cutoffHz = 300
        p.resonance = 0.1
        p.filterEnvOctaves = 1.2
        p.filterDecay = 0.2
        p.filterSustain = 0.3
        p.ampAttack = 0.004
        p.ampDecay = 0.35
        p.ampSustain = 0.9
        p.ampRelease = 0.1
        return p
    }

    /// Effect voice: self-oscillating filter with noise, for sweeps.
    public static var resoSweep: MoogPatch {
        var p = MoogPatch()
        p.osc1Level = 0.4
        p.osc2Level = 0
        p.noiseLevel = 0.5
        p.cutoffHz = 800
        p.resonance = 0.85
        p.filterEnvOctaves = 3.5
        p.filterAttack = 0.4
        p.filterDecay = 0.8
        p.filterSustain = 0.2
        p.keyTrack = 0.8
        p.ampAttack = 0.02
        p.ampSustain = 1
        p.ampRelease = 0.4
        p.glideSeconds = 0.15
        return p
    }

    // MARK: - Lead bank 2

    /// Wide three-saw lead with the third oscillator an octave down: the big,
    /// thick mono line. Push the mod lever for vibrato.
    public static var fatSawLead: MoogPatch {
        var p = MoogPatch()
        p.osc2DetuneCents = 12
        p.osc3Octave = -1
        p.osc3DetuneCents = -7
        p.osc3Level = 0.6
        p.cutoffHz = 2600
        p.resonance = 0.22
        p.filterEnvOctaves = 1.6
        p.filterDecay = 0.25
        p.filterSustain = 0.5
        p.keyTrack = 0.45
        p.ampRelease = 0.14
        p.glideSeconds = 0.04
        p.vibratoDepthSemis = 0.35
        return p
    }

    /// Osc 2 a fifth up, osc 3 an octave up: every note is a power chord.
    public static var fifthsLead: MoogPatch {
        var p = MoogPatch()
        p.osc2Semis = 7
        p.osc2DetuneCents = 3
        p.osc2Level = 0.7
        p.osc3Octave = 1
        p.osc3DetuneCents = -4
        p.osc3Level = 0.45
        p.cutoffHz = 2200
        p.resonance = 0.2
        p.filterEnvOctaves = 1.4
        p.filterDecay = 0.3
        p.filterSustain = 0.5
        p.keyTrack = 0.45
        p.glideSeconds = 0.05
        return p
    }

    /// Octave up and octave down around the played note — organ-like width
    /// with Moog bite.
    public static var octaveStack: MoogPatch {
        var p = MoogPatch()
        p.osc2Semis = 12
        p.osc2DetuneCents = 4
        p.osc2Level = 0.6
        p.osc3Octave = -1
        p.osc3Level = 0.7
        p.cutoffHz = 2000
        p.resonance = 0.15
        p.filterEnvOctaves = 1.2
        p.filterSustain = 0.55
        p.keyTrack = 0.5
        p.glideSeconds = 0.05
        return p
    }

    /// Hot mixer into a resonant, sweeping filter: the screaming solo lead.
    public static var screamer: MoogPatch {
        var p = MoogPatch()
        p.osc1Level = 1
        p.osc2Level = 1
        p.osc2DetuneCents = 6
        p.osc3Level = 0.9
        p.osc3DetuneCents = -6
        p.cutoffHz = 1300
        p.resonance = 0.72
        p.filterEnvOctaves = 2.8
        p.filterAttack = 0.005
        p.filterDecay = 0.35
        p.filterSustain = 0.45
        p.keyTrack = 0.6
        p.glideSeconds = 0.03
        p.vibratoDepthSemis = 0.4
        p.volume = 1
        return p
    }

    /// Narrow pulse, oboe-like and nasal; cuts through a band mix.
    public static var nasalPulse: MoogPatch {
        var p = MoogPatch()
        p.osc1Pulse = true
        p.osc2Pulse = true
        p.osc2DetuneCents = 2
        p.osc2Level = 0.6
        p.osc3Level = 0
        p.pulseWidth = 0.15
        p.cutoffHz = 2400
        p.resonance = 0.25
        p.filterEnvOctaves = 1
        p.filterSustain = 0.7
        p.keyTrack = 0.5
        p.ampAttack = 0.01
        p.glideSeconds = 0.06
        p.volume = 0.55
        return p
    }

    /// Near-sine lead: one saw through the 4-pole ladder parked just above
    /// the note (1:1 key tracking), a little resonance on the fundamental —
    /// the harmonics are gone, a soft whistling tone remains.
    public static var softSineLead: MoogPatch {
        var p = MoogPatch()
        p.osc1Level = 1
        p.osc2Level = 0
        p.osc3Level = 0
        p.cutoffHz = 330
        p.resonance = 0.35
        p.keyTrack = 1
        p.filterEnvOctaves = 0
        p.filterSustain = 1
        p.ampAttack = 0.02
        p.ampRelease = 0.2
        p.glideSeconds = 0.08
        p.vibratoDepthSemis = 0.3
        p.volume = 1
        return p
    }

    /// Slow-opening filter for a brassy "blat" on every note.
    public static var brassLead: MoogPatch {
        var p = MoogPatch()
        p.osc2DetuneCents = 7
        p.osc3DetuneCents = -9
        p.osc3Level = 0.6
        p.cutoffHz = 700
        p.resonance = 0.1
        p.filterEnvOctaves = 2.6
        p.filterAttack = 0.09
        p.filterDecay = 0.4
        p.filterSustain = 0.45
        p.keyTrack = 0.5
        p.ampAttack = 0.03
        p.ampDecay = 0.3
        p.ampSustain = 0.85
        p.ampRelease = 0.2
        p.glideSeconds = 0
        return p
    }

    /// Saw + pulse with a long, singing portamento and deeper lever vibrato.
    public static var portamentoLead: MoogPatch {
        var p = MoogPatch()
        p.osc2Pulse = true
        p.osc2DetuneCents = 5
        p.osc3Level = 0
        p.pulseWidth = 0.45
        p.cutoffHz = 2000
        p.resonance = 0.3
        p.filterEnvOctaves = 1.2
        p.filterSustain = 0.55
        p.keyTrack = 0.45
        p.glideSeconds = 0.25
        p.vibratoDepthSemis = 0.45
        p.vibratoHz = 5.2
        return p
    }

    /// Low cutoff, high resonance, fast envelope snap: a squelchy, funky lead.
    public static var squelchLead: MoogPatch {
        var p = MoogPatch()
        p.osc1Level = 0.9
        p.osc2Pulse = true
        p.osc2Level = 0.5
        p.osc2DetuneCents = -4
        p.osc3Level = 0
        p.cutoffHz = 350
        p.resonance = 0.6
        p.filterEnvOctaves = 3.2
        p.filterAttack = 0.001
        p.filterDecay = 0.16
        p.filterSustain = 0.1
        p.keyTrack = 0.4
        p.ampRelease = 0.08
        p.glideSeconds = 0.02
        return p
    }

    /// Three tight saws, filter wide open: bright and modern.
    public static var brightUnison: MoogPatch {
        var p = MoogPatch()
        p.osc2DetuneCents = 4
        p.osc3DetuneCents = -4
        p.osc3Level = 0.8
        p.cutoffHz = 5200
        p.resonance = 0.08
        p.filterEnvOctaves = 0.6
        p.filterSustain = 0.8
        p.keyTrack = 0.7
        p.glideSeconds = 0.03
        p.volume = 0.7
        return p
    }

    /// Saw and pulse with noise in the mixer, soft attack: an airy, breathy lead.
    public static var breathyLead: MoogPatch {
        var p = MoogPatch()
        p.osc1Level = 0.6
        p.osc2Pulse = true
        p.osc2Level = 0.3
        p.osc2DetuneCents = 3
        p.osc3Level = 0
        p.noiseLevel = 0.22
        p.cutoffHz = 1300
        p.resonance = 0.15
        p.filterEnvOctaves = 0.8
        p.filterAttack = 0.03
        p.filterSustain = 0.6
        p.keyTrack = 0.6
        p.ampAttack = 0.05
        p.ampRelease = 0.3
        p.glideSeconds = 0.07
        p.vibratoDepthSemis = 0.3
        return p
    }

    /// Square wave with a quiet octave-up square: hollow, clarinet-ish.
    public static var hollowSquare: MoogPatch {
        var p = MoogPatch()
        p.osc1Pulse = true
        p.osc2Level = 0
        p.osc3Pulse = true
        p.osc3Octave = 1
        p.osc3Level = 0.35
        p.pulseWidth = 0.5
        p.cutoffHz = 1600
        p.resonance = 0.1
        p.filterEnvOctaves = 0.8
        p.filterSustain = 0.7
        p.keyTrack = 0.5
        p.glideSeconds = 0.06
        p.vibratoDepthSemis = 0.4
        p.vibratoHz = 5.8
        p.volume = 0.55
        return p
    }

    // MARK: - Poly / unison bank

    /// Chordal brass: filter swells open on each chord, a little detune.
    public static var polyBrass: MoogPatch {
        var p = brassLead
        p.voiceMode = .poly
        p.osc3Level = 0.4
        p.glideSeconds = 0
        p.ampRelease = 0.25
        return p
    }

    /// Slow, soft pad: gentle attack and long release on detuned saws.
    public static var polyPad: MoogPatch {
        var p = MoogPatch()
        p.voiceMode = .poly
        p.osc2DetuneCents = 9
        p.osc3DetuneCents = -9
        p.osc3Level = 0.5
        p.cutoffHz = 1100
        p.resonance = 0.1
        p.filterEnvOctaves = 0.8
        p.filterAttack = 0.6
        p.filterDecay = 1.2
        p.filterSustain = 0.6
        p.keyTrack = 0.4
        p.ampAttack = 0.45
        p.ampDecay = 1
        p.ampSustain = 0.9
        p.ampRelease = 1.2
        p.glideSeconds = 0
        p.vibratoDepthSemis = 0.15
        return p
    }

    /// String-machine flavour: bright detuned saws, medium attack and release.
    public static var polyStrings: MoogPatch {
        var p = MoogPatch()
        p.voiceMode = .poly
        p.osc2DetuneCents = 14
        p.osc3Octave = 1
        p.osc3DetuneCents = -10
        p.osc3Level = 0.4
        p.cutoffHz = 3200
        p.resonance = 0.05
        p.filterEnvOctaves = 0.3
        p.filterSustain = 0.9
        p.keyTrack = 0.6
        p.ampAttack = 0.15
        p.ampSustain = 1
        p.ampRelease = 0.6
        p.glideSeconds = 0
        p.vibratoDepthSemis = 0.12
        return p
    }

    /// Short, punchy chord stab: snappy filter and amp contours.
    public static var polyStab: MoogPatch {
        var p = MoogPatch()
        p.voiceMode = .poly
        p.osc2DetuneCents = 7
        p.osc3Level = 0.5
        p.osc3DetuneCents = -7
        p.cutoffHz = 900
        p.resonance = 0.3
        p.filterEnvOctaves = 2.8
        p.filterAttack = 0.001
        p.filterDecay = 0.18
        p.filterSustain = 0.15
        p.keyTrack = 0.5
        p.ampAttack = 0.002
        p.ampDecay = 0.35
        p.ampSustain = 0.3
        p.ampRelease = 0.12
        p.glideSeconds = 0
        return p
    }

    /// Four voices stacked and spread: the widest, fattest mono lead.
    public static var unisonLead: MoogPatch {
        var p = fatSawLead
        p.voiceMode = .unison
        p.unisonDetuneCents = 14
        p.osc3Octave = 0
        p.osc3Level = 0.7
        return p
    }

    // MARK: - Arp bank

    /// Short, percussive pluck built for the arpeggiator: instant attack, a
    /// quick filter snap that dies to almost nothing, no glide — turn the ARP
    /// section on in the channel panel and hold a chord.
    public static var arpPluck: MoogPatch {
        var p = MoogPatch()
        p.osc2DetuneCents = 5
        p.osc3Level = 0.4
        p.osc3DetuneCents = -5
        p.cutoffHz = 700
        p.resonance = 0.35
        p.filterEnvOctaves = 3
        p.filterAttack = 0.001
        p.filterDecay = 0.14
        p.filterSustain = 0.1
        p.keyTrack = 0.6
        p.ampAttack = 0.002
        p.ampDecay = 0.22
        p.ampSustain = 0.25
        p.ampRelease = 0.08
        p.glideSeconds = 0
        return p
    }

    // MARK: - Classic covers

    /// Van Halen "Jump" (1984) — the Oberheim OB-Xa synth-brass. Two recipes
    /// converge (Syntorial's ear-match and MusicRadar's recreation): poly,
    /// detuned saws with osc 2 an octave up for the piercing top, osc 3 low in
    /// the mix for girth, LP24 with a fast envelope snap for the brass "blat",
    /// near-instant amp attack, short release. Reverb lives on the channel
    /// strip (~30% wet, medium room) — flip it on in the panel.
    public static var jumpBrass: MoogPatch {
        var p = MoogPatch()
        p.voiceMode = .poly
        p.osc1Level = 0.9
        p.osc2Semis = 12
        p.osc2Level = 0.55
        p.osc2DetuneCents = 7
        p.osc3Level = 0.3
        p.osc3DetuneCents = -7
        p.cutoffHz = 1500
        p.resonance = 0.3
        p.filterEnvOctaves = 2.5
        p.filterAttack = 0.08
        p.filterDecay = 0.4
        p.filterSustain = 0.75
        p.filterRelease = 0.2
        p.keyTrack = 0.5
        p.ampAttack = 0.01
        p.ampSustain = 1
        p.ampRelease = 0.2
        p.glideSeconds = 0
        return p
    }
}
