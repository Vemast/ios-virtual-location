import CoreLocation
import Foundation

/// Something typed or pasted into the search bar that PinLock can turn into a location directly,
/// instead of sending it to Apple's place search.
enum LocationInput: Equatable, Sendable {
    /// Exact coordinates, with an optional place name taken from a map link.
    case coordinate(latitude: Double, longitude: Double, label: String?, source: Source)
    /// A map link that names a place but carries no coordinates; search for the name instead.
    case placeSearch(query: String, source: Source)
    /// A short share link (for example `maps.app.goo.gl/…`) that must be expanded before it can be read.
    case shortLink(URL, source: Source)
    /// A web link that isn't a Google Maps or Apple Maps link.
    case unsupportedLink

    enum Source: Equatable, Sendable {
        case typedCoordinates
        case googleMaps
        case appleMaps
        case geoURI

        var displayName: String {
            switch self {
            case .typedCoordinates: "Coordinates"
            case .googleMaps: "Google Maps link"
            case .appleMaps: "Apple Maps link"
            case .geoURI: "Location link"
            }
        }
    }

    var coordinate: CLLocationCoordinate2D? {
        if case let .coordinate(latitude, longitude, _, _) = self {
            CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        } else {
            nil
        }
    }
}
