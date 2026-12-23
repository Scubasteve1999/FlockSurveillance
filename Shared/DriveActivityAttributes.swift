import ActivityKit
import Foundation

struct DriveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var nextLabel: String
        var distanceLabel: String
        var remaining: Int
        var exposureLabel: String

        /// Expanded Dynamic Island: the density word is labeled as mapped density.
        var mappedDensitySummary: String {
            "\(remaining) mapped · \(exposureLabel.capitalized) density"
        }
    }

    var routeSummary: String
}
