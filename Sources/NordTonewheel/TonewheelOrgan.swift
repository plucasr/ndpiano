import Foundation

/// A modeled tonewheel organ (B3-style upper manual), synthesized live:
///
///     91 tonewheels ─ drawbar busbars ─┬─ scanner vibrato/chorus ─ preamp drive ─ Leslie ─ L/R
///     key contacts (bounce = click) ───┘   percussion (single trigger)
///
/// - Tonewheels free-run like the real generator: a key doesn't restart a
///   wheel, it connects it. Pitches come from the B3 gear ratios (a few cents
///   off equal temperament, as on the real thing), A = 440 Hz on wheel 46.
/// - Each key closes nine contacts, one per drawbar, a little apart in time;
///   connecting a running sine at a non-zero point is the classic key click.
/// - Polyphony is free: keys add drawbar levels onto shared wheels.
///
/// Not thread-safe: the host serializes calls with its own lock (the
/// player's render callback holds it while rendering).
public final class TonewheelOrgan {
    public var patch: OrganPatch
    public let sampleRate: Double
    /// Mod wheel 0…1 from the host; past halfway forces the Leslie to FAST.
    public var modWheel: Double = 0

    // MARK: - Tonewheel generator

    public static let wheelCount = 91
    /// B3 driving/driven gear ratios per semitone, C…B (motor 20 rev/s).
    static let gearRatios: [Double] = [85.0 / 104, 71.0 / 82, 67.0 / 73, 105.0 / 108, 103.0 / 100, 84.0 / 77,
                                       74.0 / 64, 98.0 / 80, 96.0 / 74, 88.0 / 64, 67.0 / 46, 108.0 / 70]
    /// Semitone offset of each drawbar from the key's 8′ pitch:
    /// 16′ 5⅓′ 8′ 4′ 2⅔′ 2′ 1⅗′ 1⅓′ 1′.
    public static let footageOffsets = [-12, 7, 0, 12, 19, 24, 28, 31, 36]

    /// Frequency of tonewheel 1…91 (wheel 1 = C, ~32.7 Hz).
    public static func wheelFrequency(_ wheel: Int) -> Double {
        let index = max(0, min(wheelCount - 1, wheel - 1))
        let teeth = Double(2 << (index / 12)) // 2, 4, 8 … teeth per octave
        return 20 * gearRatios[index % 12] * teeth
    }

    /// The wheel a key's drawbar connects to. MIDI 36 (C2) is the lowest
    /// manual key; footages past either end fold back an octave, like the
    /// generator's foldback (keys outside the 61-key range fold too).
    public static func wheel(forNote note: Int, drawbar: Int) -> Int {
        var w = note - 23 + footageOffsets[drawbar]
        while w < 1 { w += 12 }
        while w > wheelCount { w -= 12 }
        return w
    }

    /// Drawbar position 0…8 → linear level (≈3 dB per step, 8 = 1).
    static let drawbarLevel: [Float] = (0...8).map { $0 == 0 ? 0 : Float(pow(10, -3 * Double(8 - $0) / 20)) }

    private let slots = TonewheelOrgan.wheelCount + 1 // 1-based wheel index
    private let phase: UnsafeMutablePointer<Double>
    private let increment: UnsafeMutablePointer<Double>
    private let amp: UnsafeMutablePointer<Float>
    private let target: UnsafeMutablePointer<Float>
    private let active: UnsafeMutablePointer<Int>
    private var activeCount = 0

    private static let tableSize = 2048
    private static let sineTable: [Float] = (0...tableSize).map { Float(sin(2 * Double.pi * Double($0) / Double(tableSize))) }

    // MARK: - Keys, click, percussion

    private struct Key {
        var note: Int
        var section: OrganSection = .upper
        var age = 0 // frames since key-down
        /// Per-drawbar contact closing time in frames (bounce spread);
        /// allocated at key-down, only read while rendering.
        var contact: [Int] = []
    }
    private var keys: [Key] = []
    private var seed: UInt32 = 0x2545_F491
    /// Percussion envelope 0…1, shared by the whole manual (single trigger).
    private var percEnv: Float = 0
    /// Click transient: noise burst envelope and its band-pass state.
    private var clickEnv: Float = 0
    private var clickLow: Float = 0
    private var clickHigh: Float = 0

