import Foundation

/// Punchy proximity copy for corridor alerts and HUD.
/// Stays honest: mapped pins + phone GPS only — never plate-read claims.
enum WatchedZoneCopy {
    static let enteringTitle = "PIN ZONE"
    static let stillInsideTitle = "STILL IN PIN ZONE"
    static let leftTitle = "LEFT PIN ZONE"

    static func enteringBody(cameraTitle: String, radiusFeet: Int) -> String {
        "\(cameraTitle) within ~\(radiusFeet) ft — mapped OSM pin, not a plate-read alert."
    }

    static func anotherCameraBody(cameraTitle: String, passedCount: Int) -> String {
        passedCount == 1
            ? "\(cameraTitle) — 1 mapped pin on this stretch."
            : "\(cameraTitle) — \(passedCount) mapped pins on this stretch."
    }

    static func leftBody(passedCount: Int) -> String {
        passedCount == 1
            ? "You passed 1 mapped ALPR pin on that stretch."
            : "You passed \(passedCount) mapped ALPR pins on that stretch."
    }

    static let hudActiveLabel = "PIN ZONE"
    static let hudActiveSubtitle = "Phone GPS near mapped ALPR pins — not plate reads"

    /// Caption under NEAR — nearest pin's OSM operator, not this app's brand.
    static func mappedOperatorCaption(_ name: String) -> String {
        "Mapped operator · \(name)"
    }
}
