# Sound Import Map & Taxonomy

How imported files are identified, classified into the panel sections, and
played. Source of truth: `Sources/NordPianoCore/SoundCatalog.swift`
(classification + catalog), `Sources/NordPianoApp/PlayerModel.swift`
(import flow + playback dispatch).

## Accepted file types

| Extension | Engine | Category | Decoder at load time |
|---|---|---|---|
| `.npno` | piano (always) | `piano` | `PianoPlayer.addLayer` (Nord piano format) |
| `.nsmp3` / `.nsmp4` | sample | classified (see below) | `PianoPlayer.addSampleLayer` |
| `.sfz` | sample | classified | `PianoPlayer.addSfzLayer` — **always imported by reference** (regions reference samples by relative path; copying would orphan them) |
| `.sf2` | sample | `synth` by default | `PianoPlayer.addSoundFontLayer` (AUSampler, loads by URL — never read into memory) |
| `.moog` | moog | `moog` | `PianoPlayer.addMoogLayer` (see `MOOG_PRESETS.md`) |
| `.synth` | sample | `synth` | synth configuration: sample reference (name hash) + FX state, resolved at load (see `SYNTH_PRESETS.md`) |
| `.nw2pbundle` / `.ne6pbundle` / `.ns4pbundle` | program banks | — | not playable files; import as scenes (see "Program bundles") |

Anything else is rejected with `CatalogError.unsupportedType`.

## Taxonomy

Top level (`SoundCategory`) mirrors the Nord panel sections:

`piano` · `organ` · `synth` · `moog` · `orchestral` · `other`

Subcategories (stored as the enum's raw string, so old catalogs decode even
if the enum changes):

- **piano** → `grand`, `upright`, `ep`, `clav`
- **organ** → `b3`, `hammond`, `farfisa`, `pipe`
- **synth** → `bass`, `pad`, `lead`, `strings`, `arp`, `fx`
- **orchestral** → `strings`, `brass`, `woodwinds`, `mallets`, `choir`
- **moog / other** → no subcategories

## Classification pipeline

Neither the Nord formats nor SFZ/SF2 carry an instrument-type field, so
classification is a heuristic chain in `SoundClassifier.category(ext:name:sourceFolder:)`
(`SoundCatalog.swift:190`), first match wins:

1. **Extension overrides**: `npno` → piano; `moog` → moog.
2. **Source folder name** (strongest hint — Nord ships samples in folders like
   "Synth - Nord Wave 2"):
   - contains `synth` → synth; `organ` → organ; `piano`/`keyboard` → piano;
     `strings analog` → synth;
   - `string` / `brass` / `woodwind` / `percussion` / `choir` / `orchestr` → orchestral.
3. **Name keywords**: `organ`/`b3`/`hammond`/`farfisa`/`vox continental` → organ.
4. **Orchestral name test**: if `orchestralSubcategory(name:)` matches *and*
   the name does not contain `analog` or `syn` → orchestral. ("Trumpet" is
   orchestral; "Analog Brass" is a synth patch.)
5. **Synth name keywords**: `synth`, `lead`, `pad`, `wave`, `arp`, `bass` → synth.
6. **SF2 default**: SoundFonts with no other hint → synth.
7. Fallback → `other`.

The import review sheet pre-fills its pickers with exactly this result
(`proposedClassification(for:)`), and the user's pick overrides the heuristic.
Misclassified entries can be moved afterwards (`recategorize`).

### Subcategory keyword maps

All matches are on the lowercased name; first match wins within each list.

**Piano** (`pianoSubcategory`) — order matters:
- clav: `clavinet`, `clav` (word), `harpsi`, `cembalo`, `d6`
- ep: `ep<digit>`, `epiano`, `rhodes`, `wurlitzer`, `wurli`, `dx<digit>`, `cp80`, `cp-80`
- upright: `upright`, `honktonk`, `honky`
- grand: `grand`, `imperial`, `concert`, `steinway`, `bechstein`,
  `acoustic piano`, `cfx` (word), `bösendorfer`
- catch-all: any other name containing `piano` → grand

**Organ** (`organSubcategory`):
- hammond: `hammond`, `hamorg`, `tonewheel`, `tone wheel`, `drawbar`
  (checked first, so "Hammond B3" lands in hammond)
- pipe: `pipe`, `principal`, `cathedral`, `church`, `gamba`, `organ flute`, `flojt`
- farfisa: `farfisa`, `vox`, `continental`, `combo`
- b3: `b-3`/`b3`/`c3`/`a100` word patterns

**Synth** (`synthSubcategory`):
- bass: `bass`, `sub` (word)
- arp: `arp`, `seq…` (word prefix)
- pad: `pad`, `ambient`, `crystal`, `drone`, `atmo`, `choir`, `vocal`, `aah`
- strings: `string`, `strung`, `str…` (word prefix), `symphony`, `rhapsod`,
  `combi`, `trident`, `lambda`, `violin`, `viola`, `cello` — string-machine naming
- fx: `fx`, `sweep`, `riser`, `noise`, `effect`
- lead: `lead`, `solo`

**Orchestral** (`orchestralSubcategory`):
- mallets: `marimba`, `vibra*`, `glocken`, `xylophone`, `celest*`, `kalimba`,
  `bells`, `steel drum`, `tubular`, `crotales`, `mbira`, `metallophone`,
  `chimes`, `gong`, `himalayan`, `belltower`
