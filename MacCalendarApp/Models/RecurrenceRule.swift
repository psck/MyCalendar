import Foundation

/// Supported recurrence frequencies defined in RFC 5545.
public nonisolated enum RecurrenceFrequency: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case daily = "DAILY"
    case weekly = "WEEKLY"
    case monthly = "MONTHLY"
    case yearly = "YEARLY"

    public var id: String { rawValue }

    /// Human-readable name suitable for UI pickers.
    public var displayName: String {
        switch self {
        case .daily:
            return "Daily"
        case .weekly:
            return "Weekly"
        case .monthly:
            return "Monthly"
        case .yearly:
            return "Yearly"
        }
    }
}

/// RFC 5545 weekday identifiers ordered Monday-first.
public nonisolated enum RecurrenceWeekday: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case monday = "MO"
    case tuesday = "TU"
    case wednesday = "WE"
    case thursday = "TH"
    case friday = "FR"
    case saturday = "SA"
    case sunday = "SU"

    public var id: String { rawValue }

    /// Foundation `Calendar` weekday value (`1` = Sunday ... `7` = Saturday).
    public var calendarWeekday: Int {
        switch self {
        case .sunday: return 1
        case .monday: return 2
        case .tuesday: return 3
        case .wednesday: return 4
        case .thursday: return 5
        case .friday: return 6
        case .saturday: return 7
        }
    }

    /// Short English three-letter weekday label.
    public var shortName: String {
        switch self {
        case .monday: return "Mon"
        case .tuesday: return "Tue"
        case .wednesday: return "Wed"
        case .thursday: return "Thu"
        case .friday: return "Fri"
        case .saturday: return "Sat"
        case .sunday: return "Sun"
        }
    }

    /// Full English weekday name.
    public var fullName: String {
        switch self {
        case .monday: return "Monday"
        case .tuesday: return "Tuesday"
        case .wednesday: return "Wednesday"
        case .thursday: return "Thursday"
        case .friday: return "Friday"
        case .saturday: return "Saturday"
        case .sunday: return "Sunday"
        }
    }

    /// Creates a weekday from a Foundation `Calendar` weekday component (`1` = Sunday ... `7` = Saturday).
    public init?(calendarWeekday: Int) {
        switch calendarWeekday {
        case 1: self = .sunday
        case 2: self = .monday
        case 3: self = .tuesday
        case 4: self = .wednesday
        case 5: self = .thursday
        case 6: self = .friday
        case 7: self = .saturday
        default: return nil
        }
    }
}

/// Represents a single `BYDAY` token, optionally prefixed with an ordinal (for example `2MO` or `-1FR`).
public nonisolated struct ByDayRule: Codable, Hashable, Sendable {
    public var ordinal: Int?
    public var weekday: RecurrenceWeekday

    public init(ordinal: Int? = nil, weekday: RecurrenceWeekday) {
        self.ordinal = ordinal
        self.weekday = weekday
    }

    /// Serialized RFC 5545 token representation.
    public var icsString: String {
        if let ordinal {
            return "\(ordinal)\(weekday.rawValue)"
        }
        return weekday.rawValue
    }

    /// Parses an RFC 5545 `BYDAY` token such as `"MO"`, `"2TU"`, `"+1WE"`, or `"-1FR"`.
    public init?(icsToken: String) {
        let trimmed = icsToken.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard trimmed.count >= 2 else { return nil }

        let weekdayPart = String(trimmed.suffix(2))
        guard let weekday = RecurrenceWeekday(rawValue: weekdayPart) else { return nil }

        let prefixPart = String(trimmed.dropLast(2))
        if prefixPart.isEmpty {
            self.ordinal = nil
            self.weekday = weekday
            return
        }

        guard let parsedOrdinal = Int(prefixPart), parsedOrdinal != 0 else {
            return nil
        }

        self.ordinal = parsedOrdinal
        self.weekday = weekday
    }
}

