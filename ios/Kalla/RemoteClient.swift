import Foundation
@preconcurrency import MultipeerConnectivity
import Network
import NordRemoteKit

/// Client half of the remote link: discovers NordPiano Macs on both
/// transports — TCP (`_kalla-tcp._tcp` Bonjour, preferred: survives host
/// stalls, fully observable) and Multipeer Connectivity (fallback for the
/// no-network case) — connects over one of them and mirrors the Mac's scene
/// state. The Mac is the authority — this class only sends commands and
/// applies the snapshots/deltas it receives.
@MainActor
final class RemoteClient: NSObject, ObservableObject {
    /// A NordPiano Mac found on the local link, over either transport (or
    /// both — the same Mac advertises on MC and Bonjour; TCP wins).
    struct Peer: Identifiable, Hashable {
        let name: String
        var mcPeer: MCPeerID?
        var tcpEndpoint: NWEndpoint?
        var id: String { name }
        static func == (a: Peer, b: Peer) -> Bool { a.name == b.name }
        func hash(into hasher: inout Hasher) { hasher.combine(name) }
    }

    private enum Transport {
        case none, mc, tcp
        var logName: String {
            switch self { case .none: return "none"; case .mc: return "mc"; case .tcp: return "tcp" }
        }
    }

    @Published private(set) var peers: [Peer] = []
    /// Display name of the Mac we're connected to (nil = not connected).
    @Published private(set) var connectedPeerName: String?
    @Published private(set) var connectingTo: String?
    @Published private(set) var scenes: [SceneSummary] = []
    @Published private(set) var activeSceneID: UUID?
    @Published private(set) var isLoading = false
    @Published private(set) var channels: [ChannelMixState] = []
    @Published private(set) var masterVolume: Float = 1
    /// Non-nil when the Mac speaks an incompatible protocol version.
    @Published private(set) var versionMismatch = false

    /// Channels the user is currently dragging — remote echoes of these are
    /// ignored until touch-up, so our own drags don't fight the Mac.
    private var draggedChannels: Set<UUID> = []
    private var masterDragged = false
    private var lastSend: [UUID: ContinuousClock.Instant] = [:]
    private var lastMasterSend: ContinuousClock.Instant?

    private let log = Diagnostics.shared
    /// Suppresses bursts of unreliable-send failure spam (drags run at 30 Hz):
    /// log at most one every 2 s, with a count of what was skipped.
    private var lastUnreliableFailLog: ContinuousClock.Instant?
    private var suppressedUnreliableFails = 0

    private var activeTransport: Transport = .none

    // MC transport
    private let serviceType = "nordpiano"
    private let peerID = MCPeerID(displayName: UIDevice.current.name)
    private lazy var session = MCSession(peer: peerID, securityIdentity: nil, encryptionPreference: .required)
    private var browser: MCNearbyServiceBrowser?

    // TCP transport
    private var nwBrowser: NWBrowser?
    private var nwConnection: NWConnection?
    private var frameParser = FrameParser()
    private var lastTCPActivity = ContinuousClock.now
    private var pingTimer: DispatchSourceTimer?
    private var nextPingID: UInt32 = 0
    private var pendingPings: [UInt32: ContinuousClock.Instant] = [:]
    private var slowRTTLogged = false

    /// The Mac we were last connected to — auto-reconnect when it reappears
    /// (e.g. after the phone locks and iOS suspends the session).
    private var lastPeerName: String? {
        get { UserDefaults.standard.string(forKey: "lastConnectedPeer") }
        set { UserDefaults.standard.set(newValue, forKey: "lastConnectedPeer") }
    }

    override init() {
        super.init()
        session.delegate = self
        startPathMonitor()
    }

