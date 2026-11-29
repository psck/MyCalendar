import Foundation
import Testing
@testable import MacCalendarApp

@Suite("TimelineLayoutHelper Tests")
struct TimelineLayoutHelperTests {
    private let utcCalendar = BilingualDateFormatter.makeMondayFirstCalendar(
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    private func makeDate(day: Int = 15, hour: Int, minute: Int = 0) -> Date {
        let components = DateComponents(
            calendar: utcCalendar,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: 2026,
            month: 11,
            day: day,
            hour: hour,
            minute: minute
        )
        return utcCalendar.date(from: components)!
    }

    private func makeOccurrence(
        id: String,
        title: String,
        start: Date,
        end: Date,
        isAllDay: Bool = false
    ) -> EventOccurrence {
        let event = CalendarEvent(
            id: id,
            uid: id,
            title: title,
            startDate: start,
            endDate: end,
            isAllDay: isAllDay
        )
        return EventOccurrence(
            id: id,
            event: event,
            startDate: start,
            endDate: end,
            isRecurringInstance: false
        )
    }

    @Test("Conflicts are real overlaps of timed events, not back-to-back or all-day ones")
    func conflicts() {
        let occurrences = [
            makeOccurrence(id: "long", title: "Long", start: makeDate(hour: 9), end: makeDate(hour: 12)),
            makeOccurrence(id: "inside1", title: "A", start: makeDate(hour: 9, minute: 30), end: makeDate(hour: 10)),
            makeOccurrence(id: "inside2", title: "B", start: makeDate(hour: 11), end: makeDate(hour: 11, minute: 30)),
            makeOccurrence(id: "after", title: "Back to back", start: makeDate(hour: 12), end: makeDate(hour: 13)),
            makeOccurrence(id: "next", title: "Back to back 2", start: makeDate(hour: 13), end: makeDate(hour: 14)),
            makeOccurrence(id: "allday", title: "All", start: makeDate(hour: 0), end: makeDate(hour: 23), isAllDay: true)
        ]

        #expect(TimelineLayoutHelper.conflictingIDs(occurrences.reversed()) == ["long", "inside1", "inside2"])
        #expect(TimelineLayoutHelper.conflictingIDs([]).isEmpty)
    }

    @Test("Non-overlapping events each occupy column 0 of 1")
    func nonOverlappingEvents() {
        let day = makeDate(day: 15, hour: 0)
        let occurrences = [
            makeOccurrence(id: "e1", title: "Morning", start: makeDate(hour: 9), end: makeDate(hour: 10)),
            makeOccurrence(id: "e2", title: "Adjacent", start: makeDate(hour: 10), end: makeDate(hour: 11)),
            makeOccurrence(id: "e3", title: "Afternoon", start: makeDate(hour: 14), end: makeDate(hour: 15))
        ]

        let layouts = TimelineLayoutHelper.layout(occurrences: occurrences, on: day, calendar: utcCalendar)
        #expect(layouts.count == 3)
        for layout in layouts {
            #expect(layout.column == 0)
            #expect(layout.totalColumns == 1)
        }
    }

    @Test("Two overlapping events receive columns 0 and 1 with totalColumns == 2")
    func twoOverlappingEvents() throws {
        let day = makeDate(day: 15, hour: 0)
        let occurrences = [
            makeOccurrence(id: "a", title: "Event A", start: makeDate(hour: 9, minute: 0), end: makeDate(hour: 10, minute: 30)),
            makeOccurrence(id: "b", title: "Event B", start: makeDate(hour: 9, minute: 30), end: makeDate(hour: 11, minute: 0))
        ]

        let layouts = TimelineLayoutHelper.layout(occurrences: occurrences, on: day, calendar: utcCalendar)
        #expect(layouts.count == 2)

        let a = try #require(layouts.first { $0.id == "a" })
        let b = try #require(layouts.first { $0.id == "b" })
        #expect(a.column == 0)
        #expect(b.column == 1)
        #expect(a.totalColumns == 2)
        #expect(b.totalColumns == 2)
    }

    @Test("Three-way simultaneous overlap assigns totalColumns == 3 and distinct columns 0, 1, 2")
    func threeWaySimultaneousOverlap() {
        let day = makeDate(day: 15, hour: 0)
        let occurrences = [
            makeOccurrence(id: "e1", title: "First", start: makeDate(hour: 9, minute: 0), end: makeDate(hour: 11, minute: 0)),
            makeOccurrence(id: "e2", title: "Second", start: makeDate(hour: 9, minute: 15), end: makeDate(hour: 10, minute: 30)),
            makeOccurrence(id: "e3", title: "Third", start: makeDate(hour: 9, minute: 30), end: makeDate(hour: 10, minute: 0))
        ]

        let layouts = TimelineLayoutHelper.layout(occurrences: occurrences, on: day, calendar: utcCalendar)
        #expect(layouts.count == 3)
        #expect(layouts.allSatisfy { $0.totalColumns == 3 })
        #expect(Set(layouts.map(\.column)) == Set([0, 1, 2]))
    }

    @Test("Chained overlap reuses column 0 for C with totalColumns == 2")
    func chainedOverlapReusesColumnZero() throws {
        let day = makeDate(day: 15, hour: 0)
        // A overlaps B, B overlaps C, A does NOT overlap C.
        let occurrences = [
            makeOccurrence(id: "A", title: "A", start: makeDate(hour: 9, minute: 0), end: makeDate(hour: 10, minute: 0)),
            makeOccurrence(id: "B", title: "B", start: makeDate(hour: 9, minute: 30), end: makeDate(hour: 11, minute: 0)),
            makeOccurrence(id: "C", title: "C", start: makeDate(hour: 10, minute: 30), end: makeDate(hour: 11, minute: 30))
        ]

        let layouts = TimelineLayoutHelper.layout(occurrences: occurrences, on: day, calendar: utcCalendar)
        #expect(layouts.count == 3)

        let layoutA = try #require(layouts.first { $0.id == "A" })
        let layoutB = try #require(layouts.first { $0.id == "B" })
        let layoutC = try #require(layouts.first { $0.id == "C" })

        #expect(layoutA.column == 0)
        #expect(layoutB.column == 1)
        #expect(layoutC.column == 0)
        #expect(layoutA.totalColumns == 2)
        #expect(layoutB.totalColumns == 2)
        #expect(layoutC.totalColumns == 2)
    }

    @Test("Minimum duration clamping and cross-midnight clamping within [0, 1440]")
    func minimumDurationAndCrossMidnightClamping() throws {
        let day = makeDate(day: 15, hour: 0)

        let shortEvent = makeOccurrence(
            id: "short",
            title: "Quick Ping",
            start: makeDate(day: 15, hour: 10, minute: 0),
            end: makeDate(day: 15, hour: 10, minute: 5)
        )
        let fromPreviousNight = makeOccurrence(
            id: "prev-night",
            title: "Late Shift End",
            start: makeDate(day: 14, hour: 22, minute: 0),
            end: makeDate(day: 15, hour: 2, minute: 0)
        )
        let intoNextMorning = makeOccurrence(
            id: "next-morning",
            title: "Late Shift Start",
            start: makeDate(day: 15, hour: 23, minute: 0),
            end: makeDate(day: 16, hour: 3, minute: 0)
        )
        let allDayIgnored = makeOccurrence(
            id: "allday",
            title: "All Day",
            start: makeDate(day: 15, hour: 0, minute: 0),
            end: makeDate(day: 15, hour: 23, minute: 59),
            isAllDay: true
        )

        let layouts = TimelineLayoutHelper.layout(
            occurrences: [shortEvent, fromPreviousNight, intoNextMorning, allDayIgnored],
            on: day,
            calendar: utcCalendar,
            minimumDurationMinutes: 30
        )

        #expect(layouts.count == 3)
        #expect(!layouts.contains { $0.id == "allday" })

        let shortLayout = try #require(layouts.first { $0.id == "short" })
        #expect(shortLayout.startMinutes == 600)
        #expect(shortLayout.durationMinutes == 30)

        let prevLayout = try #require(layouts.first { $0.id == "prev-night" })
        #expect(prevLayout.startMinutes == 0)
        #expect(prevLayout.durationMinutes == 120)

        let nextLayout = try #require(layouts.first { $0.id == "next-morning" })
        #expect(nextLayout.startMinutes == 1380)
        #expect(nextLayout.durationMinutes == 60)
        #expect(nextLayout.startMinutes + nextLayout.durationMinutes <= 1440)
    }
}
