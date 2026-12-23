import AppIntents
import SwiftUI
import WidgetKit

struct NearbyCamerasEntry: TimelineEntry {
    let date: Date
    let display: NearbyWidgetDisplay
    let nearestMeters: Double?
    let hasHome: Bool
    let updatedAt: Date?
}

struct NearbyCamerasProvider: TimelineProvider {
    func placeholder(in context: Context) -> NearbyCamerasEntry {
        NearbyCamerasEntry(date: .now, display: .init(count: 12, hasLoaded: true), nearestMeters: 240, hasHome: true, updatedAt: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (NearbyCamerasEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NearbyCamerasEntry>) -> Void) {
        let entry = currentEntry()
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: .now) ?? .now.addingTimeInterval(1800)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func currentEntry() -> NearbyCamerasEntry {
        let defaults = UserDefaults(suiteName: AppIdentity.appGroupID)
        let hasHome = defaults?.object(forKey: "homeLatitude") != nil
        let display = WidgetSnapshotStore.nearbyDisplay()
        let nearest = defaults?.double(forKey: "nearestMeters") ?? -1
        let updated = defaults?.object(forKey: "updatedAt") as? TimeInterval
        return NearbyCamerasEntry(
            date: .now,
            display: display,
            nearestMeters: display.hasLoaded && nearest >= 0 ? nearest : nil,
            hasHome: hasHome,
            updatedAt: updated.map { Date(timeIntervalSince1970: $0) }
        )
    }
}

struct NearbyCamerasWidgetView: View {
    var entry: NearbyCamerasEntry
    @Environment(\.widgetFamily) private var family

    private var pinCountLabel: String {
        entry.display.count == 1 ? "1 pin" : "\(entry.display.count) pins"
    }

    private var inlineText: String {
        guard entry.hasHome else { return "Set Home in Settings" }
        guard let density = entry.display.density else {
            return [entry.display.countText, entry.display.inlineEmptyMessage].compactMap { $0 }.joined(separator: " · ")
        }
        return "\(pinCountLabel) · \(density.label)"
    }

    private var circularAccessibilityLabel: String {
        guard entry.hasHome else { return "Set Home in Settings" }
        return entry.display.emptyMessage ?? "\(pinCountLabel) mapped near Home"
    }

    var body: some View {
        switch family {
        case .accessoryCircular:
            accessoryCircular
        case .accessoryRectangular:
            accessoryRectangular
        case .accessoryInline:
            Text(inlineText)
                .widgetURL(AppIdentity.mapURL)
        default:
            systemView
        }
    }

    private var accessoryCircular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 11, weight: .semibold))
                if entry.hasHome {
                    Text(entry.display.countText)
                        .font(.system(size: 18, weight: .black))
                }
            }
        }
        .accessibilityLabel(circularAccessibilityLabel)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(AppIdentity.mapURL)
    }

    private var accessoryRectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(AppIdentity.chromeMono)
                .font(.system(size: 10, weight: .black))
                .tracking(0.5)
                .accessibilityLabel(AppIdentity.displayName)
            if entry.hasHome {
                if let density = entry.display.density {
                    Text("\(pinCountLabel.uppercased()) · \(density.label)")
                        .font(.system(size: 13, weight: .bold))
                } else {
                    Text(entry.display.countText)
                        .font(.system(size: 13, weight: .bold))
                }
                if let emptyMessage = entry.display.rectangularEmptyMessage {
                    Text(emptyMessage)
                        .font(.system(size: 11, weight: .medium))
                        .minimumScaleFactor(0.8)
                }
                if let nearest = entry.nearestMeters {
                    Text("NEAR \(format(nearest))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .opacity(0.75)
                }
            } else {
                Text("Set Home in Settings")
                    .font(.system(size: 13, weight: .semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(for: .widget) { Color.clear }
        .widgetURL(AppIdentity.mapURL)
    }

    private var systemView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(AppIdentity.chromeMono)
                    .font(.system(size: 10, weight: .black, design: .monospaced))
                    .tracking(1.0)
                    .foregroundStyle(AppTheme.primary)
                    .accessibilityLabel(AppIdentity.displayName)
                Spacer()
                if entry.hasHome, let density = entry.display.density {
                    Text(density.label)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(density.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(density.color.opacity(0.15))
                        .overlay(
                            Capsule().stroke(density.color.opacity(0.35), lineWidth: 1)
                        )
                        .clipShape(Capsule())
                }
            }

            if entry.hasHome {
                Text(entry.display.countText)
                    .font(.system(size: 36, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Text("MAPPED PINS NEAR HOME")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.65))
                if let nearest = entry.nearestMeters {
                    Text("NEAR \(format(nearest).uppercased())")
                        .font(.system(size: 13, weight: .black, design: .monospaced))
                        .foregroundStyle(AppTheme.accent)
                }
                if let emptyMessage = entry.display.emptyMessage {
                    Text(emptyMessage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                } else if let updatedAt = entry.updatedAt {
                    HStack(spacing: 6) {
                        Text(relative(updatedAt))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.5))
                        Button(intent: RefreshNearbyIntent()) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(AppTheme.accent)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text("Set Home")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Text("Set Home in Settings.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: [
                    AppTheme.card,
                    AppTheme.background
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .widgetURL(AppIdentity.mapURL)
    }

    private func format(_ meters: Double) -> String {
        let miles = meters / 1609.34
        if miles >= 0.1 {
            return String(format: "%.1f mi", miles)
        }
        return String(format: "%.0f ft", meters * 3.28084)
    }

    private func relative(_ date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "NOW" }
        if seconds < 3600 { return "\(Int(seconds / 60))M AGO" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))H AGO" }
        return "\(Int(seconds / 86_400))D AGO"
    }
}

struct NearbyCamerasWidget: Widget {
    let kind = "NearbyCamerasWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NearbyCamerasProvider()) { entry in
            NearbyCamerasWidgetView(entry: entry)
        }
        .configurationDisplayName("Flock Surveillance · Home")
        .description("Mapped ALPR pins within 1 mile of Home — community data, not a vendor feed.")
        .supportedFamilies([
            .systemSmall, .systemMedium,
            .accessoryCircular, .accessoryRectangular, .accessoryInline
        ])
    }
}
