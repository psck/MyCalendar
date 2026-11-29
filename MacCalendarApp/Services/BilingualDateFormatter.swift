import Foundation

/// Central date formatting and Monday-first calendar utility with bilingual English / Polish month names.
public nonisolated enum BilingualDateFormatter {
    /// Full English month names indexed 0 (`January`) through 11 (`December`).
    public static let englishMonths: [String] = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]

    /// Full Polish nominative month names indexed 0 (`Styczeń`) through 11 (`Grudzień`).
    public static let polishMonths: [String] = [
        "Styczeń", "Luty", "Marzec", "Kwiecień", "Maj", "Czerwiec",
        "Lipiec", "Sierpień", "Wrzesień", "Październik", "Listopad", "Grudzień"
    ]

    /// Three-letter English month abbreviations.
    public static let englishShortMonths: [String] = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
    ]

    /// Three-letter Polish month abbreviations.
    public static let polishShortMonths: [String] = [
        "Sty", "Lut", "Mar", "Kwi", "Maj", "Cze",
        "Lip", "Sie", "Wrz", "Paź", "Lis", "Gru"
    ]

    /// English weekday column headers ordered Monday-first.
    public static let weekdayHeadersMondayFirst: [String] = [
        "MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"
    ]

    /// Single-letter English weekday initials ordered Monday-first.
    public static let weekdayInitialsMondayFirst: [String] = [
        "M", "T", "W", "T", "F", "S", "S"
    ]

    private static let englishFullWeekdaysSundayFirst: [String] = [
        "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"
    ]

    private static let englishShortWeekdaysSundayFirst: [String] = [
        "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"
    ]

    /// Creates a Gregorian calendar configured with Monday as the first day of the week (`firstWeekday = 2`)
    /// and English weekday symbols.
    public static func makeMondayFirstCalendar(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        calendar.locale = Locale(identifier: "en_GB")
        calendar.timeZone = timeZone
        return calendar
    }

    /// Formats a 1-based month number (`1...12`) as `"English / Polish"`, e.g. `"November / Listopad"`.
    public static func bilingualMonth(for monthNumber: Int) -> String {
        let index = min(max(monthNumber - 1, 0), 11)
        return "\(englishMonths[index]) / \(polishMonths[index])"
    }

    /// Formats the month of `date` as `"English / Polish"`, e.g. `"November / Listopad"`.
    public static func bilingualMonth(
        for date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let month = calendar.component(.month, from: date)
        return bilingualMonth(for: month)
    }

    /// Formats the month and year of `date` as `"English / Polish YYYY"`, e.g. `"November / Listopad 2026"`.
    public static func bilingualMonthYear(
        for date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        let month = components.month ?? 1
        let year = components.year ?? 2026
        return "\(bilingualMonth(for: month)) \(year)"
    }

    /// Formats a title for the Monday–Sunday week containing `date`, handling same-month,
    /// cross-month same-year, and cross-year spans.
    public static func bilingualWeekTitle(
        containing date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let dates = weekDates(containing: date, calendar: calendar)
        guard let first = dates.first, let last = dates.last else {
            return bilingualMonthYear(for: date, calendar: calendar)
        }
        return bilingualRangeTitle(from: first, to: last, calendar: calendar)
    }

    /// Month title for the days `first`...`last`, such as `"November / Listopad – December / Grudzień 2026"`.
    public static func bilingualRangeTitle(
        from first: Date,
        to last: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let startComps = calendar.dateComponents([.year, .month], from: first)
        let endComps = calendar.dateComponents([.year, .month], from: last)
        let startYear = startComps.year ?? 2026
        let endYear = endComps.year ?? startYear
        let startMonth = startComps.month ?? 1
        let endMonth = endComps.month ?? startMonth

        if startYear == endYear && startMonth == endMonth {
            return "\(bilingualMonth(for: startMonth)) \(startYear)"
        }
        if startYear == endYear {
            return "\(bilingualMonth(for: startMonth)) – \(bilingualMonth(for: endMonth)) \(startYear)"
        }
        return "\(bilingualMonth(for: startMonth)) \(startYear) – \(bilingualMonth(for: endMonth)) \(endYear)"
    }

    /// Formats a full day header such as `"Saturday, 28 November / Listopad 2026"`.
    public static func bilingualDayTitle(
        for date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let components = calendar.dateComponents([.weekday, .day, .month, .year], from: date)
        let weekdayIndex = min(max((components.weekday ?? 1) - 1, 0), 6)
        let day = components.day ?? 1
        let month = components.month ?? 1
        let year = components.year ?? 2026
        return "\(englishFullWeekdaysSundayFirst[weekdayIndex]), \(day) \(bilingualMonth(for: month)) \(year)"
    }

    /// Formats a compact bilingual day header such as `"Sat, 28 Nov / Lis"`.
    public static func bilingualShortDayHeader(
        for date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let components = calendar.dateComponents([.weekday, .day, .month], from: date)
        let weekdayIndex = min(max((components.weekday ?? 1) - 1, 0), 6)
        let day = components.day ?? 1
        let monthIndex = min(max((components.month ?? 1) - 1, 0), 11)
        let shortWeekday = englishShortWeekdaysSundayFirst[weekdayIndex]
        return "\(shortWeekday), \(day) \(englishShortMonths[monthIndex]) / \(polishShortMonths[monthIndex])"
    }

    /// Formats the four-digit year of `date`, e.g. `"2026"`.
    public static func yearTitle(
        for date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        String(calendar.component(.year, from: date))
    }

    /// Returns the 7 dates of the Monday–Sunday week containing `date`, normalized to start of day.
    public static func weekDates(
        containing date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> [Date] {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay) // 1 = Sun, 2 = Mon, ..., 7 = Sat
        let daysFromMonday = (weekday + 5) % 7
        let monday = calendar.date(byAdding: .day, value: -daysFromMonday, to: startOfDay) ?? startOfDay

        return (0..<7).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: monday)
        }
    }

    /// Returns the three-letter uppercase English weekday abbreviation (`"MON"`..`"SUN"`) for `date`.
    public static func weekdayAbbreviation(
        for date: Date,
        calendar: Calendar = makeMondayFirstCalendar()
    ) -> String {
        let weekday = calendar.component(.weekday, from: date)
        let mondayFirstIndex = (weekday + 5) % 7
        return weekdayHeadersMondayFirst[mondayFirstIndex]
    }

    /// Formats the 24-hour clock time of `date` as `"HH:mm"`.
    public static func timeString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    /// Formats a start–end time span or `"All Day"` for all-day events.
    public static func timeRangeString(start: Date, end: Date, isAllDay: Bool) -> String {
        if isAllDay {
            return "All Day"
        }
        return "\(timeString(for: start)) – \(timeString(for: end))"
    }

    /// Formats an hour index (`0...23`) as `"00:00"` through `"23:00"`.
    public static func hourLabel(for hour: Int) -> String {
        let clamped = min(max(hour, 0), 23)
        return String(format: "%02d:00", clamped)
    }

    /// Returns the uppercase three-letter English month abbreviation for the Dock tile icon (e.g. `"NOV"`).
    public static func dockMonthAbbreviation(for date: Date) -> String {
        let calendar = makeMondayFirstCalendar()
        let monthIndex = min(max(calendar.component(.month, from: date) - 1, 0), 11)
        return englishShortMonths[monthIndex].uppercased()
    }
}