/// Structured representation of an RFC 5545 `RRULE`.
public nonisolated struct RecurrenceRule: Codable, Hashable, Sendable {
    public var frequency: RecurrenceFrequency
    public var interval: Int
    public var count: Int?
    public var until: Date?
    public var byDay: [ByDayRule]
    public var byMonthDay: [Int]
    public var byMonth: [Int]
    public var weekStart: RecurrenceWeekday

    public init(
        frequency: RecurrenceFrequency,
        interval: Int = 1,
        count: Int? = nil,
        until: Date? = nil,
        byDay: [ByDayRule] = [],
        byMonthDay: [Int] = [],
        byMonth: [Int] = [],
        weekStart: RecurrenceWeekday = .monday
    ) {
        self.frequency = frequency
        self.interval = max(1, interval)
        self.count = count.flatMap { $0 > 0 ? $0 : nil }
        self.until = until
        self.byDay = byDay
        self.byMonthDay = byMonthDay
        self.byMonth = byMonth
        self.weekStart = weekStart
    }

    /// Parses an RFC 5545 `RRULE` value (with or without a leading `RRULE:` prefix).
    public static func parse(_ raw: String) -> RecurrenceRule? {
        var normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.uppercased().hasPrefix("RRULE:") {
            normalized = String(normalized.dropFirst(6))
        }
        guard !normalized.isEmpty else { return nil }

        var frequency: RecurrenceFrequency?
        var interval = 1
        var count: Int?
        var until: Date?
        var byDay: [ByDayRule] = []
        var byMonthDay: [Int] = []
        var byMonth: [Int] = []
        var weekStart: RecurrenceWeekday = .monday

        for component in normalized.split(separator: ";") {
            let parts = component.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)

            switch key {
            case "FREQ":
                frequency = RecurrenceFrequency(rawValue: value.uppercased())
            case "INTERVAL":
                if let parsed = Int(value), parsed >= 1 {
                    interval = parsed
                }
            case "COUNT":
                if let parsed = Int(value), parsed >= 1 {
                    count = parsed
                }
            case "UNTIL":
                until = parseUntilDate(value)
            case "BYDAY":
                byDay = value
                    .split(separator: ",")
                    .compactMap { ByDayRule(icsToken: String($0)) }
            case "BYMONTHDAY":
                byMonthDay = value
                    .split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    .filter { $0 != 0 && $0 >= -31 && $0 <= 31 }
            case "BYMONTH":
                byMonth = value
                    .split(separator: ",")
                    .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    .filter { (1...12).contains($0) }
            case "WKST":
                if let parsed = RecurrenceWeekday(rawValue: value.uppercased()) {
                    weekStart = parsed
                }
            default:
                continue
            }
        }

        guard let resolvedFrequency = frequency else { return nil }

        return RecurrenceRule(
            frequency: resolvedFrequency,
            interval: interval,
            count: count,
            until: until,
            byDay: byDay,
            byMonthDay: byMonthDay,
            byMonth: byMonth,
            weekStart: weekStart
        )
    }

    /// Serializes this recurrence rule back to an RFC 5545 `RRULE` value string.
    public func toRRuleString() -> String {
        var tokens: [String] = ["FREQ=\(frequency.rawValue)"]

        if interval > 1 {
            tokens.append("INTERVAL=\(interval)")
        }
        if let count, count > 0 {
            tokens.append("COUNT=\(count)")
        }
        if let until {
            tokens.append("UNTIL=\(Self.formatUntilDate(until))")
        }
        if !byDay.isEmpty {
            let joined = byDay.map(\.icsString).joined(separator: ",")
            tokens.append("BYDAY=\(joined)")
        }
        if !byMonthDay.isEmpty {
            let joined = byMonthDay.map(String.init).joined(separator: ",")
            tokens.append("BYMONTHDAY=\(joined)")
        }
        if !byMonth.isEmpty {
            let joined = byMonth.map(String.init).joined(separator: ",")
            tokens.append("BYMONTH=\(joined)")
        }
        if weekStart != .monday {
            tokens.append("WKST=\(weekStart.rawValue)")
        }

        return tokens.joined(separator: ";")
    }

    /// Concise human-readable description of the recurrence rule.
    public var summaryText: String {
        let base: String
        switch frequency {
        case .daily:
            base = interval == 1 ? "Every day" : "Every \(interval) days"
        case .weekly:
            var text = interval == 1 ? "Every week" : "Every \(interval) weeks"
            if !byDay.isEmpty {
                let days = byDay.map(\.weekday.shortName).joined(separator: ", ")
                text += " on \(days)"
            }
            base = text
        case .monthly:
            var text = interval == 1 ? "Every month" : "Every \(interval) months"
            if !byDay.isEmpty {
                let parts = byDay.map { rule -> String in
                    if let ord = rule.ordinal {
                        return "\(Self.ordinalLabel(ord)) \(rule.weekday.fullName)"
                    }
                    return rule.weekday.fullName
                }
                text += " on the \(parts.joined(separator: ", "))"
            } else if !byMonthDay.isEmpty {
                let parts = byMonthDay.map(Self.ordinalLabel)
                text += " on the \(parts.joined(separator: ", "))"
            }
            base = text
        case .yearly:
            base = interval == 1 ? "Every year" : "Every \(interval) years"
        }

        if let count {
            return "\(base), \(count) \(count == 1 ? "time" : "times")"
        }
        if let until {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "d MMM yyyy"
            return "\(base) until \(formatter.string(from: until))"
        }
        return base
    }

    private static func parseUntilDate(_ value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)

        let utcDateTimeFormatter = DateFormatter()
        utcDateTimeFormatter.locale = Locale(identifier: "en_US_POSIX")
        utcDateTimeFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        utcDateTimeFormatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        if let date = utcDateTimeFormatter.date(from: trimmed) {
            return date
        }

        let localDateTimeFormatter = DateFormatter()
        localDateTimeFormatter.locale = Locale(identifier: "en_US_POSIX")
        localDateTimeFormatter.timeZone = .current
        localDateTimeFormatter.dateFormat = "yyyyMMdd'T'HHmmss"
        if let date = localDateTimeFormatter.date(from: trimmed) {
            return date
        }

        let dateOnlyFormatter = DateFormatter()
        dateOnlyFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateOnlyFormatter.timeZone = .current
        dateOnlyFormatter.dateFormat = "yyyyMMdd"
        if let date = dateOnlyFormatter.date(from: trimmed) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(bySettingHour: 23, minute: 59, second: 59, of: date) ?? date
        }

        return nil
    }

    private static func formatUntilDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter.string(from: date)
    }

    private static func ordinalLabel(_ value: Int) -> String {
        if value == -1 {
            return "last"
        }
        let absValue = abs(value)
        let suffix: String
        let mod100 = absValue % 100
        if (11...13).contains(mod100) {
            suffix = "th"
        } else {
            switch absValue % 10 {
            case 1: suffix = "st"
            case 2: suffix = "nd"
            case 3: suffix = "rd"
            default: suffix = "th"
            }
        }
        return value < 0 ? "\(absValue)\(suffix) to last" : "\(absValue)\(suffix)"
    }
}
