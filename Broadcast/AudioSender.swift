import CaptionCore
import Foundation
import Network

/// Sends packets to the app over 127.0.0.1 and reconnects if the app restarts.
/// A socket is used instead of an App Group because re-signing tools may rewrite or remove groups.
final class AudioSender {
    /// About three seconds of audio. Older sound is useless for live captions.
    private static let maxQueuedBytes = 96_000
    /// Without the app there is nobody to caption for, so capturing should not go on for long.
    private static let giveUpAfter = 60.0

    /// Called once on a private queue when the app could not be reached for `giveUpAfter` seconds.
    var onGiveUp: (() -> Void)?

    private let queue = DispatchQueue(label: "livesub.sender")
    private var connection: NWConnection?
    private var queuedBytes = 0
    private var running = false
    private var dropped = 0
    /// Nil while connected.
    private var disconnectedSince: TimeInterval?

    var droppedPackets: Int { queue.sync { dropped } }

    func start() {
        queue.async {
            self.running = true
            self.disconnectedSince = ProcessInfo.processInfo.systemUptime
            self.connect()
        }
    }

    func stop() {
        // Synchronous so the last status message is handed to the system before the process exits.
        queue.sync {
            running = false
            connection?.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
            connection = nil
        }
    }

    func send(_ packet: Packet) {
        queue.async {
            let data = PacketCodec.encode(packet)
            guard let connection = self.connection, self.queuedBytes + data.count <= Self.maxQueuedBytes else {
                self.dropped += 1
                return
            }
            self.queuedBytes += data.count
            connection.send(content: data, completion: .contentProcessed { [weak self] _ in
                guard let self, self.connection === connection else { return }
                self.queuedBytes -= data.count
            })
        }
    }

    private func connect() {
        guard running else { return }
        if let since = disconnectedSince, ProcessInfo.processInfo.systemUptime - since >= Self.giveUpAfter {
            running = false
            onGiveUp?()
            return
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let connection = NWConnection(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: LinkConfig.port)!,
            using: NWParameters(tls: nil, tcp: tcp))
        self.connection = connection
        queuedBytes = 0
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection, self.connection === connection else { return }
            switch state {
            case .ready:
                self.disconnectedSince = nil
            case .failed, .waiting:
                // .waiting means the app is not listening yet. A fresh attempt is faster than waiting.
                self.retry(connection)
            default:
                break
            }
        }
        // The app never sends anything, so a finished read means it closed the connection.
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self, weak connection] _, _, isComplete, error in
            guard let self, let connection, self.connection === connection, isComplete || error != nil else { return }
            self.retry(connection)
        }
        connection.start(queue: queue)
    }

    private func retry(_ old: NWConnection) {
        connection = nil
        if disconnectedSince == nil { disconnectedSince = ProcessInfo.processInfo.systemUptime }
        old.cancel()
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.connection == nil else { return }
            self.connect()
        }
    }
}
