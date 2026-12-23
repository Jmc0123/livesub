import XCTest
@testable import CaptionCore

final class SigningInfoTests: XCTestCase {
    private func profile(_ body: String) -> Data {
        // Real profiles have binary signature data around the plist.
        Data([0x30, 0x82, 0xFF, 0x00]) + Data("<?xml version=\"1.0\"?><plist version=\"1.0\"><dict>\(body)</dict></plist>".utf8)
            + Data([0xFE, 0x00, 0x31])
    }

    func testReadsDatesFromProfile() throws {
        let info = try XCTUnwrap(SigningInfo(profile: profile("""
            <key>CreationDate</key><date>2026-12-24T10:00:00Z</date>
            <key>ExpirationDate</key><date>2026-12-31T10:00:00Z</date>
            """)))
        XCTAssertEqual(info.expires.timeIntervalSince(info.signed), 7 * 86_400)
    }

    func testRejectsDamagedProfiles() {
        XCTAssertNil(SigningInfo(profile: Data()))
        XCTAssertNil(SigningInfo(profile: Data("<?xml no end".utf8)))
        XCTAssertNil(SigningInfo(profile: Data("</plist><?xml".utf8)))
        XCTAssertNil(SigningInfo(profile: profile("<key>Name</key><string>x</string>")))
    }

    func testDaysLeft() {
        let start = Date(timeIntervalSince1970: 0)
        let info = SigningInfo(signed: start, expires: start + 7 * 86_400)
        XCTAssertEqual(info.daysLeft(at: start + 60), 7)
        XCTAssertEqual(info.daysLeft(at: start + 6.5 * 86_400), 1)
        XCTAssertEqual(info.daysLeft(at: start + 8 * 86_400), 0)
    }
}
