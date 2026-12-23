import MapKit
import SwiftUI

struct SettingsView: View {
    @Environment(CameraRepository.self) private var repository
    @Environment(LocationManager.self) private var locationManager
    @Environment(ProximityRadar.self) private var radar
    @Environment(ReportStore.self) private var reportStore

    @AppStorage(AppPreferenceKey.soundsEnabled) private var soundsEnabled = true
    @AppStorage(AppPreferenceKey.showHeatDefault) private var showHeatDefault = true
    @AppStorage(AppPreferenceKey.defaultFilter) private var defaultFilterRaw = CameraFilter.all.rawValue
    @AppStorage(AppPreferenceKey.alertsEnabled) private var alertsEnabled = false
    @AppStorage(AppPreferenceKey.alertsFlockOnly) private var alertsFlockOnly = false
    @AppStorage(AppPreferenceKey.quietHoursEnabled) private var quietHoursEnabled = false
    @AppStorage(AppPreferenceKey.quietStartHour) private var quietStartHour = 22
    @AppStorage(AppPreferenceKey.quietEndHour) private var quietEndHour = 7

    /// Hold the shared engine so SwiftUI observes authorizationStatus changes.
    @State private var alertsEngine = AlertsEngine.shared
    @State private var homeQuery = ""
    @State private var homeSuggestions: [MKLocalSearchCompletion] = []
    @State private var workQuery = ""
    @State private var workSuggestions: [MKLocalSearchCompletion] = []
    @State private var addressField: AddressField = .home
    @FocusState private var focusedAddress: AddressField?
    @State private var completer = PlaceCompleter()
    @State private var homeStatus: String?
    @State private var workStatus: String?
    @State private var didClearCache = false
    @State private var selectedContribution: PendingReport?

    private enum AddressField {
        case home, work
    }

    private var homeCoordinate: CLLocationCoordinate2D? {
        WidgetBridge.homeCoordinate()
    }

    private var workCoordinate: CLLocationCoordinate2D? {
        WidgetBridge.workCoordinate()
    }

    private var alertsHaveAlways: Bool {
        alertsEngine.hasAlwaysAuthorization
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppTheme.background.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        OverwatchPageHeader(
                            eyebrow: AppIdentity.chromeEyebrow("GEAR"),
                            title: "Settings",
                            subtitle: "Tune Drive Mode, Home & Work for commute, and local cache."
                        )

                        SectionCard {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("PREFERENCES")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)

                                Toggle(isOn: Binding(
                                    get: { radar.hapticsEnabled },
                                    set: { radar.hapticsEnabled = $0 }
                                )) {
                                    labelRow("Proximity haptics", "Pulse near mapped pins — not plate reads")
                                }
                                .tint(AppTheme.accent)

                                Toggle(isOn: $soundsEnabled) {
                                    labelRow("Sounds", "Startup chime, toggle clicks and alert tones")
                                }
                                .tint(AppTheme.accent)

                                Toggle(isOn: $showHeatDefault) {
                                    labelRow("Pin-density heat by default", "Show density of mapped pins in view — not city coverage")
                                }
                                .tint(AppTheme.accent)

                                VStack(alignment: .leading, spacing: 8) {
                                    Text("Default filter")
                                        .font(AppTypography.rowTitle)
                                        .foregroundStyle(AppTheme.foreground)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Picker("Default filter", selection: $defaultFilterRaw) {
                                        ForEach(CameraFilter.allCases) { filter in
                                            Text(filter.title).tag(filter.rawValue)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                }
                            }
                        }

                        SectionCard {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("ALERTS")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)

                                Toggle(isOn: Binding(
                                    get: { alertsEnabled },
                                    set: { enabled in
                                        alertsEnabled = enabled
                                        Task { await alertsEngine.setEnabled(enabled) }
                                    }
                                )) {
                                    labelRow(
                                        "ALPR proximity alerts",
                                        "Notify when your phone is near mapped OSM pins — not plate-read alerts"
                                    )
                                }
                                .tint(AppTheme.accent)

                                if alertsEnabled {
                                    // Observe auth so the Always hint updates live.
                                    let _ = alertsEngine.authorizationStatus
                                    if !alertsHaveAlways {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text("Allow “Always” location access so alerts work in the background. Without it, alerts won’t fire with the app closed.")
                                                .font(AppTypography.rowSubtitle)
                                                .foregroundStyle(AppTheme.primary)
                                            Button {
                                                alertsEngine.requestAlwaysAccess()
                                            } label: {
                                                Text("Grant Always access")
                                                    .font(AppTypography.button)
                                                    .foregroundStyle(AppTheme.background)
                                                    .padding(.horizontal, 12)
                                                    .padding(.vertical, 8)
                                                    .background(AppTheme.primary)
                                                    .clipShape(Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }

                                    Toggle(isOn: Binding(
                                        get: { alertsFlockOnly },
                                        set: { value in
                                            alertsFlockOnly = value
                                            reseedAlerts()
                                        }
                                    )) {
                                        labelRow("Flock pins only", "Skip other ALPR manufacturers")
                                    }
                                    .tint(AppTheme.accent)

                                    Toggle(isOn: $quietHoursEnabled) {
                                        labelRow("Quiet hours", "Mute alerts during a nightly window")
                                    }
                                    .tint(AppTheme.accent)

                                    if quietHoursEnabled {
                                        HStack(spacing: 12) {
                                            quietHourPicker("From", selection: $quietStartHour)
                                            quietHourPicker("Until", selection: $quietEndHour)
                                        }
                                    }
                                }
                            }
                        }

                        SectionCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("HOME FOR WIDGET")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)