    // MARK: - Scanner, drive, Leslie

    private static let ringSize = 4096 // power of two
    private let scanRing: UnsafeMutablePointer<Float>
    private var scanWrite = 0
    private var scanPhase: Double = 0

    private struct Rotor {
        var hz: Double
        var phase: Double = 0
        let slowHz: Double
        let fastHz: Double
        /// Time constants (s) for spin-up and spin-down.
        let accel: Double
        let decel: Double
    }
    private var horn = Rotor(hz: 0.83, slowHz: 0.83, fastHz: 6.75, accel: 0.35, decel: 0.55)
    private var drum = Rotor(hz: 0.67, slowHz: 0.67, fastHz: 5.9, accel: 1.6, decel: 2.2)
    private let hornRing: UnsafeMutablePointer<Float>
    private let drumRing: UnsafeMutablePointer<Float>
    private var leslieWrite = 0
    private var xover1: Float = 0
    private var xover2: Float = 0

    /// Current rotor speeds (Hz), for tests and UI.
    public var hornHz: Double { horn.hz }
    public var drumHz: Double { drum.hz }

    /// Mono generator output per chunk (fixed allocation).
    private static let chunk = 32
    private let mono: UnsafeMutablePointer<Float>
    /// Per-chunk drawbar levels: upper 0…8, lower 9…17, pedal 18…19.
    private let barLevels: UnsafeMutablePointer<Float>
    /// Per-chunk leakage contributions (fixed allocation).
    private let leakBuf: UnsafeMutablePointer<Float>
    /// Leslie horn: per-mic directional low-pass state.
    private var hornTone: (Float, Float) = (0, 0)

    public init(patch: OrganPatch = .standard, sampleRate: Double = 48_000) {
        self.patch = patch
        self.sampleRate = sampleRate
        phase = .allocate(capacity: slots)
        increment = .allocate(capacity: slots)
        amp = .allocate(capacity: slots)
        target = .allocate(capacity: slots)
        active = .allocate(capacity: slots)
        scanRing = .allocate(capacity: Self.ringSize)
        hornRing = .allocate(capacity: Self.ringSize)
        drumRing = .allocate(capacity: Self.ringSize)
        mono = .allocate(capacity: Self.chunk)
        barLevels = .allocate(capacity: 20)
        barLevels.initialize(repeating: 0, count: 20)
        leakBuf = .allocate(capacity: slots)
        leakBuf.initialize(repeating: 0, count: slots)
        scanRing.initialize(repeating: 0, count: Self.ringSize)
        hornRing.initialize(repeating: 0, count: Self.ringSize)
        drumRing.initialize(repeating: 0, count: Self.ringSize)
        mono.initialize(repeating: 0, count: Self.chunk)
        amp.initialize(repeating: 0, count: slots)
        target.initialize(repeating: 0, count: slots)
        active.initialize(repeating: 0, count: slots)
        phase.initialize(repeating: 0, count: slots)
        increment.initialize(repeating: 0, count: slots)
        // Wheels start at scattered phases (they've been spinning for ages).
        var s: UInt32 = 0x9E37_79B9
        for w in 1...Self.wheelCount {
            increment[w] = Self.wheelFrequency(w) / sampleRate
            s ^= s << 13; s ^= s >> 17; s ^= s << 5
            phase[w] = Double(s) / Double(UInt32.max)
        }
        if patch.leslieSpeed == .fast { horn.hz = horn.fastHz; drum.hz = drum.fastHz }
        if patch.leslieSpeed == .stop { horn.hz = 0; drum.hz = 0 }
    }

    deinit {
        phase.deallocate(); increment.deallocate(); amp.deallocate(); target.deallocate()
        active.deallocate(); scanRing.deallocate(); hornRing.deallocate(); drumRing.deallocate()
        mono.deallocate(); barLevels.deallocate(); leakBuf.deallocate()
    }

    // MARK: - Keys

