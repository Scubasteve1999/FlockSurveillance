import CoreLocation
import Foundation
import MapKit

/// What the map may say about density in view. Zero pins only reads as Clear once a fetch has
/// covered the viewport; a failed or pending fetch is an unknown, never a Clear.
enum DensityReading: Equatable {
    case known(PinDensity)
    case checking
    case noData

    /// Nil while the pin count can't be trusted.
    var level: PinDensity? {
        if case .known(let density) = self { return density }
        return nil
    }

    var label: String {
        switch self {
        case .known(let density): return density.label
        case .checking: return "Checking"
        case .noData: return "No data"
        }
    }
}

/// Viewport trust readout for the radar instrument.
struct CoverageConfidence: Equatable {
    enum FetchState: Equatable {
        case loading
        case seeding
        case fetched
        case stale
        case error
    }

    let visibleCount: Int
    let facingPercent: Int
    let state: FetchState
    let freshnessShort: String?
    let densityReading: DensityReading

    /// Two-line instrument readout, e.g. `Fetched · 42 mapped pins · 3m` / `18% of mapped pins have a direction tag`.
    /// The percentage is the share of viewport OSM pins that have a direction tag — not coverage, not heading toward the user.
    var instrumentLine: String {
        let pinLabel = visibleCount == 1 ? "1 mapped pin" : "\(visibleCount) mapped pins"
        var parts: [String] = [stateLabel, pinLabel]
        if let freshnessShort, !freshnessShort.isEmpty {
            parts.append(freshnessShort)
        }
        return parts.joined(separator: " · ") + "\n\(facingPercent)% of mapped pins have a direction tag"
    }

    /// VoiceOver: tagged-direction share, never “cameras facing you.”
    var instrumentAccessibilityLabel: String {
        let pinLabel = visibleCount == 1 ? "1 mapped pin" : "\(visibleCount) mapped pins"
        var parts: [String] = [stateLabel, pinLabel]
        parts.append("\(facingPercent) percent of mapped pins have a direction tag")
        if let freshnessShort, !freshnessShort.isEmpty {
            parts.append(freshnessShort)
        }
        return parts.joined(separator: ", ")
    }

    private var stateLabel: String {
        switch state {
        case .loading: return "Loading"
        case .seeding: return "Seeding"
        case .fetched: return "Fetched"
        case .stale: return "Cached"
        case .error: return "Error"
        }
    }

    static func facingPercent(in cameras: [ALPRCamera]) -> Int {
        guard !cameras.isEmpty else { return 0 }
        let withFacing = cameras.filter { GeoHelpers.directionDegrees(from: $0.direction) != nil }.count
        return Int((Double(withFacing) / Double(cameras.count) * 100).rounded())
    }

    static func make(
        visibleCameras: [ALPRCamera],
        isLoading: Bool,
        isSeeding: Bool,
        isServingStale: Bool,
        lastError: String?,
        lastSuccessfulFetchAt: Date?,
        hasViewportFetch: Bool,
        isFetchPending: Bool = false,
        lastFetchFailed: Bool = false,
        now: Date = .now
    ) -> CoverageConfidence {
        make(
            visibleCount: visibleCameras.count,
            facingPercent: facingPercent(in: visibleCameras),
            isLoading: isLoading,
            isSeeding: isSeeding,
            isServingStale: isServingStale,
            lastError: lastError,
            lastSuccessfulFetchAt: lastSuccessfulFetchAt,
            hasViewportFetch: hasViewportFetch,
            isFetchPending: isFetchPending,
            lastFetchFailed: lastFetchFailed,
            now: now
        )
    }

