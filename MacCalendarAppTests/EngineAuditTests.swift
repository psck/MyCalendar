import Foundation
import Testing
@testable import MacCalendarApp

/// Regression tests for time zones, BYSETPOS, unfolding, UID handling, overflow limits, and persisted all-day days.
@Suite("Engine Regression Tests")
struct EngineAuditTests {
    private let parser = ICalParser()
    private let expander = RecurrenceExpander()
    private let utc = BilingualDateFormatter.makeMondayFirstCalendar(timeZone: .gmt)
    private let warsaw = BilingualDateFormatter.makeMondayFirstCalendar(timeZone: TimeZone(identifier: "Europe/Warsaw")!)

    private func date(
        _ calendar: Calendar,
        _ year: Int,
        _ month: Int,
        _ day: Int,
        _ hour: Int = 0,
        _ minute: Int = 0,
        _ second: Int = 0
    ) -> Date {
        calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        )!
    }

    private func events(_ body: String, isReadOnly: Bool = false, calendarId: String = "cal") throws -> [CalendarEvent] {
        try parser.parse(
            string: "BEGIN:VCALENDAR\n\(body)\nEND:VCALENDAR",
            defaultCalendarId: calendarId,
            isReadOnly: isReadOnly
        ).events
    }

    private func starts(of event: CalendarEvent, from: Date, to: Date) -> [Date] {
        expander.occurrences(of: event, in: DateInterval(start: from, end: to), calendar: warsaw).map(\.startDate)
    }

    // MARK: - Event time zones

    @Test("Weekly series repeats on the weekday and wall time of its own zone")
    func recurrenceExpandsInEventZone() throws {
        let losAngeles = try #require(try events("""
        BEGIN:VEVENT
        UID:la
        DTSTART;TZID=America/Los_Angeles:20261102T170000
        RRULE:FREQ=WEEKLY;BYDAY=MO;COUNT=3
        END:VEVENT
        """).first)
        #expect(losAngeles.timeZoneIdentifier == "America/Los_Angeles")
        #expect(starts(of: losAngeles, from: date(utc, 2026, 11, 1), to: date(utc, 2026, 12, 1)) == [
            date(warsaw, 2026, 11, 3, 2), date(warsaw, 2026, 11, 10, 2), date(warsaw, 2026, 11, 17, 2)
        ])

        let newYork = try #require(try events("""
        BEGIN:VEVENT
        UID:ny
        DTSTART;TZID=America/New_York:20270302T090000
        RRULE:FREQ=WEEKLY;COUNT=4
        END:VEVENT
        """).first)
        #expect(starts(of: newYork, from: date(utc, 2027, 3, 1), to: date(utc, 2027, 4, 1)) == [
            date(warsaw, 2027, 3, 2, 15), date(warsaw, 2027, 3, 9, 15),
            date(warsaw, 2027, 3, 16, 14), date(warsaw, 2027, 3, 23, 14)
        ])
    }

    @Test("EXDATE and RECURRENCE-ID still match a series expanded in its own zone")
    func exceptionsMatchInEventZone() throws {
        let parsed = try events("""
        BEGIN:VEVENT
        UID:ny
        DTSTART;TZID=America/New_York:20270302T090000
        RRULE:FREQ=WEEKLY;COUNT=4
        EXDATE;TZID=America/New_York:20270316T090000
        END:VEVENT
        BEGIN:VEVENT
        UID:ny
        RECURRENCE-ID;TZID=America/New_York:20270323T090000
        DTSTART;TZID=America/New_York:20270323T120000
        END:VEVENT
        """)
        let master = try #require(parsed.first { $0.recurrenceRule != nil })
        #expect(starts(of: master, from: date(utc, 2027, 3, 1), to: date(utc, 2027, 4, 1)) == [
            date(warsaw, 2027, 3, 2, 15), date(warsaw, 2027, 3, 9, 15)
        ])
    }

    @Test("Zone identifier is UTC for Z times and absent for floating and all-day events")
    func zoneIdentifierByDateForm() throws {
        let parsed = try events("""
        BEGIN:VEVENT
        UID:z
        DTSTART:20261102T170000Z
        END:VEVENT
        BEGIN:VEVENT
        UID:floating
        DTSTART:20261102T170000
        END:VEVENT
        BEGIN:VEVENT
        UID:day
        DTSTART;VALUE=DATE;TZID=America/New_York:20261102
        END:VEVENT
        """)
        #expect(parsed.map(\.timeZoneIdentifier) == ["GMT", nil, nil])

        let named = try #require(try events("""
        X-WR-TIMEZONE:America/New_York
        BEGIN:VEVENT
        UID:calendar-zone
        DTSTART:20261102T170000
        END:VEVENT
        """).first)
        #expect(named.timeZoneIdentifier == "America/New_York")
    }

    @Test("Date-only UNTIL is read in the event's zone")
    func untilReadInEventZone() throws {
        let event = try #require(try events("""
        BEGIN:VEVENT
        UID:until
        DTSTART;TZID=America/Los_Angeles:20261102T200000
        RRULE:FREQ=DAILY;UNTIL=20261104
        END:VEVENT
        """).first)
        #expect(starts(of: event, from: date(utc, 2026, 11, 1), to: date(utc, 2026, 12, 1)).count == 3)
    }

    // MARK: - Custom VTIMEZONE

    private func customZone(standard: String, daylight: String) -> String {
        """
        BEGIN:VTIMEZONE
        TZID:Customized Time Zone
        BEGIN:STANDARD
        DTSTART:16010101T030000
        TZOFFSETFROM:\(daylight)
        TZOFFSETTO:\(standard)
        RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10
        END:STANDARD
        BEGIN:DAYLIGHT
        DTSTART:16010101T020000
        TZOFFSETFROM:\(standard)
        TZOFFSETTO:\(daylight)
        RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3
        END:DAYLIGHT
        END:VTIMEZONE
        """
    }

    private func customEvent(_ uid: String, _ start: String, extra: String = "") -> String {
        """
        BEGIN:VEVENT
        UID:\(uid)
        DTSTART;TZID="Customized Time Zone":\(start)
        \(extra)
        END:VEVENT
        """
    }

    @Test("Custom VTIMEZONE picks the daylight or standard offset by date and keeps wall time across the change")
    func customZoneWithDaylightSaving() throws {
        let parsed = try events([
            customZone(standard: "+0100", daylight: "+0200"),
            customEvent("summer", "20270701T100000"),
            customEvent("winter", "20270115T100000"),
            customEvent("series", "20270322T100000", extra: "RRULE:FREQ=WEEKLY;COUNT=3")
        ].joined(separator: "\n"))

        #expect(parsed.count == 3)
        #expect(parsed[0].startDate == date(utc, 2027, 7, 1, 8))
        #expect(parsed[1].startDate == date(utc, 2027, 1, 15, 9))
        #expect(starts(of: parsed[2], from: date(utc, 2027, 3, 1), to: date(utc, 2027, 5, 1)) == [
            date(utc, 2027, 3, 22, 9), date(utc, 2027, 3, 29, 8), date(utc, 2027, 4, 5, 8)
        ])
    }

    @Test("A start time skipped by the spring-forward transition keeps the event")
    func skippedWallTime() throws {
        let parsed = try events([
            customZone(standard: "+0100", daylight: "+0200"),
            customEvent("gap", "20270328T023000")
        ].joined(separator: "\n"))
        #expect(parsed.map(\.startDate) == [date(utc, 2027, 3, 28, 1, 30)])
    }

    @Test("Custom VTIMEZONE without a matching system zone uses the offset in force on the event date")
    func customZoneWithoutSystemEquivalent() throws {
        let parsed = try events([
            customZone(standard: "+0107", daylight: "+0207"),
            customEvent("summer", "20270701T100000"),
            customEvent("winter", "20270115T100000")
        ].joined(separator: "\n"))

        #expect(parsed.map(\.startDate) == [date(utc, 2027, 7, 1, 7, 53), date(utc, 2027, 1, 15, 8, 53)])
        let identifier = try #require(parsed.first?.timeZoneIdentifier)
        #expect(TimeZone(identifier: identifier)?.secondsFromGMT() == 2 * 3600 + 7 * 60)
    }

    // MARK: - BYSETPOS

    private func days(_ rrule: String, start: Date, until end: Date) throws -> [Date] {
        let rule = try #require(RecurrenceRule.parse(rrule, timeZone: .gmt))
        let event = CalendarEvent(title: "Positions", startDate: start, endDate: start, recurrenceRule: rule)
        return expander.occurrences(of: event, in: DateInterval(start: start, end: end), calendar: utc).map(\.startDate)
    }

    @Test("BYSETPOS selects positions within each month, year, and week, counting negatives from the end")
    func bySetPos() throws {
        #expect(try days(
            "FREQ=MONTHLY;BYDAY=TU;BYSETPOS=2",
            start: date(utc, 2026, 11, 10), until: date(utc, 2027, 2, 1)
        ) == [date(utc, 2026, 11, 10), date(utc, 2026, 12, 8), date(utc, 2027, 1, 12)])

        #expect(try days(
            "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-1;COUNT=3",
            start: date(utc, 2026, 11, 30), until: date(utc, 2027, 3, 1)
        ) == [date(utc, 2026, 11, 30), date(utc, 2026, 12, 31), date(utc, 2027, 1, 29)])

        #expect(try days(
            "FREQ=YEARLY;BYMONTH=11;BYDAY=TH;BYSETPOS=4",
            start: date(utc, 2026, 11, 26), until: date(utc, 2028, 1, 1)
        ) == [date(utc, 2026, 11, 26), date(utc, 2027, 11, 25)])

        #expect(try days(
            "FREQ=YEARLY;BYDAY=MO;BYSETPOS=-1",
            start: date(utc, 2026, 12, 28), until: date(utc, 2028, 1, 1)
        ) == [date(utc, 2026, 12, 28), date(utc, 2027, 12, 27)])

        #expect(try days(
            "FREQ=WEEKLY;BYDAY=MO,WE,FR;BYSETPOS=-1;COUNT=2",
            start: date(utc, 2026, 11, 2), until: date(utc, 2026, 12, 1)
        ) == [date(utc, 2026, 11, 6), date(utc, 2026, 11, 13)])
    }

    // MARK: - Unfolding and encodings

    @Test("A UTF-8 character split by line folding survives, and Latin-1 files still decode")
    func foldedMultiByteCharacter() throws {
        let letter = Array("ó".utf8)
        var data = Data("BEGIN:VCALENDAR\r\nBEGIN:VEVENT\r\nUID:fold\r\nDTSTART:20261115T100000Z\r\nSUMMARY:Zaż".utf8)
        data.append(letter[0])
        data.append(contentsOf: Array("\r\n ".utf8))
        data.append(letter[1])
        data.append(contentsOf: Array("łć\r\nLOCATION:Łódź\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n".utf8))

        let event = try #require(try parser.parse(data: data).events.first)
        #expect(event.title == "Zażółć")
        #expect(event.location == "Łódź")

        let latin1 = "BEGIN:VCALENDAR\nBEGIN:VEVENT\nUID:l\nDTSTART:20261115T100000Z\nSUMMARY:Café\nEND:VEVENT\nEND:VCALENDAR"
        let latinData = try #require(latin1.data(using: .isoLatin1))
        #expect(try parser.parse(data: latinData).events.first?.title == "Café")
    }

    // MARK: - UID handling

    private let duplicatedUIDs = """
    BEGIN:VEVENT
    UID:dup
    DTSTART:20261102T090000Z
    RRULE:FREQ=WEEKLY;COUNT=3
    SUMMARY:First
    END:VEVENT
    BEGIN:VEVENT
    UID:dup
    RECURRENCE-ID:20261109T090000Z
    DTSTART:20261109T120000Z
    SUMMARY:Moved
    END:VEVENT
    BEGIN:VEVENT
    UID:dup
    DTSTART:20261102T090000Z
    RRULE:FREQ=WEEKLY;COUNT=3
    SUMMARY:Last
    END:VEVENT
    """

    @Test("A repeated UID keeps the last event without swallowing RECURRENCE-ID overrides")
    func duplicateUIDs() throws {
        let parsed = try events(duplicatedUIDs)
        #expect(parsed.map(\.title) == ["Last", "Moved"])
        #expect(parsed.first?.exceptionDates == [date(utc, 2026, 11, 9, 9)])
        #expect(parsed.allSatisfy { $0.calendarId == "cal" })
    }

    @Test("Subscribed events keep stable ids per calendar while file imports stay random")
    func eventIdStability() throws {
        let first = try events(duplicatedUIDs, isReadOnly: true).map(\.id)
        #expect(try events(duplicatedUIDs, isReadOnly: true).map(\.id) == first)
        #expect(Set(first).count == 2)
        #expect(Set(try events(duplicatedUIDs, isReadOnly: true, calendarId: "other").map(\.id)).isDisjoint(with: first))
        #expect(Set(try events(duplicatedUIDs).map(\.id)).isDisjoint(with: try events(duplicatedUIDs).map(\.id)))
    }

    @Test("Events without an explicit calendar belong to none")
    func defaultCalendarId() throws {
        #expect(CalendarEvent(title: "Loose", startDate: .now, endDate: .now).calendarId == "")
        let parsed = try parser.parse(string: "BEGIN:VCALENDAR\nBEGIN:VEVENT\nDTSTART:20261102T090000Z\nEND:VEVENT\nEND:VCALENDAR")
        #expect(parsed.events.first?.calendarId == "")
    }

    // MARK: - Hostile numbers

    @Test("Huge INTERVAL, ordinal, and DURATION values from a file do not crash", arguments: RecurrenceFrequency.allCases)
    func hugeNumbers(frequency: RecurrenceFrequency) throws {
        let start = date(utc, 2026, 11, 2, 9)
        // Built directly, as decoded from already saved data.
        let rule = RecurrenceRule(
            frequency: frequency,
            interval: 2_000_000_000_000_000_000,
            byDay: frequency == .daily ? [] : [ByDayRule(ordinal: .min, weekday: .monday)],
            byMonthDay: frequency == .daily ? [.min] : [],
            bySetPos: [.min, .max]
        )
        let event = CalendarEvent(title: "Huge", startDate: start, endDate: start, recurrenceRule: rule)
        _ = expander.occurrences(of: event, in: DateInterval(start: start, end: date(utc, 2030, 1, 1)), calendar: utc)
        #expect(!rule.summaryText.isEmpty)

        let plain = CalendarEvent(
            title: "Huge interval",
            startDate: start,
            endDate: start,
            recurrenceRule: RecurrenceRule(frequency: frequency, interval: .max)
        )
        let range = DateInterval(start: start, end: date(utc, 2030, 1, 1))
        #expect(expander.occurrences(of: plain, in: range, calendar: utc).first?.startDate == start)
    }

    @Test("An absurd DURATION is ignored")
    func hugeDuration() throws {
        let event = try #require(try events("""
        BEGIN:VEVENT
        UID:long
        DTSTART:20261102T090000Z
        DURATION:P99999999999999999999W
        END:VEVENT
        """).first)
        #expect(event.endDate == event.startDate)
    }

    // MARK: - Persisted all-day days

    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func decode(_ data: Data) throws -> CalendarEvent {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CalendarEvent.self, from: data)
    }

    private func savedJSON(dayKeys: String) -> Data {
        // Instants deliberately far from the saved days: only the day keys can produce the expected dates.
        Data("""
        {"id":"a","uid":"a","title":"Christmas","startDate":"2000-01-01T00:00:00Z","endDate":"2000-01-01T23:00:00Z",
        "isAllDay":true,"location":"","notes":"","urlString":"","calendarId":"c","isReadOnly":false,
        "timeZoneIdentifier":"Europe/Warsaw","exceptionDates":["2000-01-01T00:00:00Z"],
        "recurrenceRule":{"frequency":"DAILY","interval":1,"until":"2000-01-05T00:00:00Z","byDay":[],
        "byMonthDay":[],"byMonth":[],"weekStart":"MO"}\(dayKeys)}
        """.utf8)
    }

    @Test("All-day events are rebuilt on their saved calendar days in the current zone")
    func allDayDaysRebuilt() throws {
        let local = BilingualDateFormatter.makeMondayFirstCalendar()
        let event = try decode(savedJSON(
            dayKeys: #","startDay":[2026,12,25],"endDay":[2026,12,26],"exceptionDays":[[2026,12,27]],"untilDay":[2026,12,31]"#
        ))
        #expect(event.startDate == date(local, 2026, 12, 25))
        #expect(event.endDate == date(local, 2026, 12, 26, 23, 59, 59))
        #expect(event.exceptionDates == [date(local, 2026, 12, 27)])
        #expect(event.recurrenceRule?.until == date(local, 2026, 12, 31, 23, 59, 59))
        #expect(event.timeZoneIdentifier == nil)
    }

    @Test("Files without the new keys decode their instants unchanged")
    func oldFilesDecode() throws {
        let event = try decode(savedJSON(dayKeys: ""))
        let instant = date(utc, 2000, 1, 1)
        #expect(event.startDate == instant)
        #expect(event.exceptionDates == [instant])
        #expect(event.recurrenceRule?.until == date(utc, 2000, 1, 5))
        #expect(event.recurrenceRule?.bySetPos == nil)
    }

    @Test("Encoding adds day keys only to all-day events that start at local midnight, and round-trips")
    func allDayEncoding() throws {
        let local = BilingualDateFormatter.makeMondayFirstCalendar()
        let allDay = CalendarEvent(
            title: "Holiday",
            startDate: date(local, 2026, 12, 25),
            endDate: date(local, 2026, 12, 25, 23, 59, 59),
            isAllDay: true,
            recurrenceRule: RecurrenceRule(frequency: .yearly, until: date(local, 2028, 12, 25, 23, 59, 59), bySetPos: [1]),
            exceptionDates: [date(local, 2027, 12, 25)]
        )
        let data = try encoder().encode(allDay)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["startDay"] as? [Int] == [2026, 12, 25])
        #expect(object["endDay"] as? [Int] == [2026, 12, 25])
        #expect(try decode(data) == allDay)

        let timed = CalendarEvent(
            title: "Call",
            startDate: date(local, 2026, 12, 25),
            endDate: date(local, 2026, 12, 25, 1),
            timeZoneIdentifier: "America/New_York"
        )
        let timedData = try encoder().encode(timed)
        #expect(!String(decoding: timedData, as: UTF8.self).contains("startDay"))
        #expect(try decode(timedData) == timed)

        // Instants from another zone must be left alone rather than frozen onto the wrong day.
        var foreign = allDay
        foreign.startDate = date(local, 2026, 12, 24, 23)
        #expect(!String(decoding: try encoder().encode(foreign), as: UTF8.self).contains("startDay"))
    }

    // MARK: - Timeline on DST days

    @Test("Timeline positions follow the wall clock on both daylight-saving transition days")
    func timelineOnTransitionDays() throws {
        for (month, day) in [(3, 28), (10, 31)] {
            let occurrences = [
                (date(warsaw, 2027, month, day, 10), date(warsaw, 2027, month, day, 11)),
                (date(warsaw, 2027, month, day - 1, 23), date(warsaw, 2027, month, day, 4)),
                (date(warsaw, 2027, month, day, 23), date(warsaw, 2027, month, day, 23, 30).addingTimeInterval(3600))
            ].map { start, end in
                EventOccurrence(
                    event: CalendarEvent(title: "DST", startDate: start, endDate: end),
                    startDate: start,
                    endDate: end,
                    isRecurringInstance: false
                )
            }
            let layouts = TimelineLayoutHelper.layout(
                occurrences: occurrences,
                on: date(warsaw, 2027, month, day),
                calendar: warsaw
            )
            #expect(layouts.map(\.startMinutes) == [0, 600, 1380])
            #expect(layouts.map(\.durationMinutes) == [240, 60, 60])
        }
    }
}
