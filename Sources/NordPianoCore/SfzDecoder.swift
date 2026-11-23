import Foundation

/// SFZ region loop behavior (the `loop_mode` opcode).
public enum SfzLoopMode: String {
    case noLoop = "no_loop"
    case oneShot = "one_shot"
    case continuous = "loop_continuous"
    case sustain = "loop_sustain"
}

/// When a region sounds (`trigger`). Release triggers are dropped at parse time.
public enum SfzTrigger: String {
    case attack
    /// Only when no other key is held on the layer (organ percussion).
    case first
    /// Only when another key is already held.
    case legato
}

/// A controller range condition (`loccN`/`hiccN`): the region only sounds
/// while controller `cc` is within `lo...hi`.
public struct SfzCCRange: Equatable {
    public var cc: Int
    public var lo: Int
    public var hi: Int
    public func contains(_ value: Int) -> Bool { (lo...hi).contains(value) }
}

/// A controller crossfade (`xfin_loccN`/`xfin_hiccN` or the `xfout_` pair):
/// region gain follows controller `cc` across `lo...hi` — fading in (0 → 1)
/// or out (1 → 0). Drawbar organs set each drawbar's level this way.
public struct SfzCrossfade: Equatable {
    public var cc: Int
    public var lo: Int
    public var hi: Int
    public var fadeIn: Bool

    /// Linear position 0…1 of a controller value through the fade.
    func position(_ value: Int) -> Double {
        let p: Double
        if hi <= lo { p = value >= hi ? 1 : 0 }
        else { p = min(1, max(0, Double(value - lo) / Double(hi - lo))) }
        return fadeIn ? p : 1 - p
    }
}

/// One playable region of an SFZ program: a sample file plus its key/velocity
/// range, root key and loop points. Defaults follow the SFZ 1.0 spec.
public struct SfzRegion: Equatable {
    /// Sample path as written in the file, relative to the .sfz's directory
    /// (default_path already prepended).
    public var sample: String
    public var loKey = 0
    public var hiKey = 127
    public var loVel = 0
    public var hiVel = 127
    /// `pitch_keycenter`: the note the sample plays unpitched-shifted.
    public var rootKey = 60
    /// Fine tuning in cents (`tune` opcode).
    public var tuneCents = 0
    /// Gain in dB (`volume` opcode, 0 = unity).
    public var volumeDb: Double = 0
    /// Velocity tracking percent (`amp_veltrack`, 100 = full). Organs use 0 —
    /// a tonewheel doesn't care how hard you hit the key.
    public var ampVelTrack: Double = 100
    public var loopMode: SfzLoopMode = .continuous
    /// Explicit loop points in frames (nil = use the WAV's smpl chunk, if any).
    public var loopStart: Int?
    public var loopEnd: Int? // inclusive, per the SFZ spec
    /// Controller conditions — all must pass (`<master>` and `<group>` may
    /// each add one, e.g. a vibrato-mode switch plus a drawbar on/off).
    public var gates: [SfzCCRange] = []
    /// Controller crossfades — gains multiply (drawbar levels).
    public var crossfades: [SfzCrossfade] = []
    /// `xf_cccurve=gain` (linear) vs the default `power` (equal-power, √).
    public var crossfadeLinear = false
    /// Key switches: notes in `swLoKey...swHiKey` select an articulation
    /// instead of playing; the region sounds only while the last switch
    /// pressed is within `swLast` (`sw_default` before any is pressed).
    public var swLoKey: Int?
    public var swHiKey: Int?
    public var swLast: ClosedRange<Int>?
    public var swDefault: Int?
    /// `sw_label`: the articulation's name (e.g. "Perc 2nd Harm Slow").
    public var swLabel: String?
    public var trigger: SfzTrigger = .attack
    /// Amp envelope (`ampeg_*`), seconds and sustain percent. nil = not set
    /// (the layer's own envelope applies).
    public var ampegAttack: Double?
    public var ampegDecay: Double?
    public var ampegSustain: Double?
    public var ampegRelease: Double?
    public var oneShot: Bool { loopMode == .oneShot }

