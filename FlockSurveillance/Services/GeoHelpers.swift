import CoreLocation
import Foundation
import MapKit

enum GeoHelpers {
    /// Roughly a metro-sized Overpass bbox — larger requests frequently timeout or return empty.
    static let maxQuerySpanDegrees: Double = 0.45
    /// Above this, we stop tiling the full viewport and ask the user to zoom in.
    static let maxTileableSpanDegrees: Double = 2.4
    static let maxTilesPerFetch = 9

    static func cameras(
        in region: MKCoordinateRegion,
        from cameras: [ALPRCamera],
        filter: CameraFilter = .all
    ) -> [ALPRCamera] {
        let latMin = region.center.latitude - region.span.latitudeDelta / 2
        let latMax = region.center.latitude + region.span.latitudeDelta / 2
        let lonMin = region.center.longitude - region.span.longitudeDelta / 2
        let lonMax = region.center.longitude + region.span.longitudeDelta / 2

        let base: [ALPRCamera]
        switch filter {
        case .all: base = cameras
        case .flockOnly: base = cameras.filter(\.isFlock)
        }

        return base.filter {
            $0.latitude >= latMin && $0.latitude <= latMax &&
            $0.longitude >= lonMin && $0.longitude <= lonMax
        }
    }

    static func clusters(
        for filter: CameraFilter,
        in region: MKCoordinateRegion,
        from cameras: [ALPRCamera]
    ) -> [CameraCluster] {
        let inView = Self.cameras(in: region, from: cameras, filter: filter)
        let span = max(region.span.latitudeDelta, region.span.longitudeDelta)
        // Larger cells when zoomed out so markers spread across cities instead of one mega-pin.
        let cellSize = max(span / 12, 0.0008)
        var buckets: [String: [ALPRCamera]] = [:]

        for camera in inView {
            let latBucket = Int((camera.latitude / cellSize).rounded(.down))
            let lonBucket = Int((camera.longitude / cellSize).rounded(.down))
            let key = "\(latBucket):\(lonBucket)"
            buckets[key, default: []].append(camera)
        }

        return buckets.compactMap { key, group in
            guard !group.isEmpty else { return nil }
            let lat = group.map(\.latitude).reduce(0, +) / Double(group.count)
            let lon = group.map(\.longitude).reduce(0, +) / Double(group.count)
            let flockCount = group.filter(\.isFlock).count
            return CameraCluster(
                id: key,
                coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                cameras: group,
                isFlockDominant: flockCount >= group.count - flockCount
            )
        }
    }

    static func relativeFreshness(from date: Date?, now: Date = .now) -> String? {
        guard let date else { return nil }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Updated just now" }
        if seconds < 3600 {
            let minutes = Int(seconds / 60)
            return "Updated \(minutes)m ago"
        }
        if seconds < 86_400 {
            let hours = Int(seconds / 3600)
            return "Updated \(hours)h ago"
        }
        let days = Int(seconds / 86_400)
        return "Updated \(days)d ago"
    }

    static func mapRect(covering coordinates: [CLLocationCoordinate2D], paddingFactor: Double = 1.25) -> MKMapRect? {
        guard !coordinates.isEmpty else { return nil }
        var rect = MKMapRect.null
        for coordinate in coordinates {
            let point = MKMapPoint(coordinate)
            let pointRect = MKMapRect(x: point.x, y: point.y, width: 0.1, height: 0.1)
            rect = rect.union(pointRect)
        }
        let padX = rect.size.width * (paddingFactor - 1) / 2
        let padY = rect.size.height * (paddingFactor - 1) / 2
        return rect.insetBy(dx: -max(padX, 200), dy: -max(padY, 200))
    }

    static func dominantSpan(_ region: MKCoordinateRegion) -> Double {
        max(region.span.latitudeDelta, region.span.longitudeDelta)
    }

    /// True when `coordinate` lies inside `region` (inclusive edges).
    static func region(_ region: MKCoordinateRegion, contains coordinate: CLLocationCoordinate2D) -> Bool {
        let latMin = region.center.latitude - region.span.latitudeDelta / 2
        let latMax = region.center.latitude + region.span.latitudeDelta / 2
        let lonMin = region.center.longitude - region.span.longitudeDelta / 2
        let lonMax = region.center.longitude + region.span.longitudeDelta / 2
        return coordinate.latitude >= latMin && coordinate.latitude <= latMax
            && coordinate.longitude >= lonMin && coordinate.longitude <= lonMax
    }