                                if let home = homeCoordinate {
                                    Text(String(format: "Current Home: %.4f, %.4f", home.latitude, home.longitude))
                                        .font(AppTypography.footer)
                                        .foregroundStyle(AppTheme.accent)
                                } else {
                                    Text("No Home set yet.")
                                        .font(AppTypography.footer)
                                        .foregroundStyle(AppTheme.mutedForeground)
                                }

                                Button {
                                    setHomeToCurrentLocation()
                                } label: {
                                    Label("Use current location", systemImage: "location.fill")
                                        .font(AppTypography.button)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .foregroundStyle(AppTheme.background)
                                        .background(AppTheme.primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                TextField("Search an address for Home", text: $homeQuery)
                                    .textInputAutocapitalization(.words)
                                    .focused($focusedAddress, equals: .home)
                                    .padding(12)
                                    .background(AppTheme.background.opacity(0.55))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(AppTheme.foreground)

                                if addressField == .home, !homeSuggestions.isEmpty {
                                    VStack(alignment: .leading, spacing: 0) {
                                        ForEach(Array(homeSuggestions.prefix(5).enumerated()), id: \.offset) { _, item in
                                            Button {
                                                Task { await selectHome(item) }
                                            } label: {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title)
                                                        .font(AppTypography.button)
                                                        .foregroundStyle(AppTheme.foreground)
                                                    Text(item.subtitle)
                                                        .font(AppTypography.rowSubtitle)
                                                        .foregroundStyle(AppTheme.mutedForeground)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.vertical, 8)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }

                                if let homeStatus {
                                    Text(homeStatus)
                                        .font(AppTypography.rowSubtitle)
                                        .foregroundStyle(AppTheme.accent)
                                }
                            }
                        }

                        SectionCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("WORK FOR COMMUTE")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)

                                if let work = workCoordinate {
                                    Text(String(format: "Current Work: %.4f, %.4f", work.latitude, work.longitude))
                                        .font(AppTypography.footer)
                                        .foregroundStyle(AppTheme.accent)
                                } else {
                                    Text("No Work set yet.")
                                        .font(AppTypography.footer)
                                        .foregroundStyle(AppTheme.mutedForeground)
                                }

                                Button {
                                    setWorkToCurrentLocation()
                                } label: {
                                    Label("Use current location", systemImage: "location.fill")
                                        .font(AppTypography.button)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .foregroundStyle(AppTheme.background)
                                        .background(AppTheme.primary)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)

                                TextField("Search an address for Work", text: $workQuery)
                                    .textInputAutocapitalization(.words)
                                    .focused($focusedAddress, equals: .work)
                                    .padding(12)
                                    .background(AppTheme.background.opacity(0.55))
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(AppTheme.foreground)

