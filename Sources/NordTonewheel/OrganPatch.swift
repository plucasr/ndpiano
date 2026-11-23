import Foundation

/// Scanner vibrato / chorus setting (the B3's six-position knob).
public enum OrganVibrato: Int, Codable, CaseIterable, Sendable {
    case v1, v2, v3, c1, c2, c3

    public var label: String {
        switch self {
        case .v1: "V1"
        case .v2: "V2"
        case .v3: "V3"
        case .c1: "C1"
        case .c2: "C2"
        case .c3: "C3"
        }
    }

    /// Peak-to-peak scanner delay sweep in seconds (V/C 1 < 2 < 3).
    var depthSeconds: Double {
        switch self {
        case .v1, .c1: 0.00025
        case .v2, .c2: 0.0005
        case .v3, .c3: 0.0009
        }
    }

    /// Chorus positions mix the vibrato with the straight signal.
    var isChorus: Bool { self == .c1 || self == .c2 || self == .c3 }
}

/// The three divisions of a console organ, mapped onto one keyboard by the
/// split points.
public enum OrganSection: Int, Sendable {
    case upper, lower, pedal
}

/// Leslie rotor speed (the half-moon switch). The mod wheel pushed past
/// halfway forces FAST while held.
public enum LeslieSpeed: Int, Codable, CaseIterable, Sendable {
    case stop, slow, fast

    public var label: String {
        switch self {
        case .stop: "STOP"
        case .slow: "SLOW"
        case .fast: "FAST"
        }
    }
}

/// Every setting of the tonewheel organ voice, in front-panel units.
public struct OrganPatch: Equatable, Codable, Sendable {
    /// The nine drawbars, 0…8, in footage order:
    /// 16′ 5⅓′ 8′ 4′ 2⅔′ 2′ 1⅗′ 1⅓′ 1′.
    public var drawbars: [Int] = [8, 8, 8, 0, 0, 0, 0, 0, 0]

    // Percussion (single-trigger, upper manual): harmonic, volume, decay.
    public var percussionOn = false
    /// false = 2nd harmonic (4′), true = 3rd harmonic (2⅔′).
    public var percussionThird = false
    public var percussionSoft = false
    public var percussionFast = true

    // Scanner vibrato / chorus.
    public var vibratoOn = false
    public var vibrato: OrganVibrato = .c3

    /// Key click amount 0…1 (contact bounce + click transient).
    public var keyClick: Double = 0.5
    /// Tonewheel leakage 0…1: faint crosstalk from neighbouring wheels and
    /// shaft partners — the slightly "dirty" halo of a real generator.
    public var leakage: Double = 0.3

    // Split: one keyboard as two manuals (+ bass pedals), Nord-style.
    /// Keys below `splitKey` play the lower manual's registration.
    public var splitOn = false
    public var splitKey = 60
    /// Lower manual drawbars (9, same footages). No percussion, as on a B3.
    public var lowerDrawbars: [Int] = [0, 0, 8, 8, 0, 0, 0, 0, 0]
    /// Keys below `pedalSplitKey` play the pedal registration (16′ and 8′).
    public var pedalsOn = false
    public var pedalSplitKey = 48
    public var pedalDrawbars: [Int] = [8, 4]

    // Leslie.
    public var leslieOn = true
    public var leslieSpeed: LeslieSpeed = .slow

    /// Preamp overdrive 0…1 (0 = clean).
    public var drive: Double = 0.15
    /// Output level 0…1.
    public var volume: Double = 0.8

    public init() {}

    /// Drawbars as a registration string ("888000000").
    public var registration: String { drawbars.map(String.init).joined() }
    public var lowerRegistration: String { lowerDrawbars.map(String.init).joined() }
    public var pedalRegistration: String { pedalDrawbars.map(String.init).joined() }

    /// Which manual a key plays with this patch's split settings.
    public func section(for note: Int) -> OrganSection {
        if pedalsOn && note < pedalSplitKey { return .pedal }
        if splitOn && note < splitKey { return .lower }
        return .upper
    }

