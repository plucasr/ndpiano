import Combine
import Foundation
import MultipeerConnectivity
import NordPianoEngine
import NordRemoteKit

/// One bidirectional link between the Mac and remote companion apps. Two
/// implementations: Multipeer Connectivity (RemoteMCServer — AWDL fallback,
/// no network needed) and plain TCP (RemoteTCPServer — preferred whenever the
/// devices share an IP network: hotspot, router, USB tether).
@MainActor
protocol RemoteTransport: AnyObject {
    /// Short label for diagnostics logs ("mc", "tcp").
    var name: String { get }
    var delegate: RemoteTransportDelegate? { get set }
    var connectedPeerCount: Int { get }
    func start()
    func stop()
    func broadcast(_ message: RemoteMessage)
    func send(_ message: RemoteMessage, toPeer peerName: String)
}

@MainActor
protocol RemoteTransportDelegate: AnyObject {
    func transport(_ transport: any RemoteTransport, peerDidConnect peerName: String)
    func transportDidChangePeerCount(_ transport: any RemoteTransport)
    func transport(_ transport: any RemoteTransport, didReceive message: RemoteMessage, fromPeer peerName: String)
}

/// Transport-agnostic core of the remote link: mirrors PlayerModel state to
/// all connected remotes and routes their commands through PlayerModel's
/// regular setters (so remote edits get persistence and engine push for
/// free). Owns the transports; the antenna toggle starts/stops it.
@MainActor
final class RemoteHub: RemoteTransportDelegate {
    private let model: PlayerModel
    private let log = Diagnostics.shared
    private var transports: [any RemoteTransport] = []
    private var cancellables: Set<AnyCancellable> = []
    /// Prevents idle system sleep while remotes may be connected — a break
    /// between sets must not kill the link. Display sleep stays allowed.
    private var sleepAssertion: NSObjectProtocol?

    /// Number of remotes currently connected across all transports.
    @Published private(set) var connectedCount = 0

    init(model: PlayerModel) {
        self.model = model
        addTransport(RemoteMCServer())
        addTransport(RemoteTCPServer())

        // Push scene changes to all connected remotes. The publishers fire on
        // the main actor (PlayerModel is @MainActor); transport callbacks hop
        // over explicitly.
        model.$scenes
            .sink { [weak self] _ in self?.broadcast(.sceneList(self?.sceneSummaries ?? [])) }
            .store(in: &cancellables)
        model.$activeSceneID
            .combineLatest(model.$isLoading)
            .sink { [weak self] id, loading in
                self?.broadcast(.activeScene(id: id, loading: loading))
            }
            .store(in: &cancellables)
        // Mixer state changes with every slider tick — throttle to ~20 Hz and
        // send the whole (tiny) snapshot instead of per-channel deltas.
        model.$channels
            .combineLatest(model.$gains, model.$muted, model.$masterVolume)
            .throttle(for: .milliseconds(50), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.broadcastMixer() }
            .store(in: &cancellables)
    }

    private func addTransport(_ transport: any RemoteTransport) {
        transport.delegate = self
        transports.append(transport)
    }

    func start() {
        if sleepAssertion == nil {
            sleepAssertion = ProcessInfo.processInfo.beginActivity(
                options: [.idleSystemSleepDisabled, .userInitiated],
                reason: "Remote control link active")
        }
        for transport in transports { transport.start() }
    }

    func stop() {
        for transport in transports { transport.stop() }
        if let sleepAssertion {
            ProcessInfo.processInfo.endActivity(sleepAssertion)
            self.sleepAssertion = nil
        }
        connectedCount = 0
    }

    // MARK: - Transport delegate

    func transport(_ transport: any RemoteTransport, peerDidConnect peerName: String) {
        log.log("peer \"\(peerName)\" connected via \(transport.name) — sending snapshot")
        sendSnapshot(to: peerName, via: transport)
    }

    func transportDidChangePeerCount(_ transport: any RemoteTransport) {
        connectedCount = transports.reduce(0) { $0 + $1.connectedPeerCount }
    }

    func transport(_ transport: any RemoteTransport, didReceive message: RemoteMessage, fromPeer peerName: String) {
        handle(message, fromPeer: peerName, via: transport)
    }

    // MARK: - Outgoing

    private var sceneSummaries: [SceneSummary] {
        model.scenes.enumerated().map { index, scene in
            SceneSummary(id: scene.id, name: scene.name, collection: scene.collection, order: index)
        }
    }