                                if addressField == .work, !workSuggestions.isEmpty {
                                    VStack(alignment: .leading, spacing: 0) {
                                        ForEach(Array(workSuggestions.prefix(5).enumerated()), id: \.offset) { _, item in
                                            Button {
                                                Task { await selectWork(item) }
                                            } label: {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.title)
                                                        .font(AppTypography.button)
                                                        .foregroundStyle(AppTheme.foreground)
                                                    Text(item.subtitle)
                                                        .font(AppTypography.rowSubtitle)
                                                        .foregroundStyle(AppTheme.mutedForeground)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.vertical, 8)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }

                                if let workStatus {
                                    Text(workStatus)
                                        .font(AppTypography.rowSubtitle)
                                        .foregroundStyle(AppTheme.accent)
                                }
                            }
                        }

                        SectionCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("YOUR CONTRIBUTIONS")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)

                                Text("Anonymous OSM notes you submitted from this device. We check open notes and refresh nearby when a camera lands.")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.mutedForeground)

                                HStack(spacing: 16) {
                                    contributionStat("Open", reportStore.openCount)
                                    contributionStat("Landed", reportStore.landedCount)
                                    contributionStat("Total", reportStore.reports.count)
                                }

                                if reportStore.reports.isEmpty {
                                    Text("No reports yet — tap the flag on the map to add coverage.")
                                        .font(AppTypography.footer)
                                        .foregroundStyle(AppTheme.mutedForeground)
                                } else {
                                    ForEach(reportStore.reports.prefix(12), id: \.id) { report in
                                        Button {
                                            selectedContribution = report
                                        } label: {
                                            HStack {
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(report.kind.rawValue)
                                                        .font(AppTypography.button)
                                                        .foregroundStyle(AppTheme.foreground)
                                                    Text(report.status.displayLabel)
                                                        .font(AppTypography.rowSubtitle)
                                                        .foregroundStyle(AppTheme.accent)
                                                }
                                                Spacer()
                                                Image(systemName: "chevron.right")
                                                    .font(AppTypography.rowSubtitle)
                                                    .foregroundStyle(AppTheme.mutedForeground)
                                            }
                                            .padding(.vertical, 6)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                Button {
                                    Task {
                                        await reportStore.verifyOpenReports(repository: repository, force: true)
                                    }
                                } label: {
                                    Label("Check open reports now", systemImage: "arrow.clockwise")
                                        .font(AppTypography.button)
                                        .foregroundStyle(AppTheme.accent)
                                }
                                .buttonStyle(.plain)
                                .disabled(reportStore.openCount == 0)
                            }
                        }

                        SectionCard {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("DATA")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)

                                Text("\(repository.cameras.count == 1 ? "1 mapped pin" : "\(repository.cameras.count) mapped pins") cached locally")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.foreground)

                                Button(role: .destructive) {
                                    repository.clearCache()
                                    didClearCache = true
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                } label: {
                                    Label("Clear mapped pin cache", systemImage: "trash")
                                        .font(AppTypography.button)
                                }

                                if didClearCache {
                                    Text("Local cache removed.")
                                        .font(AppTypography.rowSubtitle)
                                        .foregroundStyle(AppTheme.mutedForeground)
                                }
                            }
                        }

                        TipJarSection()

                        SectionCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("ABOUT")
                                    .font(AppTypography.sectionEyebrow)
                                    .tracking(0.8)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("This app maps three layers — none of them is a live plate read.")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                Text("Community poles: volunteer-mapped OpenStreetMap ALPR nodes (ODbL), including work documented by DeFlock. Incomplete by nature. A pin is a claim, not a guarantee.")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                Text("Agency records: public minutes and contracts — hardware and SaaS approvals. Mid-South cities in our research brief have not published official intersection lists.")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                Text("Unknown private: HOA and other private Flocks often never appear in official agency counts.")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                Text("Sources: OpenStreetMap; city and county minutes; Atlas of Surveillance (agency/vendor rows, which can lag); bundled FOIA Sharing Network from DeFlock Dane. This app does not store plate reads, does not invent a plate-read score, and cannot see a vendor network. Going around a mapped pin does not mean you are off the network. Not affiliated with Flock Safety.")
                                    .font(AppTypography.footer)
                                    .foregroundStyle(AppTheme.mutedForeground)
                                Link(MapHonestyCopy.osmAttribution, destination: MapHonestyCopy.osmCopyrightURL)
                                    .font(AppTypography.button)
                                    .foregroundStyle(AppTheme.accent)
                                Link("DeFlock project", destination: AppLinks.deFlockProject)
                                    .font(AppTypography.button)
                                    .foregroundStyle(AppTheme.accent)
                                Link("Support", destination: AppLinks.supportURL)
                                    .font(AppTypography.button)
                                    .foregroundStyle(AppTheme.accent)
                                Link("Privacy Policy", destination: AppLinks.privacyPolicyURL)
                                    .font(AppTypography.button)
                                    .foregroundStyle(AppTheme.accent)
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationBarHidden(true)
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneToolbar { dismissAddressKeyboard() }
            .onChange(of: focusedAddress) { _, value in
                if let value { addressField = value }
            }
            .onChange(of: homeQuery) { _, value in
                addressField = .home
                completer.query = value
            }
            .onChange(of: workQuery) { _, value in
                addressField = .work
                completer.query = value
            }
            .onChange(of: completer.results) { _, results in
                switch addressField {
                case .home: homeSuggestions = results
                case .work: workSuggestions = results
                }
            }
            .onAppear {
                if let location = locationManager.location {
                    completer.bias(to: location.coordinate)
                }
            }
            .sheet(item: $selectedContribution) { report in
                PendingReportDetailSheet(
                    report: report,
                    onCheckAgain: {
                        Task {
                            await reportStore.verifyOpenReports(repository: repository, force: true)
                        }
                    },
                    onFocusMap: {
                        let url = AppIdentity.mapURL(
                            lat: report.latitude,
                            lon: report.longitude,
                            fractionDigits: 5
                        )
                        NotificationCenter.default.post(
                            name: .flockDeepLink,
                            object: nil,
                            userInfo: ["url": url]
                        )
                    }
                )
                .presentationBackground(AppTheme.background)
            }
        }
    }

    private func contributionStat(_ label: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(AppTypography.statValue)
                .foregroundStyle(AppTheme.foreground)
            Text(label)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppTheme.mutedForeground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quietHourPicker(_ label: String, selection: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased())
                .font(AppTypography.sectionEyebrow)
                .tracking(0.8)
                .foregroundStyle(AppTheme.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
            Picker(label, selection: selection) {
                ForEach(0..<24, id: \.self) { hour in
                    Text(hourLabel(hour)).tag(hour)
                }
            }
            .pickerStyle(.menu)
            .tint(AppTheme.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hourLabel(_ hour: Int) -> String {
        let normalized = hour % 12 == 0 ? 12 : hour % 12
        return "\(normalized) \(hour < 12 ? "AM" : "PM")"
    }

    private func reseedAlerts() {
        AlertsEngine.shared.reseedFromLastKnownLocation()
    }

    private func labelRow(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(AppTypography.rowTitle)
                .foregroundStyle(AppTheme.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Text(subtitle)
                .font(AppTypography.rowSubtitle)
                .foregroundStyle(AppTheme.mutedForeground)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setHomeToCurrentLocation() {
        locationManager.start()
        guard let coordinate = locationManager.location?.coordinate else {
            homeStatus = "Location unavailable. Enable location access first."
            return
        }
        applyHome(coordinate, message: "Home set to current location.")
    }

    private func dismissAddressKeyboard() {
        focusedAddress = nil
        KeyboardDismiss.resign()
    }

    private func selectHome(_ completion: MKLocalSearchCompletion) async {
        dismissAddressKeyboard()
        homeQuery = completion.title
        homeSuggestions = []
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)
        do {
            let response = try await search.start()
            guard let coordinate = response.mapItems.first?.placemark.coordinate else {
                homeStatus = "Could not resolve that address."
                return
            }
            applyHome(coordinate, message: "Home set to \(completion.title).")
        } catch {
            homeStatus = error.localizedDescription
        }
    }

    private func applyHome(_ coordinate: CLLocationCoordinate2D, message: String) {
        WidgetBridge.setHomeCoordinate(coordinate)
        repository.refreshWidgetSnapshot()
        repository.republishAlertCandidates()
        homeStatus = message
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func setWorkToCurrentLocation() {
        locationManager.start()
        guard let coordinate = locationManager.location?.coordinate else {
            workStatus = "Location unavailable. Enable location access first."
            return
        }
        applyWork(coordinate, message: "Work set to current location.")
    }

    private func selectWork(_ completion: MKLocalSearchCompletion) async {
        dismissAddressKeyboard()
        workQuery = completion.title
        workSuggestions = []
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)
        do {
            let response = try await search.start()
            guard let coordinate = response.mapItems.first?.placemark.coordinate else {
                workStatus = "Could not resolve that address."
                return
            }
            applyWork(coordinate, message: "Work set to \(completion.title).")
        } catch {
            workStatus = error.localizedDescription
        }
    }

    private func applyWork(_ coordinate: CLLocationCoordinate2D, message: String) {
        WidgetBridge.setWorkCoordinate(coordinate)
        workStatus = message
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
