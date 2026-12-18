import Foundation

/// Recognizes coordinates and Google Maps / Apple Maps / `geo:` links typed or pasted into the search bar.
///
/// Supported coordinate formats include `40.758, -73.9855`, `40.758 -73.9855`, `40.758° N, 73.9855° W`,
/// `N 40.758 W 73.9855`, and degrees-minutes-seconds such as `40°45'28.8"N 73°59'07.8"W`.
enum LocationInputParser {
    /// Returns `nil` for ordinary search text, so it can go to Apple's place search unchanged.
    static func parse(_ rawText: String) -> LocationInput? {
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 4096 else { return nil }

        if let (latitude, longitude) = parseCoordinates(text) {
            return .coordinate(latitude: latitude, longitude: longitude, label: nil, source: .typedCoordinates)
        }
        if let link = firstLink(in: text) {
            return parseLink(link)
        }
        return nil
    }

    // MARK: - Coordinates

    static func parseCoordinates(_ rawText: String) -> (latitude: Double, longitude: Double)? {
        let text = normalizeSymbols(rawText.trimmingCharacters(in: .whitespacesAndNewlines))
        guard text.count <= 80,
              let regex = coordinatePairRegex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }

        func group(_ name: String) -> String? {
            let range = match.range(withName: name)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }

        let separator = group("sep") ?? " "
        let hasMarks = ["deg1", "deg2", "m1", "m2", "h1a", "h1b", "h2a", "h2b"].contains { group($0) != nil }
        let bothDecimal = (group("d1")?.contains(".") ?? false) && (group("d2")?.contains(".") ?? false)
        // Plain integers separated by a space ("12 45") are more likely an address than coordinates.
        guard hasMarks || bothDecimal || separator == "," || separator == ";" else { return nil }

        guard let first = component(group("d1"), group("m1"), group("s1")),
              let second = component(group("d2"), group("m2"), group("s2"))
        else { return nil }

        let firstHemisphere = (group("h1a") ?? group("h1b"))?.uppercased()
        var secondHemisphere = (group("h2a") ?? group("h2b"))?.uppercased()
        if group("h1a") != nil, let stray = group("h1b") {
            // In "N 40.758 W 73.9855" the regex attaches "W" to the first number; it belongs to the second.
            guard secondHemisphere == nil else { return nil }
            secondHemisphere = stray.uppercased()
        }
        let isLongitude: (String?) -> Bool = { $0 == "E" || $0 == "W" }
        let isLatitude: (String?) -> Bool = { $0 == "N" || $0 == "S" }

        var latitude = first, longitude = second
        var latitudeHemisphere = firstHemisphere, longitudeHemisphere = secondHemisphere
        if isLongitude(firstHemisphere) || isLatitude(secondHemisphere) {
            // Written longitude-first, e.g. "W 73.9855 N 40.758".
            guard !isLatitude(firstHemisphere), !isLongitude(secondHemisphere) else { return nil }
            swap(&latitude, &longitude)
            swap(&latitudeHemisphere, &longitudeHemisphere)
        }
        guard !isLongitude(latitudeHemisphere), !isLatitude(longitudeHemisphere) else { return nil }

        if latitudeHemisphere == "S" { latitude = -abs(latitude) }
        if longitudeHemisphere == "W" { longitude = -abs(longitude) }

        guard (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        return (latitude, longitude)
    }

    /// One coordinate from degrees plus optional minutes and seconds.
    private static func component(_ degreesText: String?, _ minutesText: String?, _ secondsText: String?) -> Double? {
        guard let degreesText, let degrees = Double(degreesText) else { return nil }
        guard let minutesText else { return degrees }
        guard !degreesText.contains("."),
              let minutes = Double(minutesText), minutes < 60
        else { return nil }
        let seconds = secondsText.flatMap(Double.init) ?? 0
        guard seconds < 60 else { return nil }
        let magnitude = abs(degrees) + minutes / 60 + seconds / 3600
        return degreesText.hasPrefix("-") ? -magnitude : magnitude
    }

    private static func normalizeSymbols(_ text: String) -> String {
        var normalized = text
        for (variant, standard) in [
            ("′", "'"), ("’", "'"), ("‘", "'"), ("ʹ", "'"),
            ("″", "\""), ("”", "\""), ("“", "\""), ("ʺ", "\""), ("''", "\""),
            ("º", "°"), ("˚", "°"),
        ] {
            normalized = normalized.replacing(variant, with: standard)
        }
        return normalized
    }

