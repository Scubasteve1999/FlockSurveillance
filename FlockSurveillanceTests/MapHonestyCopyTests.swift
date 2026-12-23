import XCTest
@testable import FlockSurveillance

/// Locks MAP first-paint honesty, the non-affiliation filter label, and share provenance.
final class MapHonestyCopyTests: XCTestCase {
    func testChipLineNamesAffiliationProvenanceAndIncomplete() {
        XCTAssertEqual(
            MapHonestyCopy.chipLine,
            "Not affiliated with Flock Safety · OSM / DeFlock community · Incomplete map."
        )
        XCTAssertTrue(MapHonestyCopy.chipLine.contains(MapHonestyCopy.affiliation))
        XCTAssertTrue(MapHonestyCopy.chipLine.contains(MapHonestyCopy.provenance))
        XCTAssertTrue(MapHonestyCopy.chipLine.contains(MapHonestyCopy.incomplete))
        XCTAssertFalse(MapHonestyCopy.chipLine.contains("%"))
        XCTAssertFalse(MapHonestyCopy.chipLine.lowercased().contains("detected"))
        XCTAssertFalse(MapHonestyCopy.chipLine.lowercased().contains("plate read"))
        XCTAssertFalse(MapHonestyCopy.accessibilityLabel.contains("%"))
    }

    func testOSMAttributionMatchesODbLCreditAndLinksToCopyright() {
        XCTAssertEqual(MapHonestyCopy.osmAttribution, "© OpenStreetMap contributors")
        XCTAssertEqual(MapHonestyCopy.osmCopyrightURL.absoluteString, "https://www.openstreetmap.org/copyright")
    }

    func testOSMAttributionAppearsOnPillSettingsAndEveryShareCard() throws {
        let pill = try readProductSource("FlockSurveillance/Theme/AppTheme.swift")
        XCTAssertTrue(pill.contains("Link(MapHonestyCopy.osmAttribution, destination: MapHonestyCopy.osmCopyrightURL)"))
        XCTAssertTrue(pill.contains("Text(MapHonestyCopy.chipLine)"), "DeFlock credit stays on the pill")

        let settings = try readProductSource("FlockSurveillance/Features/Settings/SettingsView.swift")
        XCTAssertTrue(settings.contains("Link(MapHonestyCopy.osmAttribution, destination: MapHonestyCopy.osmCopyrightURL)"))

        let shareCards = try readProductSource("FlockSurveillance/Theme/ShareCardRenderer.swift")
        let cardCount = shareCards.components(separatedBy: "ShareCard: View {").count - 1
        let creditCount = shareCards.components(separatedBy: "Text(MapHonestyCopy.osmAttribution)").count - 1
        XCTAssertGreaterThan(cardCount, 0)
        XCTAssertEqual(creditCount, cardCount, "Every share card needs the OSM footer credit")
        XCTAssertFalse(shareCards.contains("\"© OpenStreetMap contributors\""), "Use the shared constant")
    }

    func testFlockFilterTitleIsNotVendorAffiliation() {
        XCTAssertEqual(CameraFilter.flockOnly.title, "Flock-branded pins")
        XCTAssertEqual(CameraFilter.all.title, "All mapped pins")
        XCTAssertNotEqual(CameraFilter.flockOnly.title, "Flock only")
        XCTAssertFalse(CameraFilter.flockOnly.title.lowercased().contains("flock only"))
        XCTAssertEqual(CameraFilter(rawValue: "Flock only"), .flockOnly)
    }

    func testMapChromeShowsHonestyChipUnconditionally() throws {
        let source = try readProductSource("FlockSurveillance/Features/Map/MapRadarView.swift")
        XCTAssertTrue(source.contains("DataSourcePill()"))
        XCTAssertTrue(source.contains("item.title"))
        XCTAssertFalse(source.contains("Text(item.rawValue)"))
        XCTAssertFalse(source.contains("\"Flock only\""))
        XCTAssertTrue(source.contains("OpenStreetMap pins tagged Flock-branded"))
    }

