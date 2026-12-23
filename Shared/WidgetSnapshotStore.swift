import CoreLocation
import Foundation
import MapKit
import WidgetKit

/// Count, density and empty state for the Home widget. No density (so never "Clear") until loaded.
struct NearbyWidgetDisplay: Equatable, Sendable {
    let count: Int
    let hasLoaded: Bool

    var countText: String { hasLoaded ? "\(count)" : "—" }

    /// Pins within 1 mi of Home on the shared ladder — same words and colors as Place Score.
    var density: PinDensity? {
        hasLoaded ? PinDensity(count: count, scale: .nearPlace) : nil
    }

    var emptyMessage: String? {
        hasLoaded ? nil : "Open Flock Surveillance to load mapped pins near Home."
    }

    /// Lock Screen inline fits only a few words before truncating.
    var inlineEmptyMessage: String? {
        hasLoaded ? nil : "Not loaded yet"
    }

    /// Lock Screen rectangular: the full sentence wraps past its two-line height.
    var rectangularEmptyMessage: String? {
        hasLoaded ? nil : "Open app to load mapped pins"
    }

    /// Siri / "Check Nearby Mapped Pins" answer. Never a count (not even 0) before Home's area has loaded.
    func siriDialog(hasHome: Bool, nearestDistance: String?) -> String {
        guard hasHome else { return "Set a Home location in Flock Surveillance settings first." }
        guard hasLoaded else {
            return "Mapped pins near Home haven't loaded yet. Open Flock Surveillance to load them."
        }
        var dialog = count == 1
            ? "There is 1 mapped pin within a mile of Home."
            : "There are \(count) mapped pins within a mile of Home."
        if let nearestDistance {
            dialog += " The nearest is \(nearestDistance) away."
        }
        return dialog
    }
}

/// App Group helpers shared by the app and the widget extension so the
/// interactive refresh control can recompute nearby counts without opening
/// the main process.
enum WidgetSnapshotStore {
    static let appGroupID = AppIdentity.appGroupID
    static let nearbyCountKey = "nearbyCount"
    static let nearestMetersKey = "nearestMeters"
    static let homeLatKey = "homeLatitude"
    static let homeLonKey = "homeLongitude"
    static let updatedAtKey = "updatedAt"
    /// Set once a fetch has covered the area around Home; removed when the cache or Home changes.
    static let hasLoadedNearbyKey = "hasLoadedNearby"
    static let cameraPointsKey = "widgetCameraPoints"
    static let radiusMeters: CLLocationDistance = 1609.34

    struct CameraPoint: Codable, Sendable {
        let latitude: Double
        let longitude: Double
    }

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    static func homeCoordinate() -> CLLocationCoordinate2D? {
        guard let defaults,
              defaults.object(forKey: homeLatKey) != nil,
              defaults.object(forKey: homeLonKey) != nil
        else { return nil }
        return CLLocationCoordinate2D(
            latitude: defaults.double(forKey: homeLatKey),
            longitude: defaults.double(forKey: homeLonKey)
        )
    }

    /// Persist a compact set of points near Home so the widget can refresh offline.
    static func writeCameraPoints(_ points: [CameraPoint]) {
        guard let defaults else { return }
        if let data = try? JSONEncoder().encode(points) {
            defaults.set(data, forKey: cameraPointsKey)
        }
    }

    static func clearCameraPoints() {
        defaults?.removeObject(forKey: cameraPointsKey)
    }

