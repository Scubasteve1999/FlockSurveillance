import CoreLocation
import MapKit
import XCTest
@testable import FlockSurveillance

final class AlertsAndReportTests: XCTestCase {
    // MARK: - Quiet hours

    func testQuietWindowSameDay() {
        XCTAssertTrue(AlertsEngine.quietWindowContains(hour: 10, start: 9, end: 17))
        XCTAssertFalse(AlertsEngine.quietWindowContains(hour: 8, start: 9, end: 17))
        XCTAssertFalse(AlertsEngine.quietWindowContains(hour: 17, start: 9, end: 17))
    }

    func testQuietWindowWrapsMidnight() {
        XCTAssertTrue(AlertsEngine.quietWindowContains(hour: 23, start: 22, end: 7))
        XCTAssertTrue(AlertsEngine.quietWindowContains(hour: 0, start: 22, end: 7))
        XCTAssertTrue(AlertsEngine.quietWindowContains(hour: 6, start: 22, end: 7))
        XCTAssertFalse(AlertsEngine.quietWindowContains(hour: 7, start: 22, end: 7))
        XCTAssertFalse(AlertsEngine.quietWindowContains(hour: 12, start: 22, end: 7))
    }

    func testQuietWindowDisabledWhenStartEqualsEnd() {
        XCTAssertFalse(AlertsEngine.quietWindowContains(hour: 5, start: 5, end: 5))
    }

    // MARK: - Region identifier round trip

    func testRegionIdentifierRoundTrip() {
        let identifier = AlertsEngine.regionIdentifier(cameraID: "node/123", isFlock: true, title: "Main St ALPR")
        let parsed = AlertsEngine.parseRegionIdentifier(identifier)
        XCTAssertEqual(parsed.cameraID, "node/123")
        XCTAssertTrue(parsed.isFlock)
        XCTAssertEqual(parsed.title, "Main St ALPR")
    }

    func testRegionIdentifierTitleMayContainPipes() {
        let identifier = AlertsEngine.regionIdentifier(cameraID: "way/9", isFlock: false, title: "NB | Exit 4")
        let parsed = AlertsEngine.parseRegionIdentifier(identifier)
        XCTAssertEqual(parsed.cameraID, "way/9")
        XCTAssertFalse(parsed.isFlock)
        XCTAssertEqual(parsed.title, "NB | Exit 4")
    }

    func testRegionIdentifierEmptyTitleParsesAsNil() {
        let identifier = AlertsEngine.regionIdentifier(cameraID: "node/7", isFlock: true, title: "")
        let parsed = AlertsEngine.parseRegionIdentifier(identifier)
        XCTAssertEqual(parsed.cameraID, "node/7")
        XCTAssertNil(parsed.title)
    }

    func testRegionIdentifierTruncatesLongTitles() {
        let long = String(repeating: "A", count: 80)
        let identifier = AlertsEngine.regionIdentifier(cameraID: "node/1", isFlock: false, title: long)
        let parsed = AlertsEngine.parseRegionIdentifier(identifier)
        XCTAssertEqual(parsed.title?.count, AlertsEngine.maxTitleLength)
    }

    func testWidgetSnapshotRecomputeUsesHomeRadius() {
        // Isolate App Group keys for the test process.
        let defaults = UserDefaults(suiteName: WidgetSnapshotStore.appGroupID)
        defaults?.removeObject(forKey: WidgetSnapshotStore.cameraPointsKey)
        defaults?.set(33.75, forKey: WidgetSnapshotStore.homeLatKey)
        defaults?.set(-84.39, forKey: WidgetSnapshotStore.homeLonKey)

        WidgetSnapshotStore.writeCameraPoints([
            .init(latitude: 33.7501, longitude: -84.3901), // ~within 1 mi
            .init(latitude: 34.5, longitude: -84.39) // far
        ])
        let result = WidgetSnapshotStore.recomputeNearbyFromHome()
        XCTAssertEqual(result.count, 1)
        XCTAssertNotNil(result.nearestMeters)
        XCTAssertLessThan(result.nearestMeters ?? 9999, WidgetSnapshotStore.radiusMeters)
    }

