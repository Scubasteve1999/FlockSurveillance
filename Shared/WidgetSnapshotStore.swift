import CoreLocation
import Foundation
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

    static func clearNearbySnapshot() {
        guard let defaults else { return }
        for key in [nearbyCountKey, nearestMetersKey, updatedAtKey, hasLoadedNearbyKey] {
            defaults.removeObject(forKey: key)
        }
        clearCameraPoints()
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func markNearbyLoaded() {
        defaults?.set(true, forKey: hasLoadedNearbyKey)
    }

    static func forgetNearbyLoaded() {
        defaults?.removeObject(forKey: hasLoadedNearbyKey)
    }

    /// What the Home widget may show. A saved 0 only counts once the area around Home has loaded;
    /// saved pins speak for themselves (including snapshots from before the flag existed).
    static func nearbyDisplay() -> NearbyWidgetDisplay {
        let count = defaults?.integer(forKey: nearbyCountKey) ?? 0
        let hasLoaded = defaults?.bool(forKey: hasLoadedNearbyKey) ?? false
        return NearbyWidgetDisplay(count: count, hasLoaded: hasLoaded || count > 0)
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