    public func matches(note: Int, velocity: Int) -> Bool {
        (loKey...hiKey).contains(note) && (loVel...hiVel).contains(velocity)
    }

    /// Every controller condition passes for this controller state.
    public func gatesPass(_ ccState: [Int: Int]) -> Bool {
        gates.allSatisfy { $0.contains(ccState[$0.cc] ?? 0) }
    }

    /// Product of the crossfade gains for this controller state (1 = none).
    public func crossfadeGain(_ ccState: [Int: Int]) -> Double {
        crossfades.reduce(1) { gain, xf in
            let p = xf.position(ccState[xf.cc] ?? 0)
            return gain * (crossfadeLinear ? p : p.squareRoot())
        }
    }

    /// Key-switch condition for the last switch pressed (nil = none yet).
    public func keyswitchPasses(_ lastSwitch: Int?) -> Bool {
        guard let range = swLast else { return true }
        guard let key = lastSwitch ?? swDefault else { return false }
        return range.contains(key)
    }

    /// True when `note` is a key-switch key for this region (not a playable note).
    public func isKeyswitch(_ note: Int) -> Bool {
        guard let lo = swLoKey, let hi = swHiKey, lo <= hi else { return false }
        return (lo...hi).contains(note)
    }
}

/// A parsed .sfz file: a flat list of regions (global/master/group opcodes
/// already merged down into each region), plus the <control> section's CC
/// defaults and labels.
public struct SfzProgram {
    public var regions: [SfzRegion]
    /// `set_ccN` values from <control> (0…127) — initial controller state,
    /// e.g. an organ's default drawbar positions.
    public var controlDefaults: [Int: Int] = [:]
    /// `label_ccN` names from <control> (e.g. 21 → "Drawbar 1").
    public var ccLabels: [Int: String] = [:]

    /// Controllers to show as drawbars: those labelled "drawbar" when the
    /// program labels its controllers, else every gate/crossfade controller.
    public var drawbarCCs: [Int] {
        let labelled = ccLabels.filter { $0.value.lowercased().contains("drawbar") }.map(\.key)
        if !labelled.isEmpty { return labelled.sorted() }
        var ccs = Set<Int>()
        for r in regions {
            for g in r.gates { ccs.insert(g.cc) }
            for x in r.crossfades { ccs.insert(x.cc) }
        }
        return ccs.sorted()
    }
}

/// One key-switch articulation of a program: the switch key and its label.
public struct SfzKeyswitch: Equatable, Sendable {
    public var key: Int
    public var label: String
}

extension SfzProgram {
    /// The program's key-switch articulations, by key — gathered from the
    /// `sw_last` ranges and `sw_label`s. Also includes labelled switch keys
    /// whose regions were dropped (e.g. a "Percussion Off" group with an
    /// empty region), found via `sw_default`.
    public var keyswitches: [SfzKeyswitch] {
        var byKey: [Int: String] = [:]
        for r in regions {
            guard let range = r.swLast else { continue }
            if byKey[range.lowerBound] == nil { byKey[range.lowerBound] = r.swLabel ?? SfzKeyswitch.noteLabel(range.lowerBound) }
        }
        if let def = regions.lazy.compactMap(\.swDefault).first, byKey[def] == nil, !byKey.isEmpty {
            byKey[def] = "Off"
        }
        return byKey.keys.sorted().map { SfzKeyswitch(key: $0, label: byKey[$0]!) }
    }

    /// The default key switch (`sw_default`), if the program has switches.
    public var defaultKeyswitch: Int? { regions.lazy.compactMap(\.swDefault).first }
}

extension SfzKeyswitch {
    static func noteLabel(_ key: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        return "\(names[((key % 12) + 12) % 12])\(key / 12 - 1)"
    }
}

public enum SfzError: Error, Equatable {
    case noRegions
}

