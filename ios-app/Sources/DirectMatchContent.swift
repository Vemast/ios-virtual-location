import CoreLocation
import Foundation

/// Text and icon for the search-bar row that represents recognized coordinates or a map link.
struct DirectMatchContent: Equatable {
    let icon: String
    let title: String
    let subtitle: String
    let isActionable: Bool

    init(_ match: LocationInput, isOnline: Bool) {
        switch match {
        case let .coordinate(latitude, longitude, label, source):
            let coordinates = CLLocationCoordinate2D(latitude: latitude, longitude: longitude).pinLockDisplayString
            icon = "mappin.and.ellipse"
            if let label, !label.isEmpty {
                title = label
                subtitle = "\(coordinates) · \(source.displayName)"
            } else {
                title = coordinates
                subtitle = source == .typedCoordinates ? "Drop a pin at these coordinates" : source.displayName
            }
            isActionable = true

        case let .placeSearch(query, source):
            icon = "magnifyingglass"
            title = "Search for “\(query)”"
            subtitle = isOnline ? "Place from \(source.displayName)" : "Searching needs an internet connection"
            isActionable = isOnline

        case let .shortLink(_, source):
            icon = "link"
            title = "Open \(source.displayName)"
            subtitle = isOnline ? "Finds the location this link points to" : "Opening links needs an internet connection"
            isActionable = isOnline

        case .unsupportedLink:
            icon = "link"
            title = "Link Not Supported"
            subtitle = "Paste a Google Maps or Apple Maps link, or coordinates."
            isActionable = false
        }
    }
}
