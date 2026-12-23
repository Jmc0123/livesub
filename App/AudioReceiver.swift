import CaptionCore
import Foundation
import Network

/// Accepts audio from the broadcast extension. Bound to 127.0.0.1, so nothing outside the device can connect.
final class AudioReceiver: @unchecked Sendable {
    /// Called on the receiver's private queue.
    var onPacket: (@Sendable (Packet) -> Void)?
    var onEvent: (@Sendable (String) -> Void)?
    var onConnectedChange: (@Sendable (Bool) -> Void)?
    /// Another app is using the port, so it may be receiving the audio instead of this app.
    var onPortTakenChange: (@Sendable (Bool) -> Void)?

    // All mutable state below is only touched on this queue.
    private let queue = DispatchQueue(label: "livesub.receiver", qos: .userInitiated)
    private var listener: NWListener?
    private var connection: NWConnection?
    private var wanted = false
    private var bindFailures = 0
    /// Shared by all connections, so reconnecting does not reset it. In bytes: real audio needs about 40,000 a second.
    private var budget = TokenBucket(capacity: 512_000, refillPerSecond: 128_000)
    /// Added per packet, so that many tiny packets are limited too.
    private static let packetCost = 200

    func start() {
        queue.async {
            self.wanted = true
            if self.listener == nil { self.listen() }
        }
    }

    /// Closes the port. Other apps can reach it, so it is open only while captions may be needed.
    func stop() {
        queue.async {
            self.wanted = false
            self.listener?.cancel()
            self.listener = nil
            if let connection = self.connection { self.close(connection, reason: "port closed") }
            self.bindFailures = 0
            self.onPortTakenChange?(false)
            self.onEvent?("listener closed")
        }
    }

    private func listen() {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: LinkConfig.port)!)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            listener.newConnectionHandler = { [weak self] in self?.accept($0) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    self.bindFailures = 0
                    self.onPortTakenChange?(false)
                    self.onEvent?("listener ready")
                case let .failed(error):
                    self.onEvent?("listener failed: \(error)")
                    self.restart(after: error)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        } catch {
            onEvent?("listener could not start: \(error)")
            restart(after: error)
        }
    }

    private func restart(after error: any Error) {
        listener?.cancel()
        listener = nil
        if case .posix(.EADDRINUSE)? = error as? NWError {
            bindFailures += 1
            // The first failure can simply be this app's own old listener that is still closing.
            if bindFailures == 2 { onPortTakenChange?(true) }
        }
        queue.asyncAfter(deadline: .now() + 1) { if self.wanted, self.listener == nil { self.listen() } }
    }

    private func accept(_ new: NWConnection) {
        connection?.cancel()
        connection = new
        new.start(queue: queue)
        onEvent?("extension connected")
        onConnectedChange?(true)
        receive(on: new, decoder: PacketDecoder())
    }

    private func receive(on connection: NWConnection, decoder: PacketDecoder) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, self.connection === connection else { return }
            var decoder = decoder
            var wait = 0.0
            if let data {
                do {
                    let packets = try decoder.append(data)
                    for packet in packets { self.onPacket?(packet) }
                    wait = self.budget.spend(
                        Double(data.count + packets.count * Self.packetCost),
                        now: ProcessInfo.processInfo.systemUptime, maxWait: 2)
                } catch {
                    self.close(connection, reason: "bad data: \(error)")
                    return
                }
            }
            if isComplete || error != nil {
                self.close(connection, reason: error.map { "\($0)" } ?? "ended")
            } else if wait == 0 {
                self.receive(on: connection, decoder: decoder)
            } else {
                // Not reading makes TCP slow the sender down, so a flood cannot fill this app's memory.
                self.queue.asyncAfter(deadline: .now() + wait) { [decoder] in
                    guard self.connection === connection else { return }
                    self.receive(on: connection, decoder: decoder)
                }
            }
        }
    }

    private func close(_ connection: NWConnection, reason: String) {
        connection.cancel()
        self.connection = nil
        onEvent?("extension disconnected: \(reason)")
        onConnectedChange?(false)
    }
}
