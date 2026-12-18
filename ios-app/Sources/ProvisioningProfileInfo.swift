import Foundation

/// Details from the provisioning profile a sideloader embeds in the app (`embedded.mobileprovision`).
///
/// Apps signed with a free Apple ID stop opening when this profile expires (after 7 days), which also
/// returns the iPhone to real GPS. Builds without a profile (Simulator, TrollStore) return `nil`.
struct ProvisioningProfileInfo: Equatable, Sendable {
    let expirationDate: Date
    let name: String?
    let teamName: String?

    /// Within this window PinLock warns that signing is about to expire.
    static let warningWindow: TimeInterval = 48 * 60 * 60

    static func loadEmbedded(from bundle: Bundle = .main) -> ProvisioningProfileInfo? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        else { return nil }
        return parse(data)
    }

    /// Extracts the XML property list from the CMS-signed profile and reads its fields.
    /// The signature itself is not checked; iOS already enforces it when launching the app.
    static func parse(_ data: Data) -> ProvisioningProfileInfo? {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }

        let plistData = data.subdata(in: start.lowerBound..<end.upperBound)
        guard let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil),
              let fields = plist as? [String: Any],
              let expirationDate = fields["ExpirationDate"] as? Date
        else { return nil }

        return ProvisioningProfileInfo(
            expirationDate: expirationDate,
            name: fields["Name"] as? String,
            teamName: fields["TeamName"] as? String
        )
    }

    func timeRemaining(from now: Date = .now) -> TimeInterval {
        expirationDate.timeIntervalSince(now)
    }

    func expiresSoon(from now: Date = .now) -> Bool {
        timeRemaining(from: now) <= Self.warningWindow
    }
}
