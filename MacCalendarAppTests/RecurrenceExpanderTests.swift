import Foundation
import Testing
@testable import MacCalendarApp

@Suite("RecurrenceExpander Tests")
struct RecurrenceExpanderTests {
    private let expander = RecurrenceExpander()
    private let utcCalendar = BilingualDateFormatter.makeMondayFirstCalendar(
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int = 0,
        minute: Int = 0,
        second: Int = 0
    ) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        return utcCalendar.date(from: components)!
    }

    private func ymd(_ date: Date) -> (Int, Int, Int) {
        let c = utcCalendar.dateComponents([.year, .month, .day], from: date)
        return (c.year!, c.month!, c.day!)
    }

    @Test("Non-recurring event handles inside range, outside range, and multi-day boundary overlap")
    func nonRecurringEventBoundaries() {
        let range = DateInterval(
            start: makeDate(year: 2026, month: 11, day: 10),
            end: makeDate(year: 2026, month: 11, day: 20)
        )

        let insideEvent = CalendarEvent(
            title: "Inside",
            startDate: makeDate(year: 2026, month: 11, day: 12, hour: 10),
            endDate: makeDate(year: 2026, month: 11, day: 12, hour: 11)
        )
        let insideOccurrences = expander.occurrences(of: insideEvent, in: range, calendar: utcCalendar)
        #expect(insideOccurrences.count == 1)
        #expect(insideOccurrences.first?.isRecurringInstance == false)
        #expect(insideOccurrences.first?.startDate == insideEvent.startDate)

        let outsideBefore = CalendarEvent(
            title: "Before",
            startDate: makeDate(year: 2026, month: 11, day: 1, hour: 9),
            endDate: makeDate(year: 2026, month: 11, day: 1, hour: 10)
        )
        #expect(expander.occurrences(of: outsideBefore, in: range, calendar: utcCalendar).isEmpty)

        let outsideAfter = CalendarEvent(
            title: "After",
            startDate: makeDate(year: 2026, month: 11, day: 20, hour: 0),
            endDate: makeDate(year: 2026, month: 11, day: 20, hour: 1)
        )
        #expect(expander.occurrences(of: outsideAfter, in: range, calendar: utcCalendar).isEmpty)

        // Multi-day event starting before range.start and ending inside range
        let spanningBoundary = CalendarEvent(
            title: "Multi-Day Summit",
            startDate: makeDate(year: 2026, month: 11, day: 8, hour: 9),
            endDate: makeDate(year: 2026, month: 11, day: 11, hour: 17)
        )
        let boundaryOccurrences = expander.occurrences(of: spanningBoundary, in: range, calendar: utcCalendar)
        #expect(boundaryOccurrences.count == 1)
        #expect(boundaryOccurrences.first?.startDate == spanningBoundary.startDate)
        #expect(boundaryOccurrences.first?.endDate == spanningBoundary.endDate)
    }

    @Test("DAILY recurrence with INTERVAL=2 and COUNT=4")
    func dailyWithIntervalAndCount() {
        let event = CalendarEvent(
            title: "Workout",
            startDate: makeDate(year: 2026, month: 11, day: 1, hour: 8),
            endDate: makeDate(year: 2026, month: 11, day: 1, hour: 9),
            recurrenceRule: RecurrenceRule(frequency: .daily, interval: 2, count: 4)
        )

        let range = DateInterval(
            start: makeDate(year: 2026, month: 11, day: 1),
            end: makeDate(year: 2026, month: 11, day: 30)
        )

        let occurrences = expander.occurrences(of: event, in: range, calendar: utcCalendar)
        #expect(occurrences.count == 4)
        let allRecurring = occurrences.allSatisfy(\.isRecurringInstance)
        #expect(allRecurring)

        let days = occurrences.map { ymd($0.startDate).2 }
        #expect(days == [1, 3, 5, 7])
    }

    @Test("WEEKLY recurrence with BYDAY=MO,WE,FR and UNTIL")
    func weeklyByDayAndUntil() {
        // Nov 2, 2026 is Monday; Nov 11, 2026 is Wednesday.
        let until = makeDate(year: 2026, month: 11, day: 11, hour: 23, minute: 59, second: 59)
        let event = CalendarEvent(
            title: "Standup",
            startDate: makeDate(year: 2026, month: 11, day: 2, hour: 9, minute: 30),
            endDate: makeDate(year: 2026, month: 11, day: 2, hour: 10, minute: 0),
            recurrenceRule: RecurrenceRule(
                frequency: .weekly,
                interval: 1,
                until: until,
                byDay: [
                    ByDayRule(weekday: .monday),
                    ByDayRule(weekday: .wednesday),
                    ByDayRule(weekday: .friday)
                ]
            )
        )

        let range = DateInterval(
            start: makeDate(year: 2026, month: 11, day: 1),
            end: makeDate(year: 2026, month: 11, day: 30)
        )

        let occurrences = expander.occurrences(of: event, in: range, calendar: utcCalendar)
        let days = occurrences.map { ymd($0.startDate).2 }
        // Mon 2, Wed 4, Fri 6, Mon 9, Wed 11 (Fri 13 excluded by UNTIL)
        #expect(days == [2, 4, 6, 9, 11])
    }

    @Test("MONTHLY recurrence with BYMONTHDAY=15 and negative BYMONTHDAY=-1 across 28/30/31-day months")
    func monthlyByMonthDayPositiveAndNegative() {
        let range = DateInterval(
            start: makeDate(year: 2026, month: 1, day: 1),
            end: makeDate(year: 2026, month: 6, day: 1)
        )

        let midMonthEvent = CalendarEvent(
            title: "Mid-Month Invoice",
            startDate: makeDate(year: 2026, month: 1, day: 15, hour: 12),
            endDate: makeDate(year: 2026, month: 1, day: 15, hour: 13),
            recurrenceRule: RecurrenceRule(frequency: .monthly, interval: 1, byMonthDay: [15])
        )
        let midDates = expander.occurrences(of: midMonthEvent, in: range, calendar: utcCalendar)
            .map { ymd($0.startDate) }
        #expect(midDates.count == 5)
        #expect(midDates.map(\.1) == [1, 2, 3, 4, 5])
        #expect(midDates.allSatisfy { $0.2 == 15 })

        let monthEndEvent = CalendarEvent(
            title: "Month-End Close",
            startDate: makeDate(year: 2026, month: 1, day: 31, hour: 16),
            endDate: makeDate(year: 2026, month: 1, day: 31, hour: 17),
            recurrenceRule: RecurrenceRule(frequency: .monthly, interval: 1, byMonthDay: [-1])
        )
        let monthEndDates = expander.occurrences(of: monthEndEvent, in: range, calendar: utcCalendar)
            .map { ymd($0.startDate) }
        // 2026: Jan=31, Feb=28, Mar=31, Apr=30, May=31
        #expect(monthEndDates.count == 5)
        #expect(monthEndDates.map(\.1) == [1, 2, 3, 4, 5])
        #expect(monthEndDates.map(\.2) == [31, 28, 31, 30, 31])
    }

    @Test("MONTHLY recurrence with positional BYDAY=2MO and BYDAY=-1FR")
    func monthlyPositionalByDay() {
        let range = DateInterval(
            start: makeDate(year: 2026, month: 11, day: 1),
            end: makeDate(year: 2027, month: 2, day: 1)
        )

        // 2nd Monday: Nov 9, 2026; Dec 14, 2026; Jan 11, 2027
        let secondMondayEvent = CalendarEvent(
            title: "Second Monday Sync",
            startDate: makeDate(year: 2026, month: 11, day: 9, hour: 10),
            endDate: makeDate(year: 2026, month: 11, day: 9, hour: 11),
            recurrenceRule: RecurrenceRule(
                frequency: .monthly,
                interval: 1,
                byDay: [ByDayRule(ordinal: 2, weekday: .monday)]
            )
        )
        let secondMondayDates = expander.occurrences(of: secondMondayEvent, in: range, calendar: utcCalendar)
            .map { ymd($0.startDate) }
        #expect(secondMondayDates.count == 3)
        #expect(secondMondayDates[0] == (2026, 11, 9))
        #expect(secondMondayDates[1] == (2026, 12, 14))
        #expect(secondMondayDates[2] == (2027, 1, 11))

        // Last Friday: Nov 27, 2026; Dec 25, 2026; Jan 29, 2027
        let lastFridayEvent = CalendarEvent(
            title: "Last Friday Demo",
            startDate: makeDate(year: 2026, month: 11, day: 27, hour: 15),
            endDate: makeDate(year: 2026, month: 11, day: 27, hour: 16),
            recurrenceRule: RecurrenceRule(
                frequency: .monthly,
                interval: 1,
                byDay: [ByDayRule(ordinal: -1, weekday: .friday)]
            )
        )
        let lastFridayDates = expander.occurrences(of: lastFridayEvent, in: range, calendar: utcCalendar)
            .map { ymd($0.startDate) }
        #expect(lastFridayDates.count == 3)
        #expect(lastFridayDates[0] == (2026, 11, 27))
        #expect(lastFridayDates[1] == (2026, 12, 25))
        #expect(lastFridayDates[2] == (2027, 1, 29))
    }

    @Test("YEARLY recurrence expands across multiple years")
    func yearlyRecurrenceAcrossYears() {
        let event = CalendarEvent(
            title: "Święto Niepodległości",
            startDate: makeDate(year: 2026, month: 11, day: 11, hour: 0),
            endDate: makeDate(year: 2026, month: 11, day: 11, hour: 23, minute: 59, second: 59),
            isAllDay: true,
            recurrenceRule: RecurrenceRule(frequency: .yearly, interval: 1)
        )

        let range = DateInterval(
            start: makeDate(year: 2026, month: 1, day: 1),
            end: makeDate(year: 2030, month: 1, day: 1)
        )

        let occurrences = expander.occurrences(of: event, in: range, calendar: utcCalendar)
        let dates = occurrences.map { ymd($0.startDate) }
        #expect(dates.count == 4)
        #expect(dates[0] == (2026, 11, 11))
        #expect(dates[1] == (2027, 11, 11))
        #expect(dates[2] == (2028, 11, 11))
        #expect(dates[3] == (2029, 11, 11))
    }

    @Test("EXDATE excludes specific recurring occurrences while preserving others")
    func exdateExcludesSpecifiedOccurrences() {
        let event = CalendarEvent(
            title: "Daily Check-in",
            startDate: makeDate(year: 2026, month: 11, day: 1, hour: 9),
            endDate: makeDate(year: 2026, month: 11, day: 1, hour: 9, minute: 30),
            recurrenceRule: RecurrenceRule(frequency: .daily, interval: 1, count: 5),
            exceptionDates: [
                makeDate(year: 2026, month: 11, day: 2, hour: 9),
                makeDate(year: 2026, month: 11, day: 4, hour: 9)
            ]
        )

        let range = DateInterval(
            start: makeDate(year: 2026, month: 11, day: 1),
            end: makeDate(year: 2026, month: 11, day: 10)
        )

        let occurrences = expander.occurrences(of: event, in: range, calendar: utcCalendar)
        let days = occurrences.map { ymd($0.startDate).2 }
        #expect(days == [1, 3, 5])
    }
}
