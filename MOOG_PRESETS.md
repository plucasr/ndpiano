# Moog / Synth Preset Format (`.moog`)

How to author and import synth sounds. A `.moog` file is plain JSON — one
named patch. The app imports it through **File → Import** (or drag-and-drop)
and classifies it by extension into the **MOOG** section of the sound library.

## File shape

Preferred form — a wrapped preset with a display name:

```json
{
  "name": "My Lead",
  "version": 1,
  "patch": {
    "cutoffHz": 2400,
    "resonance": 0.2
  }
}
```

Two authoring shortcuts are supported (see `MoogPreset.decode` in
`Sources/NordMoog/MoogPreset.swift`):

- **`name`, `version`, and even `patch` envelope are optional** — a bare
  `MoogPatch` object at the top level also decodes and is imported as
  "Imported preset".
- **Every parameter is optional** — any missing key falls back to the default
  patch value (a sensible mono lead). You only need to write the keys you
  care about; partial presets stay valid.
- **An optional `fx` block** carries channel-strip state (the same `LayerFX`
  JSON as `.synth` configurations — arpeggiator, chorus, delay, reverb…).
  It's adopted when the sound is loaded and you have no saved panel state for
  it yet, so a preset can arrive with its arp or reverb already on:

```json
{ "name": "Arp Pluck", "patch": { … }, "fx": { "arpOn": true, "arpOctaves": 2 } }
```

So a minimal valid preset is just:

```json
{ "cutoffHz": 800, "osc1Pulse": true }
```

## Parameter map

All values use physical units — Hz, seconds, cents — so there are no curve
tables to translate. Source of truth: `Sources/NordMoog/MoogPatch.swift`.

### Oscillator bank

| Key | Type | Range | Default | Notes |
|---|---|---|---|---|
| `osc1Pulse` | bool | — | `false` | `false` = saw, `true` = pulse |
| `osc2Pulse` | bool | — | `false` | same |
| `osc3Pulse` | bool | — | `false` | same |
| `osc2DetuneCents` | number | −1200…1200 | `6` | osc 1 is the reference pitch |
| `osc3DetuneCents` | number | −1200…1200 | `−6` | −1200 = one octave down |
| `osc2Semis` | int | −24…24 | `0` | interval in semitones (fifths, octaves), on top of detune |
| `osc3Octave` | int | −1…1 | `0` | −1 = classic "3rd osc as sub" |
| `pulseWidth` | number | 0.1…0.9 | `0.5` | applies to all pulse waves |

### Mixer

| Key | Range | Default | Notes |
|---|---|---|---|
| `osc1Level` | 0…1 | 0.8 | mixer overdrives past ~0.7 (musically useful) |
| `osc2Level` | 0…1 | 0.8 | |
| `osc3Level` | 0…1 | 0 | off by default |
| `noiseLevel` | 0…1 | 0 | white noise into the filter |

### Filter (4-pole ladder)

| Key | Range | Default | Notes |
|---|---|---|---|
| `cutoffHz` | ~20…12000 | 1200 | |
| `resonance` | 0…1 | 0.2 | "emphasis"; self-oscillates past ~0.9 |
| `filterEnvOctaves` | −4…+4 | 2 | envelope sweep, bipolar — negative = closes down |
| `keyTrack` | 0…1 | 0.3 | 1 = cutoff fully follows the played note |

### Contours (ADSR, seconds; sustain is a level 0…1)

| Key | Range | Default |
|---|---|---|
| `filterAttack` | 0…10 | 0.005 |
| `filterDecay` | 0…5 | 0.15 |
| `filterSustain` | 0…1 | 0.4 |
| `filterRelease` | 0…10 | 0.1 |
| `ampAttack` | 0…10 | 0.003 |
| `ampDecay` | 0…5 | 0.2 |
| `ampSustain` | 0…1 | 1 |
| `ampRelease` | 0…10 | 0.15 |

