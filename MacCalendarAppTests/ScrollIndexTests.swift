import Foundation
import Testing
@testable import MacCalendarApp

@Suite("Scrolling index Tests")
@MainActor
struct ScrollIndexTests {
    private let warsaw = BilingualDateFormatter.makeMondayFirstCalendar(timeZone: TimeZone(identifier: "Europe/Warsaw")!)

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        warsaw.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @Test("Day and week indexes round-trip across DST changes and the year rollover")
    func roundTrips() {
        for start in [date(2026, 3, 27), date(2026, 10, 23), date(2026, 12, 29), date(2000, 12, 30)] {
            var previous: Int?
            for offset in 0..<6 {
                let day = warsaw.date(byAdding: .day, value: offset, to: start)!
                let index = ScrollIndex.day(of: day.addingTimeInterval(12 * 3600), calendar: warsaw)
                #expect(ScrollIndex.date(day: index, calendar: warsaw) == warsaw.startOfDay(for: day))
                if let previous { #expect(index == previous + 1) }
                previous = index

                let week = ScrollIndex.week(of: day, calendar: warsaw)
                #expect(ScrollIndex.weekDates(week: week, calendar: warsaw)
                    == BilingualDateFormatter.weekDates(containing: day, calendar: warsaw))
            }
        }
    }

    @Test("A month grid names the month of the third visible row's Thursday")
    func shownMonth() {
        // Week of Monday 26 October: the third row down is 9–15 November.
        let straddling = ScrollIndex.week(of: date(2026, 10, 26), calendar: warsaw)
        #expect(ScrollIndex.shownMonth(topWeek: straddling, visibleRows: 6, calendar: warsaw) == date(2026, 11, 1))
        #expect(ScrollIndex.shownMonth(topWeek: straddling, visibleRows: 1, calendar: warsaw) == date(2026, 10, 1))
        // The top row of any month's grid names that month.
        for month in 1...12 {
            let top = ScrollIndex.week(of: date(2027, month, 1), calendar: warsaw)
            #expect(ScrollIndex.shownMonth(topWeek: top, visibleRows: 6, calendar: warsaw) == date(2027, month, 1))
        }
    }

    @Test("The scroll range always contains the shown date")
    func ranges() {
        for shown in [date(2019, 1, 1), date(2026, 11, 29), date(2050, 6, 1)] {
            let day = ScrollIndex.day(of: shown, calendar: warsaw)
            #expect(ScrollIndex.dayRange(including: day, calendar: warsaw).contains(day))
            let week = ScrollIndex.week(of: shown, calendar: warsaw)
            #expect(ScrollIndex.weekRange(including: week, calendar: warsaw).contains(week))
        }
    }

    @Test("A seven-day window starting mid-week is titled by its own months")
    func rangeTitle() {
        let title = BilingualDateFormatter.bilingualRangeTitle(from: date(2026, 11, 28), to: date(2026, 12, 4), calendar: warsaw)
        #expect(title == "November / Listopad – December / Grudzień 2026")
        let newYear = BilingualDateFormatter.bilingualRangeTitle(from: date(2026, 12, 30), to: date(2027, 1, 5), calendar: warsaw)
        #expect(newYear == "December / Grudzień 2026 – January / Styczeń 2027")
    }

    @Test("Scrolling moves the date without requesting a jump; navigation requests one")
    func navigationRequests() {
        let suite = "ScrollIndexTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let store = CalendarStore(
            persistence: PersistenceManager(fileURL: folder.appendingPathComponent("s.json")),
            userDefaults: defaults, credentials: .inMemory(), log: AppLog(folder: folder)
        )
        store.viewMode = .week
        let selected = store.selectedDate

        store.showScrolledDate(date(2026, 5, 6, hour: 15))
        #expect(store.navigationRequest == 0)
        #expect(store.displayedDate == store.calendar.startOfDay(for: date(2026, 5, 6, hour: 15)))
        #expect(store.selectedDate == selected)

        store.viewMode = .day
        store.showScrolledDate(date(2026, 5, 7, hour: 15))
        #expect(store.selectedDate == store.displayedDate)

        store.goToToday()
        store.goToToday()
        store.navigatePeriod(by: 1)
        store.selectDate(date(2026, 5, 6))
        #expect(store.navigationRequest == 4)
    }
}
