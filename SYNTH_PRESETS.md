# Synth Configuration Format (`.synth`)

A `.synth` file is a synth *sound definition* without audio: a reference to a
sample already in the library plus the full performance-parameter (FX) state,
as JSON. It is what the app's **create dialog** produces for the "NW2 program"
import, and what you can hand-author to define sounds like "A1 Brass with
these parameters" against samples the library already has.

Source of truth: `Sources/NordPianoApp/SynthPreset.swift`.

## File shape

```json
{
  "name": "A1 Brass",
  "version": 1,
  "sample": {
    "hash": 2863311530,
    "name": "A1 Brass"
  },
  "fx": {
    "filterOn": true,
    "filterNorm": 0.62,
    "filterType": 1,
    "attackNorm": 0.05,
    "releaseTimeNorm": 0.2
  }
}
```

- **`name`** — display name (required).
- **`version`** — optional; `1` when written by the app.
- **`sample`** (required):
  - **`hash`** — the identifier that makes configs portable: MurmurHash2 of
    the sample's *library name* (file name minus extension), exactly the
    `smpNameHash` a `.nw2p` program stores. Compute it with
    `soundId(_:)` in `Sources/NordPianoCore/SoundId.swift` (seed 0,
    m = 0x5bd1e995, r = 24, big-endian 4-byte blocks; 0 is stored as 1).
    At load time the app resolves the hash against the catalog and the
    scanned library folders.
  - **`name`** — the library name; human reference and fallback when no hash
    is given (plain string equality against the file name minus extension).
- **`fx`** — optional; any subset of `PianoPlayer.LayerFX`
  (`Sources/NordPianoEngine/PianoPlayer.swift:245`). Missing keys (or a
  missing `fx` object) decode to the neutral defaults, so hand-written
  configs stay small.

A minimal valid config:

```json
{ "name": "A1 Brass", "sample": { "name": "A1 Brass" } }
```

## The `fx` parameter map (most useful keys)

All normalized 0…1 unless noted; curves in `SynthCurves`
(`Sources/NordPianoEngine/SynthDSP.swift`).

| Key | Notes |
|---|---|
| `attackNorm` | amp attack, cubic → 0…10 s (Nord curve) |
| `ampDecay` / `ampSustain` | hold-stage decay toward sustain level |
| `releaseTimeNorm` | release, exp 50 ms…3 s |
| `filterOn` / `filterNorm` / `filterRes` | cutoff 14 Hz…20 kHz (exp), resonance |
| `filterType` | 0 LP12 · 1 LP24 · 2 LADDER (Mini Moog) · 3 LP+HP · 4 BP · 5 HP24 — same order as NW2 `fltType` |
| `filterKeyTrack` | 0…1, cutoff follows pitch |
| `filterHPNorm` | HP corner when `filterType` = 3 |
| `fltEnvAmt` | −1…1 (±4 octaves of sweep; negative = inverted) |
| `fltEnvAtk/Dcy/Sus/Rls` | filter envelope |
| `monoOn` / `legato` / `glideNorm` | mono voice + portamento (0…1 → 0…400 ms) |
| `octaveShift` | semitones (octaves arrive ×12) |
| `keyLow` / `keyHigh` | MIDI keyboard zone 0…127 |
| `pan` | −1…1 |
| `bendUp` / `bendDown` | pitch-wheel range in semitones |
| `driveOn` / `driveNorm` | |
| `eqLow` / `eqMid` / `eqHigh` | −1…1 |
| `delayOn` / `delayTime` / `delayFeedback` / `delayMix` | delayTime in seconds 0…2 |
| `reverbOn` / `reverbMix` / `reverbSize` | |
| `chorusOn` / `chorusDepth` / `chorusRate` | also the approximation target for NW2 Phaser/Ensemble/Vibe |
| `lfoDepth` / `lfoRate` / `lfoDest` / `lfoShape` | dest: 0 amp · 1 pitch · 2 filter |
| `vibMode` / `vibRate` / `vibDepth` / `vibDelay` | mode: 0 off · 1 on · 2 delayed · 3 wheel · 4 aftertouch · 5 pedal |
| `arpOn` / `arpMode` / `arpDirection` / `arpOctaves` / `arpRate` / `arpGate` / `arpHold` | mode: 0 arp · 1 poly · 2 gate; dir: 0 up · 1 down · 2 up/down · 3 random |
| `velToLevel` / `velToCutoff` | velocity response |
| `wheelToCutoff` / `atToCutoff` / `pedalToCutoff` | morphs, −1…1 |
| `wheelToLevel` / `atToLevel` / `pedalToLevel` | level morphs, relative (−1…+1) |

## Import paths

- **File → Import / drag-and-drop**: `.synth` classifies into the **SYNTH**
  section (`SoundClassifier`), identity read from the JSON `name`.
- **Create dialog** (empty channel → CREATE…): "PRESET FILE" accepts `.synth`
  and writes it scene-local; "NW2 PROGRAM" decodes a `.nw2p`, lets you pick a
  sample slot, and generates this exact JSON (hash + mapped FX from
  `nw2LayerFX`) as a scene-local sound.
- **Scene-local → library**: right-click a channel whose sound is scene-local
  → **Save to Library** copies it into `Library/Synth/` and registers it with
  a stable catalog id.

## Failure mode to expect

If the sample hash/name can't be resolved, loading the sound fails with
"Sample “X” not found in the library" — the config itself is fine, the sample
just isn't installed. Share configs together with the samples they reference
(or their NW2 bundle).
