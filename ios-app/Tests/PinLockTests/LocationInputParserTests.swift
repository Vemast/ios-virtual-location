import Foundation
import Testing
@testable import PinLock

struct LocationInputParserTests {
    @Test(arguments: [
        ("40.758, -73.9855", 40.758, -73.9855),
        ("40.758,-73.9855", 40.758, -73.9855),
        ("40.758 -73.9855", 40.758, -73.9855),
        ("(40.758, -73.9855)", 40.758, -73.9855),
        ("-33.8688; 151.2093", -33.8688, 151.2093),
        ("40, -73", 40.0, -73.0),
        ("40.758° N, 73.9855° W", 40.758, -73.9855),
        ("40.758N 73.9855W", 40.758, -73.9855),
        ("N 40.758 W 73.9855", 40.758, -73.9855),
        ("N40.758 W73.9855", 40.758, -73.9855),
        ("W 73.9855 N 40.758", 40.758, -73.9855),
        ("40°45'28.8\"N 73°59'07.8\"W", 40.758, -73.9855),
        ("40°45′28.8″N 73°59′7.8″W", 40.758, -73.9855),
        ("33°52'S 151°12'E", -33.866667, 151.2),
        ("90, 180", 90.0, 180.0),
        ("-90, -180", -90.0, -180.0),
    ])
    func parsesCoordinateFormats(text: String, latitude: Double, longitude: Double) throws {
        let parsed = try #require(LocationInputParser.parseCoordinates(text), "Should parse \(text)")
        #expect(abs(parsed.latitude - latitude) < 0.000_01)
        #expect(abs(parsed.longitude - longitude) < 0.000_01)
    }

    @Test(arguments: [
        "Times Square",
        "10 Downing Street",
        "12 45",
        "1600 Pennsylvania Ave",
        "Route 66",
        "91, 0",
        "40.7, 181",
        "N 40 N 73",
        "40°61'N 73°W",
    ])
    func leavesOrdinarySearchTextAlone(text: String) {
        #expect(LocationInputParser.parse(text) == nil, "\(text) should go to place search")
    }

    @Test func typedCoordinatesBecomeACoordinateInput() {
        #expect(
            LocationInputParser.parse("  40.758, -73.9855\n")
                == .coordinate(latitude: 40.758, longitude: -73.9855, label: nil, source: .typedCoordinates)
        )
    }

    @Test func googlePlaceLinkUsesExactPlaceCoordinatesNotMapCenter() {
        let link = "https://www.google.com/maps/place/Times+Square/@40.7579747,-73.9881175,17z/data=!3m1!4b1!4m6!3m5!1s0x89c25855c6480299:0x55194ec5a1ae072e!8m2!3d40.7579747!4d-73.9855426!16zL20vMDdxZGg"
        #expect(
            LocationInputParser.parse(link)
                == .coordinate(latitude: 40.7579747, longitude: -73.9855426, label: "Times Square", source: .googleMaps)
        )
    }

    @Test(arguments: [
        "https://www.google.com/maps/@40.7128,-74.0060,15z",
        "https://maps.google.com/?q=40.7128,-74.0060",
        "https://www.google.com/maps/search/?api=1&query=40.7128%2C-74.0060",
        "https://www.google.co.uk/maps?ll=40.7128,-74.0060",
    ])
    func googleLinksWithCoordinates(link: String) throws {
        let coordinate = try #require(LocationInputParser.parse(link)?.coordinate, "No coordinate in \(link)")
        #expect(abs(coordinate.latitude - 40.7128) < 0.000_01)
        #expect(abs(coordinate.longitude - -74.006) < 0.000_01)
    }

    @Test func googlePlaceLinkWithoutCoordinatesSearchesForThePlace() {
        #expect(
            LocationInputParser.parse("https://www.google.com/maps/place/Eiffel+Tower")
                == .placeSearch(query: "Eiffel Tower", source: .googleMaps)
        )
        #expect(
            LocationInputParser.parse("https://maps.google.com/?q=Golden+Gate+Bridge")
                == .placeSearch(query: "Golden Gate Bridge", source: .googleMaps)
        )
    }

    @Test func appleMapsLinksUseCoordinatesAndNames() {
        #expect(
            LocationInputParser.parse("https://maps.apple.com/?ll=37.7749,-122.4194&q=San%20Francisco")
                == .coordinate(latitude: 37.7749, longitude: -122.4194, label: "San Francisco", source: .appleMaps)
        )
        #expect(
            LocationInputParser.parse("https://maps.apple.com/place?coordinate=48.8584,2.2945&name=Eiffel%20Tower")
                == .coordinate(latitude: 48.8584, longitude: 2.2945, label: "Eiffel Tower", source: .appleMaps)
        )
        #expect(
            LocationInputParser.parse("https://maps.apple.com/?address=1%20Infinite%20Loop,%20Cupertino")
                == .placeSearch(query: "1 Infinite Loop, Cupertino", source: .appleMaps)
        )
    }

    @Test func geoLinks() {
        #expect(
            LocationInputParser.parse("geo:37.786971,-122.399677")
                == .coordinate(latitude: 37.786971, longitude: -122.399677, label: nil, source: .geoURI)
        )
        #expect(
            LocationInputParser.parse("geo:0,0?q=34.99,-106.61(Treasure)")
                == .coordinate(latitude: 34.99, longitude: -106.61, label: "Treasure", source: .geoURI)
        )
        #expect(
            LocationInputParser.parse("geo:0,0?q=1600+Amphitheatre+Parkway")
                == .placeSearch(query: "1600 Amphitheatre Parkway", source: .geoURI)
        )
    }

    @Test func shareSheetTextWithAShortLinkNeedsExpanding() throws {
        let googleShortLink = try #require(URL(string: "https://maps.app.goo.gl/abc123XYZ"))
        #expect(
            LocationInputParser.parse("Times Square\nManhattan, NY 10036\nhttps://maps.app.goo.gl/abc123XYZ")
                == .shortLink(googleShortLink, source: .googleMaps)
        )
        let appleShortLink = try #require(URL(string: "https://maps.apple/p/AbCdEf123"))
        #expect(LocationInputParser.parse("https://maps.apple/p/AbCdEf123") == .shortLink(appleShortLink, source: .appleMaps))
    }

    @Test func consentRedirectIsUnwrapped() {
        let link = "https://consent.google.com/ml?continue=https%3A%2F%2Fwww.google.com%2Fmaps%2Fplace%2FCafe%2F%401.5%2C2.5%2C10z&gl=FR"
        #expect(LocationInputParser.parse(link) == .coordinate(latitude: 1.5, longitude: 2.5, label: "Cafe", source: .googleMaps))
    }

    @Test(arguments: [
        "https://example.com/maps/place/x",
        "http://maps.app.goo.gl/abc123",
        "https://maps.app.goo.gl.example.com/abc",
    ])
    func otherLinksAreUnsupported(link: String) {
        #expect(LocationInputParser.parse(link) == .unsupportedLink)
    }

    @Test func onlyAllowlistedShortLinkHostsAreFollowed() async throws {
        let notAShortLink = try #require(URL(string: "https://example.com/redirect"))
        #expect(await LocationInputParser.resolveShortLink(notAShortLink) == nil)
    }
}