    /// Log network interface changes (Wi-Fi on/off, no connectivity) into the
    /// diagnostics log — the report then shows exactly what the radios were
    /// doing around a connection drop.
    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let interfaces = path.availableInterfaces.map { "\($0.type)" }.joined(separator: ",")
            Task { @MainActor in
                Diagnostics.shared.log("network path → \(path.status) via [\(interfaces)]")
            }
        }
        monitor.start(queue: .global(qos: .utility))
        pathMonitor = monitor
    }
    private var pathMonitor: NWPathMonitor?

    // MARK: - Discovery

    func startBrowsing() {
        if browser == nil {
            log.log("browsing started (mc + tcp)")
            browser = MCNearbyServiceBrowser(peer: peerID, serviceType: serviceType)
            browser?.delegate = self
            browser?.startBrowsingForPeers()
        }
        if nwBrowser == nil {
            let nwBrowser = NWBrowser(for: .bonjour(type: "_kalla-tcp._tcp", domain: nil), using: .tcp)
            nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
                Task { @MainActor in self?.tcpResultsChanged(results) }
            }
            nwBrowser.start(queue: .global(qos: .userInitiated))
            self.nwBrowser = nwBrowser
        }
    }

    func stopBrowsing() {
        browser?.stopBrowsingForPeers()
        browser = nil
        nwBrowser?.cancel()
        nwBrowser = nil
    }

    private func tcpResultsChanged(_ results: Set<NWBrowser.Result>) {
        var tcpNames: Set<String> = []
        for result in results {
            guard case .service(let name, _, _, _) = result.endpoint else { continue }
            tcpNames.insert(name)
            upsertPeer(name: name) { $0.tcpEndpoint = result.endpoint }
        }
        // Drop TCP endpoints the browser no longer reports (Mac stopped
        // advertising); the peer itself stays if MC still sees it.
        peers = peers.compactMap { peer in
            var peer = peer
            if peer.tcpEndpoint != nil && !tcpNames.contains(peer.name) { peer.tcpEndpoint = nil }
            return (peer.mcPeer == nil && peer.tcpEndpoint == nil) ? nil : peer
        }
        maybeAutoReconnect()
    }

    private func upsertPeer(name: String, update: (inout Peer) -> Void) {
        if let i = peers.firstIndex(where: { $0.name == name }) {
            update(&peers[i])
        } else {
            var peer = Peer(name: name)
            update(&peer)
            peers.append(peer)
        }
    }

    /// Known Mac reappeared (app relaunch, unlock): reconnect directly.
    private func maybeAutoReconnect() {
        guard connectedPeerName == nil, connectingTo == nil,
              let last = lastPeerName,
              let peer = peers.first(where: { $0.name == last }) else { return }
        connect(to: peer)
    }

    // MARK: - Connect / disconnect

    func connect(to peer: Peer) {
        connectingTo = peer.name
        if let endpoint = peer.tcpEndpoint {
            log.log("connecting to \"\(peer.name)\" via tcp")
            connectTCP(to: endpoint)
        } else if let mcPeer = peer.mcPeer {
            log.log("inviting \"\(peer.name)\" via mc (no tcp endpoint)")
            browser?.invitePeer(mcPeer, to: session, withContext: nil, timeout: 30)
        }
    }

    private func connectTCP(to endpoint: NWEndpoint) {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let connection = NWConnection(to: endpoint, using: NWParameters(tls: nil, tcp: tcp))
        nwConnection = connection
        frameParser = FrameParser()
        lastTCPActivity = .now
        connection.stateUpdateHandler = { [weak self] state in
            let connection = UncheckedSendable(value: connection)
            Task { @MainActor in
                guard let self, self.nwConnection === connection.value else { return }
                switch state {
                case .ready:
                    self.tcpReady()
                case .failed(let error):
                    self.log.log("[tcp] connection failed: \(error.localizedDescription)")
                    self.tcpDead()
                case .cancelled:
                    break
                default:
                    break
                }
            }
        }
        connection.start(queue: .global(qos: .userInitiated))
        receiveTCP()
    }

    private func tcpReady() {
        activeTransport = .tcp
        connectedPeerName = connectingTo ?? connectedPeerName
        if let name = connectedPeerName { lastPeerName = name }
        connectingTo = nil
        // One active transport: drop the MC session so state doesn't arrive twice.
        session.disconnect()
        stopBrowsing()
        log.log("[tcp] connected to \"\(connectedPeerName ?? "?")\"")
        send(.hello(protocolVersion: RemoteProtocol.version, deviceName: UIDevice.current.name))
        startPingTimer()
    }

    private func receiveTCP() {
        nwConnection?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                self.lastTCPActivity = .now
                if let data, !data.isEmpty {
                    do {
                        for message in try self.frameParser.append(data) {
                            self.handle(message)
                        }
                    } catch {
                        self.log.log("[tcp] framing error — dropping: \(error.localizedDescription)")
                        self.tcpDead()
                        return
                    }
                }
                if isComplete || error != nil {
                    if let error { self.log.log("[tcp] receive error: \(error.localizedDescription)") }
                    self.tcpDead()
                } else {
                    self.receiveTCP()
                }
            }
        }
    }

    /// TCP link died (error, silence timeout, framing error): tear down and
    /// start looking for the Mac again.
    private func tcpDead() {
        guard activeTransport == .tcp || nwConnection != nil else { return }
        log.log("[tcp] link dead — tearing down")
        pingTimer?.cancel()
        pingTimer = nil
        pendingPings = [:]
        nwConnection?.cancel()
        nwConnection = nil
        if activeTransport == .tcp {
            activeTransport = .none
            connectionLost()
        } else if connectingTo != nil {
            // TCP attempt failed before connecting — forget it, keep browsing;
            // the MC path or a later TCP retry can still pick the peer up.
            connectingTo = nil
        }
    }

    // MARK: - Heartbeat (TCP)

    private func startPingTimer() {
        pingTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in
            Task { @MainActor in self?.pingTick() }
        }
        timer.resume()
        pingTimer = timer
    }

    private func pingTick() {
        guard activeTransport == .tcp else { return }
        let silence = ContinuousClock.now - lastTCPActivity
        if silence > .seconds(15) {
            log.log("[tcp] silent >15s — declaring dead")
            tcpDead()
            return
        }
        nextPingID &+= 1
        pendingPings[nextPingID] = .now
        send(.ping(id: nextPingID))
    }

    // MARK: - Session lifecycle

    /// User-initiated: also forgets the peer so it doesn't auto-reconnect.
    func disconnect() {
        log.log("user disconnected")
        lastPeerName = nil
        nwConnection?.cancel()
        nwConnection = nil
        activeTransport = .none
        connectionLost()
    }

    /// The link dropped (locked screen, walked out of range): tear down state
    /// and start looking for the Mac again.
    private func connectionLost() {
        log.log("connection lost — tearing down (was connected to \(connectedPeerName ?? "none") via \(activeTransport.logName))")
        session.disconnect()
        pingTimer?.cancel()
        pingTimer = nil
        activeTransport = .none
        connectedPeerName = nil
        scenes = []
        activeSceneID = nil
        channels = []
        startBrowsing()
    }

    /// Called when the app returns to the foreground.
    func resume() {
        log.log("app became active (connected: \(connectedPeerName != nil))")
        if connectedPeerName == nil { startBrowsing() }
    }

    // MARK: - Commands (remote → Mac)

    func recallScene(_ id: UUID) {
        let name = scenes.first(where: { $0.id == id })?.name ?? id.uuidString
        log.log("→ recallScene \"\(name)\"")
        send(.recallScene(id: id))
    }

    func stepScene(_ delta: Int) {
        send(.stepScene(delta: delta))
    }

    /// Gain drag: optimistic local update + unreliable sends throttled to
    /// ~30 Hz; call with `final = true` on touch-up for the reliable value.
    func setChannelGain(_ id: UUID, value: Float, final: Bool = false) {
        if let i = channels.firstIndex(where: { $0.id == id }) {
            channels[i].gain = value
        }
        if final {
            draggedChannels.remove(id)
            send(.setChannelGain(id: id, value: value))
        } else {
            draggedChannels.insert(id)
            let now = ContinuousClock.now
            guard now - (lastSend[id] ?? now - .seconds(1)) > .milliseconds(33) else { return }
            lastSend[id] = now
            send(.setChannelGain(id: id, value: value), reliable: false)
        }
    }

    func setChannelMuted(_ id: UUID, muted: Bool) {
        if let i = channels.firstIndex(where: { $0.id == id }) {
            channels[i].muted = muted
        }
        send(.setChannelMuted(id: id, muted: muted))
    }

    /// FX knob drag: optimistic local update via `mutate`, throttled
    /// unreliable sends of the whole DTO, reliable send on touch-up.
    /// While a channel's FX is being dragged, snapshot echoes leave it alone
    /// (same guard as gain drags).
    func updateChannelFX(_ id: UUID, final: Bool = false, mutate: (inout LayerFXDTO) -> Void) {
        guard let i = channels.firstIndex(where: { $0.id == id }) else { return }
        mutate(&channels[i].fx)
        if final {
            draggedChannels.remove(id)
            send(.setChannelFX(id: id, fx: channels[i].fx))
        } else {
            draggedChannels.insert(id)
            let now = ContinuousClock.now
            guard now - (lastSend[id] ?? now - .seconds(1)) > .milliseconds(33) else { return }
            lastSend[id] = now
            send(.setChannelFX(id: id, fx: channels[i].fx), reliable: false)
        }
    }

    /// Step to the previous/next catalog sound in the channel's category.
    /// No optimistic local update: the Mac's mixer snapshot echo brings the
    /// new name/FX within a beat.
    func stepChannelSound(_ id: UUID, delta: Int) {
        send(.stepChannelSound(id: id, delta: delta))
    }

    func setMasterVolume(_ value: Float, final: Bool = false) {
        masterVolume = value
        if final {
            masterDragged = false
            send(.setMasterVolume(value: value))
        } else {
            masterDragged = true
            let now = ContinuousClock.now
            guard now - (lastMasterSend ?? now - .seconds(1)) > .milliseconds(33) else { return }
            lastMasterSend = now
            send(.setMasterVolume(value: value), reliable: false)
        }
    }

    // MARK: - Sending

    /// `reliable` only matters on MC (unreliable datagrams for drags); TCP is
    /// always ordered/reliable, so the flag is ignored there.
    private func send(_ message: RemoteMessage, reliable: Bool = true) {
        switch activeTransport {
        case .tcp:
            guard let connection = nwConnection, let data = try? MessageFraming.frame(message) else {
                if activeTransport == .tcp { log.log("send dropped (tcp framing failed): \(message.logName)") }
                return
            }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let error else { return }
                Task { @MainActor in
                    self?.log.log("[tcp] send FAILED: \(message.logName) — \(error.localizedDescription)")
                }
            })
        case .mc:
            guard !session.connectedPeers.isEmpty else {
                log.log("send dropped (no connected peers): \(message.logName)")
                return
            }
            guard let data = try? message.encoded() else { return }
            do {
                try session.send(data, toPeers: session.connectedPeers, with: reliable ? .reliable : .unreliable)
            } catch {
                if reliable {
                    log.log("[mc] send FAILED (reliable): \(message.logName) — \(error.localizedDescription)")
                } else {
                    suppressedUnreliableFails += 1
                    let now = ContinuousClock.now
                    if lastUnreliableFailLog.map({ now - $0 > .seconds(2) }) ?? true {
                        log.log("[mc] send FAILED (unreliable, +\(suppressedUnreliableFails - 1) suppressed): \(message.logName) — \(error.localizedDescription)")
                        lastUnreliableFailLog = now
                        suppressedUnreliableFails = 0
                    }
                }
            }
        case .none:
            log.log("send dropped (not connected): \(message.logName)")
        }
    }

    // MARK: - Incoming (Mac → remote)

    private func handle(_ message: RemoteMessage) {
        switch message {
        case .hello(let version, _):
            versionMismatch = version != RemoteProtocol.version
            if versionMismatch { log.log("protocol mismatch: Mac v\(version), app v\(RemoteProtocol.version)") }
        case .pong(let id):
            if let sent = pendingPings.removeValue(forKey: id) {
                let rtt = ContinuousClock.now - sent
                let ms = Double(rtt.components.seconds) * 1000 + Double(rtt.components.attoseconds) / 1e15
                // Log only slow round-trips (and the recovery) — a 5 s cadence
                // of healthy pongs would bury the interesting events.
                if ms > 250 && !slowRTTLogged {
                    log.log("[tcp] slow round-trip: \(Int(ms)) ms")
                    slowRTTLogged = true
                } else if ms <= 250 && slowRTTLogged {
                    log.log("[tcp] round-trip back to normal: \(Int(ms)) ms")
                    slowRTTLogged = false
                }
            }
        case .ping:
            break // server-only (the Mac pongs)
        case .sceneList(let list):
            scenes = list.sorted { $0.order < $1.order }
        case .activeScene(let id, let loading):
            activeSceneID = id
            isLoading = loading
            if let id { log.log("← activeScene \"\(scenes.first(where: { $0.id == id })?.name ?? "?")\" loading=\(loading)") }
        case .mixerSnapshot(let list, let master):
            // Keep in-progress drags: the echo comes back in ~50 ms anyway.
            channels = list.map { incoming in
                if draggedChannels.contains(incoming.id),
                   let local = channels.first(where: { $0.id == incoming.id }) {
                    return local
                }
                return incoming
            }
            if !masterDragged { masterVolume = master }
        case .recallScene, .stepScene, .setChannelGain, .setChannelMuted, .setMasterVolume, .setChannelFX, .stepChannelSound:
            break // client-only commands
        }
    }
}