    /// Velocity is ignored — a tonewheel organ has no touch response.
    public func noteOn(note: Int, velocity: Int = 100) {
        guard !keys.contains(where: { $0.note == note }) else { return }
        let section = patch.section(for: note)
        // Single-trigger percussion (upper manual only): strikes only when
        // no other upper key is held.
        if section == .upper && !keys.contains(where: { $0.section == .upper }) { percEnv = 1 }
        var key = Key(note: note, section: section)
        // Contacts close up to ~2.5 ms apart at full click (bounce).
        let spread = patch.keyClick * 0.0025 * sampleRate
        func delay() -> Int {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return Int(Double(seed) / Double(UInt32.max) * spread)
        }
        key.contact = (0..<9).map { _ in delay() }
        keys.append(key)
        clickEnv = min(1, clickEnv + Float(patch.keyClick) * 0.6)
    }

    public func noteOff(note: Int) {
        guard let i = keys.firstIndex(where: { $0.note == note }) else { return }
        keys.remove(at: i)
        clickEnv = min(1, clickEnv + Float(patch.keyClick) * 0.25) // contacts opening
    }

    public func allNotesOff() {
        keys.removeAll()
    }

    public var heldNotes: [Int] { keys.map(\.note) }

    // MARK: - Render

    /// Render `frames` of stereo audio, overwriting `left`/`right`.
    public func render(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        var done = 0
        while done < frames {
            let n = min(Self.chunk, frames - done)
            updateTargets(frames: n)
            generate(frames: n)
            effects(left: left + done, right: right + done, frames: n)
            done += n
        }
    }

    /// Sum the held keys' drawbars (and percussion) onto the wheel busbars.
    private func updateTargets(frames n: Int) {
        target.update(repeating: 0, count: slots)
        let p = patch
        // B3 quirks: percussion takes over the 1′ drawbar's keying, and
        // NORMAL percussion volume drops the drawbar level a little.
        let lastBar = p.percussionOn ? 8 : 9
        let barScale: Float = p.percussionOn && !p.percussionSoft ? 0.75 : 1
        // barLevels: 0…8 upper, 9…17 lower, 18…19 pedal (16′, 8′).
        let levels = barLevels
        func level(_ bars: [Int], _ d: Int) -> Float {
            Self.drawbarLevel[min(8, max(0, bars.indices.contains(d) ? bars[d] : 0))]
        }
        for d in 0..<9 {
            levels[d] = level(p.drawbars, d) * barScale
            levels[9 + d] = level(p.lowerDrawbars, d)
        }
        levels[18] = level(p.pedalDrawbars, 0)
        levels[19] = level(p.pedalDrawbars, 1)
        for k in keys.indices {
            let key = keys[k]
            switch key.section {
            case .upper:
                for d in 0..<lastBar where levels[d] > 0 && key.age >= key.contact[d] {
                    target[Self.wheel(forNote: key.note, drawbar: d)] += levels[d]
                }
            case .lower:
                for d in 0..<9 where levels[9 + d] > 0 && key.age >= key.contact[d] {
                    target[Self.wheel(forNote: key.note, drawbar: d)] += levels[9 + d]
                }
            case .pedal:
                // Pedal 16′ and 8′ (drawbar footages 0 and 2 of the key).
                if levels[18] > 0 && key.age >= key.contact[0] {
                    target[Self.wheel(forNote: key.note, drawbar: 0)] += levels[18]
                }
                if levels[19] > 0 && key.age >= key.contact[2] {
                    target[Self.wheel(forNote: key.note, drawbar: 2)] += levels[19]
                }
            }
            if key.section == .upper && p.percussionOn && percEnv > 0.0001 {
                let harmonic = p.percussionThird ? 4 : 3 // 2⅔′ or 4′ busbar
                target[Self.wheel(forNote: key.note, drawbar: harmonic)] += percEnv * (p.percussionSoft ? 0.5 : 1)
            }
            keys[k].age += n
        }
        // Percussion decays (≈ −60 dB in 0.4 s fast / 1.2 s slow) whether or
        // not it's switched on — the capacitor recharges only on re-trigger.
        let decaySeconds = p.percussionFast ? 0.4 : 1.2
        percEnv *= Float(exp(-6.9 * Double(n) / (decaySeconds * sampleRate)))
        // Leakage: every connected wheel bleeds faintly into its shaft
        // partner (±48, ≈ −40 dB) and its semitone neighbours (≈ −52 dB) —
        // the generator's magnetic/filter crosstalk. Computed from the keyed
        // levels only, so leakage never feeds itself.
        let leak = Float(max(0, min(1, p.leakage)))
        if leak > 0 {
            leakBuf.update(repeating: 0, count: slots)
            let partner = leak * 0.01, neighbour = leak * 0.0025
            for w in 1...Self.wheelCount where target[w] > 0 {
                let t = target[w]
                if w + 48 <= Self.wheelCount { leakBuf[w + 48] += t * partner }
                if w - 48 >= 1 { leakBuf[w - 48] += t * partner }
                if w + 1 <= Self.wheelCount { leakBuf[w + 1] += t * neighbour }
                if w - 1 >= 1 { leakBuf[w - 1] += t * neighbour }
            }
            for w in 1...Self.wheelCount { target[w] += leakBuf[w] }
        }
        // Active set: wheels sounding or still fading; idle ones just turn.
        activeCount = 0
        for w in 1...Self.wheelCount {
            if target[w] > 0 || amp[w] > 0.00001 {
                active[activeCount] = w
                activeCount += 1
            } else {
                amp[w] = 0
                let ph = phase[w] + increment[w] * Double(n)
                phase[w] = ph - ph.rounded(.down)
            }
        }
    }