    func testSettingsFilterMenuUsesNonAffiliationTitle() throws {
        let source = try readProductSource("FlockSurveillance/Features/Settings/SettingsView.swift")
        XCTAssertTrue(source.contains("filter.title"))
        XCTAssertFalse(source.contains("Text(filter.rawValue)"))
        XCTAssertTrue(source.contains("Flock pins only"))
        XCTAssertTrue(source.contains("Skip other ALPR manufacturers"))
        XCTAssertTrue(source.contains("Not affiliated with Flock Safety"))
    }

    func testPinZonePillAndShareCardsCarryChipLine() throws {
        let pill = try readProductSource("FlockSurveillance/Theme/AppTheme.swift")
        XCTAssertTrue(pill.contains("MapHonestyCopy.chipLine"))
        XCTAssertTrue(pill.contains("map-honesty-chip"))
        XCTAssertFalse(pill.contains("\"OSM · DeFlock community\""))

        let hud = try readProductSource("FlockSurveillance/Features/Map/CameraAnnotationView.swift")
        XCTAssertTrue(hud.contains("DataSourcePill()"))

        let shareCards = try readProductSource("FlockSurveillance/Theme/ShareCardRenderer.swift")
        XCTAssertTrue(shareCards.contains("MapHonestyCopy.chipLine"))
        XCTAssertTrue(shareCards.contains("OSM · COMMUNITY MAPPED · NOT A VENDOR FEED"))
        XCTAssertTrue(shareCards.contains("OSM community data"))
        XCTAssertFalse(shareCards.contains("OVERWATCH //"))
        XCTAssertTrue(shareCards.contains("AppIdentity.chromeMono"))

        let route = try readProductSource("FlockSurveillance/Features/Route/RouteExposureView.swift")
        XCTAssertTrue(route.contains("MapHonestyCopy.chipLine"))

        let geo = try readProductSource("FlockSurveillance/Services/GeoHelpers.swift")
        XCTAssertTrue(geo.contains("MapHonestyCopy.chipLine"))
    }

    func testNoFlockSharePercentageReadouts() throws {
        let card = try readProductSource("FlockSurveillance/Features/Map/PlaceScoreCard.swift")
        XCTAssertFalse(card.localizedCaseInsensitiveContains("Flock share"))
        XCTAssertFalse(card.contains("score.flockPercent"), "Place Score must not render a Flock share percentage")
        XCTAssertFalse(card.contains("metric(\"Flock\","), "Bare FLOCK N% reads like coverage")

        let shareCards = try readProductSource("FlockSurveillance/Theme/ShareCardRenderer.swift")
        XCTAssertFalse(shareCards.localizedCaseInsensitiveContains("FLOCK SHARE"))
        XCTAssertFalse(shareCards.contains("score.flockPercent"), "Share card must not render a Flock share percentage")
        XCTAssertFalse(shareCards.contains("% OF MAPPED PINS"))

        let onboarding = try readProductSource("FlockSurveillance/Features/Onboarding/OnboardingView.swift")
        XCTAssertFalse(onboarding.contains("flockShareLine"))
        XCTAssertFalse(onboarding.contains("flockPercent"))
        XCTAssertTrue(onboarding.contains("Text(\"\\(teaserScore.cameraCountLabel) within a mile\")"))
        XCTAssertFalse(onboarding.contains("% Flock\""))

        let geo = try readProductSource("FlockSurveillance/Services/GeoHelpers.swift")
        XCTAssertFalse(geo.contains("flockShareLine"))
        XCTAssertFalse(geo.contains("% of mapped pins"))
    }

    func testLearnAndTrafficCamHonestyUnchanged() throws {
        let learn = try readProductSource("FlockSurveillance/Features/Learn/LearnView.swift")
        XCTAssertTrue(learn.contains("incomplete coverage is curiosity, not a blank map"))
        XCTAssertTrue(learn.contains("not ALPR"))
        XCTAssertTrue(learn.contains("not Flock Safety cameras"))
        XCTAssertTrue(learn.contains("It is not affiliated with Flock Safety"))

        let sensor = try readProductSource("FlockSurveillance/Features/Map/SensorDetailSheet.swift")
        XCTAssertTrue(sensor.contains("Not an ALPR.\\nNot Flock Safety."))
        XCTAssertTrue(sensor.contains("not an ALPR, not Flock Safety"))
    }

    private func readProductSource(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }
}
