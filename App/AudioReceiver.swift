import CaptionCore
import Foundation
import Network

/// Accepts audio from the broadcast extension. Bound to 127.0.0.1, so nothing outside the device can connect.
final class AudioReceiver: @unchecked Sendable {
    /// Called on the receiver's private queue.
    var onPacket: (@Sendable (Packet) -> Void)?
    var onEvent: (@Sendable (String) -> Void)?
    var onConnectedChange: (@Sendable (Bool) -> Void)?

    // All mutable state below is only touched on this queue.
    private let queue = DispatchQueue(label: "livesub.receiver", qos: .userInitiated)
    private var listener: NWListener?
    private var connection: NWConnection?

    func start() {
        queue.async { if self.listener == nil { self.listen() } }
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
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.onEvent?("listener ready")
                case let .failed(error):
                    self?.onEvent?("listener failed: \(error)")
                    self?.restart()
                default:
                    break
                }
            }
            listener.start(queue: queue)
        } catch {
            onEvent?("listener could not start: \(error)")
            restart()
        }
    }

    private func restart() {
        listener?.cancel()
        listener = nil
        queue.asyncAfter(deadline: .now() + 1) { if self.listener == nil { self.listen() } }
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
            if let data {
                do {
                    for packet in try decoder.append(data) { self.onPacket?(packet) }
                } catch {
                    self.close(connection, reason: "bad data: \(error)")
                    return
                }
            }
            if isComplete || error != nil {
                self.close(connection, reason: error.map { "\($0)" } ?? "ended")
            } else {
                self.receive(on: connection, decoder: decoder)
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