/// MC delegate callbacks arrive on a private queue; box the non-Sendable MC
/// objects so they can hop to the main queue, where all use happens.
private struct UncheckedSendable<T>: @unchecked Sendable { let value: T }

extension RemoteClient: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let peerID = UncheckedSendable(value: peerID)
        Task { @MainActor in
            log.log("[mc] peer \"\(peerID.value.displayName)\" state → \(state.logName)")
            switch state {
            case .connected:
                // TCP wins: if a TCP link to this Mac is already up (or being
                // attempted), the MC session stays unused.
                guard activeTransport != .tcp, connectingTo == nil || connectingTo == peerID.value.displayName else { return }
                activeTransport = .mc
                connectedPeerName = peerID.value.displayName
                lastPeerName = peerID.value.displayName
                connectingTo = nil
                stopBrowsing()
                send(.hello(protocolVersion: RemoteProtocol.version, deviceName: UIDevice.current.name))
            case .notConnected:
                if activeTransport == .mc, connectedPeerName == peerID.value.displayName { connectionLost() }
                if connectingTo == peerID.value.displayName { connectingTo = nil }
            default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let message = try? RemoteMessage.decoded(from: data) else { return }
        Task { @MainActor in
            if activeTransport == .mc { handle(message) }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
    nonisolated func session(_ session: MCSession, didReceiveCertificate certificate: [Any]?, fromPeer peerID: MCPeerID, certificateHandler: @escaping (Bool) -> Void) {
        certificateHandler(true) // PIN pairing lands in milestone 4
    }
}

extension RemoteClient: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let peerID = UncheckedSendable(value: peerID)
        Task { @MainActor in
            log.log("[mc] found peer \"\(peerID.value.displayName)\"")
            upsertPeer(name: peerID.value.displayName) { $0.mcPeer = peerID.value }
            maybeAutoReconnect()
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let peerID = UncheckedSendable(value: peerID)
        Task { @MainActor in
            log.log("[mc] lost peer \"\(peerID.value.displayName)\"")
            if let i = peers.firstIndex(where: { $0.name == peerID.value.displayName }) {
                peers[i].mcPeer = nil
                if peers[i].tcpEndpoint == nil { peers.remove(at: i) }
            }
        }
    }
}
