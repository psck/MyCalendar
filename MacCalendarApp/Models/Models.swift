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
    /// `nil` means default connection settings (and keeps older save files readable).
    public var connection: SubscriptionConnection?

    public init(
        id: String = UUID().uuidString,
        name: String,
        hexColor: String,
        isVisible: Bool = true,
        subscriptionURL: String? = nil,
        refreshInterval: CalendarRefreshInterval = .hourly,
        lastSyncedAt: Date? = nil,
        lastSyncError: String? = nil,
        connection: SubscriptionConnection? = nil
    ) {
        self.id = id
        self.name = name
        self.hexColor = hexColor
        self.isVisible = isVisible
        self.subscriptionURL = subscriptionURL
        self.refreshInterval = refreshInterval
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncError = lastSyncError
        self.connection = connection
    }

    /// Why this subscription's transport is weaker than usual, if it is.
    public var securityWarning: String? {
        guard isSubscribed, let connection else { return nil }
        if subscriptionURL?.lowercased().hasPrefix("http://") == true {
            return "Insecure http connection"
        }
        return connection.trustedCertificateSHA256.isEmpty ? nil : "Uses a manually trusted certificate"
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
    /// Zone a timed event's recurrence is expanded in; `nil` (floating, all-day) follows the viewer's zone.
    public var timeZoneIdentifier: String?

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
        calendarId: String = "",
        recurrenceRule: RecurrenceRule? = nil,
        exceptionDates: [Date] = [],
        isReadOnly: Bool = false,
        timeZoneIdentifier: String? = nil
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
        self.timeZoneIdentifier = isAllDay ? nil : timeZoneIdentifier
    }
}

public nonisolated extension CalendarEvent {
    private enum CodingKeys: String, CodingKey {
        case id, uid, title, startDate, endDate, isAllDay, location, notes, urlString, calendarId
        case recurrenceRule, exceptionDates, isReadOnly, timeZoneIdentifier
        // Calendar days of an all-day event as [year, month, day], so they survive a time zone change.
        case startDay, endDay, exceptionDays, untilDay
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        uid = try values.decode(String.self, forKey: .uid)
        title = try values.decode(String.self, forKey: .title)
        startDate = try values.decode(Date.self, forKey: .startDate)
        endDate = try values.decode(Date.self, forKey: .endDate)
        isAllDay = try values.decode(Bool.self, forKey: .isAllDay)
        location = try values.decode(String.self, forKey: .location)
        notes = try values.decode(String.self, forKey: .notes)
        urlString = try values.decode(String.self, forKey: .urlString)
        calendarId = try values.decode(String.self, forKey: .calendarId)
        recurrenceRule = try values.decodeIfPresent(RecurrenceRule.self, forKey: .recurrenceRule)
        exceptionDates = try values.decode([Date].self, forKey: .exceptionDates)
        isReadOnly = try values.decode(Bool.self, forKey: .isReadOnly)
        timeZoneIdentifier = try values.decodeIfPresent(String.self, forKey: .timeZoneIdentifier)

        guard isAllDay else { return }
        timeZoneIdentifier = nil
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        func midnight(_ day: [Int]) -> Date? {
            guard day.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: day[0], month: day[1], day: day[2]))
        }
        func lastSecond(_ day: [Int]) -> Date? {
            midnight(day).flatMap { calendar.date(bySettingHour: 23, minute: 59, second: 59, of: $0) }
        }

        if let start = try values.decodeIfPresent([Int].self, forKey: .startDay).flatMap(midnight),
           let end = try values.decodeIfPresent([Int].self, forKey: .endDay).flatMap(lastSecond) {
            startDate = start
            endDate = max(end, start)
        }
        if let days = try values.decodeIfPresent([[Int]].self, forKey: .exceptionDays) {
            exceptionDates = days.compactMap(midnight)
        }
        if let until = try values.decodeIfPresent([Int].self, forKey: .untilDay).flatMap(lastSecond) {
            recurrenceRule?.until = until
        }
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(uid, forKey: .uid)
        try values.encode(title, forKey: .title)
        try values.encode(startDate, forKey: .startDate)
        try values.encode(endDate, forKey: .endDate)
        try values.encode(isAllDay, forKey: .isAllDay)
        try values.encode(location, forKey: .location)
        try values.encode(notes, forKey: .notes)
        try values.encode(urlString, forKey: .urlString)
        try values.encode(calendarId, forKey: .calendarId)
        try values.encodeIfPresent(recurrenceRule, forKey: .recurrenceRule)
        try values.encode(exceptionDates, forKey: .exceptionDates)
        try values.encode(isReadOnly, forKey: .isReadOnly)
        try values.encodeIfPresent(timeZoneIdentifier, forKey: .timeZoneIdentifier)

        // shortcut: days are read in the current zone, so an all-day event saved after the zone changed under a
        // running app (or loaded from an old file abroad) gets no day keys; store days in the model if that matters.
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        guard isAllDay, startDate == calendar.startOfDay(for: startDate) else { return }
        func day(_ date: Date) -> [Int] {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return [parts.year ?? 0, parts.month ?? 0, parts.day ?? 0]
        }
        try values.encode(day(startDate), forKey: .startDay)
        try values.encode(day(endDate), forKey: .endDay)
        try values.encode(exceptionDates.map(day), forKey: .exceptionDays)
        try values.encodeIfPresent(recurrenceRule?.until.map(day), forKey: .untilDay)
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

public nonisolated extension EventOccurrence {
    /// Day starts within `[firstDay, end)` that this occurrence covers. Clamped to that window, so a
    /// file's far-off start or end never makes the walk longer than what is on screen.
    func coveredDays(from firstDay: Date, to end: Date, calendar: Calendar) -> [Date] {
        var day = max(calendar.startOfDay(for: startDate), firstDay)
        if endDate <= startDate {
            return day < end ? [day] : []
        }

        var days: [Date] = []
        while day < end && day < endDate {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return days
    }
}

/// Primary calendar presentation modes.
public nonisolated enum CalendarViewMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case day = "Day"
    case week = "Week"
    case month = "Month"
    case year = "Year"

    public var id: String { rawValue }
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
