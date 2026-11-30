import Foundation

/// How a Moog channel uses its voices.
public enum MoogVoiceMode: Int, Codable, CaseIterable, Sendable {
    /// One voice, last-note priority, legato — the Minimoog.
    case mono
    /// One voice per key (up to `MoogSynth.polyVoices`) — chords.
    case poly
    /// Every unison voice on the same note, detuned — one huge lead.
    case unison

    public var label: String {
        switch self {
        case .mono: "MONO"
        case .poly: "POLY"
        case .unison: "UNISON"
        }
    }
}

/// The Moog channel's instrument: a pool of MoogVoices played according to
/// the patch's voice mode. Same surface as a single MoogVoice (patch, bend,
/// vibrato, note on/off, render), so the host doesn't care which mode is on.
///
/// - MONO uses voice 0 exactly as before.
/// - POLY gives each key its own voice: a free voice first, then the
///   longest-released one, else the oldest held note is stolen (its envelope
///   re-attacks from where it is, so steals don't click). Each voice glides
///   from the last note *it* played, like most poly synths.
/// - UNISON sends every key to the first `unisonVoices` voices, spread
///   symmetrically by the patch's unison detune.
///
/// Not thread-safe: the host serializes calls with its own lock.
public final class MoogSynth {
    public static let polyVoices = 8
    public static let unisonVoices = 4

    public let sampleRate: Double
    private let voices: [MoogVoice]
    /// POLY: the key each voice is playing (nil = free or releasing).
    private var owner: [Int?]
    /// Allocation age stamps (higher = more recent).
    private var stamp: [Int]
    private var clock = 0

    public var patch: MoogPatch {
        didSet {
            if patch.voiceMode != oldValue.voiceMode { allNotesOff() }
            configureVoices()
        }
    }
    /// Pitch wheel offset in semitones and mod-wheel vibrato depth, set by
    /// the host per render block; shared by all voices.
    public var bendSemis: Double = 0
    public var vibratoSemis: Double = 0

    public init(patch: MoogPatch = .lead, sampleRate: Double = 48_000) {
        self.sampleRate = sampleRate
        self.patch = patch
        voices = (0..<Self.polyVoices).map { _ in MoogVoice(patch: patch, sampleRate: sampleRate) }
        owner = Array(repeating: nil, count: Self.polyVoices)
        stamp = Array(repeating: 0, count: Self.polyVoices)
        configureVoices()
    }

    /// True once every voice has finished its release.
    public var isSilent: Bool { voices.allSatisfy(\.isSilent) }
    /// Voices currently sounding (held or releasing) — for tests and meters.
    public var soundingVoices: Int { voices.filter { !$0.isSilent }.count }
    /// Voices with a key held (gate on) — for tests; observable without rendering.
    public var heldVoices: Int { voices.filter(\.gateIsOn).count }
    /// Live pitch of the first voice (tests/UI; the mono voice in MONO).
    public var pitchHz: Double { voices[0].pitchHz }

    private var activeRange: Range<Int> {
        switch patch.voiceMode {
        case .mono: 0..<1
        case .poly: 0..<Self.polyVoices
        case .unison: 0..<Self.unisonVoices
        }
    }

    /// Push the patch into the voices with mode-specific detune and gain.
    /// POLY trims ~3 dB so chords keep headroom; UNISON scales by 1/√n (the
    /// detuned voices sum incoherently, so a stack ≈ one voice's level).
    private func configureVoices() {
        let spread = patch.unisonDetuneCents
        let unisonOffsets: [Double] = [-1, -1.0 / 3, 1.0 / 3, 1]
        for (i, v) in voices.enumerated() {
            v.patch = patch
            switch patch.voiceMode {
            case .mono:
                v.detuneCents = 0
                v.outputGain = 1
            case .poly:
                v.detuneCents = 0
                v.outputGain = 0.7
            case .unison:
                v.detuneCents = i < unisonOffsets.count ? unisonOffsets[i] * spread : 0
                v.outputGain = 1 / Double(Self.unisonVoices).squareRoot()
            }
        }
    }

    public func noteOn(note: Int, velocity: Int) {
        switch patch.voiceMode {
        case .mono:
            voices[0].noteOn(note: note, velocity: velocity)
        case .unison:
            for i in activeRange { voices[i].noteOn(note: note, velocity: velocity) }
        case .poly:
            clock += 1
            // Same key again (e.g. re-pressed while releasing): re-attack it.
            if let i = owner.firstIndex(of: note) {
                voices[i].noteOff(note: note)
                voices[i].noteOn(note: note, velocity: velocity)
                stamp[i] = clock
                return
            }
            let i = pickVoice()
            if let stolen = owner[i] { voices[i].noteOff(note: stolen) }
            voices[i].noteOn(note: note, velocity: velocity)
            owner[i] = note
            stamp[i] = clock
        }
    }

    /// Free & silent voice first (oldest), then the oldest releasing one,
    /// then steal the oldest held note.
    private func pickVoice() -> Int {
        let all = Array(0..<Self.polyVoices)
        if let free = all.filter({ owner[$0] == nil && voices[$0].isSilent }).min(by: { stamp[$0] < stamp[$1] }) {
            return free
        }
        if let releasing = all.filter({ owner[$0] == nil }).min(by: { stamp[$0] < stamp[$1] }) {
            return releasing
        }
        return all.min(by: { stamp[$0] < stamp[$1] }) ?? 0
    }

    public func noteOff(note: Int) {
        switch patch.voiceMode {
        case .mono:
            voices[0].noteOff(note: note)
        case .unison:
            for i in activeRange { voices[i].noteOff(note: note) }
        case .poly:
            guard let i = owner.firstIndex(of: note) else { return }
            voices[i].noteOff(note: note)
            owner[i] = nil
        }
    }

    public func allNotesOff() {
        for v in voices { v.allNotesOff() }
        owner = Array(repeating: nil, count: Self.polyVoices)
    }

    /// Render `frames` of mono audio, ADDED to `out` (like MoogVoice).
    public func render(into out: UnsafeMutableBufferPointer<Float>, frames: Int) {
        for i in activeRange {
            let v = voices[i]
            guard !v.isSilent else { continue }
            v.bendSemis = bendSemis
            v.vibratoSemis = vibratoSemis
            v.render(into: out, frames: frames)
        }
    }
}
