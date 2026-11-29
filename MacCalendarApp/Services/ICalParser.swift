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

    /// Parses an `.ics` string into a `ParsedICalendar`.
    public func parse(
        string: String,
        defaultCalendarId: String = "",
        isReadOnly: Bool = false
    ) throws -> ParsedICalendar {
        try parse(data: Data(string.utf8), defaultCalendarId: defaultCalendarId, isReadOnly: isReadOnly)
    }

    /// Parses raw `.ics` bytes into a `ParsedICalendar`.
    public func parse(
        data: Data,
        defaultCalendarId: String = "",
        isReadOnly: Bool = false
    ) throws -> ParsedICalendar {
        // Unfold before decoding: folding may split a multi-byte UTF-8 character. Latin-1 is the fallback.
        let unfolded = Self.unfold(data)
        guard var cleaned = String(data: unfolded, encoding: .utf8) ?? String(data: unfolded, encoding: .isoLatin1) else {
            throw ICalParserError.invalidEncoding
        }
        if cleaned.hasPrefix("\u{FEFF}") {
            cleaned.removeFirst()
        }

        if cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ICalParserError.emptyCalendar
        }

        let unfoldedLines = cleaned.split(separator: "\n").map(String.init)
        let hasCalendarHeader = unfoldedLines.contains {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == "BEGIN:VCALENDAR"
        }
        guard hasCalendarHeader else {
            throw ICalParserError.notICalendarData
        }

        var calendarName: String?
        var calendarDescription: String?
        var calendarDefaultTimeZone: TimeZone?
        var vtimezonesByTZID: [String: VTimeZone] = [:]
        var events: [CalendarEvent] = []
        var eventIndexByUID: [String: Int] = [:]
        var exceptionsByMasterUID: [String: [Date]] = [:]
        var warnings: [String] = []

        var componentStack: [String] = []
        var currentBuilder: EventBuilder?
        var currentTimeZoneBuilder: TimeZoneBuilder?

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
                } else if component == "VTIMEZONE" && componentStack.count >= 2 && componentStack[componentStack.count - 2] == "VCALENDAR" {
                    currentTimeZoneBuilder = TimeZoneBuilder()
                } else if component == "STANDARD" || component == "DAYLIGHT" {
                    currentTimeZoneBuilder?.observances.append(VTimeZone.Observance(isDaylight: component == "DAYLIGHT"))
                }
                continue
            }

            if name == "END" {
                let component = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if component == "VEVENT", componentStack.last == "VEVENT", let builder = currentBuilder {
                    switch builder.build(
                        defaultCalendarId: defaultCalendarId,
                        isReadOnly: isReadOnly,
                        fallbackTimeZone: calendarDefaultTimeZone,
                        vtimezones: vtimezonesByTZID
                    ) {
                    case .event(let event, let masterUID, let recurrenceIdDate):
                        // A repeated UID replaces the earlier event (overrides carry a suffixed UID).
                        if let index = eventIndexByUID[event.uid] {
                            events[index] = event
                        } else {
                            eventIndexByUID[event.uid] = events.count
                            events.append(event)
                        }
                        if let masterUID, let recurrenceIdDate {
                            exceptionsByMasterUID[masterUID, default: []].append(recurrenceIdDate)
                        }
                    case .cancelled(let masterUID, let recurrenceIdDate):
                        if let masterUID, let recurrenceIdDate {
                            exceptionsByMasterUID[masterUID, default: []].append(recurrenceIdDate)
                        }
                    case .warning(let message):
                        warnings.append(message)
                    }
                    currentBuilder = nil
                } else if component == "VTIMEZONE", componentStack.last == "VTIMEZONE", let tzBuilder = currentTimeZoneBuilder {
                    if let (tzid, resolved) = tzBuilder.build() {
                        vtimezonesByTZID[tzid] = resolved
                    }
                    currentTimeZoneBuilder = nil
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
            } else if activeComponent == "VTIMEZONE", var tzBuilder = currentTimeZoneBuilder {
                if name == "TZID" {
                    tzBuilder.tzid = value
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                }
                currentTimeZoneBuilder = tzBuilder
            } else if (activeComponent == "STANDARD" || activeComponent == "DAYLIGHT"),
                      componentStack.contains("VTIMEZONE"),
                      var tzBuilder = currentTimeZoneBuilder {
                if let last = tzBuilder.observances.indices.last {
                    switch name {
                    case "TZOFFSETFROM":
                        tzBuilder.observances[last].offsetFrom = Self.parseUTCOffsetSeconds(value)
                    case "TZOFFSETTO":
                        tzBuilder.observances[last].offsetTo = Self.parseUTCOffsetSeconds(value)
                    case "DTSTART":
                        tzBuilder.observances[last].start = Self.date(from: value, in: .gmt)
                    case "RRULE":
                        tzBuilder.observances[last].rule = RecurrenceRule.parse(value, timeZone: .gmt)
                    default:
                        break
                    }
                }
                currentTimeZoneBuilder = tzBuilder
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
                case "X-MICROSOFT-SKYPETEAMSMEETINGURL":
                    builder.teamsMeetingURL = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case "X-GOOGLE-CONFERENCE":
                    builder.googleConferenceURL = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case "STATUS":
                    builder.status = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                case "DTSTART":
                    builder.dtStartRaw = (value, property.parameters)
                case "DTEND":
                    builder.dtEndRaw = (value, property.parameters)
                case "RECURRENCE-ID":
                    builder.recurrenceIdRaw = (value, property.parameters)
                case "DURATION":
                    builder.durationRaw = value.trimmingCharacters(in: .whitespacesAndNewlines)
                case "RRULE":
                    if RecurrenceRule.parse(value) != nil {
                        builder.recurrenceRuleRaw = value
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

        // Fold cancelled or rescheduled RECURRENCE-ID timestamps into their parent recurring series' exceptionDates
        // so moved/cancelled corporate meetings never duplicate or linger at their original slot.
        if !exceptionsByMasterUID.isEmpty {
            for index in events.indices where events[index].recurrenceRule != nil {
                if let extraExceptions = exceptionsByMasterUID[events[index].uid], !extraExceptions.isEmpty {
                    let merged = Set(events[index].exceptionDates + extraExceptions)
                    events[index].exceptionDates = Array(merged).sorted()
                }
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

    /// Normalizes CRLF / CR to LF and removes RFC 5545 folds (a line break followed by space or tab).
    private static func unfold(_ data: Data) -> Data {
        let bytes = [UInt8](data)
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            var byte = bytes[index]
            index += 1
            if byte == UInt8(ascii: "\r") {
                if index < bytes.count, bytes[index] == UInt8(ascii: "\n") {
                    index += 1
                }
                byte = UInt8(ascii: "\n")
            }
            if byte == UInt8(ascii: "\n"), index < bytes.count,
               bytes[index] == UInt8(ascii: " ") || bytes[index] == UInt8(ascii: "\t") {
                index += 1
                continue
            }
            output.append(byte)
        }
        return Data(output)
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
        /// Zone the wall-clock time was written in; `nil` for dates and floating times.
        var timeZone: TimeZone?
    }

    private static func date(from text: String, in timeZone: TimeZone) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        for format in ["yyyyMMdd'T'HHmmss", "yyyyMMdd'T'HHmm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                return date
            }
        }
        return nil
    }

    private func parseDateValue(
        _ raw: String,
        parameters: [String: String],
        fallbackTimeZone: TimeZone?,
        vtimezones: [String: VTimeZone]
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
            return ParsedDateValue(date: date, isAllDay: false, timeZone: .gmt)
        }

        // The wall-clock time read as UTC, which is what VTIMEZONE transitions are compared against.
        guard let wallTime = Self.date(from: trimmed, in: .gmt) else { return nil }
        let zone = parameters["TZID"].flatMap {
            resolveTimeZone(named: $0, at: wallTime, vtimezones: vtimezones)
        } ?? fallbackTimeZone

        // A wall time skipped by spring-forward does not format; RFC 5545 reads it with the offset before the gap.
        let resolved = zone ?? .current
        let date = Self.date(from: trimmed, in: resolved)
            ?? wallTime.addingTimeInterval(-TimeInterval(resolved.secondsFromGMT(for: wallTime - 86_400)))
        return ParsedDateValue(date: date, isAllDay: false, timeZone: zone)
    }

    private func resolveTimeZone(
        named rawName: String,
        at wallTime: Date = .distantPast,
        vtimezones: [String: VTimeZone] = [:]
    ) -> TimeZone? {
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

        if let vtz = vtimezones[trimmed] ?? vtimezones[withoutLeadingSlash] {
            return vtz.timeZone(at: wallTime)
        }

        return nil
    }

    /// Parses an RFC 5545 `TZOFFSETTO` / `TZOFFSETFROM` value (e.g. `"+0100"`, `"-0500"`, `"+0530"`) into seconds.
    private static func parseUTCOffsetSeconds(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 5 || trimmed.count == 7 else { return nil }
        guard let signChar = trimmed.first, signChar == "+" || signChar == "-" else { return nil }
        let sign = signChar == "-" ? -1 : 1
        let digits = String(trimmed.dropFirst())
        guard let hours = Int(digits.prefix(2)),
              let minutes = Int(digits.dropFirst(2).prefix(2)) else {
            return nil
        }
        let seconds = digits.count == 6 ? (Int(digits.suffix(2)) ?? 0) : 0
        return sign * (hours * 3600 + minutes * 60 + seconds)
    }

    /// Extracts the first Microsoft Teams, Google Meet, Zoom, or Webex join URL from freeform text.
    private static func extractMeetingJoinURL(from text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let conferencingHosts = [
            "teams.microsoft.com",
            "teams.live.com",
            "meet.google.com",
            "zoom.us",
            "webex.com"
        ]

        var searchStart = text.startIndex
        while let httpsRange = text.range(of: "https://", options: .caseInsensitive, range: searchStart..<text.endIndex) {
            let candidateStart = httpsRange.lowerBound
            var candidateEnd = httpsRange.upperBound
            while candidateEnd < text.endIndex {
                let ch = text[candidateEnd]
                if ch.isWhitespace || ch == ">" || ch == "\"" || ch == "'" || ch == ")" || ch == "]" {
                    break
                }
                candidateEnd = text.index(after: candidateEnd)
            }

            let rawCandidate = String(text[candidateStart..<candidateEnd])
                .trimmingCharacters(in: CharacterSet(charactersIn: ".,;"))
            if let url = URL(string: rawCandidate),
               let host = url.host?.lowercased(),
               conferencingHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
                return rawCandidate
            }

            searchStart = candidateEnd
        }

        return nil
    }

    private struct TimeZoneBuilder {
        var tzid: String?
        var observances: [VTimeZone.Observance] = []

        func build() -> (String, VTimeZone)? {
            let usable = observances.filter { $0.offsetTo != nil }
            guard let tzid, !tzid.isEmpty, !usable.isEmpty else { return nil }
            return (tzid, VTimeZone(observances: usable))
        }
    }

    /// A custom `VTIMEZONE`, answering with the Foundation zone that behaves like it around a given date.
    /// Dates here are wall-clock times read as UTC.
    private final class VTimeZone {
        struct Observance {
            let isDaylight: Bool
            var offsetFrom: Int?
            var offsetTo: Int?
            var start: Date?
            var rule: RecurrenceRule?
        }

        private let observances: [Observance]
        private var matchesByYear: [Int: TimeZone?] = [:]
        private let calendar = BilingualDateFormatter.makeMondayFirstCalendar(timeZone: .gmt)

        init(observances: [Observance]) {
            self.observances = observances
        }

        func timeZone(at wallTime: Date) -> TimeZone? {
            if Set(observances.compactMap(\.offsetTo)).count > 1 {
                let year = calendar.component(.year, from: wallTime)
                let match = matchesByYear[year] ?? knownTimeZone(matchingYear: year)
                matchesByYear[year] = match
                if let match { return match }
            }
            // shortcut: rules no system zone matches get that date's fixed offset, so a recurring series drifts
            // across a transition; persist the rules if such a feed shows up.
            return TimeZone(secondsFromGMT: offset(at: wallTime))
        }

        private func offset(at wallTime: Date) -> Int {
            let latest = observances
                .compactMap { observance in
                    onsets(of: observance, upTo: wallTime).last.map { (onset: $0, offset: observance.offsetTo) }
                }
                .max { $0.onset < $1.onset }
            if let offset = latest?.offset { return offset }

            // Before the first transition, or no DTSTART at all.
            let earliest = observances.filter { $0.start != nil }.min { $0.start! < $1.start! }
            let standard = observances.first { !$0.isDaylight } ?? observances.first
            return earliest?.offsetFrom ?? standard?.offsetTo ?? 0
        }

        /// Transitions of one observance in the two years up to `limit` (or up to its `UNTIL`).
        private func onsets(of observance: Observance, upTo limit: Date) -> [Date] {
            guard let start = observance.start, start <= limit else { return [] }
            guard let rule = observance.rule else { return [start] }
            let end = max(start, min(limit, rule.until ?? limit))
            let window = DateInterval(start: max(start, end.addingTimeInterval(-800 * 86_400)), end: end + 1)
            let event = CalendarEvent(title: "", startDate: start, endDate: start, recurrenceRule: rule)
            return RecurrenceExpander().occurrences(of: event, in: window, calendar: calendar).map(\.startDate)
        }

        /// First system zone with the same offsets in `year` and the next one, checked monthly and around transitions.
        private func knownTimeZone(matchingYear year: Int) -> TimeZone? {
            let months = (1...24).compactMap { calendar.date(from: DateComponents(year: year, month: $0, day: 15)) }
            guard let last = months.last else { return nil }
            let transitions = observances.flatMap { onsets(of: $0, upTo: last) }
                .filter { calendar.component(.year, from: $0) >= year }
            let samples = (months + transitions.flatMap { [$0 - 86_400, $0 + 86_400] }).map { wallTime in
                (wallTime: wallTime, offset: offset(at: wallTime))
            }
            let candidates = ICalParser.windowsTimeZoneMap.values.sorted() + TimeZone.knownTimeZoneIdentifiers
            return candidates.lazy.compactMap(TimeZone.init(identifier:)).first { zone in
                samples.allSatisfy { zone.secondsFromGMT(for: $0.wallTime - TimeInterval($0.offset)) == $0.offset }
            }
        }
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
        "Turkey Standard Time": "Europe/Istanbul",
        "Israel Standard Time": "Asia/Jerusalem",
        "Arabian Standard Time": "Asia/Dubai",
        "Arab Standard Time": "Asia/Riyadh",
        "South Africa Standard Time": "Africa/Johannesburg",
        "Eastern Standard Time": "America/New_York",
        "US Eastern Standard Time": "America/Indiana/Indianapolis",
        "Central Standard Time": "America/Chicago",
        "Central Standard Time (Mexico)": "America/Mexico_City",
        "Mountain Standard Time": "America/Denver",
        "US Mountain Standard Time": "America/Phoenix",
        "Pacific Standard Time": "America/Los_Angeles",
        "Alaskan Standard Time": "America/Anchorage",
        "Hawaiian Standard Time": "Pacific/Honolulu",
        "Atlantic Standard Time": "America/Halifax",
        "Newfoundland Standard Time": "America/St_Johns",
        "SA Pacific Standard Time": "America/Bogota",
        "E. South America Standard Time": "America/Sao_Paulo",
        "Argentina Standard Time": "America/Argentina/Buenos_Aires",
        "UTC": "GMT",
        "Coordinated Universal Time": "GMT",
        "UTC-08": "Etc/GMT+8",
        "UTC-05": "Etc/GMT+5",
        "UTC+01": "Etc/GMT-1",
        "UTC+02": "Etc/GMT-2",
        "Tokyo Standard Time": "Asia/Tokyo",
        "Korea Standard Time": "Asia/Seoul",
        "China Standard Time": "Asia/Shanghai",
        "Taipei Standard Time": "Asia/Taipei",
        "Singapore Standard Time": "Asia/Singapore",
        "SE Asia Standard Time": "Asia/Bangkok",
        "India Standard Time": "Asia/Kolkata",
        "AUS Eastern Standard Time": "Australia/Sydney",
        "AUS Central Standard Time": "Australia/Darwin",
        "W. Australia Standard Time": "Australia/Perth",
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

        // An absurd length from the file would hang everything that walks the event day by day.
        guard parsedAnyComponent, totalSeconds <= 100 * 366 * 86_400 else { return nil }
        return sign * totalSeconds
    }

    // MARK: - Event Builder

    private enum EventBuildResult {
        case event(CalendarEvent, masterUIDForException: String?, recurrenceIdDate: Date?)
        case cancelled(masterUIDForException: String?, recurrenceIdDate: Date?)
        case warning(String)
    }

    private struct EventBuilder {
        var uid: String?
        var summary: String = ""
        var description: String = ""
        var location: String = ""
        var urlString: String = ""
        var teamsMeetingURL: String?
        var googleConferenceURL: String?
        var status: String?
        var dtStartRaw: (value: String, params: [String: String])?
        var dtEndRaw: (value: String, params: [String: String])?
        var recurrenceIdRaw: (value: String, params: [String: String])?
        var durationRaw: String?
        var recurrenceRuleRaw: String?
        var exDateRaws: [(value: String, params: [String: String])] = []

        func build(
            defaultCalendarId: String,
            isReadOnly: Bool,
            fallbackTimeZone: TimeZone?,
            vtimezones: [String: VTimeZone]
        ) -> EventBuildResult {
            let parser = ICalParser()
            let baseUID = (uid?.isEmpty == false) ? (uid ?? UUID().uuidString) : UUID().uuidString
            let parsedRecurrenceIdDate = recurrenceIdRaw.flatMap {
                parser.parseDateValue(
                    $0.value,
                    parameters: $0.params,
                    fallbackTimeZone: fallbackTimeZone,
                    vtimezones: vtimezones
                )?.date
            }

            if status == "CANCELLED" {
                return .cancelled(
                    masterUIDForException: parsedRecurrenceIdDate != nil ? baseUID : nil,
                    recurrenceIdDate: parsedRecurrenceIdDate
                )
            }

            guard let startRaw = dtStartRaw,
                  let parsedStart = parser.parseDateValue(
                      startRaw.value,
                      parameters: startRaw.params,
                      fallbackTimeZone: fallbackTimeZone,
                      vtimezones: vtimezones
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
                   fallbackTimeZone: fallbackTimeZone,
                   vtimezones: vtimezones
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
                        fallbackTimeZone: fallbackTimeZone,
                        vtimezones: vtimezones
                    ) {
                        exceptionDates.append(parsed.date)
                    }
                }
            }

            let resolvedUID: String
            if let recurrenceIdDate = parsedRecurrenceIdDate {
                let timestamp = Int64(recurrenceIdDate.timeIntervalSince1970.rounded())
                resolvedUID = "\(baseUID)#\(timestamp)"
            } else {
                resolvedUID = baseUID
            }

            let resolvedTitle = summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "Untitled Event"
                : summary.trimmingCharacters(in: .whitespacesAndNewlines)

            let resolvedURL: String = {
                let explicit = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
                if !explicit.isEmpty { return explicit }
                if let teams = teamsMeetingURL, !teams.isEmpty { return teams }
                if let meet = googleConferenceURL, !meet.isEmpty { return meet }
                if let fromLocation = ICalParser.extractMeetingJoinURL(from: location) { return fromLocation }
                if let fromDescription = ICalParser.extractMeetingJoinURL(from: description) { return fromDescription }
                return ""
            }()

            let recurrenceRule = recurrenceRuleRaw.flatMap {
                RecurrenceRule.parse($0, timeZone: parsedStart.timeZone ?? .current)
            }

            let event = CalendarEvent(
                // Subscribed events keep their id across refreshes; file imports must not clash between calendars.
                id: isReadOnly ? "\(defaultCalendarId)#\(resolvedUID)" : UUID().uuidString,
                uid: resolvedUID,
                title: resolvedTitle,
                startDate: startDate,
                endDate: endDate,
                isAllDay: isAllDay,
                location: location,
                notes: description,
                urlString: resolvedURL,
                calendarId: defaultCalendarId,
                recurrenceRule: parsedRecurrenceIdDate == nil ? recurrenceRule : nil,
                exceptionDates: exceptionDates,
                isReadOnly: isReadOnly,
                timeZoneIdentifier: parsedStart.timeZone?.identifier
            )
            return .event(
                event,
                masterUIDForException: parsedRecurrenceIdDate != nil ? baseUID : nil,
                recurrenceIdDate: parsedRecurrenceIdDate
            )
        }
    }
}