    private var mixerSnapshot: RemoteMessage {
        let channels = model.channels.compactMap { channel -> ChannelMixState? in
            guard let entry = channel.entry else { return nil }
            return ChannelMixState(
                id: channel.id,
                name: entry.name,
                gain: model.gains[entry.url] ?? model.defaultGain(for: entry.url),
                muted: model.muted.contains(entry.url),
                fx: fxDTO(for: entry.url))
        }
        return .mixerSnapshot(channels: channels, masterVolume: Float(model.masterVolume))
    }

    /// The performance slice of the channel's LayerFX for the wire.
    private func fxDTO(for url: URL) -> LayerFXDTO {
        let fx = model.layerFX[url] ?? PianoPlayer.LayerFX()
        var dto = LayerFXDTO()
        dto.eqLow = fx.eqLow; dto.eqMid = fx.eqMid; dto.eqHigh = fx.eqHigh
        dto.filterOn = fx.filterOn; dto.filterNorm = fx.filterNorm; dto.filterRes = fx.filterRes
        dto.compOn = fx.compOn; dto.compAmount = fx.compAmount
        dto.driveOn = fx.driveOn; dto.driveNorm = fx.driveNorm; dto.driveMix = fx.driveMix
        dto.delayOn = fx.delayOn; dto.delayTime = fx.delayTime
        dto.delayFeedback = fx.delayFeedback; dto.delayMix = fx.delayMix
        dto.reverbOn = fx.reverbOn; dto.reverbMix = fx.reverbMix; dto.reverbSize = fx.reverbSize
        dto.chorusOn = fx.chorusOn; dto.chorusRate = fx.chorusRate; dto.chorusDepth = fx.chorusDepth
        dto.pan = fx.pan; dto.attackNorm = fx.attackNorm; dto.releaseTimeNorm = fx.releaseTimeNorm
        return dto
    }

    private func broadcastMixer() {
        broadcast(mixerSnapshot)
    }

    private func broadcast(_ message: RemoteMessage) {
        guard connectedCount > 0 else { return }
        for transport in transports { transport.broadcast(message) }
    }

    private func sendSnapshot(to peerName: String, via transport: any RemoteTransport) {
        for message in [RemoteMessage.hello(protocolVersion: RemoteProtocol.version, deviceName: RemoteHub.deviceName),
                        .sceneList(sceneSummaries),
                        .activeScene(id: model.activeSceneID, loading: model.isLoading),
                        mixerSnapshot] {
            transport.send(message, toPeer: peerName)
        }
    }

    /// This Mac's display name, shared by both transports so a remote
    /// recognises the same machine on MC and Bonjour.
    static let deviceName = Host.current().localizedName ?? "NordPiano Mac"

    // MARK: - Incoming

    private func handle(_ message: RemoteMessage, fromPeer peerName: String, via transport: any RemoteTransport) {
        switch message {
        case .hello:
            break
        case .ping(let id):
            transport.send(.pong(id: id), toPeer: peerName)
        case .pong:
            break
        case .recallScene(let id):
            let name = model.scenes.first(where: { $0.id == id })?.name ?? id.uuidString
            log.log("← recallScene \"\(name)\" (via \(transport.name), from \"\(peerName)\")")
            if let scene = model.scenes.first(where: { $0.id == id }) {
                model.applyScene(scene)
            }
        case .stepScene(let delta):
            model.stepScene(delta)
        case .setChannelGain(let id, let value):
            if let channel = model.channels.first(where: { $0.id == id }) {
                model.setGain(value, for: channel)
            }
        case .setChannelMuted(let id, let muted):
            if let channel = model.channels.first(where: { $0.id == id }),
               let url = channel.entry?.url,
               model.muted.contains(url) != muted {
                model.toggleMute(channel)
            }
        case .setMasterVolume(let value):
            model.masterVolume = Double(value)
        case .setChannelFX(let id, let fx):
            if let channel = model.channels.first(where: { $0.id == id }) {
                applyFXDTO(fx, to: channel)
            }
        case .stepChannelSound(let id, let delta):
            if let channel = model.channels.first(where: { $0.id == id }) {
                model.stepChannelSound(channel, delta: delta)
            }
        case .sceneList, .activeScene, .mixerSnapshot:
            break // server-only messages
        }
    }

