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
        WidgetSnapshotStore.cameraPointsKey, WidgetSnapshotStore.loadedRegionsKey,
        WidgetSnapshotStore.loadTrackingMigratedKey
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

    private func gridCell(south: Double, west: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(
            center: .init(latitude: south + 0.05, longitude: west + 0.05),
            span: .init(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
    }

    func testWidgetMarksHomeNearGridCellEdgeLoadedOnceNeighbourCellLoads() throws {
        _ = try freshWidgetDefaults()
        // ~110 m north of the 35.1° grid line, so the 1 mi circle around Home spills into the cell to the south.
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.101, longitude: -90.05))

        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 35.1, west: -90.1))
        assertWidgetShowsNotLoaded("Home's own cell alone leaves the south side unloaded")

        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 35.0, west: -90.1))
        let loaded = WidgetSnapshotStore.nearbyDisplay()
        XCTAssertEqual(loaded.countText, "0", "Both cells together cover 1 mi around Home")
        XCTAssertEqual(loaded.density, .clear)
    }

    func testWidgetMarksHomeNearGridCellEdgeLoadedByOneLoadWithMargin() throws {
        _ = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.101, longitude: -90.05))
        // A zoomed-out load spanning the cells around Home, edges well past 1 mi.
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(35.15, -90.05))
        XCTAssertEqual(WidgetSnapshotStore.nearbyDisplay().countText, "0")
    }

    func testWidgetFarAwayLoadsDoNotMarkHomeNearGridCellEdgeLoaded() throws {
        _ = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.101, longitude: -90.05))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 35.1, west: -90.1))
        // Seed metros and cells that touch only a corner or leave a gap.
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(33.75, -84.39))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 35.0, west: -90.2))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 34.9, west: -90.1))
        assertWidgetShowsNotLoaded("Nothing loaded the cell directly south of Home")
    }

    func testWidgetCacheClearForgetsRecordedLoads() throws {
        _ = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.101, longitude: -90.05))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 35.0, west: -90.1))
        WidgetSnapshotStore.clearNearbySnapshot()
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: gridCell(south: 35.1, west: -90.1))
        assertWidgetShowsNotLoaded("The southern cell was cleared with the cache")
    }

    func testWidgetMovingHomeClearsOldHomeCountBeforeAnyRewrite() throws {
        let defaults = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        let pins = (0..<6).map { i in
            ALPRCamera(
                id: "pin-\(i)", latitude: 35.1501 + Double(i) * 0.0001, longitude: -90.05,
                manufacturer: "Flock Safety"
            )
        }
        WidgetBridge.writeNearbySnapshot(from: pins, loadedRegion: region(35.15, -90.05))
        XCTAssertEqual(WidgetSnapshotStore.nearbyDisplay().countText, "6")

        // App killed right after Home moves, before the snapshot is rewritten.
        WidgetBridge.setHomeCoordinate(.init(latitude: 43.61, longitude: -116.20))
        XCTAssertNil(defaults.object(forKey: WidgetSnapshotStore.nearbyCountKey))
        XCTAssertNil(defaults.object(forKey: WidgetSnapshotStore.nearestMetersKey))
        assertWidgetShowsNotLoaded("Home moved")
    }

    func testWidgetLegacySavedPinsCountAsLoadedOnlyOnce() throws {
        let defaults = try freshWidgetDefaults()
        defaults.set(6, forKey: WidgetSnapshotStore.nearbyCountKey)
        XCTAssertEqual(WidgetSnapshotStore.nearbyDisplay().countText, "6", "Saved before load tracking")

        // Afterwards a count without the load flag is not a load.
        defaults.set(6, forKey: WidgetSnapshotStore.nearbyCountKey)
        assertWidgetShowsNotLoaded("Count saved without a covering load")
    }

    // MARK: - Copy leftovers: short empty states, Siri before load, mapped density

    func testLockScreenWidgetsUseShortNotLoadedCopyAndHomeWidgetsKeepFullSentence() throws {
        _ = try freshWidgetDefaults()
        let notLoaded = WidgetSnapshotStore.nearbyDisplay()
        XCTAssertEqual(notLoaded.countText, "—")
        XCTAssertEqual(notLoaded.inlineEmptyMessage, "Not loaded yet")
        XCTAssertEqual(notLoaded.rectangularEmptyMessage, "Open app to load mapped pins")
        XCTAssertEqual(notLoaded.emptyMessage, "Open Flock Surveillance to load mapped pins near Home.")

        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(35.15, -90.05))
        let loaded = WidgetSnapshotStore.nearbyDisplay()
        XCTAssertNil(loaded.inlineEmptyMessage)
        XCTAssertNil(loaded.rectangularEmptyMessage)
        XCTAssertNil(loaded.emptyMessage)
    }

    func testSiriNearbyPinsNeverSaysZeroBeforeHomeAreaLoads() throws {
        _ = try freshWidgetDefaults()
        let notLoadedLine = "Mapped pins near Home haven't loaded yet. Open Flock Surveillance to load them."
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        XCTAssertEqual(
            WidgetSnapshotStore.nearbyDisplay().siriDialog(hasHome: true, nearestDistance: nil), notLoadedLine
        )

        // A snapshot written from a load somewhere else is not a load around Home.
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(33.75, -84.39))
        XCTAssertEqual(
            WidgetSnapshotStore.nearbyDisplay().siriDialog(hasHome: true, nearestDistance: "0.2 mi"), notLoadedLine
        )

        XCTAssertEqual(
            WidgetSnapshotStore.nearbyDisplay().siriDialog(hasHome: false, nearestDistance: nil),
            "Set a Home location in Flock Surveillance settings first."
        )

        // Cache cleared after a real load goes back to "not loaded".
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(35.15, -90.05))
        WidgetSnapshotStore.clearNearbySnapshot()
        XCTAssertEqual(
            WidgetSnapshotStore.nearbyDisplay().siriDialog(hasHome: true, nearestDistance: nil), notLoadedLine
        )
    }

    func testSiriNearbyPinsSpeaksCountOnlyAfterHomeAreaLoads() throws {
        _ = try freshWidgetDefaults()
        WidgetBridge.setHomeCoordinate(.init(latitude: 35.15, longitude: -90.05))
        WidgetBridge.writeNearbySnapshot(from: [], loadedRegion: region(35.15, -90.05))
        XCTAssertEqual(
            WidgetSnapshotStore.nearbyDisplay().siriDialog(hasHome: true, nearestDistance: nil),
            "There are 0 mapped pins within a mile of Home."
        )

        let pins = (0..<3).map { i in
            ALPRCamera(
                id: "pin-\(i)", latitude: 35.1501 + Double(i) * 0.0001, longitude: -90.05,
                manufacturer: "Flock Safety"
            )
        }
        WidgetBridge.writeNearbySnapshot(from: pins, loadedRegion: region(35.15, -90.05))
        XCTAssertEqual(
            WidgetSnapshotStore.nearbyDisplay().siriDialog(hasHome: true, nearestDistance: "120 ft"),
            "There are 3 mapped pins within a mile of Home. The nearest is 120 ft away."
        )
        XCTAssertEqual(
            NearbyWidgetDisplay(count: 1, hasLoaded: true).siriDialog(hasHome: true, nearestDistance: nil),
            "There is 1 mapped pin within a mile of Home."
        )
    }

    func testDynamicIslandLabelsDensityWordAsMappedDensity() {
        let state = DriveActivityAttributes.ContentState(
            nextLabel: "Next mapped pin", distanceLabel: "0.4 mi", remaining: 3, exposureLabel: "LIGHT"
        )
        XCTAssertEqual(state.mappedDensitySummary, "3 mapped · Light density")
        let clear = DriveActivityAttributes.ContentState(
            nextLabel: "No pins ahead", distanceLabel: "—", remaining: 0, exposureLabel: "CLEAR"
        )
        XCTAssertEqual(clear.mappedDensitySummary, "No mapped pins on this route")
    }

    func testDynamicIslandSaysNoMappedPinsAheadOnceAllRoutePinsArePassed() {
        let passedAll = DriveActivityAttributes.ContentState(
            nextLabel: "No pins ahead", distanceLabel: "—", remaining: 0, exposureLabel: "MODERATE"
        )
        XCTAssertEqual(passedAll.mappedDensitySummary, "No mapped pins ahead")
        let oneLeft = DriveActivityAttributes.ContentState(
            nextLabel: "Next mapped pin", distanceLabel: "0.2 mi", remaining: 1, exposureLabel: "HEAVY"
        )
        XCTAssertEqual(oneLeft.mappedDensitySummary, "1 mapped · Heavy density")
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
