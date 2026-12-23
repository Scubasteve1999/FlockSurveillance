import CoreLocation
import MapKit
import XCTest
@testable import FlockSurveillance

final class CoverageConfidenceTests: XCTestCase {
    func testIdsToMarkAbsentOnlyInsideRegionAndMissingFromRemote() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = [
            ("keep", CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)),
            ("gone", CLLocationCoordinate2D(latitude: 33.751, longitude: -84.391)),
            ("outside", CLLocationCoordinate2D(latitude: 40.7, longitude: -74.0))
        ]
        let remote: Set<String> = ["keep"]
        let absent = CoverageConfidence.idsToMarkAbsent(cached: cached, remoteIDs: remote, region: region)
        XCTAssertEqual(absent, ["gone"])
    }

    func testIdsToMarkAbsentEmptyWhenRemoteCoversAll() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = [
            ("a", CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39))
        ]
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: ["a"],
            region: region
        )
        XCTAssertTrue(absent.isEmpty)
    }

    func testIdsToMarkAbsentClearsSparseEmptyRemote() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = [
            ("a", CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)),
            ("b", CLLocationCoordinate2D(latitude: 33.751, longitude: -84.391))
        ]
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: [],
            region: region
        )
        XCTAssertEqual(absent, ["a", "b"])
        XCTAssertTrue(CoverageConfidence.shouldTrustAbsentDiff(remoteCount: 0, cachedInCoverage: 2))
        XCTAssertFalse(CoverageConfidence.shouldTrustAbsentDiff(remoteCount: 0, cachedInCoverage: 0))
    }

    func testIdsToMarkAbsentProtectsBatchReturnedEdgeCameras() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = [
            ("edgeFromNeighbor", CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)),
            ("staleOnlyHere", CLLocationCoordinate2D(latitude: 33.751, longitude: -84.391))
        ]
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: [],
            region: region,
            excluding: ["edgeFromNeighbor"]
        )
        XCTAssertEqual(absent, ["staleOnlyHere"])
    }

    func testOverpassRequiresMultiMirrorEmptyConsensus() {
        XCTAssertFalse(OverpassClient.acceptsConfirmedEmpty(emptyMirrorCount: 0))
        XCTAssertFalse(OverpassClient.acceptsConfirmedEmpty(emptyMirrorCount: 1))
        XCTAssertTrue(OverpassClient.acceptsConfirmedEmpty(emptyMirrorCount: 2))
        XCTAssertTrue(OverpassClient.acceptsConfirmedEmpty(emptyMirrorCount: 3))
        XCTAssertFalse(OverpassClient.acceptsConfirmedEmpty(emptyMirrorCount: 2, errorCount: 1))
        XCTAssertFalse(OverpassClient.acceptsConfirmedEmpty(emptyMirrorCount: 3, errorCount: 1))
    }

    func testIdsToMarkAbsentSkipsSparseTruncatedRemote() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.1, longitudeDelta: 0.1)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = [
            ("a", CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)),
            ("b", CLLocationCoordinate2D(latitude: 33.751, longitude: -84.391)),
            ("c", CLLocationCoordinate2D(latitude: 33.752, longitude: -84.392))
        ]
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: ["a"],
            region: region
        )
        XCTAssertTrue(absent.isEmpty)
        XCTAssertFalse(CoverageConfidence.shouldTrustAbsentDiff(remoteCount: 1, cachedInCoverage: 3))
        XCTAssertTrue(CoverageConfidence.shouldTrustAbsentDiff(remoteCount: 2, cachedInCoverage: 3))
    }

    func testIdsToMarkAbsentSkipsDenseEmptyRemote() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = (0..<4).map { index in
            (
                "d\(index)",
                CLLocationCoordinate2D(latitude: 33.75 + Double(index) * 0.001, longitude: -84.39)
            )
        }
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: [],
            region: region
        )
        XCTAssertTrue(absent.isEmpty)
        XCTAssertFalse(CoverageConfidence.shouldTrustAbsentDiff(remoteCount: 0, cachedInCoverage: 10))
    }

    func testIdsToMarkAbsentOnlyInsideQueriedTiles() {
        let tile = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = [
            ("inTileGone", CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39)),
            ("outsideTile", CLLocationCoordinate2D(latitude: 33.80, longitude: -84.39))
        ]
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: ["other"],
            regions: [tile]
        )
        XCTAssertEqual(absent, ["inTileGone"])
    }

    func testIdsToMarkAbsentSkipsTruncatedRemote() {
        let region = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 33.75, longitude: -84.39),
            span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
        )
        let cached: [(id: String, coordinate: CLLocationCoordinate2D)] = (0..<10).map { index in
            (
                "c\(index)",
                CLLocationCoordinate2D(latitude: 33.75 + Double(index) * 0.001, longitude: -84.39)
            )
        }
        let absent = CoverageConfidence.idsToMarkAbsent(
            cached: cached,
            remoteIDs: ["c0", "c1"],
            region: region
        )
        XCTAssertTrue(absent.isEmpty)
        XCTAssertFalse(
            CoverageConfidence.shouldTrustAbsentDiff(remoteCount: 2, cachedInCoverage: 10)
        )
    }

    func testFacingPercent() {
        let withDir = ALPRCamera(id: "1", latitude: 33.75, longitude: -84.39, direction: "N")
        let without = ALPRCamera(id: "2", latitude: 33.75, longitude: -84.39)
        XCTAssertEqual(CoverageConfidence.facingPercent(in: [withDir, without]), 50)
        XCTAssertEqual(CoverageConfidence.facingPercent(in: []), 0)
    }

    func testInstrumentLineFetched() {
        let confidence = CoverageConfidence.make(
            visibleCameras: [
                ALPRCamera(id: "1", latitude: 33.75, longitude: -84.39, direction: "90")
            ],
            isLoading: false,
            isSeeding: false,
            isServingStale: false,
            lastError: nil,
            lastSuccessfulFetchAt: Date().addingTimeInterval(-120),
            hasViewportFetch: true
        )
        XCTAssertEqual(confidence.state, .fetched)
        XCTAssertTrue(confidence.instrumentLine.contains("Fetched"))
        XCTAssertTrue(confidence.instrumentLine.contains("1 mapped pin"))
        XCTAssertFalse(confidence.instrumentLine.contains("%"))
        XCTAssertFalse(confidence.instrumentLine.contains("\n"), "Instrument readout is one line, no direction-tag share")
        XCTAssertEqual(confidence.instrumentLine, "Fetched · 1 mapped pin · 2m")
        XCTAssertFalse(confidence.instrumentLine.contains("1 pin"))
        XCTAssertFalse(confidence.instrumentLine.contains("% facing"))
        XCTAssertTrue(confidence.instrumentLine.contains("2m"))
        XCTAssertTrue(confidence.instrumentAccessibilityLabel.contains("1 mapped pin"))
        XCTAssertFalse(confidence.instrumentAccessibilityLabel.contains("%"))
        XCTAssertFalse(confidence.instrumentAccessibilityLabel.lowercased().contains("percent"))
        XCTAssertFalse(confidence.instrumentAccessibilityLabel.lowercased().contains("facing you"))
    }

    func testInstrumentLineCachedWithoutViewportFetch() {
        let confidence = CoverageConfidence.make(
            visibleCameras: [
                ALPRCamera(id: "1", latitude: 33.75, longitude: -84.39)
            ],
            isLoading: false,
            isSeeding: false,
            isServingStale: false,
            lastError: nil,
            lastSuccessfulFetchAt: Date().addingTimeInterval(-3600),
            hasViewportFetch: false
        )
        XCTAssertEqual(confidence.state, .stale)
        XCTAssertTrue(confidence.instrumentLine.hasPrefix("Cached"))
    }

    func testInstrumentLineLoadingTakesPrecedence() {
        let confidence = CoverageConfidence.make(
            visibleCameras: [],
            isLoading: true,
            isSeeding: true,
            isServingStale: false,
            lastError: nil,
            lastSuccessfulFetchAt: nil,
            hasViewportFetch: false
        )
        XCTAssertEqual(confidence.state, .loading)
        XCTAssertTrue(confidence.instrumentLine.hasPrefix("Loading"))
    }

    func testInstrumentLineNeverLoadingWhenPinsVisible() {
        let cameras = [
            ALPRCamera(id: "1", latitude: 33.75, longitude: -84.39)
        ]
        let refreshing = CoverageConfidence.make(
            visibleCameras: cameras,
            isLoading: true,
            isSeeding: false,
            isServingStale: false,
            lastError: nil,
            lastSuccessfulFetchAt: Date().addingTimeInterval(-120),
            hasViewportFetch: true
        )
        XCTAssertEqual(refreshing.state, .fetched)
        XCTAssertTrue(refreshing.instrumentLine.hasPrefix("Fetched"))
        XCTAssertTrue(refreshing.instrumentLine.contains("1 mapped pin"))
        XCTAssertFalse(refreshing.instrumentLine.contains("Loading"))

        let cachedWhileRefresh = CoverageConfidence.make(
            visibleCameras: cameras,
            isLoading: true,
            isSeeding: true,
            isServingStale: false,
            lastError: nil,
            lastSuccessfulFetchAt: Date().addingTimeInterval(-3600),
            hasViewportFetch: false
        )
        XCTAssertEqual(cachedWhileRefresh.state, .stale)
        XCTAssertTrue(cachedWhileRefresh.instrumentLine.hasPrefix("Cached"))
        XCTAssertFalse(cachedWhileRefresh.instrumentLine.contains("Loading"))
    }

    // MARK: - Density reading: zero pins is only Clear after a covering fetch

    private func reading(
        pins: Int = 0,
        isLoading: Bool = false,
        isSeeding: Bool = false,
        isServingStale: Bool = false,
        lastError: String? = nil,
        lastSuccessfulFetchAt: Date? = nil,
        hasViewportFetch: Bool = false,
        isFetchPending: Bool = false,
        lastFetchFailed: Bool = false
    ) -> DensityReading {
        CoverageConfidence.make(
            visibleCount: pins,
            facingPercent: 0,
            isLoading: isLoading,
            isSeeding: isSeeding,
            isServingStale: isServingStale,
            lastError: lastError,
            lastSuccessfulFetchAt: lastSuccessfulFetchAt,
            hasViewportFetch: hasViewportFetch,
            isFetchPending: isFetchPending,
            lastFetchFailed: lastFetchFailed
        ).densityReading
    }

    func testFailedFetchWithNoPinsIsNeverClear() {
        // Overpass 429 / 502 / timeout with an empty cache, then with cached pins elsewhere.
        XCTAssertEqual(reading(lastError: "Too many requests"), .noData)
        XCTAssertEqual(reading(isServingStale: true, lastError: "Too many requests"), .noData)
        // A failure still reads as unknown when an older fetch covered this viewport.
        XCTAssertEqual(reading(lastError: "Timed out", hasViewportFetch: true), .noData)
        XCTAssertEqual(reading(isServingStale: true), .noData)
        // Oversized fetch failure clears lastError and has empty cache (isServingStale == false).
        XCTAssertEqual(reading(lastFetchFailed: true), .noData)
        XCTAssertEqual(reading(hasViewportFetch: true, lastFetchFailed: true), .noData)
        XCTAssertNil(reading(lastError: "Too many requests").level)
        XCTAssertEqual(DensityReading.noData.label, "No data")
    }

    func testPendingFetchWithNoPinsReadsChecking() {
        XCTAssertEqual(reading(), .checking, "Before the first fetch starts")
        XCTAssertEqual(reading(isLoading: true), .checking)
        XCTAssertEqual(reading(isSeeding: true), .checking)
        XCTAssertEqual(reading(lastSuccessfulFetchAt: .now, isFetchPending: true), .checking)
        XCTAssertNil(reading(isLoading: true).level)
    }

    func testIdleUncoveredViewportAfterCompletedFetchReadsNoData() {
        // Place Score, AR, or a partial zoomed-out fetch completed without covering this viewport.
        XCTAssertEqual(reading(lastSuccessfulFetchAt: .now, hasViewportFetch: false), .noData)
    }

    func testFailedFetchIsNotHiddenBySeeding() {
        XCTAssertEqual(reading(isSeeding: true, lastError: "The request timed out."), .noData)
        XCTAssertEqual(reading(isSeeding: true, lastFetchFailed: true), .noData)
        // A retry in flight is still a check, not a verdict.
        XCTAssertEqual(reading(isLoading: true, isSeeding: true, lastFetchFailed: true), .checking)
    }

    func testCoveringFetchStaysClearWhileSeeding() {
        XCTAssertEqual(
            reading(isSeeding: true, lastSuccessfulFetchAt: .now, hasViewportFetch: true),
            .known(.clear)
        )
        // Another metro's seed finishing says nothing about this viewport.
        XCTAssertEqual(
            reading(isSeeding: true, lastSuccessfulFetchAt: .now, hasViewportFetch: false),
            .checking
        )
    }

    func testCoveringFetchWithNoPinsIsClear() {
        XCTAssertEqual(reading(hasViewportFetch: true), .known(.clear))
        XCTAssertEqual(reading(hasViewportFetch: true).label, PinDensity.clear.label)
    }

    func testVisiblePinsKeepTheirDensityWhateverTheFetchState() {
        for count in [1, 5, 15, 30] {
            let expected = DensityReading.known(PinDensity(count: count, scale: .inView))
            XCTAssertEqual(reading(pins: count, hasViewportFetch: true), expected)
            XCTAssertEqual(reading(pins: count, isLoading: true), expected)
            XCTAssertEqual(reading(pins: count, isServingStale: true, lastError: "Timed out"), expected)
        }
    }
}