    /// Merge a remote DTO into the channel's full LayerFX (preserving the
    /// fields the DTO doesn't cover) and push it through the normal path.
    private func applyFXDTO(_ dto: LayerFXDTO, to channel: PlayerModel.ChannelState) {
        guard let url = channel.entry?.url else { return }
        var fx = model.layerFX[url] ?? PianoPlayer.LayerFX()
        fx.eqLow = dto.eqLow; fx.eqMid = dto.eqMid; fx.eqHigh = dto.eqHigh
        fx.filterOn = dto.filterOn; fx.filterNorm = dto.filterNorm; fx.filterRes = dto.filterRes
        fx.compOn = dto.compOn; fx.compAmount = dto.compAmount
        fx.driveOn = dto.driveOn; fx.driveNorm = dto.driveNorm; fx.driveMix = dto.driveMix
        fx.delayOn = dto.delayOn; fx.delayTime = dto.delayTime
        fx.delayFeedback = dto.delayFeedback; fx.delayMix = dto.delayMix
        fx.reverbOn = dto.reverbOn; fx.reverbMix = dto.reverbMix; fx.reverbSize = dto.reverbSize
        fx.chorusOn = dto.chorusOn; fx.chorusRate = dto.chorusRate; fx.chorusDepth = dto.chorusDepth
        fx.pan = dto.pan; fx.attackNorm = dto.attackNorm; fx.releaseTimeNorm = dto.releaseTimeNorm
        model.setLayerFX(fx, for: channel)
    }
}

/// MC delegate callbacks arrive on a private queue; box the non-Sendable MC
/// objects so they can hop to the main actor, where all use happens.
struct UncheckedSendable<T>: @unchecked Sendable { let value: T }

/// Multipeer Connectivity transport: advertises the Mac, accepts remote
/// peers. Works with no network at all (AWDL), but tears sessions down under
/// starvation — TCP is preferred whenever an IP network exists.
@MainActor
final class RemoteMCServer: NSObject, RemoteTransport {
    let name = "mc"
    weak var delegate: RemoteTransportDelegate?

    private let serviceType = "nordpiano"
    private let peerID = MCPeerID(displayName: RemoteHub.deviceName)
    private let log = Diagnostics.shared
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?

    private(set) var connectedPeerCount = 0

    func start() {
        guard session == nil else { return }
        log.log("[mc] advertising started")
        let session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session
        advertiser = MCNearbyServiceAdvertiser(peer: peerID, discoveryInfo: nil, serviceType: serviceType)
        advertiser?.delegate = self
        advertiser?.startAdvertisingPeer()
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        session?.disconnect()
        session = nil
        connectedPeerCount = 0
    }

    func broadcast(_ message: RemoteMessage) {
        guard let session, !session.connectedPeers.isEmpty,
              let data = try? message.encoded() else { return }
        do {
            try session.send(data, toPeers: session.connectedPeers, with: .reliable)
        } catch {
            log.log("[mc] send FAILED: \(message.logName) — \(error.localizedDescription)")
        }
    }

    func send(_ message: RemoteMessage, toPeer peerName: String) {
        guard let session,
              let peer = session.connectedPeers.first(where: { $0.displayName == peerName }),
              let data = try? message.encoded() else { return }
        do {
            try session.send(data, toPeers: [peer], with: .reliable)
        } catch {
            log.log("[mc] send FAILED to \"\(peerName)\": \(message.logName) — \(error.localizedDescription)")
        }
    }
}

extension RemoteMCServer: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let session = UncheckedSendable(value: session)
        let peerID = UncheckedSendable(value: peerID)
        Task { @MainActor in
            connectedPeerCount = session.value.connectedPeers.count
            log.log("[mc] peer \"\(peerID.value.displayName)\" state → \(state.logName) (connected: \(connectedPeerCount))")
            if state == .connected { delegate?.transport(self, peerDidConnect: peerID.value.displayName) }
            delegate?.transportDidChangePeerCount(self)
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let message = try? RemoteMessage.decoded(from: data) else { return }
        let peerID = UncheckedSendable(value: peerID)
        Task { @MainActor in delegate?.transport(self, didReceive: message, fromPeer: peerID.value.displayName) }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
    nonisolated func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) {
        certificateHandler(true) // encryption .required; PIN pairing lands in milestone 4
    }
}

extension RemoteMCServer: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let handler = UncheckedSendable(value: invitationHandler)
        let peerID = UncheckedSendable(value: peerID)
        Task { @MainActor in
            log.log("[mc] invitation from \"\(peerID.value.displayName)\" — accepting")
            handler.value(true, session)
        }
    }
}