    private func generate(frames n: Int) {
        // Contact ramp: crisp at full click, a few ms (clickless) at zero.
        let rampSeconds = 0.0002 + (1 - patch.keyClick) * 0.005
        let k = Float(1 - exp(-1 / (rampSeconds * sampleRate)))
        let clickDecay = Float(exp(-1 / (0.002 * sampleRate)))
        let lowCoef = Float(1 - exp(-2 * Double.pi * 7000 / sampleRate))
        let highCoef = Float(1 - exp(-2 * Double.pi * 1500 / sampleRate))
        let size = Float(Self.tableSize)
        Self.sineTable.withUnsafeBufferPointer { table in
            for f in 0..<n {
                var s: Float = 0
                for i in 0..<activeCount {
                    let w = active[i]
                    let a = amp[w] + (target[w] - amp[w]) * k
                    amp[w] = a
                    let ph = phase[w]
                    let x = Float(ph) * size
                    let j = Int(x)
                    let frac = x - Float(j)
                    var tone = table[j] + (table[j + 1] - table[j]) * frac
                    if w <= 12 {
                        // Bottom-octave wheels aren't pure sines: a little
                        // 3rd harmonic gives the 16′ its growl.
                        let x3 = Float((ph * 3).truncatingRemainder(dividingBy: 1)) * size
                        let j3 = Int(x3)
                        tone += 0.12 * (table[j3] + (table[j3 + 1] - table[j3]) * (x3 - Float(j3)))
                    }
                    s += a * tone
                    var next = ph + increment[w]
                    if next >= 1 { next -= 1 }
                    phase[w] = next
                }
                // Click: band-passed noise burst (≈1.5–7 kHz) on key events.
                var click: Float = 0
                if clickEnv > 0.0001 {
                    seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
                    let noise = Float(seed) / Float(UInt32.max) * 2 - 1
                    clickLow += (noise - clickLow) * lowCoef
                    clickHigh += (clickLow - clickHigh) * highCoef
                    click = (clickLow - clickHigh) * clickEnv * 0.15
                    clickEnv *= clickDecay
                }
                mono[f] = s * 0.1 + click
            }
        }
    }