    private static let coordinatePairRegex: NSRegularExpression? = {
        func coordinate(_ index: Int) -> String {
            #"(?:(?<h\#(index)a>[NSEW])\s*)?"#
                + #"(?<d\#(index)>[+-]?\d{1,3}(?:\.\d+)?)\s*(?<deg\#(index)>°)?\s*"#
                + #"(?:(?<m\#(index)>\d{1,2}(?:\.\d+)?)\s*'\s*(?:(?<s\#(index)>\d{1,2}(?:\.\d+)?)\s*"\s*)?)?"#
                + #"(?<h\#(index)b>[NSEW])?"#
        }
        let pattern = #"^[(\[]?\s*"# + coordinate(1) + #"\s*(?<sep>[,;]|\s)\s*"# + coordinate(2) + #"\s*[)\]]?$"#
        return try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }()

    // MARK: - Links

    static func parseLink(_ url: URL) -> LocationInput {
        if url.scheme?.lowercased() == "geo" {
            return parseGeoURI(url.absoluteString) ?? .unsupportedLink
        }
        guard let host = url.host?.lowercased(), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return .unsupportedLink
        }

        if host == "consent.google.com",
           let continueURL = queryValue("continue", in: url).flatMap(URL.init(string:))
        {
            return parseLink(continueURL)
        }
        if let source = shortLinkSource(for: url) {
            return .shortLink(url, source: source)
        }
        if isGoogleMapsHost(host, path: url.path) {
            return parseGoogleMapsLink(url) ?? .unsupportedLink
        }
        if host == "maps.apple.com" || host == "maps.apple" {
            return parseAppleMapsLink(url) ?? .unsupportedLink
        }
        return .unsupportedLink
    }

    /// Short share links that only redirect to a full map link. PinLock only follows these hosts.
    static func shortLinkSource(for url: URL) -> LocationInput.Source? {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return nil }
        if host == "maps.app.goo.gl" || (host == "goo.gl" && url.path.hasPrefix("/maps")) {
            return .googleMaps
        }
        if (host == "maps.apple" || host == "maps.apple.com") && url.path.hasPrefix("/p/") {
            return .appleMaps
        }
        return nil
    }

    private static func isGoogleMapsHost(_ host: String, path: String) -> Bool {
        let labels = host.split(separator: ".")
        guard let googleIndex = labels.firstIndex(of: "google"), googleIndex + 1 < labels.count else { return false }
        return labels.first == "maps" || path.hasPrefix("/maps")
    }

    private static func parseGoogleMapsLink(_ url: URL) -> LocationInput? {
        let placeName = pathValue(after: "place", in: url)
        let absolute = url.absoluteString

        // `!3d…!4d…` is the exact position of the selected place; `@lat,lng` is only the map's center.
        if let (latitude, longitude) = firstCoordinatePair(#"!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)"#, in: absolute) {
            return .coordinate(latitude: latitude, longitude: longitude, label: placeName, source: .googleMaps)
        }
        for key in ["q", "query", "ll", "center", "destination", "daddr", "sll"] {
            if let value = queryValue(key, in: url),
               let (latitude, longitude) = parseCoordinates(value.replacing("loc:", with: ""))
            {
                return .coordinate(latitude: latitude, longitude: longitude, label: placeName, source: .googleMaps)
            }
        }
        if let (latitude, longitude) = firstCoordinatePair(#"@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)"#, in: url.path) {
            return .coordinate(latitude: latitude, longitude: longitude, label: placeName, source: .googleMaps)
        }
        if let searchText = pathValue(after: "search", in: url) {
            if let (latitude, longitude) = parseCoordinates(searchText) {
                return .coordinate(latitude: latitude, longitude: longitude, label: nil, source: .googleMaps)
            }
            return .placeSearch(query: searchText, source: .googleMaps)
        }
        if let placeName {
            return .placeSearch(query: placeName, source: .googleMaps)
        }
        for key in ["q", "query", "destination", "daddr"] {
            if let text = queryValue(key, in: url), !text.isEmpty {
                return .placeSearch(query: text, source: .googleMaps)
            }
        }
        return nil
    }

    private static func parseAppleMapsLink(_ url: URL) -> LocationInput? {
        let name = queryValue("name", in: url)
        let query = queryValue("q", in: url)
        let address = queryValue("address", in: url)

        for key in ["coordinate", "ll", "sll", "center", "daddr", "q"] {
            if let value = queryValue(key, in: url), let (latitude, longitude) = parseCoordinates(value) {
                let label = name ?? (key == "q" ? nil : query) ?? address
                return .coordinate(latitude: latitude, longitude: longitude, label: label, source: .appleMaps)
            }
        }
        if let text = address ?? name ?? query ?? queryValue("daddr", in: url), !text.isEmpty {
            return .placeSearch(query: text, source: .appleMaps)
        }
        return nil
    }

    /// `geo:40.758,-73.9855`, `geo:0,0?q=40.758,-73.9855(Label)`, or `geo:0,0?q=Times+Square`.
    private static func parseGeoURI(_ text: String) -> LocationInput? {
        let body = text.dropFirst("geo:".count)
        let parts = body.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let pointText = parts.first?.split(separator: ";").first.map(String.init) ?? ""
        let numbers = pointText.split(separator: ",").prefix(2).map(String.init)
        let query = parts.count > 1 ? queryValue("q", inQuery: String(parts[1])) : nil

        if let query {
            var coordinateText = query
            var label: String?
            if let open = query.firstIndex(of: "("), query.hasSuffix(")") {
                coordinateText = String(query[..<open])
                label = String(query[query.index(after: open)..<query.index(before: query.endIndex)])
            }
            if let (latitude, longitude) = parseCoordinates(coordinateText) {
                return .coordinate(latitude: latitude, longitude: longitude, label: label, source: .geoURI)
            }
        }
        if numbers.count == 2, let (latitude, longitude) = parseCoordinates(numbers.joined(separator: ",")),
           !(latitude == 0 && longitude == 0 && query != nil)
        {
            return .coordinate(latitude: latitude, longitude: longitude, label: nil, source: .geoURI)
        }
        if let query, !query.isEmpty {
            return .placeSearch(query: query, source: .geoURI)
        }
        return nil
    }

    // MARK: - Short links

    /// Expands a Google Maps or Apple Maps short link by following its redirects.
    /// Uses an ephemeral session with no cookies or cache, and only the hosts in `shortLinkSource(for:)`.
    static func resolveShortLink(_ url: URL) async -> URL? {
        guard shortLinkSource(for: url) != nil else { return nil }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        for method in ["HEAD", "GET"] {
            var request = URLRequest(url: url)
            request.httpMethod = method
            // Only the final URL is needed; stop before downloading the page body.
            guard let (bytes, response) = try? await session.bytes(for: request) else { continue }
            bytes.task.cancel()
            if let finalURL = response.url, finalURL != url {
                return finalURL
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func firstLink(in text: String) -> URL? {
        let lowered = text.lowercased()
        let starts = ["https://", "http://", "geo:"].compactMap { lowered.range(of: $0)?.lowerBound }
        guard let start = starts.min() else { return nil }
        let candidate = text[start...].prefix { !$0.isWhitespace }
        return URL(string: String(candidate))
    }

    private static func queryValue(_ name: String, in url: URL) -> String? {
        guard let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery else { return nil }
        return queryValue(name, inQuery: query)
    }

    /// Reads a query parameter, treating `+` as a space the way map links encode it.
    private static func queryValue(_ name: String, inQuery query: String) -> String? {
        for pair in query.split(separator: "&") {
            let pieces = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2, pieces[0].lowercased() == name.lowercased() else { continue }
            let value = String(pieces[1]).replacing("+", with: " ").removingPercentEncoding ?? String(pieces[1])
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return nil
    }

    /// The path component after `/maps/<marker>/`, e.g. the place name in `/maps/place/Times+Square/@…`.
    private static func pathValue(after marker: String, in url: URL) -> String? {
        let components = url.pathComponents
        guard let index = components.firstIndex(of: marker), index + 1 < components.count else { return nil }
        let value = components[index + 1].replacing("+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.hasPrefix("@"), !value.hasPrefix("data=") else { return nil }
        return value
    }

    private static func firstCoordinatePair(_ pattern: String, in text: String) -> (Double, Double)? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3,
              let latitudeRange = Range(match.range(at: 1), in: text),
              let longitudeRange = Range(match.range(at: 2), in: text),
              let latitude = Double(text[latitudeRange]),
              let longitude = Double(text[longitudeRange]),
              (-90...90).contains(latitude), (-180...180).contains(longitude)
        else { return nil }
        return (latitude, longitude)
    }
}
