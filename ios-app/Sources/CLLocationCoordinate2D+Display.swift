import CoreLocation
import Foundation

extension CLLocationCoordinate2D {
    /// Coordinates as `40.75800, -73.98550`, always with a `.` decimal separator so they read (and paste)
    /// the same in every region.
    var pinLockDisplayString: String {
        let style = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
            .precision(.fractionLength(5))
            .grouping(.never)
        return "\(latitude.formatted(style)), \(longitude.formatted(style))"
    }

    func isWithin(_ meters: CLLocationDistance, of other: CLLocationCoordinate2D) -> Bool {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude)) < meters
    }
}