    /// Scanner vibrato/chorus → preamp drive → Leslie (or straight to L/R).
    private func effects(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames n: Int) {
        let p = patch
        let mask = Self.ringSize - 1
        // Scanner: a modulated delay sweeping at ~6.9 Hz with a triangle shape.
        let scanOn = p.vibratoOn
        let scanDepth = p.vibrato.depthSeconds * sampleRate
        let scanBase = 0.0002 * sampleRate
        let scanStep = 6.88 / sampleRate
        // Preamp: soft tube-ish saturation; small-signal gain stays ~1.
        let driveGain = Float(1 + p.drive * 10)
        let driveNorm = 1 / driveGain.squareRoot()
        let bias = Float(p.drive * 0.15)
        let biasOffset = tanh(bias)
        // Leslie: rotors chase the selected speed with their own inertia.
        let speed: LeslieSpeed = modWheel > 0.5 ? .fast : p.leslieSpeed
        func chase(_ r: inout Rotor) {
            let goal = speed == .fast ? r.fastHz : speed == .slow ? r.slowHz : 0
            let tau = goal > r.hz ? r.accel : r.decel
            r.hz += (goal - r.hz) * (1 - exp(-Double(n) / (tau * sampleRate)))
        }
        chase(&horn)
        chase(&drum)
        let xoverCoef = Float(1 - exp(-2 * Double.pi * 800 / sampleRate))
        let hornStep = horn.hz / sampleRate
        let drumStep = drum.hz / sampleRate
        let volume = Float(p.volume)
        let twoPi = 2 * Double.pi

        func read(_ ring: UnsafeMutablePointer<Float>, _ write: Int, _ delay: Double) -> Float {
            let pos = Double(write) - delay
            let i = Int(pos.rounded(.down))
            let frac = Float(pos - Double(i))
            let a = ring[i & mask], b = ring[(i + 1) & mask]
            return a + (b - a) * frac
        }

        for f in 0..<n {
            var x = mono[f]
            if scanOn {
                scanRing[scanWrite & mask] = x
                let tri = 1 - abs(2 * scanPhase - 1)
                let wet = read(scanRing, scanWrite, scanBase + scanDepth * tri)
                x = p.vibrato.isChorus ? 0.6 * (x + wet) : wet
                scanPhase += scanStep
                if scanPhase >= 1 { scanPhase -= 1 }
                scanWrite &+= 1
            }
            if p.drive > 0.001 {
                x = (tanh(driveGain * x + bias) - biasOffset) * driveNorm
            } else if abs(x) > 0.9 {
                x = tanh(x) // keep big chords from hard-clipping
            }
            if !p.leslieOn {
                left[f] = x * volume
                right[f] = x * volume
                continue
            }
            // Crossover (~800 Hz): drum gets the lows, horn the rest.
            xover1 += (x - xover1) * xoverCoef
            xover2 += (xover1 - xover2) * xoverCoef
            let low = xover2
            let high = x - low
            hornRing[leslieWrite & mask] = high
            drumRing[leslieWrite & mask] = low
            // Two mics ~120° apart around the cabinet. Each rotor gives
            // Doppler (modulated delay) and level swirl (facing vs away).
            var out: (Float, Float) = (0, 0)
            for mic in 0..<2 {
                let micAngle = mic == 0 ? 0.0 : twoPi / 3
                let ha = twoPi * horn.phase + micAngle
                let hornDelay = (0.0007 + 0.00035 * sin(ha)) * sampleRate
                let hornGain = Float(1 - 0.6 * 0.5 * (1 - cos(ha)))
                let da = twoPi * drum.phase + micAngle
                let drumDelay = (0.0005 + 0.00015 * sin(da)) * sampleRate
                let drumGain = Float(1 - 0.35 * 0.5 * (1 - cos(da)))
                // The horn's mouth beams highs: duller as it turns away
                // (one-pole low-pass, ~2.5 kHz away … ~9 kHz facing).
                let facing = 0.5 * (1 + cos(ha))
                let toneCoef = Float(1 - exp(-twoPi * (2500 + 6500 * facing) / sampleRate))
                let hornRaw = read(hornRing, leslieWrite, hornDelay)
                let hornOut: Float
                if mic == 0 {
                    hornTone.0 += (hornRaw - hornTone.0) * toneCoef
                    hornOut = hornTone.0
                } else {
                    hornTone.1 += (hornRaw - hornTone.1) * toneCoef
                    hornOut = hornTone.1
                }
                let s = hornOut * hornGain
                    + read(drumRing, leslieWrite, drumDelay) * drumGain
                if mic == 0 { out.0 = s } else { out.1 = s }
            }
            left[f] = out.0 * volume
            right[f] = out.1 * volume
            leslieWrite &+= 1
            horn.phase += hornStep
            if horn.phase >= 1 { horn.phase -= 1 }
            drum.phase += drumStep
            if drum.phase >= 1 { drum.phase -= 1 }
        }
    }
}
