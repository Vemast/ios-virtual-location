import Foundation
import Testing
@testable import PinLock

struct ProvisioningProfileInfoTests {
    /// A profile shaped like the real thing: the XML property list wrapped in CMS signature bytes.
    private func profileData(fields: [String: Any]) throws -> Data {
        let plist = try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
        return Data([0x30, 0x82, 0x2F, 0x1A, 0x06, 0x09]) + plist + Data([0xA0, 0x82, 0x0B, 0x00, 0xFF])
    }

    @Test func readsExpiryAndNamesFromSignedProfile() throws {
        let expiry = Date(timeIntervalSince1970: 1_800_000_000)
        let data = try profileData(fields: [
            "ExpirationDate": expiry,
            "Name": "iOS Team Provisioning Profile: org.pinlock.app",
            "TeamName": "Jane Appleseed",
        ])

        let info = try #require(ProvisioningProfileInfo.parse(data))
        #expect(info.expirationDate == expiry)
        #expect(info.name == "iOS Team Provisioning Profile: org.pinlock.app")
        #expect(info.teamName == "Jane Appleseed")
    }

    @Test func rejectsProfilesWithoutAnExpiry() throws {
        let data = try profileData(fields: ["Name": "No expiry"])
        #expect(ProvisioningProfileInfo.parse(data) == nil)
        #expect(ProvisioningProfileInfo.parse(Data("not a profile".utf8)) == nil)
        #expect(ProvisioningProfileInfo.parse(Data()) == nil)
    }

    @Test(arguments: [
        (72.0, false),
        (48.5, false),
        (47.5, true),
        (1.0, true),
        (-1.0, true),
    ])
    func warnsInTheLastTwoDays(hoursLeft: Double, expectedWarning: Bool) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let info = ProvisioningProfileInfo(
            expirationDate: now.addingTimeInterval(hoursLeft * 3600),
            name: nil,
            teamName: nil
        )
        #expect(info.expiresSoon(from: now) == expectedWarning)
    }
}
