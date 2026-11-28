import Foundation

/// Shared preference bounds and `UserDefaults` key constants for MacCalendarApp.
public nonisolated enum AppPreferences {
    public static let minZoom: Double = 0.6
    public static let maxZoom: Double = 2.0
    public static let defaultZoom: Double = 1.0
    public static let zoomStep: Double = 0.15

    public static let zoomLevelKey = "MacCalendarApp.zoomLevel"
    public static let appearanceKey = "MacCalendarApp.appearance"
    public static let viewModeKey = "MacCalendarApp.viewMode"

    /// Clamps a requested zoom scale within `[minZoom, maxZoom]`.
    public static func clampedZoom(_ value: Double) -> Double {
        guard value.isFinite else { return defaultZoom }
        return min(max(value, minZoom), maxZoom)
    }
}