    /// True when `outer` covers all four edges of `inner` (with tolerance for float/grid rounding).
    static func region(_ outer: MKCoordinateRegion, covers inner: MKCoordinateRegion) -> Bool {
        let tolerance = 1e-5
        let outerLatHalf = abs(outer.span.latitudeDelta) / 2
        let outerLonHalf = abs(outer.span.longitudeDelta) / 2
        let innerLatHalf = abs(inner.span.latitudeDelta) / 2
        let innerLonHalf = abs(inner.span.longitudeDelta) / 2
        return inner.center.latitude - innerLatHalf >= outer.center.latitude - outerLatHalf - tolerance
            && inner.center.latitude + innerLatHalf <= outer.center.latitude + outerLatHalf + tolerance
            && inner.center.longitude - innerLonHalf >= outer.center.longitude - outerLonHalf - tolerance
            && inner.center.longitude + innerLonHalf <= outer.center.longitude + outerLonHalf + tolerance
    }

    /// Finite lat/lon in valid geographic range (rejects deep-link garbage).
    static func isValidMapCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        CLLocationCoordinate2DIsValid(coordinate)
            && coordinate.latitude >= -90 && coordinate.latitude <= 90
            && coordinate.longitude >= -180 && coordinate.longitude <= 180
    }

    /// Place Score may trust a Clear grade only after a successful fetch covering
    /// the pin has finished — not merely because a fetch was scheduled (`lastRegion`).
    static func placeScoreIsSettled(
        coordinate: CLLocationCoordinate2D,
        isLoading: Bool,
        lastFetchedRegion: MKCoordinateRegion?
    ) -> Bool {
        guard !isLoading, let region = lastFetchedRegion else { return false }
        return Self.region(region, contains: coordinate)
    }

    /// Publish / burn auto Place Score when we have nearby cameras or a settled Clear.
    static func shouldCommitPlaceScore(cameraCount: Int, settled: Bool) -> Bool {
        cameraCount > 0 || settled
    }

    /// Maximum age of a GPS fix eligible to auto-center the map at launch (rejects stale cached fixes).
    static let maxLaunchFixAge: TimeInterval = 60

    /// Where the map should jump once fresh GPS is known after launch, or nil to leave it alone.
    /// Memphis is only the placeholder until then; never move a map the user or a link has placed.
    static func launchRegion(
        location: CLLocation?,
        alreadyPlaced: Bool,
        positionedByUser: Bool,
        isPlacingReport: Bool = false,
        now: Date = .now
    ) -> MKCoordinateRegion? {
        guard let location,
              location.horizontalAccuracy >= 0,
              now.timeIntervalSince(location.timestamp) <= maxLaunchFixAge
        else { return nil }
        return launchRegion(
            userCoordinate: location.coordinate,
            alreadyPlaced: alreadyPlaced,
            positionedByUser: positionedByUser,
            isPlacingReport: isPlacingReport
        )
    }

    /// Where the map should jump once GPS is known after launch, or nil to leave it alone.
    /// Memphis is only the placeholder until then; never move a map the user or a link has placed,
    /// or one whose crosshair is being used to place a report.
    static func launchRegion(
        userCoordinate: CLLocationCoordinate2D?,
        alreadyPlaced: Bool,
        positionedByUser: Bool,
        isPlacingReport: Bool = false
    ) -> MKCoordinateRegion? {
        guard !alreadyPlaced, !positionedByUser, !isPlacingReport,
              let userCoordinate, isValidMapCoordinate(userCoordinate)
        else { return nil }
        return MKCoordinateRegion(
            center: userCoordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        )
    }

    static func isRegionTooLargeForFullFetch(_ region: MKCoordinateRegion) -> Bool {
        dominantSpan(region) > maxTileableSpanDegrees
    }

    /// Split a viewport into Overpass-safe tiles (≤ maxQuerySpanDegrees), capped at maxTilesPerFetch.
    /// - Parameter collapseContinental: When true (map pan/zoom), huge regions sample only the center tile.
    ///   When false (route analysis), keep tiling so long drives aren't under-fetched.
    static func queryTiles(
        for region: MKCoordinateRegion,
        collapseContinental: Bool = true,
        maxTiles: Int = maxTilesPerFetch
    ) -> [MKCoordinateRegion] {
        // Privacy: every tile is built from whole grid cells, so the bbox sent to
        // Overpass is a fixed coarse area — never centered on the user's GPS fix.
        let cells = gridCells(for: region)
        let latCells = cells.north - cells.south
        let lonCells = cells.east - cells.west

        if latCells <= maxCellsPerTile, lonCells <= maxCellsPerTile {
            return [gridRegion(south: cells.south, north: cells.north, west: cells.west, east: cells.east)]
        }

        if collapseContinental, dominantSpan(region) > maxTileableSpanDegrees {
            // Continental / country zooms: only sample the metro tile around the viewport center.
            let centerLat = Int(floor(region.center.latitude * overpassCellsPerDegree))
            let centerLon = Int(floor(region.center.longitude * overpassCellsPerDegree))
            let half = maxCellsPerTile / 2
            let south = clampLatCell(centerLat - half, length: maxCellsPerTile)
            return [
                gridRegion(
                    south: south,
                    north: south + maxCellsPerTile,
                    west: centerLon - half,
                    east: centerLon - half + maxCellsPerTile
                )
            ]
        }

        let maxAxisTiles = collapseContinental ? 3 : 6
        let latTiles = min(maxAxisTiles, max(1, Int(ceil(Double(latCells) / Double(maxCellsPerTile)))))
        let lonTiles = min(maxAxisTiles, max(1, Int(ceil(Double(lonCells) / Double(maxCellsPerTile)))))

        var tiles: [MKCoordinateRegion] = []
        for row in 0..<latTiles {
            for col in 0..<lonTiles {
                tiles.append(
                    gridRegion(
                        south: cells.south + latCells * row / latTiles,
                        north: cells.south + latCells * (row + 1) / latTiles,
                        west: cells.west + lonCells * col / lonTiles,
                        east: cells.west + lonCells * (col + 1) / lonTiles
                    )
                )
                if tiles.count >= maxTiles { return tiles }
            }
        }
        return tiles
    }

    /// Fixed Overpass request grid (~11 km of latitude per cell).
    static let overpassGridDegrees: Double = 1 / overpassCellsPerDegree
    private static let overpassCellsPerDegree: Double = 10
    /// Whole cells per tile axis that stay within `maxQuerySpanDegrees`.
    private static let maxCellsPerTile = Int(maxQuerySpanDegrees * overpassCellsPerDegree)

    /// Expand `region` outward to whole 0.1° grid cells (minimum one cell).
    /// Idempotent, so OverpassClient can apply it to already-tiled regions.
    static func snappedToOverpassGrid(_ region: MKCoordinateRegion) -> MKCoordinateRegion {
        let cells = gridCells(for: region)
        return gridRegion(south: cells.south, north: cells.north, west: cells.west, east: cells.east)
    }

    /// The exact bbox OverpassClient sends: snapped to the grid, edges rounded to whole cells
    /// so float noise from center ± span/2 never leaks into the query string.
    static func overpassBoundingBox(for region: MKCoordinateRegion) -> (south: Double, west: Double, north: Double, east: Double) {
        let cells = gridCells(for: region)
        return (
            Double(cells.south) / overpassCellsPerDegree,
            Double(cells.west) / overpassCellsPerDegree,
            Double(cells.north) / overpassCellsPerDegree,
            Double(cells.east) / overpassCellsPerDegree
        )
    }

    /// Integer cell indices (in tenths of a degree) covering `region`, expanded outward.
    private static func gridCells(for region: MKCoordinateRegion) -> (south: Int, north: Int, west: Int, east: Int) {
        // Epsilon keeps an already-snapped edge from rounding out by one cell.
        let epsilon = 1e-7
        let latHalf = abs(region.span.latitudeDelta) / 2
        let lonHalf = abs(region.span.longitudeDelta) / 2
        var south = Int(floor((region.center.latitude - latHalf) * overpassCellsPerDegree + epsilon))
        var north = Int(ceil((region.center.latitude + latHalf) * overpassCellsPerDegree - epsilon))
        let west = Int(floor((region.center.longitude - lonHalf) * overpassCellsPerDegree + epsilon))
        var east = Int(ceil((region.center.longitude + lonHalf) * overpassCellsPerDegree - epsilon))
        south = max(south, -900)
        north = min(north, 900)
        if north <= south {
            north = south + 1
            if north > 900 { north = 900; south = 899 }
        }
        if east <= west { east = west + 1 }
        return (south, north, west, east)
    }

    private static func clampLatCell(_ south: Int, length: Int) -> Int {
        min(max(south, -900), 900 - length)
    }

    private static func gridRegion(south: Int, north: Int, west: Int, east: Int) -> MKCoordinateRegion {
        let s = Double(south) / overpassCellsPerDegree, n = Double(north) / overpassCellsPerDegree
        let w = Double(west) / overpassCellsPerDegree, e = Double(east) / overpassCellsPerDegree
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (s + n) / 2, longitude: (w + e) / 2),
            span: MKCoordinateSpan(latitudeDelta: n - s, longitudeDelta: e - w)
        )
    }

    /// Bounding region of tiles that were actually queried — not the scheduled viewport.
    static func unionRegion(of regions: [MKCoordinateRegion]) -> MKCoordinateRegion? {
        guard !regions.isEmpty else { return nil }
        var minLat = Double.greatestFiniteMagnitude
        var maxLat = -Double.greatestFiniteMagnitude
        var minLon = Double.greatestFiniteMagnitude
        var maxLon = -Double.greatestFiniteMagnitude
        for region in regions {
            minLat = min(minLat, region.center.latitude - region.span.latitudeDelta / 2)
            maxLat = max(maxLat, region.center.latitude + region.span.latitudeDelta / 2)
            minLon = min(minLon, region.center.longitude - region.span.longitudeDelta / 2)
            maxLon = max(maxLon, region.center.longitude + region.span.longitudeDelta / 2)
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(
                latitude: (minLat + maxLat) / 2,
                longitude: (minLon + maxLon) / 2
            ),
            span: MKCoordinateSpan(
                latitudeDelta: max(maxLat - minLat, 0.01),
                longitudeDelta: max(maxLon - minLon, 0.01)
            )
        )
    }

    static func region(for route: MKRoute, padding: Double = 1.25) -> MKCoordinateRegion {
        var region = MKCoordinateRegion(route.polyline.boundingMapRect)
        region.span.latitudeDelta = max(region.span.latitudeDelta * padding, 0.02)
        region.span.longitudeDelta = max(region.span.longitudeDelta * padding, 0.02)
        return region
    }

    /// Bearing degrees (0–360) from OSM direction tags, if parseable.
    static func directionDegrees(from raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let value = Double(raw) {
            return (value.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        }
        let cardinals: [String: Double] = [
            "n": 0, "nne": 22.5, "ne": 45, "ene": 67.5,
            "e": 90, "ese": 112.5, "se": 135, "sse": 157.5,
            "s": 180, "ssw": 202.5, "sw": 225, "wsw": 247.5,
            "w": 270, "wnw": 292.5, "nw": 315, "nnw": 337.5
        ]
        return cardinals[raw.lowercased()]
    }

    /// Wedge polygon for a camera FOV cone (bearing center, half-angle, radius meters).
    static func fovPolygon(
        center: CLLocationCoordinate2D,
        bearingDegrees: Double,
        halfAngleDegrees: Double = 35,
        radiusMeters: CLLocationDistance = 90,
        samples: Int = 12
    ) -> [CLLocationCoordinate2D] {
        var coords = [center]
        let start = bearingDegrees - halfAngleDegrees
        let end = bearingDegrees + halfAngleDegrees
        for index in 0...samples {
            let t = Double(index) / Double(samples)
            let bearing = start + (end - start) * t
            coords.append(destination(from: center, distanceMeters: radiusMeters, bearingDegrees: bearing))
        }
        coords.append(center)
        return coords
    }

    /// Initial great-circle bearing in degrees (0–360, 0 = north) from one point to another.
    static func bearing(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D) -> Double {
        let lat1 = from.latitude * .pi / 180
        let lat2 = to.latitude * .pi / 180
        let deltaLon = (to.longitude - from.longitude) * .pi / 180
        let y = sin(deltaLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(deltaLon)
        let degrees = atan2(y, x) * 180 / .pi
        return (degrees + 360).truncatingRemainder(dividingBy: 360)
    }

    static func destination(
        from coordinate: CLLocationCoordinate2D,
        distanceMeters: CLLocationDistance,
        bearingDegrees: Double
    ) -> CLLocationCoordinate2D {
        let earthRadius = 6_371_000.0
        let angular = distanceMeters / earthRadius
        let bearing = bearingDegrees * .pi / 180
        let lat1 = coordinate.latitude * .pi / 180
        let lon1 = coordinate.longitude * .pi / 180
        let lat2 = asin(sin(lat1) * cos(angular) + cos(lat1) * sin(angular) * cos(bearing))
        let lon2 = lon1 + atan2(
            sin(bearing) * sin(angular) * cos(lat1),
            cos(angular) - sin(lat1) * sin(lat2)
        )
        return CLLocationCoordinate2D(latitude: lat2 * 180 / .pi, longitude: lon2 * 180 / .pi)
    }

    static func placeScore(
        cameras: [ALPRCamera],
        near coordinate: CLLocationCoordinate2D,
        radiusMeters: CLLocationDistance,
        isPersonal: Bool = true
    ) -> PlaceScore {
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let nearby = cameras.filter { $0.location.distance(from: origin) <= radiusMeters }
        let flock = nearby.filter(\.isFlock).count
        let radiusMiles = radiusMeters / 1609.34
        let areaSqMi = max(radiusMiles * radiusMiles * Double.pi, 0.01)
        let perSqMi = Double(nearby.count) / areaSqMi
        let density = PinDensity(count: nearby.count, scale: .nearPlace)
        let flockPercent: Int
        if nearby.isEmpty {
            flockPercent = 0
        } else {
            flockPercent = Int((Double(flock) / Double(nearby.count) * 100).rounded())
        }
        return PlaceScore(
            coordinate: coordinate,
            radiusMeters: radiusMeters,
            cameraCount: nearby.count,
            flockCount: flock,
            flockPercent: flockPercent,
            densityPerSquareMile: perSqMi,
            density: density,
            isPersonal: isPersonal
        )
    }

    /// Downtown Memphis — Mid-South fallback when GPS/Home are unknown.
    static let memphisCoordinate = CLLocationCoordinate2D(latitude: 35.1495, longitude: -90.0490)

    /// Olive Branch / DeSoto County (Stephen's home market).
    static let oliveBranchCoordinate = CLLocationCoordinate2D(latitude: 34.9618, longitude: -89.8295)

    /// Mid-South tiles seed first so Memphis/DeSoto feels dense before national warm-up.
    private static let midSouthSeedMetros: [(name: String, coordinate: CLLocationCoordinate2D)] = [
        ("Memphis", memphisCoordinate),
        ("Olive Branch", oliveBranchCoordinate),
        ("Southaven", CLLocationCoordinate2D(latitude: 34.9890, longitude: -90.0126)),
        ("Germantown", CLLocationCoordinate2D(latitude: 35.0868, longitude: -89.8101)),
        ("Bartlett", CLLocationCoordinate2D(latitude: 35.2045, longitude: -89.8740)),
        ("Collierville", CLLocationCoordinate2D(latitude: 35.0420, longitude: -89.6645)),
        ("West Memphis", CLLocationCoordinate2D(latitude: 35.1465, longitude: -90.1845)),
        ("Horn Lake", CLLocationCoordinate2D(latitude: 34.9554, longitude: -90.0348)),
        ("Cordova", CLLocationCoordinate2D(latitude: 35.1556, longitude: -89.7762)),
        ("Hernando", CLLocationCoordinate2D(latitude: 34.8237, longitude: -89.9937))
    ]

    /// Major US metros to warm the local cache so zoomed-out maps aren't a single-city island.
    /// Mid-South tiles are first so local density wins the early seed budget.
    static let seedMetros: [(name: String, coordinate: CLLocationCoordinate2D)] =
        midSouthSeedMetros + [
            ("Nashville", CLLocationCoordinate2D(latitude: 36.1627, longitude: -86.7816)),
            ("Atlanta", CLLocationCoordinate2D(latitude: 33.7490, longitude: -84.3880)),
            ("Little Rock", CLLocationCoordinate2D(latitude: 34.7465, longitude: -92.2896)),
            ("Birmingham", CLLocationCoordinate2D(latitude: 33.5186, longitude: -86.8104)),
            ("Jackson MS", CLLocationCoordinate2D(latitude: 32.2988, longitude: -90.1848)),
            ("Los Angeles", CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)),
            ("New York", CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)),
            ("Chicago", CLLocationCoordinate2D(latitude: 41.8781, longitude: -87.6298)),
            ("Houston", CLLocationCoordinate2D(latitude: 29.7604, longitude: -95.3698)),
            ("Phoenix", CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)),
            ("Philadelphia", CLLocationCoordinate2D(latitude: 39.9526, longitude: -75.1652)),
            ("Dallas", CLLocationCoordinate2D(latitude: 32.7767, longitude: -96.7970)),
            ("San Francisco", CLLocationCoordinate2D(latitude: 37.7749, longitude: -122.4194)),
            ("Seattle", CLLocationCoordinate2D(latitude: 47.6062, longitude: -122.3321)),
            ("Denver", CLLocationCoordinate2D(latitude: 39.7392, longitude: -104.9903)),
            ("Washington DC", CLLocationCoordinate2D(latitude: 38.9072, longitude: -77.0369)),
            ("Boston", CLLocationCoordinate2D(latitude: 42.3601, longitude: -71.0589)),
            ("Miami", CLLocationCoordinate2D(latitude: 25.7617, longitude: -80.1918)),
            ("Detroit", CLLocationCoordinate2D(latitude: 42.3314, longitude: -83.0458)),
            ("Minneapolis", CLLocationCoordinate2D(latitude: 44.9778, longitude: -93.2650)),
            ("Las Vegas", CLLocationCoordinate2D(latitude: 36.1699, longitude: -115.1398)),
            ("Portland", CLLocationCoordinate2D(latitude: 45.5152, longitude: -122.6784)),
            ("Charlotte", CLLocationCoordinate2D(latitude: 35.2271, longitude: -80.8431)),
            ("Austin", CLLocationCoordinate2D(latitude: 30.2672, longitude: -97.7431)),
            ("San Diego", CLLocationCoordinate2D(latitude: 32.7157, longitude: -117.1611)),
            ("Orlando", CLLocationCoordinate2D(latitude: 28.5383, longitude: -81.3792)),
            ("Kansas City", CLLocationCoordinate2D(latitude: 39.0997, longitude: -94.5786))
        ]

    static func seedRegion(for coordinate: CLLocationCoordinate2D) -> MKCoordinateRegion {
        // Slightly tighter Mid-South tiles stack denser without over-fetching.
        let isMidSouth = midSouthSeedMetros.contains {
            abs($0.coordinate.latitude - coordinate.latitude) < 0.02
                && abs($0.coordinate.longitude - coordinate.longitude) < 0.02
        }
        let delta: CLLocationDegrees = isMidSouth ? 0.18 : 0.28
        return MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: delta, longitudeDelta: delta)
        )
    }

    /// Rank seed metros by how many cached cameras fall in each metro tile.
    static func cityRankings(from cameras: [ALPRCamera], limit: Int = 5) -> [CityRanking] {
        let ranked = seedMetros.compactMap { metro -> CityRanking? in
            let region = seedRegion(for: metro.coordinate)
            let count = Self.cameras(in: region, from: cameras).count
            guard count > 0 else { return nil }
            return CityRanking(name: metro.name, coordinate: metro.coordinate, cameraCount: count)
        }
        .sorted { $0.cameraCount > $1.cameraCount }
        return Array(ranked.prefix(limit))
    }
}

