import Foundation
import Network
import NordRemoteKit

/// TCP transport: an NWListener advertised as `_kalla-tcp._tcp` over Bonjour.
/// Preferred over MC whenever the devices share an IP network (hotspot,
/// router, USB tether): kernel buffering rides out main-thread stalls that
/// kill MC sessions, and the link is fully observable. Peer identity comes
/// from the client's `hello` (TCP has none of its own); a new connection from
/// an already-connected name replaces the stale one.
@MainActor
final class RemoteTCPServer: RemoteTransport {
    let name = "tcp"
    weak var delegate: RemoteTransportDelegate?

    private let log = Diagnostics.shared
    private var listener: NWListener?
    private var connections: [Connection] = []

    private(set) var connectedPeerCount = 0

    /// Client pings every 5 s; silence beyond this means the link is dead.
    private static let silenceTimeout = 15
    private var watchdog: DispatchSourceTimer?

    /// All state is touched on the main actor only; the NW callbacks just
    /// carry the reference across queues before hopping over.
    private final class Connection: @unchecked Sendable {
        let id = UUID()
        let nw: NWConnection
        var parser = FrameParser()
        /// Learned from the client's hello; nil until then.
        var peerName: String?
        var lastActivity = ContinuousClock.now
        init(_ nw: NWConnection) { self.nw = nw }
    }

    func start() {
        guard listener == nil else { return }
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        do {
            listener = try NWListener(using: NWParameters(tls: nil, tcp: tcp), on: .any)
        } catch {
            log.log("[tcp] listener failed to create: \(error.localizedDescription)")
            return
        }
        listener?.service = NWListener.Service(name: RemoteHub.deviceName, type: "_kalla-tcp._tcp")
        listener?.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .ready:
                    self?.log.log("[tcp] listening, Bonjour service _kalla-tcp._tcp advertised")
                case .failed(let error):
                    self?.log.log("[tcp] listener FAILED: \(error.localizedDescription)")
                default:
                    break
                }
            }
        }
        listener?.newConnectionHandler = { [weak self] nwConnection in
            Task { @MainActor in self?.accept(nwConnection) }
        }
        listener?.start(queue: .global(qos: .userInitiated))

        let watchdog = DispatchSource.makeTimerSource(queue: .main)
        watchdog.schedule(deadline: .now() + 5, repeating: 5)
        watchdog.setEventHandler { [weak self] in
            Task { @MainActor in self?.dropSilentConnections() }
        }
        watchdog.resume()
        self.watchdog = watchdog
    }

    func stop() {
        watchdog?.cancel()
        watchdog = nil
        listener?.cancel()
        listener = nil
        for connection in connections { connection.nw.cancel() }
        connections = []
        connectedPeerCount = 0
    }

    // MARK: - Connections

    private func accept(_ nwConnection: NWConnection) {
        let connection = Connection(nwConnection)
        connections.append(connection)
        log.log("[tcp] connection from \(describe(endpoint: nwConnection.endpoint))")
        nwConnection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection else { return }
                switch state {
                case .failed(let error):
                    self.log.log("[tcp] connection failed (\(connection.peerName ?? "pre-hello")): \(error.localizedDescription)")
                    self.drop(connection)
                case .cancelled:
                    self.drop(connection)
                default:
                    break
                }
            }
        }
        nwConnection.start(queue: .global(qos: .userInitiated))
        receive(on: connection)
    }

    private func receive(on connection: Connection) {
        connection.nw.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self, weak connection] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, let connection else { return }
                connection.lastActivity = .now
                if let data, !data.isEmpty {
                    do {
                        for message in try connection.parser.append(data) {
                            self.handle(message, on: connection)
                        }
                    } catch {
                        self.log.log("[tcp] framing error from \(connection.peerName ?? "?") — dropping: \(error.localizedDescription)")
                        connection.nw.cancel()
                        return
                    }
                }
                if isComplete || error != nil {
                    connection.nw.cancel()
                } else {
                    self.receive(on: connection)
                }
            }
        }
    }

    private func handle(_ message: RemoteMessage, on connection: Connection) {
        switch message {
        case .hello(_, let deviceName):
            // New connection wins: a reconnecting remote may arrive while its
            // half-open predecessor hasn't timed out yet.
            for stale in connections where stale !== connection && stale.peerName == deviceName {
                log.log("[tcp] \"\(deviceName)\" reconnected — dropping stale connection")
                stale.nw.cancel()
            }
            connection.peerName = deviceName
            connectedPeerCount = connections.count { $0.peerName != nil }
            log.log("[tcp] peer \"\(deviceName)\" hello (connected: \(connectedPeerCount))")
            delegate?.transport(self, peerDidConnect: deviceName)
            delegate?.transportDidChangePeerCount(self)
        case .ping(let id):
            send(.pong(id: id), on: connection)
        default:
            delegate?.transport(self, didReceive: message, fromPeer: connection.peerName ?? "?")
        }
    }

    private func drop(_ connection: Connection) {
        guard let index = connections.firstIndex(where: { $0 === connection }) else { return }
        connections.remove(at: index)
        if let name = connection.peerName {
            log.log("[tcp] peer \"\(name)\" disconnected")
        }
        connectedPeerCount = connections.count { $0.peerName != nil }
        delegate?.transportDidChangePeerCount(self)
    }

    /// Dead remotes stop pinging; if a connection goes silent past the
    /// timeout (half-open after a hotspot drop, etc.), tear it down so the
    /// reconnect isn't blocked by a zombie.
    private func dropSilentConnections() {
        let now = ContinuousClock.now
        for connection in connections where now - connection.lastActivity > .seconds(Self.silenceTimeout) {
            log.log("[tcp] connection silent >\(Self.silenceTimeout)s (\(connection.peerName ?? "pre-hello")) — dropping")
            connection.nw.cancel()
        }
    }

    // MARK: - Sending

    func broadcast(_ message: RemoteMessage) {
        guard let data = try? MessageFraming.frame(message) else { return }
        for connection in connections where connection.peerName != nil {
            send(data, message: message, on: connection)
        }
    }

    func send(_ message: RemoteMessage, toPeer peerName: String) {
        guard let data = try? MessageFraming.frame(message),
              let connection = connections.first(where: { $0.peerName == peerName }) else { return }
        send(data, message: message, on: connection)
    }

    private func send(_ message: RemoteMessage, on connection: Connection) {
        guard let data = try? MessageFraming.frame(message) else { return }
        send(data, message: message, on: connection)
    }

    private func send(_ data: Data, message: RemoteMessage, on connection: Connection) {
        connection.nw.send(content: data, completion: .contentProcessed { [weak self, weak connection] error in
            guard let error else { return }
            Task { @MainActor in
                self?.log.log("[tcp] send FAILED (\(connection?.peerName ?? "?")): \(message.logName) — \(error.localizedDescription)")
            }
        })
    }

    private func describe(endpoint: NWEndpoint) -> String {
        switch endpoint {
        case .hostPort(let host, let port):
            return "\(host.debugDescription):\(port)"
        default:
            return "\(endpoint)"
        }
    }
}
