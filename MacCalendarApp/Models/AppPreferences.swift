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
    public static let userCountryKey = "MacCalendarApp.userCountry"
    public static let readOnlyKey = "MacCalendarApp.readOnly"

    /// Clamps a requested zoom scale within `[minZoom, maxZoom]`.
    public static func clampedZoom(_ value: Double) -> Double {
        guard value.isFinite else { return defaultZoom }
        return min(max(value, minZoom), maxZoom)
    }
}

/// User-configured country/region used to highlight matching embedded public holidays across the whole day.
public nonisolated enum UserCountry: String, CaseIterable, Identifiable, Codable, Sendable {
    case none = "none"
    case poland = "PL"
    case unitedKingdom = "GB"
    case india = "IN"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "Not Set"
        case .poland: return "Poland"
        case .unitedKingdom: return "United Kingdom"
        case .india: return "India"
        }
    }

    public var flag: String {
        switch self {
        case .none: return "🌐"
        case .poland: return "🇵🇱"
        case .unitedKingdom: return "🇬🇧"
        case .india: return "🇮🇳"
        }
    }

    /// Matching embedded holiday calendar ID, or `nil` when no embedded holiday calendar matches.
    public var holidayCalendarId: String? {
        switch self {
        case .none: return nil
        case .poland: return EmbeddedHolidaysProvider.polandCalendarId
        case .unitedKingdom: return EmbeddedHolidaysProvider.ukCalendarId
        case .india: return EmbeddedHolidaysProvider.indiaCalendarId
        }
    }

    /// Resolves a `UserCountry` from an ISO 3166-1 alpha-2 region code (e.g., `"PL"`, `"GB"`, `"IN"`).
    public static func fromRegionCode(_ code: String?) -> UserCountry {
        guard let normalized = code?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() else {
            return .none
        }
        return UserCountry(rawValue: normalized) ?? .none
    }

    /// Best-effort initial country from `Locale.current`.
    public static func fromCurrentLocale() -> UserCountry {
        fromRegionCode(Locale.current.region?.identifier)
    }
}
