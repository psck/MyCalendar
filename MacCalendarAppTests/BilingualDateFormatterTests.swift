import Foundation
import Testing
@testable import MacCalendarApp

@Suite("BilingualDateFormatter Tests")
struct BilingualDateFormatterTests {
    private static let utcCalendar: Calendar = BilingualDateFormatter.makeMondayFirstCalendar(
        timeZone: TimeZone(secondsFromGMT: 0)!
    )

    private func makeUTCDate(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        let components = DateComponents(
            calendar: Self.utcCalendar,
            timeZone: TimeZone(secondsFromGMT: 0),
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute
        )
        return Self.utcCalendar.date(from: components)!
    }

    @Test("All 12 months format with exact English / Polish names")
    func allTwelveBilingualMonths() {
        let expected: [(Int, String)] = [
            (1, "January / Styczeń"),
            (2, "February / Luty"),
            (3, "March / Marzec"),
            (4, "April / Kwiecień"),
            (5, "May / Maj"),
            (6, "June / Czerwiec"),
            (7, "July / Lipiec"),
            (8, "August / Sierpień"),
            (9, "September / Wrzesień"),
            (10, "October / Październik"),
            (11, "November / Listopad"),
            (12, "December / Grudzień")
        ]

        for (monthNumber, expectedTitle) in expected {
            #expect(BilingualDateFormatter.bilingualMonth(for: monthNumber) == expectedTitle)
            let sampleDate = makeUTCDate(year: 2026, month: monthNumber, day: 15)
            #expect(
                BilingualDateFormatter.bilingualMonth(for: sampleDate, calendar: Self.utcCalendar) == expectedTitle
            )
        }
    }

    @Test("bilingualMonthYear formats month and year together")
    func bilingualMonthYear() {
        let nov2026 = makeUTCDate(year: 2026, month: 11, day: 28)
        let title = BilingualDateFormatter.bilingualMonthYear(for: nov2026, calendar: Self.utcCalendar)
        #expect(title == "November / Listopad 2026")
    }

    @Test("bilingualWeekTitle handles same-month, cross-month, and cross-year weeks")
    func bilingualWeekTitleSpans() {
        // Same-month week: Mon Nov 16 – Sun Nov 22, 2026
        let sameMonthDate = makeUTCDate(year: 2026, month: 11, day: 18)
        #expect(
            BilingualDateFormatter.bilingualWeekTitle(containing: sameMonthDate, calendar: Self.utcCalendar)
                == "November / Listopad 2026"
        )

        // Cross-month same-year week: Mon Nov 30 – Sun Dec 6, 2026
        let crossMonthDate = makeUTCDate(year: 2026, month: 12, day: 2)
        #expect(
            BilingualDateFormatter.bilingualWeekTitle(containing: crossMonthDate, calendar: Self.utcCalendar)
                == "November / Listopad – December / Grudzień 2026"
        )

        // Cross-year week: Mon Dec 28, 2026 – Sun Jan 3, 2027
        let crossYearDate = makeUTCDate(year: 2026, month: 12, day: 31)
        #expect(
            BilingualDateFormatter.bilingualWeekTitle(containing: crossYearDate, calendar: Self.utcCalendar)
                == "December / Grudzień 2026 – January / Styczeń 2027"
        )
    }

    @Test("weekDates always returns 7 Monday-through-Sunday dates, including when given a Sunday")
    func weekDatesAlwaysMondayFirst() throws {
        let cal = Self.utcCalendar
        // Nov 16, 2026 is Monday; Nov 22, 2026 is Sunday.
        for day in 16...22 {
            let probe = makeUTCDate(year: 2026, month: 11, day: day, hour: 15, minute: 45)
            let dates = BilingualDateFormatter.weekDates(containing: probe, calendar: cal)

            #expect(dates.count == 7)
            let first = try #require(dates.first)
            let last = try #require(dates.last)
            #expect(cal.component(.weekday, from: first) == 2) // Monday
            #expect(cal.component(.weekday, from: last) == 1)  // Sunday
            #expect(cal.component(.day, from: first) == 16)
            #expect(cal.component(.day, from: last) == 22)
        }

        // Explicitly verify Sunday edge case (Nov 22, 2026)
        let sunday = makeUTCDate(year: 2026, month: 11, day: 22, hour: 23, minute: 59)
        let sundayWeek = BilingualDateFormatter.weekDates(containing: sunday, calendar: cal)
        #expect(sundayWeek.count == 7)
        #expect(cal.component(.weekday, from: sundayWeek[0]) == 2)
        #expect(cal.component(.day, from: sundayWeek[0]) == 16)
        #expect(cal.component(.weekday, from: sundayWeek[6]) == 1)
        #expect(cal.component(.day, from: sundayWeek[6]) == 22)
    }

    @Test("weekdayHeadersMondayFirst starts with MON and ends with SUN")
    func weekdayHeadersMondayFirst() {
        let headers = BilingualDateFormatter.weekdayHeadersMondayFirst
        #expect(headers.count == 7)
        #expect(headers.first == "MON")
        #expect(headers.last == "SUN")
        #expect(headers == ["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"])
    }
}