    /// Missing keys fall back to the default patch, so partial and
    /// hand-written presets stay valid; drawbars are clamped to 9 × 0…8.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let fresh = OrganPatch()
        func get<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try c.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        func bars(_ raw: [Int], count: Int) -> [Int] {
            var b = raw.map { min(8, max(0, $0)) }
            if b.count < count { b += repeatElement(0, count: count - b.count) }
            return Array(b.prefix(count))
        }
        drawbars = bars(try get(.drawbars, fresh.drawbars), count: 9)
        lowerDrawbars = bars(try get(.lowerDrawbars, fresh.lowerDrawbars), count: 9)
        pedalDrawbars = bars(try get(.pedalDrawbars, fresh.pedalDrawbars), count: 2)
        leakage = try get(.leakage, fresh.leakage)
        splitOn = try get(.splitOn, fresh.splitOn)
        splitKey = min(108, max(21, try get(.splitKey, fresh.splitKey)))
        pedalsOn = try get(.pedalsOn, fresh.pedalsOn)
        pedalSplitKey = min(108, max(21, try get(.pedalSplitKey, fresh.pedalSplitKey)))
        percussionOn = try get(.percussionOn, fresh.percussionOn)
        percussionThird = try get(.percussionThird, fresh.percussionThird)
        percussionSoft = try get(.percussionSoft, fresh.percussionSoft)
        percussionFast = try get(.percussionFast, fresh.percussionFast)
        vibratoOn = try get(.vibratoOn, fresh.vibratoOn)
        vibrato = try get(.vibrato, fresh.vibrato)
        keyClick = try get(.keyClick, fresh.keyClick)
        leslieOn = try get(.leslieOn, fresh.leslieOn)
        leslieSpeed = try get(.leslieSpeed, fresh.leslieSpeed)
        drive = try get(.drive, fresh.drive)
        volume = try get(.volume, fresh.volume)
    }

    /// Classic jazz starting point: 888000000.
    public static let standard = OrganPatch()
}

/// A `.organ` file: one named OrganPatch as JSON (a bare patch object also
/// decodes, so hand-written presets can skip the envelope).
public struct OrganPreset: Codable, Sendable {
    public var name: String
    public var version: Int?
    public var patch: OrganPatch

    public init(name: String, patch: OrganPatch) {
        self.name = name
        self.version = 1
        self.patch = patch
    }

    public static func decode(from data: Data) throws -> OrganPreset {
        let decoder = JSONDecoder()
        if let wrapped = try? decoder.decode(OrganPreset.self, from: data) { return wrapped }
        return OrganPreset(name: "Imported organ", patch: try decoder.decode(OrganPatch.self, from: data))
    }

    public func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

/// Factory registrations, seeded into the catalog on first launch.
public enum OrganFactory {
    public static var presets: [(name: String, patch: OrganPatch)] {
        func make(_ bars: String, _ edit: (inout OrganPatch) -> Void = { _ in }) -> OrganPatch {
            var p = OrganPatch()
            p.drawbars = bars.compactMap { $0.wholeNumberValue }
            edit(&p)
            return p
        }
        return [
            ("Jazz Perc 888", make("888000000") {
                $0.percussionOn = true; $0.percussionThird = true; $0.keyClick = 0.6; $0.drive = 0.1
            }),
            ("Rock Drive 8888", make("888800000") {
                $0.vibratoOn = true; $0.drive = 0.6; $0.keyClick = 0.5
            }),
            ("Gospel Full", make("888888888") {
                $0.vibratoOn = true; $0.drive = 0.3
            }),
            ("Ballad 6886", make("688600000") {
                $0.vibratoOn = true; $0.keyClick = 0.25; $0.drive = 0.05
            }),
            ("Mellow Flute 008", make("008000000") {
                $0.vibratoOn = true; $0.vibrato = .v3; $0.keyClick = 0.2; $0.drive = 0
            }),
            ("Perc 2nd Soft 838", make("838000000") {
                $0.percussionOn = true; $0.percussionSoft = true; $0.keyClick = 0.4
            }),
            ("Blues Grit Fast", make("888600000") {
                $0.vibratoOn = true; $0.drive = 0.7; $0.leslieSpeed = .fast
            }),
        ]
    }
}