struct CityRanking: Identifiable, Hashable {
    var id: String { name }
    let name: String
    let coordinate: CLLocationCoordinate2D
    let cameraCount: Int

    var subtitle: String {
        cameraCount == 1 ? "1 mapped pin" : "\(cameraCount) mapped pins"
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(cameraCount)
    }

    static func == (lhs: CityRanking, rhs: CityRanking) -> Bool {
        lhs.name == rhs.name && lhs.cameraCount == rhs.cameraCount
    }
}

struct PlaceScore: Identifiable, Equatable, Hashable {
    var id: String {
        String(format: "%.4f:%.4f:%.0f:%d", coordinate.latitude, coordinate.longitude, radiusMeters, cameraCount)
    }

    let coordinate: CLLocationCoordinate2D
    let radiusMeters: CLLocationDistance
    let cameraCount: Int
    let flockCount: Int
    let flockPercent: Int
    let densityPerSquareMile: Double
    /// Place Score grade — the shared `PinDensity` ladder, never a separate scale.
    let density: PinDensity
    /// True when the pin is live GPS or saved Home — never a map-center / metro preview.
    var isPersonal: Bool = true

    var radiusMilesLabel: String {
        let miles = radiusMeters / 1609.34
        if miles < 1.05 { return "1 mi" }
        return String(format: "%.0f mi", miles)
    }

