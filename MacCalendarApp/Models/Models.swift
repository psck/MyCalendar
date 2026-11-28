import Foundation
import SwiftUI

/// Polling frequency for subscribed remote iCal calendars.
public nonisolated enum CalendarRefreshInterval: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case manual
    case fifteenMinutes
    case hourly
    case daily

    public var id: String { rawValue }

    /// Interval in seconds, or `nil` when refreshed only manually.
    public var timeInterval: TimeInterval? {
        switch self {
        case .manual:
            return nil
        case .fifteenMinutes:
            return 15 * 60
        case .hourly:
            return 60 * 60
        case .daily:
            return 24 * 60 * 60
        }
    }

    /// Human-readable label for UI pickers.
    public var displayName: String {
        switch self {
        case .manual:
            return "Manual"
        case .fifteenMinutes:
            return "Every 15 Minutes"
        case .hourly:
            return "Every Hour"
        case .daily:
            return "Every Day"
        }
    }
}

/// Represents a local or subscribed calendar collection.
public nonisolated struct CalendarItem: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var name: String
    public var hexColor: String
    public var isVisible: Bool
    public var subscriptionURL: String?
    public var refreshInterval: CalendarRefreshInterval
    public var lastSyncedAt: Date?
    public var lastSyncError: String?

    public init(
        id: String = UUID().uuidString,
        name: String,
        hexColor: String,
        isVisible: Bool = true,
        subscriptionURL: String? = nil,
        refreshInterval: CalendarRefreshInterval = .hourly,
        lastSyncedAt: Date? = nil,
        lastSyncError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.hexColor = hexColor
        self.isVisible = isVisible
        self.subscriptionURL = subscriptionURL
        self.refreshInterval = refreshInterval
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncError = lastSyncError
    }

    /// Indicates whether this calendar is backed by a remote iCal URL subscription.
    public var isSubscribed: Bool {
        guard let url = subscriptionURL else { return false }
        return !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Indicates whether this calendar is a built-in, read-only embedded holiday calendar.
    public var isEmbedded: Bool {
        EmbeddedHolidaysProvider.calendarIds.contains(id)
    }

    /// SwiftUI color derived from `hexColor`.
    public var color: Color {
        Color(hex: hexColor)
    }

    /// Default built-in calendars seeded for a fresh workspace.
    public static let defaults: [CalendarItem] = [
        CalendarItem(id: "work", name: "Work", hexColor: "#0A84FF"),
        CalendarItem(id: "personal", name: "Personal", hexColor: "#30D158"),
        CalendarItem(id: "family", name: "Family", hexColor: "#FF9F0A"),
        CalendarItem(id: "birthdays", name: "Birthdays", hexColor: "#BF5AF2"),
        CalendarItem(id: "important", name: "Important", hexColor: "#FF453A")
    ]

    /// Curated macOS-inspired color swatches for calendar creation and editing.
    public static let colorPalette: [(name: String, hex: String)] = [
        ("Blue", "#0A84FF"),
        ("Green", "#30D158"),
        ("Orange", "#FF9F0A"),
        ("Purple", "#BF5AF2"),
        ("Red", "#FF453A"),
        ("Teal", "#64D2FF"),
        ("Indigo", "#5E5CE6"),
        ("Pink", "#FF375F"),
        ("Yellow", "#FFD60A"),
        ("Mint", "#63E6E2"),
        ("Brown", "#AC8E68"),
        ("Graphite", "#8E8E93")
    ]
}

/// Persistent calendar event model, supporting recurrence rules and read-only subscribed entries.
public nonisolated struct CalendarEvent: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var uid: String
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var location: String
    public var notes: String
    public var urlString: String
    public var calendarId: String
    public var recurrenceRule: RecurrenceRule?
    public var exceptionDates: [Date]
    public var isReadOnly: Bool

    public init(
        id: String = UUID().uuidString,
        uid: String = UUID().uuidString,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        location: String = "",
        notes: String = "",
        urlString: String = "",
        calendarId: String = "work",
        recurrenceRule: RecurrenceRule? = nil,
        exceptionDates: [Date] = [],
        isReadOnly: Bool = false
    ) {
        self.id = id
        self.uid = uid
        self.title = title
        self.startDate = startDate
        self.endDate = max(endDate, startDate)
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.urlString = urlString
        self.calendarId = calendarId
        self.recurrenceRule = recurrenceRule
        self.exceptionDates = exceptionDates
        self.isReadOnly = isReadOnly
    }
}