    // MARK: - Home widget empty state

    private static let widgetKeys = [
        WidgetSnapshotStore.homeLatKey, WidgetSnapshotStore.homeLonKey,
        WidgetSnapshotStore.nearbyCountKey, WidgetSnapshotStore.nearestMetersKey,
        WidgetSnapshotStore.updatedAtKey, WidgetSnapshotStore.hasLoadedNearbyKey,
        WidgetSnapshotStore.cameraPointsKey
    ]

    private func freshWidgetDefaults() throws -> UserDefaults {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: WidgetSnapshotStore.appGroupID))
        Self.widgetKeys.forEach { defaults.removeObject(forKey: $0) }
        addTeardownBlock {
            let defaults = UserDefaults(suiteName: WidgetSnapshotStore.appGroupID)
            Self.widgetKeys.forEach { defaults?.removeObject(forKey: $0) }
        }
        return defaults
    }

    private func region(_ latitude: Double, _ longitude: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: .init(latitude: latitude, longitude: longitude),
            span: .init(latitudeDelta: 0.2, longitudeDelta: 0.2)
        )
    }

    private func assertWidgetShowsNotLoaded(_ message: String, line: UInt = #line) {
        let display = WidgetSnapshotStore.nearbyDisplay()
        XCTAssertEqual(display.countText, "—", message, line: line)
        XCTAssertNil(display.density, "\(message): no Clear badge", line: line)
        XCTAssertEqual(
            display.emptyMessage, "Open Flock Surveillance to load mapped pins near Home.", message, line: line
        )
    }

    func testWidgetWithoutLoadedSnapshotShowsDashAndNoClear() throws {
        _ = try freshWidgetDefaults()
        assertWidgetShowsNotLoaded("Nothing saved")

        // The widget's refresh button writes a 0 count, which is not a load.
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        WidgetSnapshotStore.recomputeNearbyFromHome()
        assertWidgetShowsNotLoaded("Refresh with no pins saved")

        // Nor is loading some other city, e.g. a seed metro.
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(33.75, -84.39))
        assertWidgetShowsNotLoaded("Loaded elsewhere")
    }

    func testWidgetShowsClearOnlyAfterHomeAreaLoadsAndDashAfterCacheClear() throws {
        _ = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(35.15, -90.05))
        let loaded = WidgetSnapshotStore.nearbyDisplay()
        XCTAssertEqual(loaded.countText, "0")
        XCTAssertEqual(loaded.density, .clear)
        XCTAssertNil(loaded.emptyMessage)

        WidgetSnapshotStore.clearNearbySnapshot()
        assertWidgetShowsNotLoaded("Cache cleared")
    }

    func testWidgetForgetsLoadWhenHomeMoves() throws {
        _ = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(35.15, -90.05))
        WidgetBridge.setHomeCoordinate(.init(latitude: 43.61, longitude: -116.20))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: nil)
        assertWidgetShowsNotLoaded("Home moved")
    }

    func testWidgetShowsPinsSavedBeforeLoadTracking() throws {
        let defaults = try freshWidgetDefaults()
        defaults.set(6, forKey: WidgetSnapshotStore.nearbyCountKey)
        let display = WidgetSnapshotStore.nearbyDisplay()
        XCTAssertEqual(display.countText, "6")
        XCTAssertEqual(display.density, .moderate)
    }

    func testWidgetViewAndCacheClearUseLoadState() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let widget = try String(
            contentsOf: root.appendingPathComponent("NearbyCamerasWidget/NearbyCamerasWidget.swift"), encoding: .utf8
        )
        XCTAssertTrue(widget.contains("WidgetSnapshotStore.nearbyDisplay()"))
        XCTAssertFalse(widget.contains("PinDensity(count:"), "Density must come from the load-aware display")
        let repository = try String(
            contentsOf: root.appendingPathComponent("FlockSurveillance/Services/CameraRepository.swift"), encoding: .utf8
        )
        XCTAssertFalse(repository.contains("writeNearbySnapshot(from: []"), "A cache clear is not a load")
    }

    // MARK: - OSM report note text

    func testNewCameraNoteIncludesStructuredFields() {
        let report = OSMCameraReport(
            kind: .newCamera,
            coordinate: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            existingCameraID: nil,
            direction: "NE",
            mountType: "Pole",
            operatorGuess: "Flock Safety",
            notes: "By the intersection"
        )
        let text = report.noteText
        XCTAssertTrue(text.contains("surveillance:type=ALPR"))
        XCTAssertTrue(text.contains("Facing: NE"))
        XCTAssertTrue(text.contains("Mount: Pole"))
        XCTAssertTrue(text.contains("Flock Safety"))
        XCTAssertTrue(text.contains("By the intersection"))
        XCTAssertTrue(text.contains("Submitted via Flock Surveillance app."))
        XCTAssertFalse(text.contains("Mapped Camera Pins"))
    }

    func testRemovedReportMentionsExistingElement() {
        let report = OSMCameraReport(
            kind: .removed,
            coordinate: CLLocationCoordinate2D(latitude: 1, longitude: 2),
            existingCameraID: "node/9",
            direction: nil,
            mountType: nil,
            operatorGuess: nil,
            notes: nil
        )
        XCTAssertTrue(report.noteText.contains("node/9"))
        XCTAssertTrue(report.noteText.contains("removed"))
    }

    func testOptionalFieldsAreOmittedWhenEmpty() {
        let report = OSMCameraReport(
            kind: .newCamera,
            coordinate: CLLocationCoordinate2D(latitude: 1, longitude: 2),
            existingCameraID: nil,
            direction: nil,
            mountType: nil,
            operatorGuess: nil,
            notes: nil
        )
        let text = report.noteText
        XCTAssertFalse(text.contains("Facing:"))
        XCTAssertFalse(text.contains("Mount:"))
        XCTAssertFalse(text.contains("operator"))
    }

    func testOSMNoteUserAgentUsesMarketingVersionNotLegacyPin() {
        let version = OSMHTTPIdentity.marketingVersion
        XCTAssertFalse(version.isEmpty)
        XCTAssertNotEqual(version, "1.5")
        XCTAssertEqual(
            OSMHTTPIdentity.osmNotes,
            "FlockSurveillance-iOS/\(version) (civic transparency)"
        )
        XCTAssertFalse(OSMHTTPIdentity.osmNotes.contains("/1.5 "))
    }

    // MARK: - OSM note JSON + landing

    func testParseNoteFeatureJSON() throws {
        let json = """
        {
          "type": "Feature",
          "id": 4242,
          "geometry": { "type": "Point", "coordinates": [-84.39, 33.75] },
          "properties": {
            "id": 4242,
            "status": "open",
            "comments": [{ "text": "hello" }]
          }
        }
        """.data(using: .utf8)!
        let note = try OSMNoteParser.parseNote(from: json)
        XCTAssertEqual(note.id, 4242)
        XCTAssertFalse(note.isClosed)
        XCTAssertEqual(note.comments, ["hello"])
    }

    func testParseClosedNoteJSON() throws {
        let json = """
        {
          "type": "Feature",
          "id": 7,
          "properties": { "status": "closed", "comments": [] }
        }
        """.data(using: .utf8)!
        let note = try OSMNoteParser.parseNote(from: json)
        XCTAssertTrue(note.isClosed)
    }

    func testLandedProximityMatchesNearbyCamera() {
        let report = CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)
        let near = (id: "osm-node-1", latitude: 33.7502, longitude: -84.3901)
        let far = (id: "osm-node-2", latitude: 34.0, longitude: -84.39)
        let match = ReportStore.landedCameraID(for: report, among: [far, near])
        XCTAssertEqual(match, "osm-node-1")
    }

    func testLandedProximityIgnoresBaselineCameras() {
        let report = CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)
        let existing = (id: "osm-node-1", latitude: 33.7502, longitude: -84.3901)
        let match = ReportStore.landedCameraID(
            for: report,
            among: [existing],
            baselineIDs: ["osm-node-1"]
        )
        XCTAssertNil(match)
    }

    func testLandedProximityNilWhenTooFar() {
        let report = CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)
        let far = (id: "osm-node-2", latitude: 34.0, longitude: -84.39)
        XCTAssertNil(ReportStore.landedCameraID(for: report, among: [far]))
    }

    func testFlockIdentityFromOperatorAndBrandTags() {
        XCTAssertTrue(
            ALPRIdentity.isFlock(
                manufacturer: nil,
                operatorName: "Flock Safety",
                cameraName: nil
            )
        )
        let tags = "{\"brand\":\"Flock Safety\",\"surveillance:type\":\"ALPR\"}"
        XCTAssertTrue(
            ALPRIdentity.isFlock(
                manufacturer: nil,
                operatorName: nil,
                cameraName: nil,
                tagsJSON: tags
            )
        )
        XCTAssertFalse(
            ALPRIdentity.isFlock(
                manufacturer: "Motorola",
                operatorName: "City PD",
                cameraName: "Cam 1"
            )
        )
    }

    func testAlertCandidatesIncludeViewportWhenHomeIsDistant() {
        let atlanta = CLLocationCoordinate2D(latitude: 33.749, longitude: -84.388)
        let seattle = CLLocationCoordinate2D(latitude: 47.606, longitude: -122.332)
        var rows: [(id: String, latitude: Double, longitude: Double, isFlock: Bool, title: String)] = []
        for index in 0..<40 {
            rows.append((
                "atl-\(index)",
                atlanta.latitude + Double(index) * 0.001,
                atlanta.longitude,
                true,
                "ATL \(index)"
            ))
        }
        rows.append(("sea-0", seattle.latitude, seattle.longitude, true, "SEA"))

        let selected = AlertCandidateRanking.select(
            from: rows,
            home: atlanta,
            viewport: seattle,
            fallback: atlanta
        )
        XCTAssertTrue(selected.contains { $0.id == "sea-0" })
        XCTAssertTrue(selected.contains { $0.id.hasPrefix("atl-") })
    }

    func testAlertCandidatesFallbackWhenNoHomeOrViewport() {
        let atlanta = CLLocationCoordinate2D(latitude: 33.749, longitude: -84.388)
        let rows = [(
            id: "atl-0",
            latitude: atlanta.latitude,
            longitude: atlanta.longitude,
            isFlock: true,
            title: "ATL"
        )]
        let selected = AlertCandidateRanking.select(
            from: rows,
            home: nil,
            viewport: nil,
            fallback: atlanta
        )
        XCTAssertEqual(selected.map(\.id), ["atl-0"])
    }

    func testCandidateSignatureSkipsUnchangedReseed() {
        let first = ["a", "b", "c"]
        XCTAssertTrue(AlertCandidateStore.shouldReplace(previousSignature: nil, nextSignature: first))
        XCTAssertFalse(AlertCandidateStore.shouldReplace(previousSignature: first, nextSignature: first))
        XCTAssertTrue(AlertCandidateStore.shouldReplace(previousSignature: first, nextSignature: ["a", "c", "b"]))
        XCTAssertTrue(AlertCandidateStore.shouldReplace(previousSignature: first, nextSignature: ["a", "b"]))
    }

    func testCandidatePersistenceReportsSuccessOnlyAfterWriteCompletes() {
        var didWrite = false
        let changed = AlertCandidateStore.persistIfChanged(
            previousSignature: ["a"],
            nextSignature: ["b"]
        ) {
            didWrite = true
        }

        XCTAssertTrue(changed)
        XCTAssertTrue(didWrite)
    }

    func testCandidatePersistenceDoesNotReportFailedWriteAsChange() {
        enum WriteFailure: Error { case unavailable }

        let changed = AlertCandidateStore.persistIfChanged(
            previousSignature: ["a"],
            nextSignature: ["b"]
        ) {
            throw WriteFailure.unavailable
        }

        XCTAssertFalse(changed)
    }

    func testCandidatePersistenceSkipsUnchangedSignature() {
        var didWrite = false
        let changed = AlertCandidateStore.persistIfChanged(
            previousSignature: ["a"],
            nextSignature: ["a"]
        ) {
            didWrite = true
        }

        XCTAssertFalse(changed)
        XCTAssertFalse(didWrite)
    }
}
