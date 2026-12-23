import XCTest
@testable import CaptionCore

final class PacketTests: XCTestCase {
    private let audio = Packet.audio(uptimeNanos: 123_456_789_012_345, pcm: Data([1, 2, 3, 4]))

    func testRoundTripOfMergedPackets() throws {
        var decoder = PacketDecoder()
        let bytes = PacketCodec.encode(audio) + PacketCodec.encode(.status("记忆体 ok"))
        XCTAssertEqual(try decoder.append(bytes), [audio, .status("记忆体 ok")])
    }

    func testPacketsSplitIntoSingleBytes() throws {
        var decoder = PacketDecoder()
        var result: [Packet] = []
        for byte in PacketCodec.encode(audio) + PacketCodec.encode(audio) {
            result += try decoder.append(Data([byte]))
        }
        XCTAssertEqual(result, [audio, audio])
    }

    func testRejectsGarbage() {
        var decoder = PacketDecoder()
        XCTAssertThrowsError(try decoder.append(Data("GET / HTTP/1.1".utf8))) {
            XCTAssertEqual($0 as? PacketError, .badMagic)
        }
    }

    func testRejectsHugeLengthBeforeBuffering() {
        var decoder = PacketDecoder()
        let header = Data(PacketCodec.magic + [1, 0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertThrowsError(try decoder.append(header)) {
            XCTAssertEqual($0 as? PacketError, .tooLarge(Int(UInt32.max)))
        }
    }

    func testRejectsHalfSample() {
        var decoder = PacketDecoder()
        XCTAssertThrowsError(try decoder.append(PacketCodec.encode(.audio(uptimeNanos: 1, pcm: Data([1]))))) {
            XCTAssertEqual($0 as? PacketError, .malformedAudio)
        }
    }
}
