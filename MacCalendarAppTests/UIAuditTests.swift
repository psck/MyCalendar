import Foundation
import Testing
@testable import MacCalendarApp

/// Regression tests for series editing, deletion confirmation, link schemes, day bucketing and day rollover.
@Suite("UI Regression Tests")
@MainActor
struct UIAuditTests {
    private let expander = RecurrenceExpander()
    private let warsaw = BilingualDateFormatter.makeMondayFirstCalendar(timeZone: TimeZone(identifier: "Europe/Warsaw")!)
    private let losAngeles = BilingualDateFormatter.makeMondayFirstCalendar(timeZone: TimeZone(identifier: "America/Los_Angeles")!)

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

    private func series(
        start: Date,
        rule: RecurrenceRule?,
        exceptions: [Date] = [],
        zone: String? = nil
    ) -> CalendarEvent {
        CalendarEvent(
            title: "Series",
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            recurrenceRule: rule,
            exceptionDates: exceptions,
            timeZoneIdentifier: zone
        )
    }

    /// The edit as the sheet builds it: same event, new start.
    private func moved(_ original: CalendarEvent, to start: Date) -> CalendarEvent {
        var edited = original
        edited.startDate = start
        edited.endDate = start.addingTimeInterval(3600)
        return edited.reconciled(with: original, calendar: warsaw)
    }

    private func starts(of event: CalendarEvent) -> [Date] {
        let range = DateInterval(start: date(warsaw, 2026, 1, 1), end: date(warsaw, 2028, 1, 1))
        return expander.occurrences(of: event, in: range, calendar: warsaw).map(\.startDate)
    }

    // MARK: - Editing a series

