import Foundation

/// Errors thrown while decoding or parsing an RFC 5545 `.ics` calendar payload.
public nonisolated enum ICalParserError: LocalizedError, Sendable {
    case invalidEncoding
    case notICalendarData
    case emptyCalendar

    public var errorDescription: String? {
        switch self {
        case .invalidEncoding:
            return "The iCalendar file could not be decoded as UTF-8 or Latin-1 text."
        case .notICalendarData:
            return "The data does not appear to be a valid iCalendar (VCALENDAR) file."
        case .emptyCalendar:
            return "The iCalendar file is empty."
        }
    }
}

/// RFC 5545 iCalendar (`.ics`) parser supporting unfolding, quoted parameters,
/// timezones (UTC, IANA, Windows), `RRULE`, `EXDATE`, `DURATION`, and nested component isolation.
public nonisolated struct ICalParser: Sendable {
    public init() {}

    /// Parses raw `.ics` bytes into a `ParsedICalendar`.
    public func parse(
        data: Data,
        defaultCalendarId: String = "work",
        isReadOnly: Bool = false
    ) throws -> ParsedICalendar {
        if data.isEmpty {
            throw ICalParserError.emptyCalendar
        }

        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let latin1 = String(data: data, encoding: .isoLatin1) {
            text = latin1
        } else if let cp1252 = String(data: data, encoding: .windowsCP1252) {
            text = cp1252
        } else {
            throw ICalParserError.invalidEncoding
        }

        return try parse(string: text, defaultCalendarId: defaultCalendarId, isReadOnly: isReadOnly)
    }

    /// Parses an `.ics` string into a `ParsedICalendar`.
    public func parse(
        string: String,
        defaultCalendarId: String = "work",
        isReadOnly: Bool = false
    ) throws -> ParsedICalendar {
        var cleaned = string
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }

        if cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ICalParserError.emptyCalendar
        }

        let unfoldedLines = unfoldLines(cleaned)
        let hasCalendarHeader = unfoldedLines.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "BEGIN:VCALENDAR"
        }
        guard hasCalendarHeader else {
            throw ICalParserError.notICalendarData
        }

        var calendarName: String?
        var calendarDescription: String?
        var calendarDefaultTimeZone: TimeZone = .current
        var events: [CalendarEvent] = []
        var warnings: [String] = []

        var componentStack: [String] = []
        var currentBuilder: EventBuilder?

        for line in unfoldedLines {
            guard !line.isEmpty else { continue }
            guard let property = parseContentLine(line) else { continue }

            let name = property.name
            let value = property.value

            if name == "BEGIN" {
                let component = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                componentStack.append(component)
                if component == "VEVENT" && componentStack.count >= 2 && componentStack[componentStack.count - 2] == "VCALENDAR" {
                    currentBuilder = EventBuilder()
                }
                continue
            }

            if name == "END" {
                let component = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if component == "VEVENT", componentStack.last == "VEVENT", let builder = currentBuilder {
                    switch builder.build(
                        defaultCalendarId: defaultCalendarId,
                        isReadOnly: isReadOnly,
                        fallbackTimeZone: calendarDefaultTimeZone
                    ) {
                    case .event(let event):
                        events.append(event)
                    case .cancelled:
                        break
                    case .warning(let message):
                        warnings.append(message)
                    }
                    currentBuilder = nil
                }
                if componentStack.last == component {
                    componentStack.removeLast()
                } else if let lastMatch = componentStack.lastIndex(of: component) {
                    componentStack.removeSubrange(lastMatch...)
                }
                continue
            }

            guard let activeComponent = componentStack.last else { continue }

            if activeComponent == "VCALENDAR" {
                switch name {
                case "X-WR-CALNAME":
                    let unescaped = unescapeText(value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !unescaped.isEmpty {
                        calendarName = unescaped
                    }
                case "X-WR-CALDESC":
                    let unescaped = unescapeText(value).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !unescaped.isEmpty {
                        calendarDescription = unescaped
                    }
                case "X-WR-TIMEZONE":
                    if let tz = resolveTimeZone(named: value) {
                        calendarDefaultTimeZone = tz
                    }
                default:
                    break
                }
            } else if activeComponent == "VEVENT", var builder = currentBuilder {
                // Only capture properties belonging directly to VEVENT (never nested VALARM/VTIMEZONE/VTODO).
                switch name {
                case "UID":
                    builder.uid = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case "SUMMARY":
                    builder.summary = unescapeText(value)
                case "DESCRIPTION":
                    builder.description = unescapeText(value)
                case "LOCATION":
                    builder.location = unescapeText(value)
                case "URL":
                    builder.urlString = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case "STATUS":
                    builder.status = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                case "DTSTART":
                    builder.dtStartRaw = (value, property.parameters)
                case "DTEND":
                    builder.dtEndRaw = (value, property.parameters)
                case "DURATION":
                    builder.durationRaw = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case "RRULE":
                    if let parsedRule = RecurrenceRule.parse(value) {
                        builder.recurrenceRule = parsedRule
                    } else {
                        warnings.append("Skipped unsupported RRULE: \(value)")
                    }
                case "EXDATE":
                    builder.exDateRaws.append((value, property.parameters))
                default:
                    break
                }
                currentBuilder = builder
            }
        }

        return ParsedICalendar(
            calendarName: calendarName,
            calendarDescription: calendarDescription,
            events: events,
            warnings: warnings
        )
    }

    // MARK: - Line Unfolding & Content Line Parsing

    private struct ContentLine {
        let name: String
        let parameters: [String: String]
        let value: String
    }

    private func unfoldLines(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        var unfolded: [String] = []
        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = rawLine.first, first == " " || first == "\t" {
                if !unfolded.isEmpty {
                    unfolded[unfolded.count - 1].append(contentsOf: rawLine.dropFirst())
                } else {
                    unfolded.append(String(rawLine.dropFirst()))
                }
            } else {
                unfolded.append(String(rawLine))
            }
        }
        return unfolded
    }

    private func parseContentLine(_ line: String) -> ContentLine? {
        var inQuotes = false
        var colonIndex: String.Index?

        for index in line.indices {
            let char = line[index]
            if char == "\"" {
                inQuotes.toggle()
            } else if char == ":" && !inQuotes {
                colonIndex = index
                break
            }
        }

        guard let colonIndex else { return nil }

        let header = String(line[..<colonIndex])
        let value = String(line[line.index(after: colonIndex)...])

        var headerParts: [String] = []
        var currentPart = ""
        inQuotes = false
        for char in header {
            if char == "\"" {
                inQuotes.toggle()
                currentPart.append(char)
            } else if char == ";" && !inQuotes {
                headerParts.append(currentPart)
                currentPart = ""
            } else {
                currentPart.append(char)
            }
        }
        headerParts.append(currentPart)

        guard let rawName = headerParts.first else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !name.isEmpty else { return nil }

        var parameters: [String: String] = [:]
        for paramToken in headerParts.dropFirst() {
            guard let eqIndex = paramToken.firstIndex(of: "=") else { continue }
            let paramKey = paramToken[..<eqIndex].trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            var paramVal = paramToken[paramToken.index(after: eqIndex)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if paramVal.hasPrefix("\"") && paramVal.hasSuffix("\"") && paramVal.count >= 2 {
                paramVal = String(paramVal.dropFirst().dropLast())
            }
            parameters[paramKey] = paramVal
        }

        return ContentLine(name: name, parameters: parameters, value: value)
    }

    // MARK: - Text Unescaping

    private func unescapeText(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.count)

        var iterator = value.makeIterator()
        while let char = iterator.next() {
            if char == "\\", let escaped = iterator.next() {
                switch escaped {
                case "n", "N":
                    result.append("\n")
                case ",":
                    result.append(",")
                case ";":
                    result.append(";")
                case "\\":
                    result.append("\\")
                default:
                    result.append("\\")
                    result.append(escaped)
                }
            } else {
                result.append(char)
            }
        }
        return result
    }

    // MARK: - Date, Duration, and Timezone Resolution

    private struct ParsedDateValue {
        let date: Date
        let isAllDay: Bool
    }

    private func parseDateValue(
        _ raw: String,
        parameters: [String: String],
        fallbackTimeZone: TimeZone
    ) -> ParsedDateValue? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let valueType = parameters["VALUE"]?.uppercased()
        let isDateOnly = valueType == "DATE" || (trimmed.count == 8 && !trimmed.contains("T"))

        if isDateOnly {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = "yyyyMMdd"
            guard let date = formatter.date(from: trimmed) else { return nil }
            return ParsedDateValue(date: date, isAllDay: true)
        }

        if trimmed.hasSuffix("Z") {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
            guard let date = formatter.date(from: trimmed) else { return nil }
            return ParsedDateValue(date: date, isAllDay: false)
        }

        let resolvedTZ: TimeZone
        if let tzid = parameters["TZID"], let matched = resolveTimeZone(named: tzid) {
            resolvedTZ = matched
        } else {
            resolvedTZ = fallbackTimeZone
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = resolvedTZ
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        if let date = formatter.date(from: trimmed) {
            return ParsedDateValue(date: date, isAllDay: false)
        }

        formatter.dateFormat = "yyyyMMdd'T'HHmm"
        if let date = formatter.date(from: trimmed) {
            return ParsedDateValue(date: date, isAllDay: false)
        }

        return nil
    }

    private func resolveTimeZone(named rawName: String) -> TimeZone? {
        let trimmed = rawName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        guard !trimmed.isEmpty else { return nil }

        if let direct = TimeZone(identifier: trimmed) {
            return direct
        }

        let withoutLeadingSlash = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        if let stripped = TimeZone(identifier: withoutLeadingSlash) {
            return stripped
        }

        if let mappedIdentifier = Self.windowsTimeZoneMap[trimmed] ?? Self.windowsTimeZoneMap[withoutLeadingSlash],
           let mapped = TimeZone(identifier: mappedIdentifier) {
            return mapped
        }

        return nil
    }

    private static let windowsTimeZoneMap: [String: String] = [
        "Central European Standard Time": "Europe/Warsaw",
        "Central Europe Standard Time": "Europe/Budapest",
        "W. Europe Standard Time": "Europe/Berlin",
        "Romance Standard Time": "Europe/Paris",
        "GMT Standard Time": "Europe/London",
        "Greenwich Standard Time": "Atlantic/Reykjavik",
        "E. Europe Standard Time": "Europe/Bucharest",
        "FLE Standard Time": "Europe/Helsinki",
        "GTB Standard Time": "Europe/Athens",
        "Russian Standard Time": "Europe/Moscow",
        "Eastern Standard Time": "America/New_York",
        "Central Standard Time": "America/Chicago",
        "Mountain Standard Time": "America/Denver",
        "Pacific Standard Time": "America/Los_Angeles",
        "Alaskan Standard Time": "America/Anchorage",
        "Hawaiian Standard Time": "Pacific/Honolulu",
        "Atlantic Standard Time": "America/Halifax",
        "UTC": "GMT",
        "Coordinated Universal Time": "GMT",
        "Tokyo Standard Time": "Asia/Tokyo",
        "China Standard Time": "Asia/Shanghai",
        "Singapore Standard Time": "Asia/Singapore",
        "India Standard Time": "Asia/Kolkata",
        "AUS Eastern Standard Time": "Australia/Sydney",
        "New Zealand Standard Time": "Pacific/Auckland"
    ]

    private func parseISO8601Duration(_ raw: String) -> TimeInterval? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !text.isEmpty else { return nil }

        var sign: Double = 1.0
        if text.hasPrefix("-") {
            sign = -1.0
            text.removeFirst()
        } else if text.hasPrefix("+") {
            text.removeFirst()
        }

        guard text.hasPrefix("P") else { return nil }
        text.removeFirst()

        var inTimeSection = false
        var numberBuffer = ""
        var totalSeconds: TimeInterval = 0
        var parsedAnyComponent = false

        for char in text {
            if char == "T" {
                inTimeSection = true
                continue
            }
            if char.isNumber {
                numberBuffer.append(char)
                continue
            }
            guard let amount = Double(numberBuffer) else { return nil }
            numberBuffer = ""
            parsedAnyComponent = true

            switch (inTimeSection, char) {
            case (false, "W"):
                totalSeconds += amount * 7 * 24 * 3600
            case (false, "D"):
                totalSeconds += amount * 24 * 3600
            case (true, "H"):
                totalSeconds += amount * 3600
            case (true, "M"):
                totalSeconds += amount * 60
            case (true, "S"):
                totalSeconds += amount
            default:
                return nil
            }
        }

        guard parsedAnyComponent else { return nil }
        return sign * totalSeconds
    }

    // MARK: - Event Builder

    private enum EventBuildResult {
        case event(CalendarEvent)
        case cancelled
        case warning(String)
    }

    private struct EventBuilder {
        var uid: String?
        var summary: String = ""
        var description: String = ""
        var location: String = ""
        var urlString: String = ""
        var status: String?
        var dtStartRaw: (value: String, params: [String: String])?
        var dtEndRaw: (value: String, params: [String: String])?
        var durationRaw: String?
        var recurrenceRule: RecurrenceRule?
        var exDateRaws: [(value: String, params: [String: String])] = []

        func build(
            defaultCalendarId: String,
            isReadOnly: Bool,
            fallbackTimeZone: TimeZone
        ) -> EventBuildResult {
            if status == "CANCELLED" {
                return .cancelled
            }

            let parser = ICalParser()
            guard let startRaw = dtStartRaw,
                  let parsedStart = parser.parseDateValue(
                      startRaw.value,
                      parameters: startRaw.params,
                      fallbackTimeZone: fallbackTimeZone
                  ) else {
                let label = summary.isEmpty ? "(untitled)" : summary
                return .warning("Skipped VEVENT '\(label)' missing a valid DTSTART.")
            }

            let startDate = parsedStart.date
            let isAllDay = parsedStart.isAllDay
            let localCalendar = BilingualDateFormatter.makeMondayFirstCalendar()

            let endDate: Date
            if let endRaw = dtEndRaw,
               let parsedEnd = parser.parseDateValue(
                   endRaw.value,
                   parameters: endRaw.params,
                   fallbackTimeZone: fallbackTimeZone
               ) {
                if isAllDay {
                    // RFC 5545 DTEND for VALUE=DATE is exclusive; subtract 1 second so single-day
                    // all-day events stay strictly within that calendar day.
                    if parsedEnd.date > startDate {
                        endDate = parsedEnd.date.addingTimeInterval(-1)
                    } else {
                        endDate = localCalendar.date(bySettingHour: 23, minute: 59, second: 59, of: startDate) ?? startDate
                    }
                } else {
                    endDate = max(parsedEnd.date, startDate)
                }
            } else if let durationRaw, let duration = parser.parseISO8601Duration(durationRaw), duration > 0 {
                if isAllDay {
                    endDate = max(startDate, startDate.addingTimeInterval(duration - 1))
                } else {
                    endDate = startDate.addingTimeInterval(duration)
                }
            } else {
                if isAllDay {
                    endDate = localCalendar.date(bySettingHour: 23, minute: 59, second: 59, of: startDate) ?? startDate
                } else {
                    endDate = startDate
                }
            }

            var exceptionDates: [Date] = []
            for exRaw in exDateRaws {
                for token in exRaw.value.split(separator: ",") {
                    if let parsed = parser.parseDateValue(
                        String(token),
                        parameters: exRaw.params,
                        fallbackTimeZone: fallbackTimeZone
                    ) {
                        exceptionDates.append(parsed.date)
                    }
                }
            }

            let resolvedUID = (uid?.isEmpty == false) ? (uid ?? UUID().uuidString) : UUID().uuidString
            let resolvedTitle = summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled Event"
                : summary.trimmingCharacters(in: .whitespacesAndNewlines)

            let event = CalendarEvent(
                id: UUID().uuidString,
                uid: resolvedUID,
                title: resolvedTitle,
                startDate: startDate,
                endDate: endDate,
                isAllDay: isAllDay,
                location: location,
                notes: description,
                urlString: urlString,
                calendarId: defaultCalendarId,
                recurrenceRule: recurrenceRule,
                exceptionDates: exceptionDates,
                isReadOnly: isReadOnly
            )
            return .event(event)
        }
    }
}