    /// Count-based variant for callers holding a precomputed viewport snapshot.
    static func make(
        visibleCount: Int,
        facingPercent: Int,
        isLoading: Bool,
        isSeeding: Bool,
        isServingStale: Bool,
        lastError: String?,
        lastSuccessfulFetchAt: Date?,
        hasViewportFetch: Bool,
        isFetchPending: Bool = false,
        lastFetchFailed: Bool = false,
        now: Date = .now
    ) -> CoverageConfidence {
        let state: FetchState
        let hasPins = visibleCount > 0
        // Pins already on screen are never "Loading" — that footer flickered as
        // `Loading · 116 pins` during refresh. Fetched / cached / error only.
        if (isLoading || isFetchPending) && !hasPins {
            state = .loading
        } else if (lastError != nil || lastFetchFailed), !isServingStale || !hasPins {
            // Ahead of seeding: the metro seed runs for minutes and says nothing about this
            // viewport, so it must not hide that the viewport's own fetch failed.
            state = .error
        } else if isSeeding && !hasPins && !hasViewportFetch {
            state = .seeding
        } else if isServingStale || !hasViewportFetch {
            // Cold cache / seed-only / failed-fetch fallback — not a fresh viewport fetch.
            state = .stale
        } else {
            state = .fetched
        }

        return CoverageConfidence(
            visibleCount: visibleCount,
            facingPercent: facingPercent,
            state: state,
            freshnessShort: shortFreshness(from: lastSuccessfulFetchAt, now: now),
            densityReading: densityReading(
                visibleCount: visibleCount,
                state: state,
                isServingStale: isServingStale,
                hasCompletedFetch: lastSuccessfulFetchAt != nil
            )
        )
    }

    private static func densityReading(
        visibleCount: Int,
        state: FetchState,
        isServingStale: Bool,
        hasCompletedFetch: Bool
    ) -> DensityReading {
        guard visibleCount == 0 else {
            return .known(PinDensity(count: visibleCount, scale: .inView))
        }
        switch state {
        case .fetched: return .known(.clear)
        case .loading, .seeding: return .checking
        // Before any fetch has completed (and nothing failed), treat as checking.
        // Once a fetch has completed without covering this viewport (partial zoom, Place Score, AR),
        // nothing is in flight so report No data instead of sticking on Checking.
        case .stale: return (isServingStale || hasCompletedFetch) ? .noData : .checking
        case .error: return .noData
        }
    }

    /// Refuse absent diffs when the remote set looks like a truncated mirror vs known density.
    /// Empty remotes (confirmed across Overpass mirrors) are trusted only for sparse tiles.
    static func shouldTrustAbsentDiff(remoteCount: Int, cachedInCoverage: Int) -> Bool {
        if remoteCount == 0 {
            return cachedInCoverage >= 1 && cachedInCoverage <= 3
        }
        // Sparse and dense share the same truncation heuristic — a 1-of-3
        // mirror must not soft-clear the other two pins.
        return remoteCount * 2 >= cachedInCoverage
    }

    /// Cached cameras inside any of `regions` whose IDs were not in the successful remote set.
    /// Returns empty when the remote set looks incomplete vs cache (including dense empty tiles).
    /// `excluding` protects IDs returned by other tiles in the same fetch batch (shared edges).
    static func idsToMarkAbsent(
        cached: [(id: String, coordinate: CLLocationCoordinate2D)],
        remoteIDs: Set<String>,
        regions: [MKCoordinateRegion],
        excluding protectedIDs: Set<String> = []
    ) -> Set<String> {
        guard !regions.isEmpty else { return [] }
        let inCoverage = cached.filter { candidate in
            regions.contains { GeoHelpers.region($0, contains: candidate.coordinate) }
        }
        guard shouldTrustAbsentDiff(
            remoteCount: remoteIDs.count,
            cachedInCoverage: inCoverage.count
        ) else { return [] }
        return Set(
            inCoverage
                .filter { !remoteIDs.contains($0.id) && !protectedIDs.contains($0.id) }
                .map(\.id)
        )
    }

    static func idsToMarkAbsent(
        cached: [(id: String, coordinate: CLLocationCoordinate2D)],
        remoteIDs: Set<String>,
        region: MKCoordinateRegion,
        excluding protectedIDs: Set<String> = []
    ) -> Set<String> {
        idsToMarkAbsent(
            cached: cached,
            remoteIDs: remoteIDs,
            regions: [region],
            excluding: protectedIDs
        )
    }

    private static func shortFreshness(from date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86_400))d"
    }
}