    @Test("Moving a weekly series to another weekday moves the rule and its excluded dates")
    func movingWeeklySeriesToAnotherDay() {
        let original = series(
            start: date(warsaw, 2026, 11, 2, 10),
            rule: RecurrenceRule(frequency: .weekly, count: 4, byDay: [ByDayRule(weekday: .monday)]),
            exceptions: [date(warsaw, 2026, 11, 16, 10)]
        )
        let result = moved(original, to: date(warsaw, 2026, 11, 3, 10))

        #expect(result.recurrenceRule?.byDay == [ByDayRule(weekday: .tuesday)])
        #expect(starts(of: result) == [
            date(warsaw, 2026, 11, 3, 10), date(warsaw, 2026, 11, 10, 10), date(warsaw, 2026, 11, 24, 10)
        ])
    }

    @Test("Moving one day of a multi-day weekly series keeps the other days")
    func movingOneDayOfMultiDaySeries() {
        let original = series(
            start: date(warsaw, 2026, 11, 2, 10),
            rule: RecurrenceRule(
                frequency: .weekly,
                count: 4,
                byDay: [ByDayRule(weekday: .monday), ByDayRule(weekday: .thursday)]
            ),
            exceptions: [date(warsaw, 2026, 11, 5, 10), date(warsaw, 2026, 11, 9, 10)]
        )
        let result = moved(original, to: date(warsaw, 2026, 11, 3, 10))

        #expect(starts(of: result) == [date(warsaw, 2026, 11, 3, 10), date(warsaw, 2026, 11, 12, 10)])
    }

    @Test("Changing the time keeps excluded dates excluded")
    func changingTimeMovesExceptions() {
        let original = series(
            start: date(warsaw, 2026, 11, 2, 10),
            rule: RecurrenceRule(frequency: .daily, count: 3),
            exceptions: [date(warsaw, 2026, 11, 3, 10)]
        )
        let result = moved(original, to: date(warsaw, 2026, 11, 2, 12, 30))

        #expect(starts(of: result) == [date(warsaw, 2026, 11, 2, 12, 30), date(warsaw, 2026, 11, 4, 12, 30)])
    }

    @Test("Moving a monthly or yearly series off its limits drops them so the chosen date occurs")
    func movingMonthlyAndYearlySeriesDropsLimits() {
        let monthly = series(
            start: date(warsaw, 2026, 11, 10, 9),
            rule: RecurrenceRule(
                frequency: .monthly,
                count: 3,
                byDay: [ByDayRule(weekday: .tuesday)],
                bySetPos: [2]
            ),
            exceptions: [date(warsaw, 2026, 12, 8, 9)]
        )
        let movedMonthly = moved(monthly, to: date(warsaw, 2026, 11, 12, 9))
        #expect(movedMonthly.recurrenceRule?.byDay.isEmpty == true)
        #expect(movedMonthly.recurrenceRule?.bySetPos == nil)
        #expect(starts(of: movedMonthly) == [date(warsaw, 2026, 11, 12, 9), date(warsaw, 2027, 1, 12, 9)])

        let yearly = series(
            start: date(warsaw, 2026, 11, 26, 9),
            rule: RecurrenceRule(
                frequency: .yearly,
                count: 2,
                byDay: [ByDayRule(ordinal: 4, weekday: .thursday)],
                byMonth: [11]
            )
        )
        let movedYearly = moved(yearly, to: date(warsaw, 2026, 12, 4, 9))
        #expect(starts(of: movedYearly) == [date(warsaw, 2026, 12, 4, 9), date(warsaw, 2027, 12, 4, 9)])
    }

    @Test("A new date that already fits the limits keeps them")
    func movingWithinPatternKeepsLimits() {
        let rule = RecurrenceRule(
            frequency: .monthly,
            count: 3,
            byDay: [ByDayRule(weekday: .tuesday)],
            bySetPos: [2]
        )
        let original = series(start: date(warsaw, 2026, 11, 10, 9), rule: rule)
        let result = moved(original, to: date(warsaw, 2026, 12, 8, 9))

        #expect(result.recurrenceRule == rule)
    }

    @Test("Day changes are judged in the event's own time zone and phase A fields survive")
    func dayJudgedInEventZone() {
        // Monday 17:00 in Los Angeles is Tuesday 02:00 in Warsaw.
        let rule = RecurrenceRule(
            frequency: .weekly,
            count: 3,
            byDay: [ByDayRule(weekday: .monday)],
            weekStart: .sunday
        )
        let original = series(
            start: date(losAngeles, 2026, 11, 2, 17),
            rule: rule,
            exceptions: [date(losAngeles, 2026, 11, 9, 17)],
            zone: "America/Los_Angeles"
        )
        // 23:00 Monday in Los Angeles: a later Warsaw time, still the same day there.
        let result = moved(original, to: date(losAngeles, 2026, 11, 2, 23))

        #expect(result.timeZoneIdentifier == "America/Los_Angeles")
        #expect(result.recurrenceRule == rule)
        #expect(starts(of: result) == [date(losAngeles, 2026, 11, 2, 23), date(losAngeles, 2026, 11, 16, 23)])
    }

    @Test("Saving an unchanged series changes nothing, including a UNTIL from another zone")
    func untouchedSeriesIsKept() {
        let original = series(
            start: date(losAngeles, 2026, 11, 2, 17),
            rule: RecurrenceRule(
                frequency: .weekly,
                until: date(losAngeles, 2026, 11, 16, 17),
                byDay: [ByDayRule(weekday: .monday)]
            ),
            exceptions: [date(losAngeles, 2026, 11, 9, 17)],
            zone: "America/Los_Angeles"
        )

        #expect(original.reconciled(with: original, calendar: warsaw) == original)
    }

    @Test("A picked end date runs to the last second of that day in the event's zone")
    func pickedUntilIsEndOfDayInEventZone() {
        let original = series(
            start: date(losAngeles, 2026, 11, 2, 17),
            rule: RecurrenceRule(frequency: .weekly, until: date(losAngeles, 2026, 11, 16, 17)),
            zone: "America/Los_Angeles"
        )
        var edited = original
        edited.recurrenceRule?.until = date(losAngeles, 2026, 11, 23, 8)
        let result = edited.reconciled(with: original, calendar: warsaw)

        #expect(result.recurrenceRule?.until == date(losAngeles, 2026, 11, 23, 23, 59, 59))
        #expect(starts(of: result).last == date(losAngeles, 2026, 11, 23, 17))

        let new = series(
            start: date(warsaw, 2026, 11, 2, 10),
            rule: RecurrenceRule(frequency: .daily, until: date(warsaw, 2026, 11, 4, 8))
        )
        #expect(new.reconciled(with: nil, calendar: warsaw).recurrenceRule?.until == date(warsaw, 2026, 11, 4, 23, 59, 59))
    }

    @Test("Moving a series later keeps its last instance inside an untouched UNTIL")
    func movedSeriesKeepsLastInstance() {
        let original = series(
            start: date(warsaw, 2026, 11, 2, 10),
            rule: RecurrenceRule(
                frequency: .weekly,
                until: date(warsaw, 2026, 11, 16, 10),
                byDay: [ByDayRule(weekday: .monday)]
            )
        )

        #expect(starts(of: moved(original, to: date(warsaw, 2026, 11, 2, 15))).count == 3)
        #expect(starts(of: moved(original, to: date(warsaw, 2026, 11, 3, 15))) == [
            date(warsaw, 2026, 11, 3, 15), date(warsaw, 2026, 11, 10, 15), date(warsaw, 2026, 11, 17, 15)
        ])
    }

    @Test("Making a one-off UTC event recurring drops its zone so it keeps the local wall time")
    func newSeriesFromOneOffDropsZone() {
        let original = series(start: date(warsaw, 2027, 3, 22, 10), rule: nil, zone: "GMT")
        var edited = original
        edited.recurrenceRule = RecurrenceRule(frequency: .weekly, count: 2)
        let result = edited.reconciled(with: original, calendar: warsaw)

        #expect(result.timeZoneIdentifier == nil)
        #expect(starts(of: result) == [date(warsaw, 2027, 3, 22, 10), date(warsaw, 2027, 3, 29, 10)])
        // Without a new rule the one-off keeps what it had.
        #expect(original.reconciled(with: original, calendar: warsaw).timeZoneIdentifier == "GMT")
    }

    // MARK: - Deletion confirmation

    @Test("A requested deletion waits for confirmation and is blocked in read-only mode")
    func pendingDeletion() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCalendarAppTests-\(UUID().uuidString)", isDirectory: true)
        let suiteName = "MacCalendarAppTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
        let store = CalendarStore(
            persistence: PersistenceManager(fileURL: directory.appendingPathComponent("calendar-store.json")),
            userDefaults: defaults
        )
        let calendarItem = CalendarItem(id: "work", name: "Work", hexColor: "#0A84FF")
        var event = series(start: date(warsaw, 2026, 11, 2, 10), rule: RecurrenceRule(frequency: .daily))
        event.calendarId = calendarItem.id
        store.addCalendar(calendarItem)
        store.addEvent(event)

        store.pendingDeletion = .event(event)
        #expect(store.events.count == 1)

        store.isReadOnly = true
        #expect(store.pendingDeletion == nil)
        store.pendingDeletion = .calendar(calendarItem)
        #expect(store.pendingDeletion == nil)
        store.delete(.event(event))
        store.delete(.calendar(calendarItem))
        #expect(store.events.count == 1)
        #expect(store.calendarItem(for: "work") != nil)

        store.isReadOnly = false
        store.delete(.event(event))
        #expect(store.events.isEmpty)
        store.delete(.calendar(calendarItem))
        #expect(store.calendarItem(for: "work") == nil)
    }

    // MARK: - Event links

    @Test(
        "Web, mail, phone and meeting links are clickable",
        arguments: [
            "https://example.com/a", "HTTP://example.com", "mailto:a@example.com", "tel:+48123456789",
            "msteams://teams.microsoft.com/l/meetup", "zoommtg://zoom.us/join?confno=1"
        ]
    )
    func allowedLinks(raw: String) {
        #expect(EventDetailPopover.linkURL(from: raw) != nil)
    }

    @Test(
        "Other schemes and schemeless text are not clickable",
        arguments: [
            "file:///etc/passwd", "javascript:alert(1)", "x-apple.systempreferences:com.apple.preference",
            "smb://server/share", "example.com/path", ""
        ]
    )
    func blockedLinks(raw: String) {
        #expect(EventDetailPopover.linkURL(from: raw) == nil)
    }

    // MARK: - Day bucketing

    @Test("Covered days are clamped to the visible window and exclude a midnight end")
    func coveredDaysAreClamped() {
        let first = date(warsaw, 2026, 11, 2)
        let end = date(warsaw, 2026, 11, 9)
        func days(_ start: Date, _ finish: Date) -> [Date] {
            let event = CalendarEvent(title: "", startDate: start, endDate: finish)
            return EventOccurrence(event: event, startDate: start, endDate: finish, isRecurringInstance: false)
                .coveredDays(from: first, to: end, calendar: warsaw)
        }

        #expect(days(date(warsaw, 1000, 1, 1), date(warsaw, 9999, 1, 1)) == (2...8).map { date(warsaw, 2026, 11, $0) })
        #expect(days(date(warsaw, 2026, 11, 3, 22), date(warsaw, 2026, 11, 5)) == [
            date(warsaw, 2026, 11, 3), date(warsaw, 2026, 11, 4)
        ])
        #expect(days(date(warsaw, 2026, 11, 4, 12), date(warsaw, 2026, 11, 4, 12)) == [date(warsaw, 2026, 11, 4)])
        #expect(days(date(warsaw, 2026, 11, 20), date(warsaw, 2026, 11, 21)).isEmpty)
    }

    // MARK: - Day rollover

    @Test("The day-change notification refreshes the observed current day")
    func dayChangeRefreshesToday() async throws {
        let calendar = BilingualDateFormatter.makeMondayFirstCalendar()
        let manager = DockIconManager()
        manager.start()
        defer { manager.stop() }

        let stale = date(calendar, 2020, 1, 15, 12)
        manager.updateIcon(for: stale)
        #expect(manager.isToday(stale, calendar: calendar))
        #expect(manager.currentDayNumber == 15)

        // The observer task subscribes asynchronously, so keep posting until it has reacted.
        for _ in 0..<200 where manager.isToday(stale, calendar: calendar) {
            NotificationCenter.default.post(name: .NSCalendarDayChanged, object: nil)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(manager.isToday(Date(), calendar: calendar))
    }
}
