import Foundation

/// Wire protocol between the NordPiano Mac app (server/authority) and remote
/// companion apps (iPhone first, Android later). Versioned JSON frames over a
/// pluggable transport (Multipeer Connectivity now, BLE later). See
/// REMOTE_APP_PLAN.md.
public enum RemoteProtocol {
    /// Bump when frames change incompatibly; peers compare on `hello`.
    /// 2: ChannelMixState gains `fx`, adds setChannelFX.
    /// 3: Adds stepChannelSound (prev/next catalog sound in a channel).
    /// 4: Adds ping/pong heartbeat and TCP transport; hello carries deviceName.
    public static let version = 4
}

/// A scene as the remote needs it: identity for recall, name and collection
/// for grouping, order for setlist sorting.
public struct SceneSummary: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// Bundle this scene came from (nil = user-created scene).
    public var collection: String?
    /// Position in the server's scene list.
    public var order: Int

    public init(id: UUID, name: String, collection: String?, order: Int) {
        self.id = id
        self.name = name
        self.collection = collection
        self.order = order
    }
}

/// The performance-relevant slice of the Mac's PianoPlayer.LayerFX (the full
/// struct has ~50 fields; the Mac merges this DTO into it, preserving the
/// rest). All normalized 0…1 except where noted. See REMOTE_APP_PLAN.md.
public struct LayerFXDTO: Codable, Hashable, Sendable {
    /// EQ bands, −1…1 → ±12 dB.
    public var eqLow = 0.0
    public var eqMid = 0.0
    public var eqHigh = 0.0
    public var filterOn = false
    public var filterNorm = 1.0
    public var filterRes = 0.0
    public var compOn = false
    public var compAmount = 0.3
    public var driveOn = false
    public var driveNorm = 0.3
    public var driveMix = 0.5
    public var delayOn = false
    /// Seconds, 0…2.
    public var delayTime = 0.25
    public var delayFeedback = 0.3
    public var delayMix = 0.2
    public var reverbOn = false
    public var reverbMix = 0.2
    public var reverbSize = 0.3
    public var chorusOn = false
    public var chorusRate = 0.3
    public var chorusDepth = 0.5
    /// Stereo position −1…1 (0 = center).
    public var pan = 0.0
    public var attackNorm = 0.0
    public var releaseTimeNorm = 0.0

    public init() {}
}

/// One mixer channel's mix state. `id` is the Mac's stable channel/layer UUID.
public struct ChannelMixState: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// 0…1.5 (matches the Mac's gain slider).
    public var gain: Float
    public var muted: Bool
    public var fx: LayerFXDTO

    public init(id: UUID, name: String, gain: Float, muted: Bool, fx: LayerFXDTO = LayerFXDTO()) {
        self.id = id
        self.name = name
        self.gain = gain
        self.muted = muted
        self.fx = fx
    }
}

/// Messages in both directions. The Mac is the authority: it pushes state,
/// the remote sends commands. Codable synthesis encodes each case as
/// `{ "caseName": { "payload": … } }`.
public enum RemoteMessage: Codable, Sendable {
    /// First frame both ways after connect — protocol version handshake.
    /// deviceName identifies the sender (TCP has no peer identity of its own,
    /// and the Mac dedupes reconnecting peers by name).
    case hello(protocolVersion: Int, deviceName: String)

    // Heartbeat (TCP transport): client pings, server pongs with the same id —
    /// liveness + free RTT measurement. id lets pongs pair with their ping.
    case ping(id: UInt32)
    case pong(id: UInt32)

    // Mac → remote
    case sceneList([SceneSummary])
    case activeScene(id: UUID?, loading: Bool)
    /// Full mixer state, on connect + whenever anything changes (throttled).
    case mixerSnapshot(channels: [ChannelMixState], masterVolume: Float)

    // Remote → Mac
    case recallScene(id: UUID)
    /// Previous/next with wrap-around (delta ±1).
    case stepScene(delta: Int)
    case setChannelGain(id: UUID, value: Float)
    case setChannelMuted(id: UUID, muted: Bool)
    case setMasterVolume(value: Float)
    case setChannelFX(id: UUID, fx: LayerFXDTO)
    /// Previous/next catalog sound in the channel's category (delta ±1).
    case stepChannelSound(id: UUID, delta: Int)

    public func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public static func decoded(from data: Data) throws -> RemoteMessage {
        try JSONDecoder().decode(RemoteMessage.self, from: data)
    }

    /// Short case name for diagnostics logs (no payload dump).
    public var logName: String {
        switch self {
        case .hello: return "hello"
        case .ping: return "ping"
        case .pong: return "pong"
        case .sceneList: return "sceneList"
        case .activeScene: return "activeScene"
        case .mixerSnapshot: return "mixerSnapshot"
        case .recallScene: return "recallScene"
        case .stepScene: return "stepScene"
        case .setChannelGain: return "setChannelGain"
        case .setChannelMuted: return "setChannelMuted"
        case .setMasterVolume: return "setMasterVolume"
        case .setChannelFX: return "setChannelFX"
        case .stepChannelSound: return "stepChannelSound"
        }
    }
}