/// Materialized instance of a `CalendarEvent` (either single or expanded from an `RRULE`).
public nonisolated struct EventOccurrence: Identifiable, Hashable, Sendable {
    public let id: String
    public let event: CalendarEvent
    public let startDate: Date
    public let endDate: Date
    public let isRecurringInstance: Bool

    public init(
        id: String? = nil,
        event: CalendarEvent,
        startDate: Date,
        endDate: Date,
        isRecurringInstance: Bool
    ) {
        let timestamp = Int64(startDate.timeIntervalSince1970.rounded())
        self.id = id ?? "\(event.id)_\(timestamp)"
        self.event = event
        self.startDate = startDate
        self.endDate = max(endDate, startDate)
        self.isRecurringInstance = isRecurringInstance
    }

    public var title: String { event.title }
    public var isAllDay: Bool { event.isAllDay }
    public var calendarId: String { event.calendarId }
    public var location: String { event.location }
    public var notes: String { event.notes }
    public var urlString: String { event.urlString }
    public var isReadOnly: Bool { event.isReadOnly }
}

/// Primary calendar presentation modes.
public nonisolated enum CalendarViewMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case day = "Day"
    case week = "Week"
    case month = "Month"
    case year = "Year"

    public var id: String { rawValue }

    /// SF Symbol representing this view mode.
    public var systemImage: String {
        switch self {
        case .day:
            return "calendar.day.timeline.left"
        case .week:
            return "rectangle.split.3x1"
        case .month:
            return "calendar"
        case .year:
            return "square.grid.3x3"
        }
    }

    /// Keyboard shortcut digit (`"1"` through `"4"`).
    public var shortcutKey: String {
        switch self {
        case .day: return "1"
        case .week: return "2"
        case .month: return "3"
        case .year: return "4"
        }
    }
}

/// Application color scheme preference.
public nonisolated enum AppAppearance: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    public var id: String { rawValue }

    /// Resolved SwiftUI color scheme override (`nil` follows macOS system appearance).
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// SF Symbol representing this appearance mode.
    public var systemImage: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
}

/// Output produced by parsing an `.ics` / iCalendar payload.
public nonisolated struct ParsedICalendar: Sendable {
    public var calendarName: String?
    public var calendarDescription: String?
    public var events: [CalendarEvent]
    public var warnings: [String]

    public init(
        calendarName: String? = nil,
        calendarDescription: String? = nil,
        events: [CalendarEvent] = [],
        warnings: [String] = []
    ) {
        self.calendarName = calendarName
        self.calendarDescription = calendarDescription
        self.events = events
        self.warnings = warnings
    }
}

public nonisolated extension Color {
    /// Initializes a `Color` from a hexadecimal string such as `"#0A84FF"`, `"0A84FF"`, `"#RGB"`, or `"#RRGGBBAA"`.
    init(hex: String) {
        let cleaned = hex
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")

        let expanded: String
        if cleaned.count == 3 {
            expanded = cleaned.map { "\($0)\($0)" }.joined()
        } else {
            expanded = cleaned
        }

        var value: UInt64 = 0
        guard Scanner(string: expanded).scanHexInt64(&value) else {
            self = Color.accentColor
            return
        }

        switch expanded.count {
        case 6:
            let red = Double((value >> 16) & 0xFF) / 255.0
            let green = Double((value >> 8) & 0xFF) / 255.0
            let blue = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: red, green: green, blue: blue, opacity: 1.0)
        case 8:
            let red = Double((value >> 24) & 0xFF) / 255.0
            let green = Double((value >> 16) & 0xFF) / 255.0
            let blue = Double((value >> 8) & 0xFF) / 255.0
            let alpha = Double(value & 0xFF) / 255.0
            self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
        default:
            self = Color.accentColor
        }
    }
}
