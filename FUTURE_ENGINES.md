# Future engines — non-essential ideas

Longer-term synthesis engines beyond the current set (sample playback,
NordMoog subtractive, NordTonewheel organ). None of these is planned work;
they're parked here so the thinking isn't lost. Each is its own project-sized
effort — revisit only after the arp/polysynth experience has settled.

## FM (frequency modulation) — the DX7 family

Source: one sine modulates another's pitch at audio rate, producing glassy,
metallic, bell-like timbres subtractive synthesis can't reach (electric
pianos, bells, slap bass, digital plucks).

- **Fit:** the closest to the existing codebase — NordMoog already has three
  oscillators; FM would route osc 3 into osc 1's phase instead of the mixer.
- **Effort:** medium engine work, high sound-design work (FM is famously
  unintuitive to program; presets matter more than the engine).
- **Open questions:** fixed operator algorithms (DX7-style) vs free routing;
  how much of the MoogPatch UI generalizes.

## Wavetable — PPG / Serum family

Source: an oscillator scans through a table of waveforms (morphing timbre),
driven by envelope/LFO — evolving, animated sounds (EDM basses, moving pads).

- **Fit:** reuses the Moog voice structure (filter, envelopes, LFO); the
  oscillator becomes "table + scan position".
- **Effort:** medium; the real work is designing good tables (that's where
  the character lives).
- **Open questions:** built-in table set vs user-importable tables.

## Granular — texture/soundscape family

Source: audio chopped into tiny grains re-emitted as a pitch/density cloud —
frozen choirs, shimmering drones, ambient textures.

- **Fit:** architecturally new (buffer-based, not oscillator-based), but the
  most interesting match for this app: the user's own decoded sample library
  is free, legally-owned source material.
- **Effort:** large — genuinely a new module (grain scheduler, per-grain
  envelopes, position/pitch randomization, real-time voice budget).
- **Open questions:** live input vs sample-file sources; how it maps onto
  the channel-strip model.
