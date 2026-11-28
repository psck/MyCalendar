import Foundation
import Testing
@testable import MacCalendarApp

@Suite("ICalParser Tests")
struct ICalParserTests {
    private let parser = ICalParser()

    private func makeUTCDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        )!
    }

    @Test("Unfolds RFC 5545 CRLF+space and LF+tab lines and unescapes text sequences")
    func lineUnfoldingAndTextUnescaping() throws {
        let ics =
            "BEGIN:VCALENDAR\r\n" +
            "VERSION:2.0\r\n" +
            "BEGIN:VEVENT\r\n" +
            "UID:fold-test-1\r\n" +
            "DTSTART:20261115T100000Z\r\n" +
            "DTEND:20261115T110000Z\r\n" +
            "SUMMARY:Quarterly\\, Planning\\;\r\n" +
            "  Session\\\\2026\n" +
            "\t Final\r\n" +
            "DESCRIPTION:Line 1\\nLine 2\\, with comma\\; semicolon\\\\backslash\r\n" +
            "END:VEVENT\r\n" +
            "END:VCALENDAR\r\n"

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 1)
        let event = try #require(parsed.events.first)
        #expect(event.title == "Quarterly, Planning; Session\\2026 Final")
        #expect(event.notes == "Line 1\nLine 2, with comma; semicolon\\backslash")
    }

    @Test("Preserves Polish UTF-8 diacritics across string and Data parsing")
    func polishUTF8Diacritics() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        X-WR-CALNAME:Święta w Polsce
        BEGIN:VEVENT
        UID:pl-diacritics-1
        DTSTART;VALUE=DATE:20261111
        DTEND;VALUE=DATE:20261112
        SUMMARY:Święto Niepodległości
        DESCRIPTION:Zażółć gęślą jaźń
        LOCATION:Łódź, Kraków, Gdańsk
        END:VEVENT
        END:VCALENDAR
        """

        let data = Data(ics.utf8)
        let parsed = try parser.parse(data: data)
        #expect(parsed.calendarName == "Święta w Polsce")
        let event = try #require(parsed.events.first)
        #expect(event.title == "Święto Niepodległości")
        #expect(event.notes == "Zażółć gęślą jaźń")
        #expect(event.location == "Łódź, Kraków, Gdańsk")
    }

    @Test("Extracts X-WR-CALNAME and X-WR-CALDESC metadata")
    func calendarMetadataExtraction() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        X-WR-CALNAME:Engineering\\, Core Team
        X-WR-CALDESC:Release milestones\\; sprint demos\\nQ4 schedule
        BEGIN:VEVENT
        UID:meta-1
        DTSTART:20261115T090000Z
        DTEND:20261115T100000Z
        SUMMARY:Kickoff
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.calendarName == "Engineering, Core Team")
        #expect(parsed.calendarDescription == "Release milestones; sprint demos\nQ4 schedule")
    }

    @Test("Parses UTC, IANA TZID, Windows TZID, and floating local date-times")
    func timeZoneParsingVariants() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:tz-utc
        DTSTART:20261115T143000Z
        DTEND:20261115T153000Z
        SUMMARY:UTC Event
        END:VEVENT
        BEGIN:VEVENT
        UID:tz-iana
        DTSTART;TZID=Europe/Warsaw:20261115T153000
        DTEND;TZID=Europe/Warsaw:20261115T163000
        SUMMARY:IANA Warsaw Event
        END:VEVENT
        BEGIN:VEVENT
        UID:tz-windows
        DTSTART;TZID="Central European Standard Time":20261115T153000
        DTEND;TZID="Central European Standard Time":20261115T163000
        SUMMARY:Windows TZ Event
        END:VEVENT
        BEGIN:VEVENT
        UID:tz-floating
        DTSTART:20261115T091500
        DTEND:20261115T104500
        SUMMARY:Floating Local Event
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 4)

        let expectedUTCStart = makeUTCDate(year: 2026, month: 11, day: 15, hour: 14, minute: 30)
        let expectedUTCEnd = makeUTCDate(year: 2026, month: 11, day: 15, hour: 15, minute: 30)

        let utcEvent = try #require(parsed.events.first { $0.uid == "tz-utc" })
        #expect(utcEvent.startDate == expectedUTCStart)
        #expect(utcEvent.endDate == expectedUTCEnd)

        // Europe/Warsaw in November is CET (UTC+1), so 15:30 local == 14:30 UTC
        let ianaEvent = try #require(parsed.events.first { $0.uid == "tz-iana" })
        #expect(ianaEvent.startDate == expectedUTCStart)
        #expect(ianaEvent.endDate == expectedUTCEnd)

        // "Central European Standard Time" maps to Europe/Warsaw
        let windowsEvent = try #require(parsed.events.first { $0.uid == "tz-windows" })
        #expect(windowsEvent.startDate == expectedUTCStart)
        #expect(windowsEvent.endDate == expectedUTCEnd)

        // Floating time resolves in TimeZone.current
        let floatingEvent = try #require(parsed.events.first { $0.uid == "tz-floating" })
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = .current
        let startComps = localCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: floatingEvent.startDate)
        let endComps = localCalendar.dateComponents([.year, .month, .day, .hour, .minute], from: floatingEvent.endDate)
        #expect(startComps.year == 2026 && startComps.month == 11 && startComps.day == 15)
        #expect(startComps.hour == 9 && startComps.minute == 15)
        #expect(endComps.hour == 10 && endComps.minute == 45)
    }

    @Test("Handles VALUE=DATE exclusive DTEND for single-day and multi-day all-day events")
    func valueDateExclusiveDTEnd() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:allday-single
        DTSTART;VALUE=DATE:20261111
        DTEND;VALUE=DATE:20261112
        SUMMARY:Single Day Holiday
        END:VEVENT
        BEGIN:VEVENT
        UID:allday-three
        DTSTART;VALUE=DATE:20261111
        DTEND;VALUE=DATE:20261114
        SUMMARY:Three Day Conference
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 2)

        let localCalendar = BilingualDateFormatter.makeMondayFirstCalendar()

        let single = try #require(parsed.events.first { $0.uid == "allday-single" })
        #expect(single.isAllDay)
        #expect(localCalendar.isDate(single.startDate, inSameDayAs: single.endDate))
        #expect(localCalendar.component(.month, from: single.startDate) == 11)
        #expect(localCalendar.component(.day, from: single.startDate) == 11)
        #expect(localCalendar.component(.day, from: single.endDate) == 11)

        let threeDay = try #require(parsed.events.first { $0.uid == "allday-three" })
        #expect(threeDay.isAllDay)
        #expect(localCalendar.component(.day, from: threeDay.startDate) == 11)
        #expect(localCalendar.component(.day, from: threeDay.endDate) == 13)
        let daySpan = localCalendar.dateComponents(
            [.day],
            from: localCalendar.startOfDay(for: threeDay.startDate),
            to: localCalendar.startOfDay(for: threeDay.endDate)
        ).day
        #expect(daySpan == 2) // Nov 11, 12, 13 inclusive -> 3 calendar days
    }

    @Test("Parses DURATION (PT1H30M and P1D) when DTEND is absent")
    func durationParsing() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:dur-timed
        DTSTART:20261115T100000Z
        DURATION:PT1H30M
        SUMMARY:Timed Duration
        END:VEVENT
        BEGIN:VEVENT
        UID:dur-allday
        DTSTART;VALUE=DATE:20261111
        DURATION:P1D
        SUMMARY:All Day Duration
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 2)

        let timed = try #require(parsed.events.first { $0.uid == "dur-timed" })
        #expect(!timed.isAllDay)
        #expect(timed.endDate.timeIntervalSince(timed.startDate) == 90 * 60)

        let allDay = try #require(parsed.events.first { $0.uid == "dur-allday" })
        #expect(allDay.isAllDay)
        let localCalendar = BilingualDateFormatter.makeMondayFirstCalendar()
        #expect(localCalendar.isDate(allDay.startDate, inSameDayAs: allDay.endDate))
        #expect(localCalendar.component(.day, from: allDay.endDate) == 11)
    }

    @Test("Nested VALARM does not overwrite parent VEVENT SUMMARY or DESCRIPTION")
    func nestedValarmIsolation() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:valarm-isolation-1
        DTSTART:20261115T140000Z
        DTEND:20261115T150000Z
        SUMMARY:Board Review
        DESCRIPTION:Original meeting agenda
        BEGIN:VALARM
        ACTION:DISPLAY
        TRIGGER:-PT15M
        SUMMARY:ALARM POPUP TITLE
        DESCRIPTION:This is a reminder alarm
        END:VALARM
        LOCATION:Conference Room A
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 1)
        let event = try #require(parsed.events.first)
        #expect(event.title == "Board Review")
        #expect(event.notes == "Original meeting agenda")
        #expect(event.location == "Conference Room A")
    }

    @Test("Parses RRULE, multi-value EXDATE, and filters out STATUS:CANCELLED events")
    func rruleExdateAndCancelledStatus() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:recurring-1
        DTSTART:20261102T090000Z
        DTEND:20261102T093000Z
        SUMMARY:Weekly Standup
        RRULE:FREQ=WEEKLY;INTERVAL=1;BYDAY=MO,WE,FR;COUNT=6
        EXDATE:20261104T090000Z,20261106T090000Z
        END:VEVENT
        BEGIN:VEVENT
        UID:cancelled-1
        DTSTART:20261105T120000Z
        DTEND:20261105T130000Z
        SUMMARY:Cancelled Lunch
        STATUS:CANCELLED
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 1)

        let event = try #require(parsed.events.first)
        #expect(event.uid == "recurring-1")

        let rule = try #require(event.recurrenceRule)
        #expect(rule.frequency == .weekly)
        #expect(rule.interval == 1)
        #expect(rule.count == 6)
        #expect(rule.byDay.map(\.weekday) == [.monday, .wednesday, .friday])

        #expect(event.exceptionDates.count == 2)
        #expect(event.exceptionDates.contains(makeUTCDate(year: 2026, month: 11, day: 4, hour: 9, minute: 0)))
        #expect(event.exceptionDates.contains(makeUTCDate(year: 2026, month: 11, day: 6, hour: 9, minute: 0)))
    }

    @Test("Invalid or empty input throws expected ICalParserError")
    func invalidInputThrowsExpectedErrors() {
        let emptyError = #expect(throws: ICalParserError.self) {
            try parser.parse(data: Data())
        }
        if case .emptyCalendar = emptyError {
            // Expected
        } else {
            Issue.record("Expected ICalParserError.emptyCalendar for empty Data, got \(String(describing: emptyError))")
        }

        let whitespaceError = #expect(throws: ICalParserError.self) {
            try parser.parse(string: "   \r\n\t  ")
        }
        if case .emptyCalendar = whitespaceError {
            // Expected
        } else {
            Issue.record("Expected ICalParserError.emptyCalendar for whitespace string, got \(String(describing: whitespaceError))")
        }

        let invalidError = #expect(throws: ICalParserError.self) {
            try parser.parse(string: "<html><body>Not an iCalendar payload</body></html>")
        }
        if case .notICalendarData = invalidError {
            // Expected
        } else {
            Issue.record("Expected ICalParserError.notICalendarData, got \(String(describing: invalidError))")
        }
    }

    @Test("Reconciles Outlook 365 RECURRENCE-ID rescheduled and cancelled occurrences without ghost duplicates")
    func outlookRecurrenceIdRescheduledAndCancelled() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        PRODID:-//Microsoft Corporation//Outlook 16.0 MIMEDIR//EN
        BEGIN:VEVENT
        UID:040000008200E000-series-1
        DTSTART:20261102T090000Z
        DTEND:20261102T093000Z
        RRULE:FREQ=WEEKLY;COUNT=3
        SUMMARY:Weekly Engineering Sync
        END:VEVENT
        BEGIN:VEVENT
        UID:040000008200E000-series-1
        RECURRENCE-ID:20261109T090000Z
        DTSTART:20261109T140000Z
        DTEND:20261109T143000Z
        SUMMARY:Weekly Engineering Sync (Moved)
        END:VEVENT
        BEGIN:VEVENT
        UID:040000008200E000-series-1
        RECURRENCE-ID:20261116T090000Z
        DTSTART:20261116T090000Z
        DTEND:20261116T093000Z
        STATUS:CANCELLED
        SUMMARY:Weekly Engineering Sync
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics, isReadOnly: true)
        #expect(parsed.events.count == 2)

        let master = try #require(parsed.events.first(where: { $0.recurrenceRule != nil }))
        let moved = try #require(parsed.events.first(where: { $0.recurrenceRule == nil }))

        #expect(master.uid == "040000008200E000-series-1")
        #expect(moved.uid != master.uid)
        #expect(moved.uid.hasPrefix("040000008200E000-series-1#"))
        #expect(moved.title == "Weekly Engineering Sync (Moved)")
        #expect(master.exceptionDates.count == 2)

        let expander = RecurrenceExpander()
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let window = DateInterval(
            start: makeUTCDate(year: 2026, month: 11, day: 1, hour: 0, minute: 0),
            end: makeUTCDate(year: 2026, month: 11, day: 30, hour: 0, minute: 0)
        )

        let allOccurrences = parsed.events.flatMap { expander.occurrences(of: $0, in: window, calendar: utcCal) }
            .sorted { $0.startDate < $1.startDate }

        // Only Nov 2 09:00 (master) and Nov 9 14:00 (moved) remain; Nov 9 09:00 and Nov 16 09:00 are excluded.
        #expect(allOccurrences.count == 2)
        #expect(allOccurrences[0].startDate == makeUTCDate(year: 2026, month: 11, day: 2, hour: 9, minute: 0))
        #expect(allOccurrences[1].startDate == makeUTCDate(year: 2026, month: 11, day: 9, hour: 14, minute: 0))
        #expect(allOccurrences[1].title == "Weekly Engineering Sync (Moved)")
    }

    @Test("Resolves Outlook Customized Time Zone via VTIMEZONE offset and expanded Windows TZIDs")
    func vtimezoneAndExpandedWindowsTimeZones() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VTIMEZONE
        TZID:Customized Time Zone
        BEGIN:STANDARD
        DTSTART:16010101T030000
        TZOFFSETFROM:+0300
        TZOFFSETTO:+0200
        END:STANDARD
        END:VTIMEZONE
        BEGIN:VEVENT
        UID:custom-vtz-1
        DTSTART;TZID="Customized Time Zone":20261115T120000
        DTEND;TZID="Customized Time Zone":20261115T130000
        SUMMARY:Custom TZ Meeting
        END:VEVENT
        BEGIN:VEVENT
        UID:expanded-win-tz
        DTSTART;TZID="SE Asia Standard Time":20261115T170000
        DTEND;TZID="SE Asia Standard Time":20261115T180000
        SUMMARY:Bangkok Sync
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 2)

        let customEvent = try #require(parsed.events.first(where: { $0.uid == "custom-vtz-1" }))
        // 12:00 at +0200 == 10:00 UTC
        #expect(customEvent.startDate == makeUTCDate(year: 2026, month: 11, day: 15, hour: 10, minute: 0))

        let bangkokEvent = try #require(parsed.events.first(where: { $0.uid == "expanded-win-tz" }))
        // 17:00 Asia/Bangkok (+0700) == 10:00 UTC
        #expect(bangkokEvent.startDate == makeUTCDate(year: 2026, month: 11, day: 15, hour: 10, minute: 0))
    }

    @Test("Extracts Teams, Google Meet, and Zoom join URLs when URL property is omitted")
    func meetingJoinURLExtraction() throws {
        let ics = """
        BEGIN:VCALENDAR
        VERSION:2.0
        BEGIN:VEVENT
        UID:teams-prop
        DTSTART:20261115T090000Z
        DTEND:20261115T093000Z
        SUMMARY:Teams Header Meeting
        X-MICROSOFT-SKYPETEAMSMEETINGURL:https://teams.microsoft.com/l/meetup-join/abc123
        END:VEVENT
        BEGIN:VEVENT
        UID:meet-prop
        DTSTART:20261115T100000Z
        DTEND:20261115T103000Z
        SUMMARY:Google Meet Event
        X-GOOGLE-CONFERENCE:https://meet.google.com/abc-defg-hij
        END:VEVENT
        BEGIN:VEVENT
        UID:desc-teams
        DTSTART:20261115T110000Z
        DTEND:20261115T113000Z
        SUMMARY:Description Teams Link
        DESCRIPTION:Join the meeting now: <https://teams.microsoft.com/l/meetup-join/xyz789>\\nMeeting ID: 123
        END:VEVENT
        BEGIN:VEVENT
        UID:explicit-url-wins
        DTSTART:20261115T120000Z
        DTEND:20261115T123000Z
        SUMMARY:Explicit URL Precedence
        URL:https://example.com/custom-agenda
        X-MICROSOFT-SKYPETEAMSMEETINGURL:https://teams.microsoft.com/l/meetup-join/ignored
        END:VEVENT
        END:VCALENDAR
        """

        let parsed = try parser.parse(string: ics)
        #expect(parsed.events.count == 4)

        let teamsProp = try #require(parsed.events.first(where: { $0.uid == "teams-prop" }))
        #expect(teamsProp.urlString == "https://teams.microsoft.com/l/meetup-join/abc123")

        let meetProp = try #require(parsed.events.first(where: { $0.uid == "meet-prop" }))
        #expect(meetProp.urlString == "https://meet.google.com/abc-defg-hij")

        let descTeams = try #require(parsed.events.first(where: { $0.uid == "desc-teams" }))
        #expect(descTeams.urlString == "https://teams.microsoft.com/l/meetup-join/xyz789")

        let explicitURL = try #require(parsed.events.first(where: { $0.uid == "explicit-url-wins" }))
        #expect(explicitURL.urlString == "https://example.com/custom-agenda")
    }
}