(Ranges are the panel's knob travel; the file format accepts any value.)

### Playing

| Key | Range | Default | Notes |
|---|---|---|---|
| `glideSeconds` | 0…0.3 | 0.05 | portamento time, exponential; 0 = off |
| `volume` | 0…1 | 0.8 | master level for the voice |
| `voiceMode` | int | `0` | 0 MONO (one voice, last-note priority), 1 POLY (8 voices, chords), 2 UNISON (4 stacked voices) |
| `unisonDetuneCents` | 0…50 | 12 | UNISON spread: outer voices sit ± this many cents off the note |
| `vibratoDepthSemis` | 0…2 | 0.5 | mod-wheel vibrato depth at full wheel (0 = off) |
| `vibratoHz` | 1…10 | 5.5 | vibrato LFO rate |

## Recipes (how the factory presets are put together)

From `Sources/NordMoog/MoogFactory.swift` — good starting points for mapping
new sounds:

- **Mini Lead** — three detuned saws (±8 cents), osc3 at 0.7, mid-open filter
  (2400 Hz), small env sweep (1.5 oct), 60 ms glide.
- **Pulse Bass** — pulse osc1 hard (0.9), osc2 an octave down via
  `osc2DetuneCents: -1200`, low cutoff (500 Hz), big env sweep (2.5 oct),
  short plucky amp decay.
- **Sub Bass** — osc3 with `osc3Octave: -1` at full level doing the weight,
  very low cutoff (300 Hz), long amp sustain.
- **Reso Sweep** — self-oscillating filter (`resonance: 0.85`) + noise (0.5),
  slow filter attack for the sweep, high keyTrack.
- **Soft Flute** — low cutoff, no resonance, slow amp attack (40 ms), high
  sustain on the filter envelope.
- **Poly Pad** — `voiceMode: 1`, slow amp attack (~0.5 s) and long release
  (~1.2 s) on detuned saws; the pad recipe is *time*, not new parameters.
- **Arp Pluck** — instant attack, quick filter snap (3 oct sweep, 140 ms
  decay) dying to a low sustain, short amp decay, no glide; built to be
  played with the channel's ARP section on.
- **Jump Brass** — Van Halen's "Jump" (the OB-Xa): `voiceMode: 1`, detuned
  saws with `osc2Semis: 12` for the piercing octave top, osc 3 low in the mix
  for girth, and the brass "blat" from a fast filter-envelope snap
  (+2.5 oct, 80 ms attack). Pair with channel reverb (~30% wet).

Common idioms:

- "Oscillator an octave down" = `*DetuneCents: -1200` (or `osc3Octave: -1`
  for osc 3, which is the cheaper, cleaner way).
- "Brass-like swell" = slow `filterAttack` with high `filterEnvOctaves`.
- "Hollow square" = `osc*Pulse: true` + `pulseWidth: 0.5`; narrower widths
  (0.2–0.3) get reedy/nasal.
- The mixer and filter overdrive gracefully — pushing levels past ~0.7 is a
  feature, not clipping to avoid.

## Import / sharing

- Drop the file anywhere the catalog can reach it and import via the app's
  file picker; `.moog` is classified straight into the moog category
  (`SoundClassifier`, `Sources/NordPianoCore/SoundCatalog.swift:192`), with a
  subcategory (BASS / LEAD / PAD / …) guessed from the name, falling back to
  the patch's voice mode.
- The MOOG panel in the app edits these exact knobs live, and
  **Save preset** writes a `.moog` file in this format — so the round trip
  hand-author → app → tweak → save is lossless.
- Examples live in `presets/` (`Mini Lead.moog`, `Pulse Bass.moog`,
  `Arp Pluck.moog`).
- Scenes (`PlayerModel.Scene`) can also carry patches inline under
  `moogPatches` keyed by sound file path, if you want a preset embedded in a
  scene rather than a standalone file.

## Round-trip safety

Encoding is `sortedKeys` pretty-printed JSON. Decoding is tolerant (missing
keys → defaults), so files authored against an older/smaller parameter set
keep working as the patch grows.
