# NordPiano Remote — iOS companion app plan

> **Name:** the apps ship as **Kalla** (Old Norse, "to call/summon") — the
> macOS player's bundle is `Kalla.app` (bundle ID unchanged:
> `local.nordpiano.app`, so UserDefaults/scenes and
> `~/Library/Application Support/nordpiano` stay put), and the iOS remote is
> display name `Kalla`, bundle ID `com.remotekalla.app`, Xcode project in `ios/`.
> Chosen to stay clear of Clavia/Nord trademarks. Internal names (SPM
> targets, MC service type) still say "nord" — invisible, fine.

An iPhone app that connects to the macOS NordPiano app over an offline (no-internet)
link to switch scenes live, with mixer/FX control as later tiers. Android port later.

## Decisions

- **Transport: Multipeer Connectivity** (`MCNearbyServiceAdvertiser` on the Mac,
  browser on iOS). Peer-to-peer Wi-Fi with Bluetooth fallback — zero network setup,
  encrypted sessions, built-in discovery. Keep the protocol transport-agnostic so
  BLE can be swapped in later (and for Android: BLE peripheral on the Mac or
  Wi-Fi Direct).
- **MVP scope: scene switching only** — scene list, recall, prev/next, active and
  loading indicators. Mixer basics (Tier 1) may ride along since they're cheap.

## Architecture

```
┌─────────────┐   offline link   ┌──────────────┐
│  NordPiano  │ ◄──────────────► │  iPhone app  │
│  (macOS)    │                  │  (SwiftUI)   │
│  = server   │                  │  = remote    │
└─────────────┘                  └──────────────┘
```

The Mac is the source of truth and authority: it advertises, the iPhone discovers,
connects and mirrors state. The phone never holds scene data itself.

## Protocol — shared Swift package `NordRemoteKit`

Versioned JSON frames, so Android can reuse the semantics later. `Scene.MasterFX`
(`Sources/NordPianoApp/PlayerModel.swift`) is reused directly as a wire DTO.

```swift
enum RemoteMessage: Codable {
    case hello(protocolVersion: Int)

    // Scenes (MVP)
    case sceneList([SceneSummary])          // id, name, collection, order — slim DTO
    case activeScene(id: UUID?, loading: Bool)
    case recallScene(id: UUID)              // iPhone → Mac
    case stepScene(delta: Int)              // prev/next, wrap-around

    // Mixer/FX sync (tiers below)
    case mixerSnapshot(MixerSnapshot)       // full state, on connect + scene recall
    case channelGain(id: UUID, value: Float)
    case channelMuted(id: UUID, muted: Bool)
    case channelFX(id: UUID, fx: LayerFXDTO)
    case masterVolumeChanged(value: Float)
    case masterFXChanged(fx: Scene.MasterFX)
    case setChannelGain(id: UUID, value: Float)
    case setChannelMuted(id: UUID, muted: Bool)
    case setChannelFX(id: UUID, fx: LayerFXDTO)
    case setMasterVolume(value: Float)
    case setMasterFX(fx: Scene.MasterFX)
}

struct MixerSnapshot: Codable {
    struct Channel: Codable {
        var id: UUID
        var name: String
        var category: String      // "piano", "moog", "organ"… for icons
        var gain: Float           // 0…1.5
        var muted: Bool
        var fx: LayerFXDTO
    }
    var channels: [Channel]       // mixer order
    var masterVolume: Float
    var masterFX: Scene.MasterFX
    var boostDb: Double
    var activeSceneID: UUID?
    var isLoading: Bool
    var status: String
    var revision: UInt64          // increments every change — staleness check
}
```

## Sync model: snapshot + deltas

- **Full snapshot** on connect and after scene recall; **deltas** after that.
- **Slider flooding:** iPhone throttles drags to 15–30 Hz (`unreliable` delivery is
  fine — the next packet arrives in ~33 ms), final value on touch-up (`reliable`).
- **Echo loops:** the phone applies remote deltas under an `applyingRemote` flag
  that suppresses re-sending, and ignores echoes of its own drags until touch-up.
  One writer per control at a time; the Mac is always the authority.
- **`LayerFXDTO`:** a curated subset of `PianoPlayer.LayerFX`
  (`Sources/NordPianoEngine/PianoPlayer.swift:260`) — EQ (low/mid/high), filter
  (on/norm/res/type), comp, drive, delay, reverb, chorus, pan, attack/release,
  drawbars (+ CC count so the phone knows how many faders to draw). The Mac maps
  DTO → full `LayerFX` preserving untouched fields and calls `setLayerFX(_:for:)`.
  Moog/organ patches are their own Codable payloads (`setMoogPatch`,
  `setOrganPatch`).

## Mac-side changes

- New `Sources/NordPianoApp/RemoteServer.swift`: advertiser + `MCSession`, started
  on launch behind a settings toggle.
- Thin hooks in `PlayerModel`: a `broadcastDelta` next to each existing setter
  (`setGain`, `toggleMute`, `setLayerFX`, `applyFX`, `masterVolume.didSet`,
  `performApplyScene`). Phone commands call the same setters, so remote edits get
  persistence, `activeSceneID` invalidation and engine push for free. Nothing
  touches the audio engine — zero latency risk.

## iOS app

Separate Xcode project (SwiftUI, iOS 16+) depending on `NordRemoteKit`.

- Connection/pairing screen → scenes grid grouped by collection (mirroring
  `collections`/`userScenes`), big perform-style tiles, active-scene highlight,
  prev/next, loading indicator driven by the Mac's `isLoading`.

## Pairing & security

Encrypted `MCSession` + first-time 4-digit PIN shown on the Mac, typed on the
phone, persisted afterwards.

## Feature tiers

- **Tier 1 — mixer basics:** master volume + boost, channel gain faders + mutes.
- **Tier 2 — FX panels:** master FX (filter/comp/delay/reverb) mirroring
  `Scene.MasterFX`; per-channel FX page (EQ, filter, comp, delay, reverb, chorus,
  pan).
- **Tier 3 — engine-specific:** drawbar organ view, moog/organ patch knobs, live
  per-channel level meters (~10 Hz `unreliable` stream; needs a per-channel peak
  callback in `PianoPlayer`).
- **Tier 4 — perform helpers:** panic all-notes-off, recording start/stop, MIDI
  activity readout.

## Milestones

1. `NordRemoteKit` + Mac server broadcasting the scene list (test with a sample
   iOS app).
2. iPhone: discover, connect, display scenes, recall + prev/next.
3. State sync polish: active highlight, loading state, reconnect handling; Tier 1
   mixer basics.
4. PIN pairing.
5. Tier 2 FX panels, then Tier 3 drawbars.
6. Android investigation (transport-only rewrite).
