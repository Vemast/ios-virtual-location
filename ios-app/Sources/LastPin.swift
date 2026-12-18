import CoreLocation
import Foundation

/// The most recent location PinLock locked, kept across launches so it can be re-selected after a
/// reboot, re-sign, or Reset.
struct LastPin: Codable, Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var name: String?
    var lockedAt: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var displayName: String {
        if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            name
        } else {
            coordinate.pinLockDisplayString
        }
    }
}