- choir: `choir`, `vocal`, `voice…`, `aah`, `ooh`
- woodwinds (before brass — an "English Horn" is a woodwind): `english horn`,
  `flute`, `clarinet`, `oboe`, `bassoon`, `sax`, `woodwind`, `recorder`,
  `piccolo`, `wind`, `bagpipe`, `panpipe`, `whistle`, `bansuri`,
  `shakuhachi`, `suona`, `shehnai`
- brass: `brass`, `trumpet`, `trombone`, `tuba`, `horn…`, `alphorn`, `cornet`,
  `flugel`, `supreme`, `big band`
- strings: `string`, `viol*`, `cell*`, `contrabass`, `basses`, `orchestra`,
  `chamber`, `ensemble`, `pizzicato`, `symphstr`, `swingstr`, `strquint`,
  `harpa`, `nyckel`

## Import mechanics (`SoundCatalog.importFile`)

1. Reject unsupported extensions.
2. Force `copy = false` for `.sfz` (reference-only, see above).
3. **Identity read** — name + version from the file header without decoding
   audio (`SoundCatalog.identity(of:)`, `SoundCatalog.swift:350`):
   - `.npno`: Nord identity block (name + version string).
   - `.nsmp3/.nsmp4`: NSMP header; legacy/unrecognized headers are rejected.
   - `.sfz`: must parse to at least one region; name = filename.
   - `.sf2`: RIFF/SFBK magic check; name = filename.
   - `.moog`: JSON with a `patch` object (or bare patch); name = `name` key.
   - A file whose header can't be read is rejected (`unreadableFile`).
4. Resolve category (user override > heuristic) and subcategory
   (user override > heuristic).
5. **Copy** into `~/Library/Application Support/nordpiano/Library/<Category>/`
   (collision-safe: "Name 2.ext", …), or keep the original path for
   by-reference imports.
6. **Register**: re-importing the same path (by reference) or the same
   name+destination updates the existing entry instead of duplicating.

Each `CatalogEntry` has a **stable UUID** — scenes and channels reference the
ID, never the path, so the managed library can move without breaking scenes.

## Program bundles (the "setup" import)

`.nw2pbundle` (Nord Wave 2), `.ne6pbundle` (Nord Electro 6) and
`.ns4pbundle` (Nord Stage 4) are signature sound banks: an archive of program
binaries plus the sample files they reference. `PlayerModel.importBundle`
(`PlayerModel.swift:119`):

1. Extract the bundle; import every referenced sample once into the catalog.
2. Decode each program binary with the format's decoder
   (`FwDecoder.decodeNw2/Ne6/Ns4`); programs whose layout doesn't match are
   dropped.
3. Match programs to sounds by **MurmurHash2 of the library name** (the
   `*.nameHash` fields). NW2 has a fallback: numeric sample IDs resolved via
   `resolveNw2SampleIDs`.
4. For every engine slot in the program, build a layer: gain from the level
   field (NS4 levels use a **dB taper**, `ns4LevelGain`; NW2/NE6 are linear
   `level/127`), plus a `LayerFX` mapped from the program's per-slot blocks —
   keyboard zones/splits (NS4 zones; NW2 single-boundary splits via
   `common.splEnable`/`slotGroup`), voice mode (poly/mono/legato) + glide,
   pitch-stick range, octave shift (per-slot plus the NW2 program-global
   octave shift and transpose), pan, amp & filter envelopes, filter
   type/key-track/drive, EQ, compressor, delay (NW2 free-rate delay times are
   0.1 ms steps), reverb, LFO/vibrato, unison→chorus, arp settings, and
   wheel/aftertouch/pedal morphs. NW2 mod FX are approximated as chorus only
   for the modulation family (Phaser/Chorus/Ensemble/Vibe); Tremolo and
   Ring Mod have no approximation and are skipped.
5. **Synth-oscillator and organ slots are skipped** — there is no engine here
   to reproduce them (NS4 synth `mode 1` = analog oscillator, organ engines on
   all formats). These count toward the "N synth/organ layers skipped" status.
6. Each decoded program with at least one playable layer becomes a **Scene**
   in a collection named after the bundle ("Elijah Fox Signature Sound Bank
   Bundle.nw2pbundle" → collection "Elijah Fox Signature Sound Bank").

So the round trip is: bundle → catalog sounds + a scene collection →
recalling a scene rebuilds the layered channels with the original gains,
zones, FX and morphs.

## Scenes as the portable setup format

`PlayerModel.Scene` (Codable, `PlayerModel.swift:706`) is what a "setup"
looks like in data — worth knowing if you want to author or share setups
directly:

```json
{
  "name": "Stage Setup",
  "collection": null,
  "sounds": ["/abs/path/Grand.npno", "/abs/path/Mini Lead.moog"],
  "soundIDs": ["<catalog-uuid>", "<catalog-uuid>"],
  "gains": { "/abs/path/Mini Lead.moog": 0.5 },
  "muted": [],
  "layerFX": { "<path>": { …PianoPlayer.LayerFX… } },
  "moogPatches": { "<path>": { …MoogPatch… } },
  "fx": { "filterOn": false, "delayOn": true, "…": "…master FX…" }
}
```

- `sounds` + `soundIDs` are parallel arrays; resolution prefers the catalog
  ID (survives library moves) and falls back to the path, then to a file that
  simply exists on disk.
- `layerFX` and `moogPatches` are keyed by sound path and carry the full
  per-layer state (see `PianoPlayer.LayerFX` in
  `Sources/NordPianoEngine/PianoPlayer.swift` for its fields).
- Scenes are persisted in UserDefaults (`scenes` key); there is currently no
  scene file export — bundle imports create them, the UI saves them.
