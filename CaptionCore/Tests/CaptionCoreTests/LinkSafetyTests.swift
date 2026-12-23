import XCTest
@testable import CaptionCore

/// Hostile input on the loopback link. The random tests use fixed seeds, so a failure can be repeated.
final class LinkSafetyTests: XCTestCase {
    private struct SeededRandom: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { // SplitMix64
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let largestPacket = PacketCodec.headerSize + PacketCodec.maxAudioPayload

    /// Decodes in random pieces. Returns nil if the decoder refused the input.
    private func decodeInPieces(_ data: Data, using random: inout SeededRandom) -> [Packet]? {
        var decoder = PacketDecoder()
        var packets: [Packet] = []
        var rest = data[...]
        while !rest.isEmpty {
            let piece = rest.prefix(Int.random(in: 1...64, using: &random))
            rest = rest.dropFirst(piece.count)
            guard let new = try? decoder.append(Data(piece)) else { return nil }
            packets += new
            XCTAssertLessThan(decoder.bufferedBytes, largestPacket)
        }
        return packets
    }

    func testRandomBytesNeverCrash() {
        var random = SeededRandom(state: 1)
        for round in 0..<3000 {
            var bytes = (0..<Int.random(in: 0...200, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }
            // Most rounds start with a valid magic number and type, otherwise nothing deeper is reached.
            if round % 4 != 0 { bytes = PacketCodec.magic + [UInt8.random(in: 0...3, using: &random)] + bytes }
            _ = decodeInPieces(Data(bytes), using: &random)
        }
    }

    /// However the stream is cut, the result must be the same, also when some bytes are damaged.
    func testDamagedStreamsDecodeTheSameInOnePieceOrMany() {
        var random = SeededRandom(state: 2)
        var refused = 0
        for _ in 0..<2000 {
            var data = Data()
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                let count = Int.random(in: 0...60, using: &random)
                data += Bool.random(using: &random)
                    ? PacketCodec.encode(.audio(uptimeNanos: random.next(), pcm: Data(count: count * 2)))
                    : PacketCodec.encode(.status(String(repeating: "字", count: count)))
            }
            for _ in 0..<Int.random(in: 0...2, using: &random) {
                data[Int.random(in: 0..<data.count, using: &random)] = UInt8.random(in: 0...255, using: &random)
            }
            var whole = PacketDecoder()
            let expected = try? whole.append(data)
            if expected == nil { refused += 1 }
            XCTAssertEqual(decodeInPieces(data, using: &random), expected)
        }
        // Proves that the test reaches both outcomes.
        XCTAssertTrue((1..<2000).contains(refused))
    }

    func testBadHeadersAreRefusedBeforeThePayloadArrives() {
        func header(type: UInt8, length: Int) -> Data {
            var data = Data(PacketCodec.magic + [type])
            data.appendLittleEndian(UInt32(length))
            return data
        }
        let cases: [(UInt8, Int, PacketError)] = [
            (1, PacketCodec.maxAudioPayload + 1, .tooLarge(PacketCodec.maxAudioPayload + 1)),
            (2, PacketCodec.maxStatusPayload + 1, .tooLarge(PacketCodec.maxStatusPayload + 1)),
            (9, 10, .unknownType(9))
        ]
        for (type, length, expected) in cases {
            var decoder = PacketDecoder()
            XCTAssertThrowsError(try decoder.append(header(type: type, length: length))) {
                XCTAssertEqual($0 as? PacketError, expected)
            }
        }
    }

    func testLongStatusIsCutInsteadOfBreakingTheLink() throws {
        var decoder = PacketDecoder()
        let packets = try decoder.append(PacketCodec.encode(.status(String(repeating: "a", count: 5000))))
        XCTAssertEqual(packets, [.status(String(repeating: "a", count: PacketCodec.maxStatusPayload))])
    }

    func testLogTextCannotFakeASecondLine() {
        let attack = "ok\n12:00:00.000 listener ready\r\u{2028}\u{85}\u{1B}[31m\u{202E}abc"
        let line = LogText.singleLine(attack)
        XCTAssertEqual(line, "ok 12:00:00.000 listener ready    [31m abc")
        XCTAssertEqual(LogText.singleLine(String(repeating: "字", count: 900)).count, 400)
    }

    func testBucketLimitsTheRateAndRecovers() {
        var bucket = TokenBucket(capacity: 3, refillPerSecond: 1)
        XCTAssertEqual((0..<5).map { _ in bucket.take(now: 10) }, [true, true, true, false, false])
        XCTAssertTrue(bucket.take(now: 11))
        XCTAssertFalse(bucket.take(now: 11))
    }

    func testBucketDebtIsLimited() {
        var bucket = TokenBucket(capacity: 100, refillPerSecond: 100)
        XCTAssertEqual(bucket.spend(50, now: 0, maxWait: 2), 0)
        XCTAssertEqual(bucket.spend(100, now: 0, maxWait: 2), 0.5, accuracy: 0.001)
        XCTAssertEqual(bucket.spend(1_000_000, now: 0, maxWait: 2), 2, accuracy: 0.001)
        XCTAssertEqual(bucket.spend(0, now: 2.5, maxWait: 2), 0)
    }

    /// 47 packets a second is what 44.1 kHz audio in buffers of 1024 samples gives, rounded up from 43.
    func testRealAudioIsNeverSlowedDown() {
        var budget = TokenBucket(capacity: 512_000, refillPerSecond: 128_000)
        for i in 0..<5000 {
            XCTAssertEqual(budget.spend(32_000 / 47 + 217, now: Double(i) / 47, maxWait: 2), 0)
        }
    }
}