    /// Honest headline: "Your block…" only for GPS/Home; otherwise "This area…"
    var headline: String {
        let subject = isPersonal ? "Your block" : "This area"
        switch density {
        case .clear: return "\(subject) looks clear"
        case .light: return "\(subject) has light mapped pins"
        case .moderate: return "\(subject) has moderate mapped pins"
        case .heavy: return "\(subject) has heavy mapped pins"
        case .saturated: return "\(subject) is saturated with mapped pins"
        }
    }

    var grade: String { density.label }

    var cameraCountLabel: String {
        cameraCount == 1 ? "1 mapped pin" : "\(cameraCount) mapped pins"
    }

    /// Share of OSM-mapped pins tagged Flock — not camera coverage.
    var flockShareLine: String {
        "\(flockPercent)% of mapped pins are Flock"
    }

    var shareText: String {
        var lines = [
            AppIdentity.chromeMono,
            headline,
            "\(cameraCountLabel) within \(radiusMilesLabel) (\(flockCount) Flock)",
            flockShareLine,
            "Density: \(String(format: "%.1f", densityPerSquareMile)) / sq mi · Grade \(grade)",
            "Mapped OSM pin density near you.",
            "Mapped OSM pins — not a vendor feed.",
            MapHonestyCopy.chipLine
        ]
        lines.append(AppLinks.shareFooterHost)
        if let store = AppLinks.appStore {
            lines.append(store.absoluteString)
        }
        return lines.joined(separator: "\n")
    }

