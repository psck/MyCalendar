import Foundation

/// Shared preference bounds and `UserDefaults` key constants for MacCalendarApp.
public nonisolated enum AppPreferences {
    public static let layoutDensityKey = "MacCalendarApp.layoutDensity"
    public static let dayFontSizeKey = "MacCalendarApp.dayFontSize"
    public static let hourLineIntervalKey = "MacCalendarApp.hourLineInterval"
    public static let appearanceKey = "MacCalendarApp.appearance"
    public static let viewModeKey = "MacCalendarApp.viewMode"
    public static let userCountryKey = "MacCalendarApp.userCountry"
    public static let readOnlyKey = "MacCalendarApp.readOnly"
    public static let showDayAgendaKey = "MacCalendarApp.showDayAgenda"

    public static let dayFontSizeRange: ClosedRange<Double> = 9.0...20.0
    public static let defaultDayFontSize: Double = 12.5
    /// Hours between emphasized timeline lines; `0` turns emphasis off.
    public static let hourLineIntervals = [0, 1, 2, 3, 4, 6]
    public static let defaultHourLineInterval = 2

    public static func clampedDayFontSize(_ value: Double) -> Double {
        guard value.isFinite else { return defaultDayFontSize }
        return min(max(value, dayFontSizeRange.lowerBound), dayFontSizeRange.upperBound)
    }

    public static func validHourLineInterval(_ value: Int) -> Int {
        hourLineIntervals.contains(value) ? value : defaultHourLineInterval
    }

    public static func isEmphasizedHour(_ hour: Int, interval: Int) -> Bool {
        interval > 0 && hour % interval == 0
    }
}

/// Fixed calendar view layouts.
public nonisolated enum LayoutDensity: String, CaseIterable, Identifiable, Sendable {
    case compact
    case normal
    case large

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }

    /// Multiplier applied to the views' base fonts and row heights.
    public var scale: Double {
        switch self {
        case .compact: return 0.85
        case .normal: return 1.0
        case .large: return 1.3
        }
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
