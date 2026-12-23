import Foundation

/// Settings shared by the broadcast extension (sender) and the app (receiver).
public enum LinkConfig {
    public static let port: UInt16 = 47821
    public static let sampleRate: Double = 16_000
}

/// One message on the loopback link.
public enum Packet: Equatable, Sendable {
    /// Mono 16 kHz signed 16-bit little-endian PCM.
    /// `uptimeNanos` is the system uptime at capture. Both processes share that clock,
    /// so the app can measure real end-to-end latency.
    case audio(uptimeNanos: UInt64, pcm: Data)
    /// Diagnostic text from the extension, shown in the app's debug log.
    case status(String)
}

/// Wire format: magic "LSB1" | type (1 byte) | payload length (UInt32 LE) | payload
public enum PacketCodec {
    static let magic: [UInt8] = [0x4C, 0x53, 0x42, 0x31]
    static let headerSize = 9
    // Other apps on the phone can reach a loopback port, so never trust the length field.
    /// Capture time plus two seconds of audio. Real packets hold a small fraction of a second.
    static let maxAudioPayload = 8 + 64_000
    static let maxStatusPayload = 1024

    /// Nil for an unknown type.
    static func maxPayload(type: UInt8) -> Int? {
        switch type {
        case 1: maxAudioPayload
        case 2: maxStatusPayload
        default: nil
        }
    }

    public static func encode(_ packet: Packet) -> Data {
        var payload = Data()
        let type: UInt8
        switch packet {
        case let .audio(uptimeNanos, pcm):
            type = 1
            payload.reserveCapacity(8 + pcm.count)
            payload.appendLittleEndian(uptimeNanos)
            payload.append(pcm)
        case let .status(text):
            type = 2
            payload.append(contentsOf: text.utf8.prefix(maxStatusPayload))
        }
        var out = Data(capacity: headerSize + payload.count)
        out.append(contentsOf: magic)
        out.append(type)
        out.appendLittleEndian(UInt32(payload.count))
        out.append(payload)
        return out
    }
}

public enum PacketError: Error, Equatable {
    case badMagic
    case tooLarge(Int)
    case unknownType(UInt8)
    case malformedAudio
}

/// Rebuilds packets from a TCP byte stream, where reads can split or merge packets.
public struct PacketDecoder {
    private var buffer: [UInt8] = []
    var bufferedBytes: Int { buffer.count }

    public init() {}

    public mutating func append(_ data: Data) throws -> [Packet] {
        buffer.append(contentsOf: data)
        var packets: [Packet] = []
        var offset = 0

        while buffer.count - offset >= PacketCodec.headerSize {
            guard Array(buffer[offset..<offset + 4]) == PacketCodec.magic else {
                throw PacketError.badMagic
            }
            let type = buffer[offset + 4]
            let length = Int(UInt32(truncatingIfNeeded: littleEndian(at: offset + 5, bytes: 4)))
            // Both checks need only the header, so a bad packet is refused before its payload is stored.
            guard let limit = PacketCodec.maxPayload(type: type) else { throw PacketError.unknownType(type) }
            guard length <= limit else { throw PacketError.tooLarge(length) }

            let start = offset + PacketCodec.headerSize
            guard buffer.count - start >= length else { break }

            switch type {
            case 1:
                guard length >= 8, (length - 8) % 2 == 0 else { throw PacketError.malformedAudio }
                packets.append(.audio(
                    uptimeNanos: littleEndian(at: start, bytes: 8),
                    pcm: Data(buffer[(start + 8)..<(start + length)])
                ))
            case 2:
                packets.append(.status(String(decoding: buffer[start..<(start + length)], as: UTF8.self)))
            default:
                throw PacketError.unknownType(type)
            }
            offset = start + length
        }

        if offset > 0 { buffer.removeFirst(offset) }
        return packets
    }

    private func littleEndian(at index: Int, bytes: Int) -> UInt64 {
        (0..<bytes).reduce(0) { $0 | UInt64(buffer[index + $1]) << (8 * UInt64($1)) }
    }
}

extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