    var mapDeepLink: URL? {
        // ~100 m precision — enough to open the same block without sharing exact GPS.
        AppIdentity.mapURL(lat: coordinate.latitude, lon: coordinate.longitude)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: PlaceScore, rhs: PlaceScore) -> Bool {
        lhs.id == rhs.id
    }
}

/// What to tell someone who asked for a Place Score that can't be shown yet. Derived from live
/// fetch state, so a request replaced by a newer fetch still ends instead of checking forever.
enum PlaceScoreNotice: Equatable {
    case checking
    case noData

    var text: String {
        switch self {
        case .checking: return "Checking for mapped pins here…"
        case .noData: return "No pin data for this spot right now, so there's no score yet. Tap Place score to try again."
        }
    }

    /// Nil when there is no request waiting, the app asked on its own, or the score can be shown.
    static func make(
        hasPendingRequest: Bool,
        isAutomatic: Bool,
        hasScore: Bool,
        isSettled: Bool,
        isFetching: Bool
    ) -> PlaceScoreNotice? {
        guard hasPendingRequest, !isAutomatic, !hasScore, !isSettled else { return nil }
        return isFetching ? .checking : .noData
    }
}

/// Whether the map needs a fetch for its own viewport, given what is loaded and in flight.
enum ViewportReload: Equatable {
    case none
    case now
    /// Scheduling now would replace an in-flight Place Score fetch; reload once it finishes.
    case afterScore

    /// - Parameter active: Region of the pending or running fetch, nil when idle.
    static func decide(
        viewport: MKCoordinateRegion,
        fetched: MKCoordinateRegion?,
        active: MKCoordinateRegion?,
        pendingScore: CLLocationCoordinate2D?
    ) -> ViewportReload {
        if let fetched, GeoHelpers.region(fetched, covers: viewport) { return .none }
        if let active {
            if GeoHelpers.region(active, covers: viewport) { return .none }
            if let pendingScore, GeoHelpers.region(active, contains: pendingScore) { return .afterScore }
        }
        return .now
    }
}