/// SFZ parser: the SFZ 1.0 core plus the SFZ 2 / ARIA pieces drawbar organs
/// rely on. Handles <control>/<global>/<master>/<group>/<region> scoping,
/// `#include` (textual, like sforzando), // comments, note names ("c#4",
/// "db3", c4 = 60), sample paths with spaces (a value runs until the next
/// opcode or header), CC gates and crossfades, key switches, `trigger`
/// first/legato and the basic amp envelope.
public enum SfzParser {

    /// Parse a .sfz file from disk, expanding `#include "path"` directives.
    /// Includes are inlined as text (headers inside them keep their meaning),
    /// resolving against the including file's directory, 4 levels deep max.
    /// Sample paths stay relative to the TOP-LEVEL file, matching sforzando.
    public static func parseFile(_ url: URL) -> SfzProgram {
        parse(expandIncludes(url, depth: 0) ?? "")
    }

    static func expandIncludes(_ url: URL, depth: Int) -> String? {
        guard depth < 5,
              let text = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else { return nil }
        guard text.contains("#include") else { return text }
        var out: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#include"),
               let open = trimmed.firstIndex(of: "\""),
               let close = trimmed[trimmed.index(after: open)...].firstIndex(of: "\"") {
                let relative = String(trimmed[trimmed.index(after: open)..<close])
                    .replacingOccurrences(of: "\\", with: "/")
                let includeURL = url.deletingLastPathComponent().appendingPathComponent(relative)
                if let included = expandIncludes(includeURL, depth: depth + 1) { out.append(included) }
            } else {
                out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    private enum Scope { case none, control, global, master, group, region, ignored }

    public static func parse(_ text: String) -> SfzProgram {
        var global: [String: String] = [:]
        var master: [String: String] = [:]
        var group: [String: String] = [:]
        var control: [String: String] = [:]
        var pending: [String: String] = [:]
        var scope = Scope.none
        var regions: [SfzRegion] = []

        func flushRegion() {
            guard scope == .region else { return }
            // Merge order: control (default_path) < global < master < group < region.
            var merged = global
            for (k, v) in master { merged[k] = v }
            for (k, v) in group { merged[k] = v }
            for (k, v) in pending { merged[k] = v }
            if merged["default_path"] == nil, let path = control["default_path"] { merged["default_path"] = path }
            pending = [:]
            if let region = makeRegion(merged) { regions.append(region) }
        }

        // Opcodes are `name=value`; a value runs to the next opcode or header
        // on the same line (sample paths may contain spaces). Values never
        // span lines, so scanning line by line keeps this linear.
        let opcodePattern = try! NSRegularExpression(pattern: #"([A-Za-z0-9_]+)=|<([A-Za-z_]+)>"#)
        for rawLine in text.components(separatedBy: .newlines) {
            var line = rawLine
            // Strip // comments (only when "//" starts a token, so a path with
            // "//" inside a value survives).
            if let r = line.range(of: "//"), line[..<r.lowerBound].last?.isWhitespace ?? true {
                line = String(line[..<r.lowerBound])
            }
            if line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            let ns = line as NSString
            let matches = opcodePattern.matches(in: line, range: NSRange(location: 0, length: ns.length))
            for (i, m) in matches.enumerated() {
                if m.range(at: 2).location != NSNotFound {
                    flushRegion()
                    switch ns.substring(with: m.range(at: 2)).lowercased() {
                    case "control": scope = .control
                    case "global": scope = .global; global = [:]; master = [:]; group = [:]
                    case "master": scope = .master; master = [:]; group = [:]
                    case "group": scope = .group; group = [:]
                    case "region": scope = .region
                    default: scope = .ignored // <curve>, <effect>, <midi>…
                    }
                    continue
                }
                let key = ns.substring(with: m.range(at: 1)).lowercased()
                let valueStart = m.range.location + m.range.length
                let valueEnd = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
                let value = ns.substring(with: NSRange(location: valueStart, length: max(0, valueEnd - valueStart)))
                    .trimmingCharacters(in: .whitespaces)
                switch scope {
                case .control: control[key] = value
                case .global: global[key] = value
                case .master: master[key] = value
                case .group: group[key] = value
                case .region: pending[key] = value
                case .none: group[key] = value // opcodes before any header
                case .ignored: break
                }
            }
        }
        flushRegion()

        var program = SfzProgram(regions: regions)
        for (key, value) in control {
            if let cc = ccSuffix(key, prefix: "set_cc"), let v = Int(value) {
                program.controlDefaults[cc] = min(127, max(0, v))
            } else if let cc = ccSuffix(key, prefix: "label_cc") {
                program.ccLabels[cc] = value
            }
        }
        return program
    }

    /// "set_cc21" with prefix "set_cc" → 21.
    private static func ccSuffix(_ key: String, prefix: String) -> Int? {
        guard key.hasPrefix(prefix) else { return nil }
        return Int(key.dropFirst(prefix.count))
    }

    private static func makeRegion(_ merged: [String: String]) -> SfzRegion? {
        if merged["trigger"] == "release" || merged["trigger"] == "release_key" { return nil } // unsupported
        guard var sample = merged["sample"], !sample.isEmpty else { return nil }
        if let prefix = merged["default_path"], !prefix.isEmpty {
            let sep = prefix.hasSuffix("/") || prefix.hasSuffix("\\") ? "" : "/"
            sample = prefix + sep + sample
        }
        var region = SfzRegion(sample: sample)
        if let key = merged["key"].flatMap(sfzKeyNumber) {
            region.loKey = key; region.hiKey = key; region.rootKey = key
        }
        if let v = merged["lokey"].flatMap(sfzKeyNumber) { region.loKey = v }
        if let v = merged["hikey"].flatMap(sfzKeyNumber) { region.hiKey = v }
        if let v = merged["lovel"].flatMap(Int.init) { region.loVel = v }
        if let v = merged["hivel"].flatMap(Int.init) { region.hiVel = v }
        if let v = merged["pitch_keycenter"].flatMap(sfzKeyNumber) { region.rootKey = v }
        if let v = merged["tune"].flatMap(Int.init) { region.tuneCents = v }
        if let v = merged["volume"].flatMap(Double.init) { region.volumeDb = v }
        if let v = merged["amp_veltrack"].flatMap(Double.init) { region.ampVelTrack = v }
        if let v = merged["loop_mode"].flatMap(SfzLoopMode.init) { region.loopMode = v }
        if let v = merged["loop_start"].flatMap(Int.init) { region.loopStart = v }
        if let v = merged["loop_end"].flatMap(Int.init) { region.loopEnd = v }
        if let v = merged["trigger"].flatMap(SfzTrigger.init) { region.trigger = v }
        if let v = merged["ampeg_attack"].flatMap(Double.init) { region.ampegAttack = max(0, v) }
        if let v = merged["ampeg_decay"].flatMap(Double.init) { region.ampegDecay = max(0, v) }
        if let v = merged["ampeg_sustain"].flatMap(Double.init) { region.ampegSustain = min(100, max(0, v)) }
        if let v = merged["ampeg_release"].flatMap(Double.init) { region.ampegRelease = max(0, v) }
        region.crossfadeLinear = merged["xf_cccurve"]?.lowercased() == "gain"

        // Key switches.
        region.swLoKey = merged["sw_lokey"].flatMap(sfzKeyNumber)
        region.swHiKey = merged["sw_hikey"].flatMap(sfzKeyNumber)
        region.swDefault = merged["sw_default"].flatMap(sfzKeyNumber)
        region.swLabel = merged["sw_label"].flatMap { $0.isEmpty ? nil : $0 }
        if let last = merged["sw_last"].flatMap(sfzKeyNumber) {
            region.swLast = last...last
        } else if let lo = merged["sw_lolast"].flatMap(sfzKeyNumber) {
            let hi = merged["sw_hilast"].flatMap(sfzKeyNumber) ?? lo
            region.swLast = min(lo, hi)...max(lo, hi)
        }

        // CC gates (loccN / hiccN) and crossfades (xfin_/xfout_ loccN / hiccN).
        var gateCCs = Set<Int>()
        var fadeIn = Set<Int>(), fadeOut = Set<Int>()
        for key in merged.keys {
            if let cc = ccSuffix(key, prefix: "locc") ?? ccSuffix(key, prefix: "hicc") { gateCCs.insert(cc) }
            if let cc = ccSuffix(key, prefix: "xfin_locc") ?? ccSuffix(key, prefix: "xfin_hicc") { fadeIn.insert(cc) }
            if let cc = ccSuffix(key, prefix: "xfout_locc") ?? ccSuffix(key, prefix: "xfout_hicc") { fadeOut.insert(cc) }
        }
        region.gates = gateCCs.sorted().map { cc in
            SfzCCRange(cc: cc, lo: merged["locc\(cc)"].flatMap(Int.init) ?? 0,
                       hi: merged["hicc\(cc)"].flatMap(Int.init) ?? 127)
        }
        region.crossfades = fadeIn.sorted().map { cc in
            SfzCrossfade(cc: cc, lo: merged["xfin_locc\(cc)"].flatMap(Int.init) ?? 0,
                         hi: merged["xfin_hicc\(cc)"].flatMap(Int.init) ?? 0, fadeIn: true)
        } + fadeOut.sorted().map { cc in
            SfzCrossfade(cc: cc, lo: merged["xfout_locc\(cc)"].flatMap(Int.init) ?? 127,
                         hi: merged["xfout_hicc\(cc)"].flatMap(Int.init) ?? 127, fadeIn: false)
        }
        return region
    }
}

/// Parse an SFZ key token: a MIDI number ("60") or a note name ("c4" = 60,
/// "c#3", "db2", case-insensitive). Octave digits may be negative ("c-1").
public func sfzKeyNumber(_ token: String) -> Int? {
    let t = token.trimmingCharacters(in: .whitespaces).lowercased()
    if let n = Int(t) { return n }
    guard let letter = t.first else { return nil }
    let base: Int
    switch letter {
    case "c": base = 0
    case "d": base = 2
    case "e": base = 4
    case "f": base = 5
    case "g": base = 7
    case "a": base = 9
    case "b": base = 11
    default: return nil
    }
    var rest = t.dropFirst()
    var semitone = base
    if rest.first == "#" { semitone += 1; rest = rest.dropFirst() }
    else if rest.first == "b" { semitone -= 1; rest = rest.dropFirst() }
    guard let octave = Int(rest) else { return nil }
    return (octave + 1) * 12 + semitone
}

/// First sustain loop of a WAV file's `smpl` chunk, as frame offsets (nil if
/// the chunk or a forward loop is absent). Chunk sizes are little-endian;
/// odd-sized chunks are padded to even.
public func readWavLoop(_ bytes: [UInt8]) -> (start: Int, length: Int)? {
    guard bytes.count > 12,
          bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46, // RIFF
          bytes[8] == 0x57, bytes[9] == 0x41, bytes[10] == 0x56, bytes[11] == 0x45 // WAVE
    else { return nil }
    func u32(_ at: Int) -> Int {
        guard at + 4 <= bytes.count else { return 0 }
        return Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24
    }
    var offset = 12
    while offset + 8 <= bytes.count {
        let id = String(bytes: bytes[offset..<offset + 4], encoding: .ascii) ?? ""
        let size = u32(offset + 4)
        if id == "smpl", offset + 8 + size <= bytes.count {
            let base = offset + 8
            let loopCount = u32(base + 28)
            guard loopCount > 0 else { return nil }
            let first = base + 36
            guard first + 24 <= bytes.count else { return nil }
            let type = u32(first + 4) // 0 = forward
            let start = u32(first + 8)
            let end = u32(first + 12) // inclusive per the smpl spec
            guard type == 0, end > start else { return nil }
            return (start, end - start + 1)
        }
        offset += 8 + size + (size % 2)
    }
    return nil
}
