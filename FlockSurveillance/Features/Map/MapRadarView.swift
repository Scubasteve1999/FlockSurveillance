import AppIntents
import MapKit
import StoreKit
import SwiftUI
import UIKit

/// Equatable stand-in for `MKCoordinateRegion` (which isn't), so `onChange` can watch the viewport.
private struct RegionKey: Hashable {
    let lat: Double, lon: Double, spanLat: Double, spanLon: Double
    init(_ region: MKCoordinateRegion) {
        lat = region.center.latitude; lon = region.center.longitude
        spanLat = region.span.latitudeDelta; spanLon = region.span.longitudeDelta
    }
}

struct MapRadarView: View {
    @Environment(CameraRepository.self) private var repository
    @Environment(LocationManager.self) private var locationManager
    @Environment(ProximityRadar.self) private var radar
    @Environment(ReportStore.self) private var reportStore
    @Environment(\.requestReview) private var requestReview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(AppPreferenceKey.showHeatDefault) private var showHeatStored = true
    @AppStorage(AppPreferenceKey.showSensorAtlas) private var showSensorAtlasStored = false
    @AppStorage(AppPreferenceKey.showOliveBranchEntrances) private var showOliveBranchEntrancesStored = false
    @AppStorage(AppPreferenceKey.defaultFilter) private var defaultFilterRaw = CameraFilter.all.rawValue
    @AppStorage(AppPreferenceKey.watchModeEnabled) private var watchModeStored = false
    @AppStorage(AppPreferenceKey.hasAutoShownPlaceScore) private var hasAutoShownPlaceScore = false

    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: GeoHelpers.memphisCoordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
        )
    )
    @State private var lastSurveillanceLevel: SurveillanceLevel?
    /// Claimed once per app launch via `BootBannerGate` (not per view instance).
    @State private var showBootBanner = false
    /// One-time setup guard: the Map stays mounted across tab switches.
    @State private var didBootstrap = false
    /// True once the app has put the map somewhere on purpose (GPS at launch, a link, the
    /// location button), so a later GPS fix never yanks it away.
    @State private var didPlaceMap = false
    /// Fresh GPS coordinate held while report placement is active so it can't expire before cancel.
    @State private var heldLaunchCoordinate: CLLocationCoordinate2D?
    @State private var lastInWatchedZone = false
    @State private var visibleRegion: MKCoordinateRegion?
    /// Off-main viewport/proximity results; the only source for pin counts, clusters and nearest.
    @State private var snapshot = MapSnapshot.empty
    @State private var snapshotTask: Task<Void, Never>?
    @State private var snapshotGeneration = 0
    @State private var lastSnapshotUser: CLLocationCoordinate2D?
    @State private var filter: CameraFilter = AppPreferences.defaultFilter
    @State private var selectedCluster: CameraCluster?
    @State private var selectedSensor: PublicSensor?
    @State private var showHeat = AppPreferences.showHeatDefault
    @State private var showSensorAtlas = AppPreferences.showSensorAtlas
    @State private var sensorAtlasStore = SensorAtlasStore()
    @State private var showOliveBranchEntrances = AppPreferences.showOliveBranchEntrances
    @State private var entranceStore = OliveBranchEntranceStore()
    @State private var selectedEntranceSite: OliveBranchUniqueSite?
    /// Hold the shared engine so SwiftUI observes corridor enter/exit for the HUD.
    @State private var alertsEngine = AlertsEngine.shared
    @State private var pulsePhase = false
    @State private var placeScore: PlaceScore?
    @State private var placeScoreRadius: CLLocationDistance = 1609.34
    @State private var sharePayload: ShareActivityPayload?
    @State private var isPlacingReport = false
    @State private var reportTarget: ReportTarget?
    @State private var selectedPendingReport: PendingReport?
    @State private var cityRankings: [CityRanking] = []
    /// Recompute Place Score for this coordinate after the matching fetch settles.
    @State private var pendingScoreCoordinate: CLLocationCoordinate2D?
    /// When true, burn `hasAutoShownPlaceScore` only after pending score settles.
    @State private var pendingAutoShowBurn = false
    /// True if auto-show burned on Home before launch GPS recentered the map.
    @State private var autoShownBeforeLaunchPlacement = false
    /// The visible area still needs a fetch, held until the in-flight Place Score one finishes.
    @State private var reloadsViewportAfterScore = false
    /// True while the Map tab is on screen; keeps deferred reloads from firing behind other tabs.
    @State private var isMapVisible = false
    @State private var showARCameraSight = false
    @State private var showSharingNetwork = false
    /// Banner after auto-enabling Traffic cams in Madison / Milwaukee.
    @State private var sensorAtlasBanner: String?
    @State private var isAutoTogglingSensorAtlas = false
    /// Prevents re-entrant auto-enable before `onChange` clears the toggle flag.
    @State private var sensorAtlasAutoEnableInFlight = false
    @State private var sensorAtlasBannerDismissTask: Task<Void, Never>?
    @State private var entranceBanner: String?
    @State private var isAutoTogglingEntrances = false
    @State private var entranceAutoEnableInFlight = false
    @State private var entranceBannerDismissTask: Task<Void, Never>?
    /// City rankings strip is opt-in so Map first paint stays one status band + tools.
    @State private var showCityRankings = false

    private var locationDenied: Bool {
        let status = locationManager.authorizationStatus
        return status == .denied || status == .restricted
    }

    // Viewport and proximity math is computed off the main actor into `snapshot`
    // (see `requestSnapshot`); body only reads the published result.
    private var clusters: [ClusterSnapshot] { snapshot.clusters }

    private var camerasInViewCount: Int { snapshot.inViewCount }

    private var nearest: NearestSnapshot? { snapshot.nearest }

    /// Foreground proximity to a mapped ALPR pin and/or active corridor geofence state.
    private var inWatchedZone: Bool {
        let nearPin = (nearest?.meters ?? .infinity) <= AlertsEngine.regionRadius
        return nearPin || alertsEngine.isInsideWatchedZone
    }

    private var visibleSensors: [PublicSensor] {
        guard showSensorAtlas, let visibleRegion else { return [] }
        return sensorAtlasStore.sensors(in: visibleRegion)
    }

    private var visibleEntranceSites: [OliveBranchUniqueSite] {
        guard showOliveBranchEntrances, let visibleRegion else { return [] }
        return entranceStore.uniqueSites(in: visibleRegion)
    }

    private var coverageConfidence: CoverageConfidence {
        let hasViewportFetch: Bool = {
            guard let visible = visibleRegion,
                  let fetched = repository.lastFetchedRegion
            else { return false }
            return GeoHelpers.region(fetched, covers: visible)
        }()
        return CoverageConfidence.make(
            visibleCount: snapshot.inViewCount,
            facingPercent: snapshot.facingPercent,
            isLoading: repository.isLoading,
            isSeeding: repository.isSeeding,
            isServingStale: repository.isServingStale,
            lastError: repository.lastError,
            lastSuccessfulFetchAt: repository.lastSuccessfulFetchAt,
            hasViewportFetch: hasViewportFetch,
            isFetchPending: repository.isFetchPending,
            lastFetchFailed: repository.lastFetchFailed
        )
    }

    /// Answers a Place Score request that has no card to show yet.
    private var placeScoreNotice: PlaceScoreNotice? {
        PlaceScoreNotice.make(
            hasPendingRequest: pendingScoreCoordinate != nil,
            isAutomatic: pendingAutoShowBurn,
            hasScore: placeScore != nil,
            isSettled: pendingScoreCoordinate.map(repository.hasSettledFetch(covering:)) ?? false,
            isFetching: repository.isLoading || repository.isFetchPending
        )
    }

    private var surveillanceLevel: SurveillanceLevel {
        SurveillanceLevel.compute(
            visibleCount: camerasInViewCount,
            nearestMeters: nearest?.meters,
            inWatchedZone: inWatchedZone
        )
    }

    /// Keep repository sparse/seed hints. After a successful fetch with 0 pins in view, name the next tap.
    private var mapCoverageHint: String? {
        if let hint = repository.coverageHint { return hint }
        guard camerasInViewCount == 0,
              !locationDenied,
              !repository.isLoading,
              repository.lastSuccessfulFetchAt != nil
        else { return nil }
        return "Zoom into a city, or tap Report on the tool rail."
    }

    /// Lifecycle and state observers, split from `body` to keep the modifier chain type-checkable.
    private var trackedMap: some View {
        GeometryReader { geo in
            mapStack(size: geo.size)
        }
        .onAppear(perform: handleAppear)
        .onDisappear(perform: handleDisappear)
        .onChange(of: repository.cameras.count) { _, _ in handleCamerasCountChange() }
        .onChange(of: repository.isLoading) { _, loading in handleLoadingChange(loading) }
        .onChange(of: repository.isSeeding) { _, seeding in handleSeedingChange(seeding) }
        .onChange(of: nearest?.meters) { _, meters in handleNearestMetersChange(meters) }
        .onChange(of: inWatchedZone) { _, _ in handleWatchedZoneChange() }
        .onChange(of: SensorAtlasAutoPolicy.locationKey(locationManager.location?.coordinate)) { _, _ in
            handleLocationKeyChange()
        }
        .onChange(of: radar.watchModeEnabled) { _, enabled in handleWatchModeChange(enabled) }
        .onChange(of: isPlacingReport) { _, placing in handlePlacingReportChange(placing) }
        .onChange(of: showHeat) { _, value in showHeatStored = value }
        .onChange(of: showSensorAtlas) { _, value in handleSensorAtlasToggle(value) }
        .onChange(of: showOliveBranchEntrances) { _, value in handleEntranceToggle(value) }
        .onChange(of: filter) { _, value in
            defaultFilterRaw = value.rawValue
            requestSnapshot(immediately: true)
        }
        .onChange(of: visibleRegion.map(RegionKey.init)) { _, _ in requestSnapshot() }
        .onChange(of: repository.indexVersion) { _, _ in requestSnapshot() }
        .onChange(of: locationManager.location) { _, location in handleSnapshotLocation(location) }
    }

    var body: some View {
        trackedMap
        .onReceive(NotificationCenter.default.publisher(for: .flockPlaceScore)) { _ in
            PendingIntentActions.placeScoreRequested = false
            computePlaceScore()
        }
        .onReceive(NotificationCenter.default.publisher(for: .flockMapFocus)) { _ in
            applyPendingMapFocusIfNeeded()
        }
        .sheet(item: $selectedCluster) { cluster in
            CameraDetailSheet(cameras: cluster.cameras, userLocation: locationManager.location)
                .presentationBackground(AppTheme.background)
        }
        .sheet(item: $selectedSensor) { sensor in
            SensorDetailSheet(sensor: sensor, attribution: sensorAtlasStore.attribution)
                .presentationBackground(AppTheme.background)
        }
        .sheet(item: $selectedEntranceSite) { site in
            EntranceSiteDetailSheet(
                site: site,
                nearestPin: site.nearestOsmNode.flatMap { entranceStore.pin(id: $0) }
            )
            .presentationBackground(AppTheme.background)
        }
        .sheet(item: $sharePayload) { payload in
            ActivityShareView(items: payload.items)
                .id(payload.id)
        }
        .sheet(item: $reportTarget) { target in
            ReportCameraSheet(coordinate: target.coordinate) { _ in }
                .presentationBackground(AppTheme.background)
        }
        .sheet(item: $selectedPendingReport) { report in
            PendingReportDetailSheet(
                report: report,
                onCheckAgain: {
                    Task {
                        await reportStore.verifyOpenReports(repository: repository, force: true)
                    }
                }
            )
            .presentationBackground(AppTheme.background)
        }
        .fullScreenCover(isPresented: $showARCameraSight, onDismiss: reloadViewportIfNeeded) {
            ARCameraSightView()
        }
        .fullScreenCover(isPresented: $showSharingNetwork) {
            SharingNetworkView()
        }
    }

    @ViewBuilder
    private func mapStack(size: CGSize) -> some View {
        ZStack(alignment: .top) {
            AppTheme.background.ignoresSafeArea()
            MapKitSizeGate(size: size) { mapContent }
            if inWatchedZone || surveillanceLevel >= .high {
                OverwatchScanlines(intensity: surveillanceLevel == .critical ? 0.18 : 0.1)
                    .transition(.opacity)
            }
            if inWatchedZone {
                WatchedZoneEdgeAlert()
                    .transition(.opacity)
            }
            if isPlacingReport {
                Image(systemName: "plus.viewfinder")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(AppTheme.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .allowsHitTesting(false)
            }
            mapChrome
        }
    }

    private var mapChrome: some View {
        VStack(spacing: 10) {
            if showBootBanner {
                OverwatchBootBanner(
                    visibleCount: camerasInViewCount,
                    density: coverageConfidence.densityReading
                ) {
                    showBootBanner = false
                }
            }
            toolRail
            filterBar
            DataSourcePill()
                .padding(.horizontal, 16)
            if showSensorAtlas, let atlasError = sensorAtlasStore.loadError {
                Text(atlasError)
                    .font(AppTypography.footer.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let sensorAtlasBanner {
                SensorAtlasBanner(text: sensorAtlasBanner) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        self.sensorAtlasBanner = nil
                    }
                }
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if showOliveBranchEntrances, let entranceError = entranceStore.loadError {
                Text(entranceError)
                    .font(AppTypography.footer.weight(.semibold))
                    .foregroundStyle(AppTheme.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let entranceBanner {
                EntranceLayerBanner(text: entranceBanner) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        self.entranceBanner = nil
                    }
                }
                .padding(.horizontal, 16)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
            if showOliveBranchEntrances, entranceStore.loadError == nil {
                Text("Reconstructed city-limit crossings — not official 2022 Utility sites. No pin ≠ skipped entrance.")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppTheme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if locationDenied {
                LocationDeniedBanner()
            }
            Spacer()
            if isPlacingReport {
                reportPlacementBar
                    .padding(.horizontal, 16)
            }
            if !cityRankings.isEmpty, showCityRankings, placeScore == nil, placeScoreNotice == nil {
                CityRankingsStrip(rankings: cityRankings) { city in
                    focusAndScore(coordinate: city.coordinate)
                }
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let placeScore {
                PlaceScoreCard(
                    score: placeScore,
                    selectedRadiusMeters: placeScoreRadius,
                    onSelectRadius: { meters in
                        placeScoreRadius = meters
                        computePlaceScore()
                    },
                    onShare: { sharePlaceScore(placeScore) },
                    onClose: { dismissPlaceScore() }
                )
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let placeScoreNotice {
                PlaceScoreNoticeBanner(
                    notice: placeScoreNotice,
                    onRetry: placeScoreNotice == .noData ? { retryPendingPlaceScore() } : nil,
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) { dismissPlaceScore() }
                    }
                )
                .padding(.horizontal, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            RadarHUD(
                visibleCount: camerasInViewCount,
                nearestMeters: nearest?.meters,
                nearestLabel: nearest?.manufacturer,
                inWatchedZone: inWatchedZone,
                confidence: coverageConfidence,
                coverageHint: mapCoverageHint,
                errorMessage: repository.lastError,
                watchModeEnabled: radar.watchModeEnabled,
                // Place Score card carries the density reading while it's open.
                showsDensity: placeScore == nil,
                onToggleWatch: toggleWatchMode
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
        }
        .padding(.top, 8)
    }

    private func handleAppear() {
        isMapVisible = true
        locationManager.start()
        if !didBootstrap {
            didBootstrap = true
            if BootBannerGate.claim() { showBootBanner = true }
            showHeat = showHeatStored
            showSensorAtlas = showSensorAtlasStored
            showOliveBranchEntrances = showOliveBranchEntrancesStored
            filter = CameraFilter(rawValue: defaultFilterRaw) ?? .all
            radar.watchModeEnabled = watchModeStored
            Task { await sensorAtlasStore.loadIfNeeded() }
            Task { await entranceStore.loadIfNeeded() }
            bootstrapRegion()
        } else {
            reloadViewportIfNeeded()
        }
        startPulseIfNeeded()
        maybeAutoEnableSensorAtlas()
        maybeAutoEnableEntrances()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            maybeAutoShowPlaceScore()
        }
        cityRankings = GeoHelpers.cityRankings(from: repository.cameras)
        if PendingIntentActions.placeScoreRequested {
            PendingIntentActions.placeScoreRequested = false
            computePlaceScore()
        }
        applyPendingMapFocusIfNeeded()
        Task {
            await reportStore.verifyOpenReports(repository: repository)
        }
        lastInWatchedZone = inWatchedZone
        noteSurveillanceLevel()
    }

    /// Loads the visible area if nothing has, without replacing a Place Score fetch in flight.
    private func reloadViewportIfNeeded() {
        reloadsViewportAfterScore = false
        guard isMapVisible, !showARCameraSight, let region = visibleRegion else { return }
        let isFetching = repository.isLoading || repository.isFetchPending
        switch ViewportReload.decide(
            viewport: region,
            fetched: repository.lastFetchedRegion,
            active: isFetching ? repository.lastRegion : nil,
            pendingScore: pendingScoreCoordinate
        ) {
        case .none: break
        case .now: repository.scheduleFetch(for: region, delayNanoseconds: 100_000_000)
        case .afterScore: reloadsViewportAfterScore = true
        }
    }

    /// Recompute the snapshot off the main actor. Region/cache changes are debounced so a pan or a
    /// fetch burst builds once after it settles; filter changes and first loads go immediately.
    private func requestSnapshot(immediately: Bool = false) {
        snapshotTask?.cancel()
        snapshotGeneration &+= 1
        let generation = snapshotGeneration
        let index = repository.spatialIndex
        let region = visibleRegion
        let filter = filter
        let user = locationManager.location?.coordinate
        lastSnapshotUser = user
        let wait: UInt64 = immediately || snapshot.inViewCount == 0 && snapshot.clusters.isEmpty ? 0 : 200_000_000
        snapshotTask = Task {
            if wait > 0 { try? await Task.sleep(nanoseconds: wait) }
            guard !Task.isCancelled else { return }
            let built = await Task.detached(priority: .userInitiated) {
                MapSnapshotBuilder.build(index: index, region: region, filter: filter, user: user)
            }.value
            guard !Task.isCancelled, generation == snapshotGeneration else { return }
            snapshot = built
        }
    }

    /// Location ticks rebuild only on meaningful movement; the nearest lookup is cheap and
    /// proximity haptics want it fresh, so this skips the debounce.
    private func handleSnapshotLocation(_ location: CLLocation?) {
        if !didPlaceMap, bootstrapRegion() {
            maybeAutoShowPlaceScore()
        }
        guard let coordinate = location?.coordinate else { return }
        if let last = lastSnapshotUser,
           GeoDistance.meters(
               fromLatitude: last.latitude, longitude: last.longitude,
               toLatitude: coordinate.latitude, longitude: coordinate.longitude
           ) < 5 {
            return
        }
        requestSnapshot(immediately: true)
    }

    private func handleDisappear() {
        isMapVisible = false
        reloadsViewportAfterScore = false
        // The map stays mounted while hidden; stop the ambient pulse so it isn't animating off-screen.
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { pulsePhase = false }
        sensorAtlasBannerDismissTask?.cancel()
        sensorAtlasBannerDismissTask = nil
        entranceBannerDismissTask?.cancel()
        entranceBannerDismissTask = nil
    }

    private func handleCamerasCountChange() {
        cityRankings = GeoHelpers.cityRankings(from: repository.cameras)
        maybeAutoShowPlaceScore()
        refreshPendingScoreIfNeeded()
        noteSurveillanceLevel()
    }

    private func handleLoadingChange(_ loading: Bool) {
        if !loading {
            refreshPendingScoreIfNeeded(allowClear: true)
            if reloadsViewportAfterScore, isMapVisible, !showARCameraSight {
                reloadViewportIfNeeded()
            }
        }
    }

    private func handleSeedingChange(_ seeding: Bool) {
        if !seeding {
            maybeAutoShowPlaceScore()
            refreshPendingScoreIfNeeded(allowClear: true)
        }
    }

    private func handleNearestMetersChange(_ meters: CLLocationDistance?) {
        radar.update(userLocation: locationManager.location, nearestMeters: meters)
        noteSurveillanceLevel()
    }

    private func handleWatchedZoneChange() {
        let inside = inWatchedZone
        if inside, !lastInWatchedZone {
            OverwatchAudio.zoneEnter()
        } else if !inside, lastInWatchedZone {
            OverwatchAudio.zoneExit()
        }
        lastInWatchedZone = inside
        noteSurveillanceLevel()
        startPulseIfNeeded()
    }

    /// GPS that arrived mid-placement was held back; recenter now if the map is still unplaced.
    private func handlePlacingReportChange(_ placing: Bool) {
        if !placing, bootstrapRegion() {
            maybeAutoShowPlaceScore()
        }
    }

    private func handleLocationKeyChange() {
        bootstrapRegion()
        maybeAutoShowPlaceScore()
        maybeAutoEnableSensorAtlas()
        maybeAutoEnableEntrances()
    }

    private func handleWatchModeChange(_ enabled: Bool) {
        watchModeStored = enabled
        startPulseIfNeeded()
    }

    private func handleSensorAtlasToggle(_ value: Bool) {
        showSensorAtlasStored = value
        if value {
            Task { await sensorAtlasStore.loadIfNeeded() }
            if !isAutoTogglingSensorAtlas {
                AppPreferences.sensorAtlasSuppressedMetros =
                    SensorAtlasAutoPolicy.suppressedAfterManualOn(
                        current: AppPreferences.sensorAtlasSuppressedMetros
                    )
            }
        } else if !isAutoTogglingSensorAtlas {
            AppPreferences.sensorAtlasSuppressedMetros =
                SensorAtlasAutoPolicy.suppressedAfterManualOff(
                    current: AppPreferences.sensorAtlasSuppressedMetros,
                    coordinate: locationManager.location?.coordinate
                )
            sensorAtlasBanner = nil
            sensorAtlasBannerDismissTask?.cancel()
            sensorAtlasBannerDismissTask = nil
        }
        isAutoTogglingSensorAtlas = false
        sensorAtlasAutoEnableInFlight = false
    }

    private func handleEntranceToggle(_ value: Bool) {
        showOliveBranchEntrancesStored = value
        if value {
            Task { await entranceStore.loadIfNeeded() }
            if !isAutoTogglingEntrances {
                AppPreferences.oliveBranchEntrancesAutoSuppressed =
                    OliveBranchEntranceAutoPolicy.suppressedAfterManualOn(
                        current: AppPreferences.oliveBranchEntrancesAutoSuppressed
                    )
            }
        } else if !isAutoTogglingEntrances {
            AppPreferences.oliveBranchEntrancesAutoSuppressed =
                OliveBranchEntranceAutoPolicy.suppressedAfterManualOff(
                    current: AppPreferences.oliveBranchEntrancesAutoSuppressed
                )
            entranceBanner = nil
            entranceBannerDismissTask?.cancel()
            entranceBannerDismissTask = nil
        }
        isAutoTogglingEntrances = false
        entranceAutoEnableInFlight = false
    }

    private func noteSurveillanceLevel() {
        let next = surveillanceLevel
        OverwatchAudio.stingIfEnteringCritical(previous: lastSurveillanceLevel, current: next)
        lastSurveillanceLevel = next
    }

    private var mapContent: some View {
        Map(position: $position) {
            UserAnnotation()

            if radar.watchModeEnabled || inWatchedZone,
               let nearest,
               let user = locationManager.location?.coordinate {
                let hot = inWatchedZone
                MapCircle(center: user, radius: max(nearest.meters, 25))
                    .foregroundStyle(
                        (hot ? AppTheme.critical : AppTheme.primary)
                            .opacity(pulsePhase ? (hot ? 0.28 : 0.18) : (hot ? 0.12 : 0.08))
                    )
                MapCircle(center: user, radius: max(nearest.meters * 0.55, 18))
                    .foregroundStyle(
                        AppTheme.accent.opacity(pulsePhase ? (hot ? 0.22 : 0.16) : 0.06)
                    )
            }

            if showHeat {
                ForEach(clusters.prefix(80)) { cluster in
                    MapCircle(center: cluster.coordinate, radius: heatRadius(for: cluster.count))
                        .foregroundStyle(PinDensity(count: cluster.count, scale: .inView).color.opacity(0.14))
                }
            }

            ForEach(snapshot.fovPoints) { camera in
                if let degrees = camera.directionDegrees {
                    MapPolygon(
                        coordinates: GeoHelpers.fovPolygon(
                            center: CLLocationCoordinate2D(latitude: camera.latitude, longitude: camera.longitude),
                            bearingDegrees: degrees
                        )
                    )
                    .foregroundStyle(
                        (camera.isFlock ? AppTheme.flockMarker : AppTheme.otherMarker).opacity(0.22)
                    )
                }
            }

            ForEach(clusters.prefix(120)) { cluster in
                Annotation("", coordinate: cluster.coordinate, anchor: .center) {
                    Button {
                        selectedCluster = CameraCluster(
                            id: cluster.id,
                            coordinate: cluster.coordinate,
                            cameras: repository.cameras(withIDs: cluster.cameraIDs),
                            isFlockDominant: cluster.isFlockDominant
                        )
                    } label: {
                        CameraAnnotationView(count: cluster.count, isFlock: cluster.isFlockDominant)
                    }
                    .buttonStyle(.plain)
                }
            }

            ForEach(reportStore.activeMapReports, id: \.id) { report in
                Annotation("", coordinate: report.coordinate, anchor: .center) {
                    Button {
                        selectedPendingReport = report
                    } label: {
                        PendingReportAnnotationView()
                    }
                    .buttonStyle(.plain)
                }
            }

            if showSensorAtlas {
                ForEach(visibleSensors) { sensor in
                    Annotation("", coordinate: sensor.coordinate, anchor: .center) {
                        Button {
                            selectedSensor = sensor
                        } label: {
                            SensorAnnotationView()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if showOliveBranchEntrances {
                ForEach(visibleEntranceSites) { site in
                    Annotation("", coordinate: site.coordinate, anchor: .center) {
                        Button {
                            selectedEntranceSite = site
                        } label: {
                            EntranceSiteAnnotationView(site: site)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll, showsTraffic: false))
        .mapControls {
            MapCompass()
            MapScaleView()
        }
        .onMapCameraChange(frequency: .onEnd) { context in
            visibleRegion = context.region
            reloadsViewportAfterScore = false
            repository.scheduleFetch(for: context.region)
        }
        .ignoresSafeArea()
    }

    private var reportPlacementBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Report a pin")
                    .font(AppTypography.rowTitle.weight(.bold))
                    .foregroundStyle(AppTheme.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Pan so the crosshair is on the pin")
                    .font(AppTypography.rowSubtitle)
                    .foregroundStyle(AppTheme.mutedForeground)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button {
                guard let center = visibleRegion?.center else { return }
                reportTarget = ReportTarget(coordinate: center)
                // The user chose this spot; keep the map on it.
                didPlaceMap = true
                withAnimation(.easeInOut(duration: 0.25)) {
                    isPlacingReport = false
                }
            } label: {
                Text("Here")
                    .font(AppTypography.button.weight(.bold))
                    .foregroundStyle(AppTheme.background)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(AppTheme.primary)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(visibleRegion == nil)
            .opacity(visibleRegion == nil ? 0.45 : 1)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .stroke(AppTheme.border, lineWidth: 1)
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// Compact tool rail only — RadarHUD carries status; no second brand band.
    private var toolRail: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            HStack(spacing: 0) {
                headerRailButton(
                    systemName: "viewfinder",
                    tint: AppTheme.accent,
                    label: "AR Camera Sight"
                ) {
                    showARCameraSight = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                headerRailButton(
                    systemName: "point.3.connected.trianglepath.dotted",
                    tint: AppTheme.accent,
                    label: "Sharing network"
                ) {
                    showSharingNetwork = true
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                headerRailButton(
                    systemName: "flag.fill",
                    tint: isPlacingReport ? AppTheme.primary : AppTheme.accent,
                    label: "Report a pin"
                ) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        isPlacingReport.toggle()
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
                headerRailButton(
                    systemName: "gauge.with.dots.needle.67percent",
                    tint: placeScore == nil ? AppTheme.accent : AppTheme.primary,
                    label: "Place score"
                ) {
                    computePlaceScore()
                    Task {
                        _ = try? await IntentDonationManager.shared.donate(intent: CheckPlaceScoreIntent())
                    }
                }
                headerRailButton(
                    systemName: showHeat ? "circle.hexagongrid.fill" : "circle.hexagongrid",
                    tint: showHeat ? AppTheme.accent : AppTheme.mutedForeground,
                    label: showHeat ? "Hide mapped-pin density" : "Show mapped-pin density"
                ) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showHeat.toggle()
                    }
                }
                headerRailButton(
                    systemName: "location.fill",
                    tint: AppTheme.accent,
                    label: "Center on my location"
                ) {
                    didPlaceMap = true
                    withAnimation(.easeInOut(duration: 0.25)) {
                        position = .userLocation(fallback: .automatic)
                    }
                }
            }
            .padding(3)
            .background(AppTheme.card.opacity(0.92))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(AppTheme.border, lineWidth: 1))
        }
        .padding(.horizontal, 16)
    }

    private func headerRailButton(
        systemName: String,
        tint: Color,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CameraFilter.allCases) { item in
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                filter = item
                            }
                        } label: {
                            Text(item.title)
                                .mapFilterChip(isOn: filter == item, tint: AppTheme.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                        .accessibilityHint(
                            item == .flockOnly
                                ? "OpenStreetMap pins tagged Flock-branded. Not a Flock Safety affiliation."
                                : "All mapped ALPR pins"
                        )
                    }
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showSensorAtlas.toggle()
                        }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Text("Traffic cams")
                            .mapFilterChip(isOn: showSensorAtlas, tint: AppTheme.trafficSensorMarker)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showSensorAtlas ? "Hide municipal traffic cameras" : "Show municipal traffic cameras")

                    if !cityRankings.isEmpty {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showCityRankings.toggle()
                                if showCityRankings, placeScore != nil || placeScoreNotice != nil {
                                    dismissPlaceScore()
                                }
                            }
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        } label: {
                            Text("Metros")
                                .mapFilterChip(isOn: showCityRankings, tint: AppTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(showCityRankings ? "Hide city rankings" : "Show city rankings")
                    }
                }
            }
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showOliveBranchEntrances.toggle()
                }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Text("Gates")
                    .mapFilterChip(isOn: showOliveBranchEntrances, tint: AppTheme.entranceLayerMarker)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                showOliveBranchEntrances
                    ? "Hide reconstructed Olive Branch entranceways"
                    : "Show reconstructed Olive Branch entranceways"
            )
            Toggle(isOn: Binding(
                get: { radar.hapticsEnabled },
                set: { radar.hapticsEnabled = $0 }
            )) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.button)
            .tint(radar.hapticsEnabled ? AppTheme.accent : AppTheme.mutedForeground)
            .padding(.trailing, 4)
            .accessibilityLabel("Proximity haptics")
        }
        .padding(.horizontal, 16)
    }

    private func toggleWatchMode() {
        withAnimation(.easeInOut(duration: 0.25)) {
            radar.watchModeEnabled.toggle()
        }
        // Single owner of watch-toggle feedback: one haptic, plus one click when arming.
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if radar.watchModeEnabled { OverwatchAudio.armClick() }
    }

    private func startPulseIfNeeded() {
        guard radar.watchModeEnabled || inWatchedZone else {
            pulsePhase = false
            return
        }
        pulsePhase = false
        if reduceMotion {
            pulsePhase = true
            return
        }
        withAnimation(.easeInOut(duration: inWatchedZone ? 0.85 : 1.2).repeatForever(autoreverses: true)) {
            pulsePhase = true
        }
    }

    /// Opens on the user as soon as fresh GPS is known; Memphis is only the placeholder before that.
    /// Returns true when the map just recentered onto GPS.
    @discardableResult
    private func bootstrapRegion() -> Bool {
        if isPlacingReport,
           let deferred = GeoHelpers.launchRegion(
               location: locationManager.location,
               alreadyPlaced: didPlaceMap,
               positionedByUser: position.positionedByUser,
               isPlacingReport: false
           ) {
            heldLaunchCoordinate = deferred.center
        }
        let targetRegion = GeoHelpers.launchRegion(
            location: locationManager.location,
            alreadyPlaced: didPlaceMap,
            positionedByUser: position.positionedByUser,
            isPlacingReport: isPlacingReport
        ) ?? GeoHelpers.launchRegion(
            userCoordinate: heldLaunchCoordinate,
            alreadyPlaced: didPlaceMap,
            positionedByUser: position.positionedByUser,
            isPlacingReport: isPlacingReport
        )
        if !isPlacingReport {
            heldLaunchCoordinate = nil
        }
        if let region = targetRegion {
            let hadAutoShow = pendingAutoShowBurn || autoShownBeforeLaunchPlacement
            let hadManualPlaceScore = !hadAutoShow && (placeScore != nil || pendingScoreCoordinate != nil)
            didPlaceMap = true
            // Any pre-GPS Place Score belonged to Home, Memphis, or a stale fix — discard
            // auto-show so `maybeAutoShowPlaceScore` retries on GPS, and re-score manual requests.
            placeScore = nil
            pendingScoreCoordinate = nil
            pendingAutoShowBurn = false
            if autoShownBeforeLaunchPlacement {
                autoShownBeforeLaunchPlacement = false
                hasAutoShownPlaceScore = false
            }
            visibleRegion = region
            position = .region(region)
            if hadManualPlaceScore {
                presentScore(at: region.center, scheduleFetch: true)
            } else {
                repository.scheduleFetch(for: region, delayNanoseconds: 100_000_000)
            }
            return true
        } else if visibleRegion == nil {
            let region = MKCoordinateRegion(
                center: GeoHelpers.memphisCoordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
            )
            visibleRegion = region
            position = .region(region)
            repository.scheduleFetch(for: region, delayNanoseconds: 100_000_000)
        }
        return false
    }

    /// In Madison / Milwaukee, turn Traffic cams on by default — unless that metro was opted out.
    private func maybeAutoEnableSensorAtlas() {
        guard !sensorAtlasAutoEnableInFlight else { return }
        guard let metro = SensorAtlasAutoPolicy.shouldAutoEnable(
            layerAlreadyOn: showSensorAtlas,
            suppressedMetroNames: AppPreferences.sensorAtlasSuppressedMetros,
            coordinate: locationManager.location?.coordinate
        ) else { return }

        sensorAtlasAutoEnableInFlight = true
        Task { await sensorAtlasStore.loadIfNeeded() }
        isAutoTogglingSensorAtlas = true
        withAnimation(.easeInOut(duration: 0.25)) {
            showSensorAtlas = true
            sensorAtlasBanner = "\(metro.name) traffic cams on — public WisDOT CCTV, not ALPR. Tap a gold pin."
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        sensorAtlasBannerDismissTask?.cancel()
        let metroName = metro.name
        sensorAtlasBannerDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                if sensorAtlasBanner?.contains(metroName) == true {
                    sensorAtlasBanner = nil
                }
            }
        }
    }

    /// Near Olive Branch, turn the reconstructed entrance overlay on — unless the user opted out.
    private func maybeAutoEnableEntrances() {
        guard !entranceAutoEnableInFlight else { return }
        guard OliveBranchEntranceAutoPolicy.shouldAutoEnable(
            layerAlreadyOn: showOliveBranchEntrances,
            suppressed: AppPreferences.oliveBranchEntrancesAutoSuppressed,
            coordinate: locationManager.location?.coordinate
        ) else { return }

        entranceAutoEnableInFlight = true
        Task { await entranceStore.loadIfNeeded() }
        isAutoTogglingEntrances = true
        withAnimation(.easeInOut(duration: 0.25)) {
            showOliveBranchEntrances = true
            entranceBanner = "Olive Branch entranceways on — reconstructed crossings, not official Utility sites. Gaps have no mapped pin."
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        entranceBannerDismissTask?.cancel()
        entranceBannerDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                entranceBanner = nil
            }
        }
    }

    private func heatRadius(for count: Int) -> CLLocationDistance {
        switch count {
        case 1: return 90
        case 2...4: return 140
        default: return 200
        }
    }

    private func dismissPlaceScore() {
        let hadScore = placeScore != nil
        placeScore = nil
        pendingScoreCoordinate = nil
        pendingAutoShowBurn = false
        if hadScore {
            // The user closed a visible score: never bring it back on its own, including after the launch recenter.
            hasAutoShownPlaceScore = true
            autoShownBeforeLaunchPlacement = false
        }
    }

    private func computePlaceScore() {
        // Personal / map-center only — never invent Atlanta when nothing is known.
        guard let scoreCoordinate = locationManager.location?.coordinate
            ?? WidgetBridge.homeCoordinate()
            ?? visibleRegion?.center
        else { return }
        presentScore(at: scoreCoordinate, scheduleFetch: true)
    }

    private func retryPendingPlaceScore() {
        guard let coordinate = pendingScoreCoordinate else { return }
        presentScore(at: coordinate, scheduleFetch: true)
    }

    private func maybeAutoShowPlaceScore() {
        guard !hasAutoShownPlaceScore else { return }
        // Personal coordinate only — don't burn the wow on Atlanta/viewport.
        guard let coordinate = locationManager.location?.coordinate ?? WidgetBridge.homeCoordinate()
        else { return }

        let score = repository.placeScore(
            near: coordinate,
            radiusMeters: placeScoreRadius,
            isPersonal: isPersonalScoreCoordinate(coordinate)
        )
        let settled = repository.hasSettledFetch(covering: coordinate)

        // Kick off once; later calls only refresh / burn when data is ready.
        if pendingScoreCoordinate == nil, placeScore == nil {
            presentScore(
                at: coordinate,
                scheduleFetch: true,
                burnAutoShowWhenSettled: true
            )
        } else if pendingAutoShowBurn, score.cameraCount > 0 {
            withAnimation(.easeInOut(duration: 0.2)) {
                placeScore = score
            }
        }

        // Burn only when we have nearby cameras, or a settled fetch for this spot
        // confirmed a real Clear (not "scheduled region" or failed Overpass).
        if GeoHelpers.shouldCommitPlaceScore(cameraCount: score.cameraCount, settled: settled) {
            markAutoShowCommitted()
            withAnimation(.easeInOut(duration: 0.25)) {
                placeScore = score
            }
            if settled {
                pendingScoreCoordinate = nil
            }
        } else if placeScore?.cameraCount == 0 {
            // Hide optimistic false Clear while the covering fetch is still pending.
            placeScore = nil
        }
    }

    private func markAutoShowCommitted() {
        hasAutoShownPlaceScore = true
        pendingAutoShowBurn = false
        if !didPlaceMap {
            autoShownBeforeLaunchPlacement = true
        }
    }

    private func applyPendingMapFocusIfNeeded() {
        guard let coordinate = PendingIntentActions.mapFocusCoordinate else { return }
        PendingIntentActions.mapFocusCoordinate = nil
        presentScore(at: coordinate, scheduleFetch: true, moveCamera: true)
    }

    private func focusAndScore(coordinate: CLLocationCoordinate2D) {
        presentScore(at: coordinate, scheduleFetch: true, moveCamera: true)
    }

    private func presentScore(
        at coordinate: CLLocationCoordinate2D,
        scheduleFetch: Bool,
        moveCamera: Bool = false,
        burnAutoShowWhenSettled: Bool = false
    ) {
        let region = MKCoordinateRegion(
            center: coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
        )
        pendingScoreCoordinate = coordinate
        pendingAutoShowBurn = burnAutoShowWhenSettled
        if !burnAutoShowWhenSettled {
            autoShownBeforeLaunchPlacement = false
        }
        if moveCamera {
            didPlaceMap = true
            withAnimation(.easeInOut(duration: 0.35)) {
                position = .region(region)
                visibleRegion = region
            }
        }
        let score = repository.placeScore(
            near: coordinate,
            radiusMeters: placeScoreRadius,
            isPersonal: isPersonalScoreCoordinate(coordinate)
        )
        // Zero pins before a fetch covers this spot is unknown, not Clear. Hold the card;
        // `refreshPendingScoreIfNeeded` shows it once the fetch settles.
        let canShow = GeoHelpers.shouldCommitPlaceScore(
            cameraCount: score.cameraCount,
            settled: repository.hasSettledFetch(covering: coordinate)
        )
        withAnimation(.easeInOut(duration: 0.25)) {
            placeScore = canShow ? score : nil
        }
        if scheduleFetch {
            repository.scheduleFetch(for: region, delayNanoseconds: 100_000_000)
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func isPersonalScoreCoordinate(_ coordinate: CLLocationCoordinate2D) -> Bool {
        let pin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if let gps = locationManager.location, gps.distance(from: pin) < 200 {
            return true
        }
        if let home = WidgetBridge.homeCoordinate() {
            let origin = CLLocation(latitude: home.latitude, longitude: home.longitude)
            if origin.distance(from: pin) < 200 { return true }
        }
        return false
    }

    private func refreshPendingScoreIfNeeded(allowClear: Bool = false) {
        guard let coordinate = pendingScoreCoordinate else { return }
        let score = repository.placeScore(
            near: coordinate,
            radiusMeters: placeScoreRadius,
            isPersonal: isPersonalScoreCoordinate(coordinate)
        )
        let settled = repository.hasSettledFetch(covering: coordinate)

        if score.cameraCount > 0 {
            withAnimation(.easeInOut(duration: 0.2)) {
                placeScore = score
            }
            if pendingAutoShowBurn {
                markAutoShowCommitted()
            }
        }

        // Clear only after a successful covering fetch completes.
        guard allowClear, settled else {
            // Keep a zero-pin score pending: the loading change that follows publishes its Clear.
            if settled, score.cameraCount > 0 {
                pendingScoreCoordinate = nil
            }
            return
        }

        withAnimation(.easeInOut(duration: 0.2)) {
            placeScore = score
        }
        pendingScoreCoordinate = nil
        if pendingAutoShowBurn {
            markAutoShowCommitted()
        }
    }

    private func sharePlaceScore(_ score: PlaceScore) {
        Task { @MainActor in
            var items: [Any] = [score.shareText]
            if let image = ShareCardRenderer.placeScoreImage(score) {
                items.insert(image, at: 0)
            }
            if let link = score.mapDeepLink {
                items.append(link)
            }
            sharePayload = ShareActivityPayload(items: items)
            ReviewPrompter.recordHighSignalEvent(requestReview: requestReview)
        }
    }
}

private struct EntranceLayerBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "diamond.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(AppTheme.background)
                .padding(8)
                .background(AppTheme.entranceLayerMarker, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(text)
                .font(AppTypography.filterChip)
                .foregroundStyle(AppTheme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.mutedForeground)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(AppTheme.card.opacity(0.96), in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .stroke(AppTheme.entranceLayerMarker.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct PlaceScoreNoticeBanner: View {
    let notice: PlaceScoreNotice
    let onRetry: (() -> Void)?
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(notice.text)
                .font(AppTypography.filterChip)
                .foregroundStyle(AppTheme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if let onRetry {
                Button("Try again", action: onRetry)
                    .font(AppTypography.filterChip)
                    .foregroundStyle(AppTheme.accent)
                    .fixedSize()
                    .padding(.vertical, 4)
                    .buttonStyle(.plain)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.mutedForeground)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(AppTheme.card.opacity(0.96), in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .stroke(AppTheme.border, lineWidth: 1)
        )
    }
}

private struct SensorAtlasBanner: View {
    let text: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "video.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(AppTheme.background)
                .padding(8)
                .background(AppTheme.trafficSensorMarker, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(text)
                .font(AppTypography.filterChip)
                .foregroundStyle(AppTheme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(AppTheme.mutedForeground)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(AppTheme.card.opacity(0.96), in: RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cornerRadius, style: .continuous)
                .stroke(AppTheme.trafficSensorMarker.opacity(0.45), lineWidth: 1)
        )
    }
}

private struct ShareActivityPayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct ReportTarget: Identifiable {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D
}

private struct PendingReportAnnotationView: View {
    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(AppTheme.accent.opacity(0.9), style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                .background(Circle().fill(AppTheme.card.opacity(0.92)))
                .frame(width: 34, height: 34)
            Image(systemName: "flag.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(AppTheme.accent)
        }
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .accessibilityLabel("Pending camera report")
    }
}

private struct ActivityShareView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - Filter chip style

/// One style for every map filter chip (All ALPRs, Flock-branded pins, Traffic cams, Metros,
/// Gates): filterChip type, 14×8 padding, tint fill when on, bordered card when off.
private struct MapFilterChipStyle: ViewModifier {
    let isOn: Bool
    let tint: Color

    func body(content: Content) -> some View {
        content
            .font(AppTypography.filterChip)
            .foregroundStyle(isOn ? AppTheme.background : AppTheme.foreground)
            .multilineTextAlignment(.center)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isOn ? tint : AppTheme.card.opacity(0.92))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(AppTheme.border, lineWidth: isOn ? 0 : 1))
    }
}

private extension View {
    func mapFilterChip(isOn: Bool, tint: Color) -> some View {
        modifier(MapFilterChipStyle(isOn: isOn, tint: tint))
    }
}