    static func writeNearbySnapshot(count: Int, nearestMeters: Double?) {
        guard let defaults else { return }
        defaults.set(count, forKey: nearbyCountKey)
        defaults.set(nearestMeters ?? -1, forKey: nearestMetersKey)
        defaults.set(Date().timeIntervalSince1970, forKey: updatedAtKey)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Successful fetches since the cache was last cleared, as [south, west, north, east] boxes.
    /// Kept so loads of neighbouring grid cells add up around Home.
    static let loadedRegionsKey = "nearbyLoadedRegions"
    /// One-time: snapshots saved before load tracking existed may count saved pins as loaded.
    static let loadTrackingMigratedKey = "nearbyLoadTrackingMigrated"
    static let maxStoredLoadedRegions = 200

    static func clearNearbySnapshot() {
        guard let defaults else { return }
        for key in [nearbyCountKey, nearestMetersKey, updatedAtKey, hasLoadedNearbyKey, loadedRegionsKey] {
            defaults.removeObject(forKey: key)
        }
        clearCameraPoints()
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func markNearbyLoaded() {
        defaults?.set(true, forKey: hasLoadedNearbyKey)
    }

    /// Home moved: the count, nearest distance and load flag all belonged to the old Home.
    /// Areas already fetched stay recorded; they describe the map, not Home.
    static func forgetNearbyLoaded() {
        guard let defaults else { return }
        for key in [nearbyCountKey, nearestMetersKey, updatedAtKey, hasLoadedNearbyKey] {
            defaults.removeObject(forKey: key)
        }
    }

    static func recordLoadedRegion(_ region: MKCoordinateRegion) {
        guard let defaults else { return }
        let box = Self.box(for: region)
        var boxes = loadedRegionBoxes()
        guard !boxes.contains(box) else { return }
        boxes.append(box)
        if boxes.count > maxStoredLoadedRegions {
            boxes.removeFirst(boxes.count - maxStoredLoadedRegions)
        }
        defaults.set(boxes, forKey: loadedRegionsKey)
    }

    /// True when the recorded successful fetches together cover all of the given area.
    static func loadedRegionsCover(_ area: MKCoordinateRegion) -> Bool {
        let tolerance = 1e-5
        var uncovered = [Self.box(for: area)]
        for loaded in loadedRegionBoxes() {
            let expanded = [
                loaded[0] - tolerance, loaded[1] - tolerance,
                loaded[2] + tolerance, loaded[3] + tolerance
            ]
            uncovered = uncovered.flatMap { Self.subtract(expanded, from: $0) }
            if uncovered.isEmpty { return true }
        }
        return uncovered.isEmpty
    }

    private static func loadedRegionBoxes() -> [[Double]] {
        (defaults?.array(forKey: loadedRegionsKey) as? [[Double]])?.filter { $0.count == 4 } ?? []
    }

    private static func box(for region: MKCoordinateRegion) -> [Double] {
        let latHalf = abs(region.span.latitudeDelta) / 2
        let lonHalf = abs(region.span.longitudeDelta) / 2
        return [
            region.center.latitude - latHalf, region.center.longitude - lonHalf,
            region.center.latitude + latHalf, region.center.longitude + lonHalf
        ]
    }

    /// Parts of one box not inside the cut box. Boxes are [south, west, north, east].
    private static func subtract(_ cut: [Double], from box: [Double]) -> [[Double]] {
        let south = max(box[0], cut[0]), west = max(box[1], cut[1])
        let north = min(box[2], cut[2]), east = min(box[3], cut[3])
        guard south < north, west < east else { return [box] }
        var rest: [[Double]] = []
        if box[0] < south { rest.append([box[0], box[1], south, box[3]]) }
        if north < box[2] { rest.append([north, box[1], box[2], box[3]]) }
        if box[1] < west { rest.append([south, box[1], north, west]) }
        if east < box[3] { rest.append([south, east, north, box[3]]) }
        return rest
    }

    /// What the Home widget may show. Nothing counts as loaded until a fetch covered the area
    /// around Home. The one exception: on the first read after updating from a build without
    /// load tracking, saved pins (> 0) speak for themselves.
    static func nearbyDisplay() -> NearbyWidgetDisplay {
        let count = defaults?.integer(forKey: nearbyCountKey) ?? 0
        var hasLoaded = defaults?.bool(forKey: hasLoadedNearbyKey) ?? false
        if let defaults, !defaults.bool(forKey: loadTrackingMigratedKey) {
            defaults.set(true, forKey: loadTrackingMigratedKey)
            if count > 0 { hasLoaded = true }
        }
        return NearbyWidgetDisplay(count: count, hasLoaded: hasLoaded)
    }

    /// Recompute 1 mi nearby count from the last App Group camera points + Home.
    @discardableResult
    static func recomputeNearbyFromHome() -> (count: Int, nearestMeters: Double?) {
        guard let defaults, let home = homeCoordinate() else {
            return (0, nil)
        }
        let points: [CameraPoint]
        if let data = defaults.data(forKey: cameraPointsKey),
           let decoded = try? JSONDecoder().decode([CameraPoint].self, from: data)
        {
            points = decoded
        } else {
            points = []
        }

        let origin = CLLocation(latitude: home.latitude, longitude: home.longitude)
        let nearby = points
            .map { point -> CLLocationDistance in
                CLLocation(latitude: point.latitude, longitude: point.longitude)
                    .distance(from: origin)
            }
            .filter { $0 <= radiusMeters }
            .sorted()

        let nearest = nearby.first
        writeNearbySnapshot(count: nearby.count, nearestMeters: nearest)
        return (nearby.count, nearest)
    }
}
