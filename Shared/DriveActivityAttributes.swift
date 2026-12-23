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
            // remaining counts mapped route pins not yet passed; the density is the route's.
            // Clear means the route had no mapped pins. 0 left on a denser route means every
            // mapped pin on it is behind you, so say "ahead" rather than "nearby".
            if exposureLabel.caseInsensitiveCompare(PinDensity.clear.label) == .orderedSame {
                return "No mapped pins on this route"
            }
            if remaining == 0 {
                return "No mapped pins ahead"
            }
            return "\(remaining) mapped · \(exposureLabel.capitalized) density"
        }
    }

    var routeSummary: String
}
