import Foundation
import Testing
@testable import MacCalendarApp

@Suite("EmbeddedHolidaysProvider Tests")
@MainActor
struct EmbeddedHolidaysProviderTests {
    private func makeDate(year: Int, month: Int, day: Int) -> Date {
        let cal = BilingualDateFormatter.makeMondayFirstCalendar()
        return cal.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test("Provides all four embedded holiday calendars with distinct IDs")
    func embeddedCalendarsMetadata() {
        let calendars = EmbeddedHolidaysProvider.calendars
        #expect(calendars.count == 4)
        #expect(Set(calendars.map(\.id)) == EmbeddedHolidaysProvider.calendarIds)
        #expect(calendars.allSatisfy { $0.isEmbedded })
        #expect(calendars.allSatisfy { !$0.isSubscribed })
    }

    @Test("Generates expected holiday counts for Poland, UK, and India from 2026 through 2030")
    func holidayCountsThrough2030() {
        let cal = BilingualDateFormatter.makeMondayFirstCalendar()
        let events = EmbeddedHolidaysProvider.allEvents(calendar: cal)

        let pl = events.filter { $0.calendarId == EmbeddedHolidaysProvider.polandCalendarId }
        let uk = events.filter { $0.calendarId == EmbeddedHolidaysProvider.ukCalendarId }
        let india = events.filter { $0.calendarId == EmbeddedHolidaysProvider.indiaCalendarId }

        // 5 years (2026...2030): Poland = 14/yr (70), UK = 8/yr (40), India = 12/yr (60)
        #expect(pl.count == 70)
        #expect(uk.count == 40)
        #expect(india.count == 60)
        #expect(events.allSatisfy { $0.isAllDay })
        #expect(events.allSatisfy { $0.isReadOnly })
        #expect(Set(events.map(\.uid)).count == events.count)

        for year in 2026...2030 {
            let plYear = pl.filter { cal.component(.year, from: $0.startDate) == year }
            let ukYear = uk.filter { cal.component(.year, from: $0.startDate) == year }
            let inYear = india.filter { cal.component(.year, from: $0.startDate) == year }
            #expect(plYear.count == 14)
            #expect(ukYear.count == 8)
            #expect(inYear.count == 12)
        }
    }

    @Test("Includes key verified movable and substitute bank holiday dates through 2030")
    func keyVerifiedHolidayDates() {
        let cal = BilingualDateFormatter.makeMondayFirstCalendar()
        let events = EmbeddedHolidaysProvider.allEvents(calendar: cal)

        func hasHoliday(calendarId: String, year: Int, month: Int, day: Int, containing text: String) -> Bool {
            events.contains { event in
                event.calendarId == calendarId
                    && cal.component(.year, from: event.startDate) == year
                    && cal.component(.month, from: event.startDate) == month
                    && cal.component(.day, from: event.startDate) == day
                    && event.title.localizedCaseInsensitiveContains(text)
            }
        }

        // Poland: Wigilia (Dec 24), Corpus Christi 2026 & 2030, Independence Day
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.polandCalendarId, year: 2026, month: 12, day: 24, containing: "Wigilia"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.polandCalendarId, year: 2026, month: 6, day: 4, containing: "Corpus Christi"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.polandCalendarId, year: 2030, month: 6, day: 20, containing: "Corpus Christi"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.polandCalendarId, year: 2030, month: 11, day: 11, containing: "Niepodległości"))

        // UK: substitute days in 2026, 2027, 2028 + 2030 Summer Bank Holiday
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.ukCalendarId, year: 2026, month: 12, day: 28, containing: "Boxing Day"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.ukCalendarId, year: 2027, month: 12, day: 27, containing: "Christmas Day"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.ukCalendarId, year: 2028, month: 1, day: 3, containing: "New Year"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.ukCalendarId, year: 2030, month: 8, day: 26, containing: "Summer Bank Holiday"))

        // India: Republic Day, Independence Day, Diwali 2026 & 2030, Holi 2029
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.indiaCalendarId, year: 2026, month: 1, day: 26, containing: "Republic Day"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.indiaCalendarId, year: 2026, month: 11, day: 8, containing: "Diwali"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.indiaCalendarId, year: 2029, month: 3, day: 1, containing: "Holi"))
        #expect(hasHoliday(calendarId: EmbeddedHolidaysProvider.indiaCalendarId, year: 2030, month: 10, day: 26, containing: "Diwali"))
    }

    @Test("China has 13 statutory days a year with lunar festivals matching the Chinese calendar")
    func chinaHolidays() {
        let cal = BilingualDateFormatter.makeMondayFirstCalendar()
        var lunar = Calendar(identifier: .chinese)
        lunar.timeZone = cal.timeZone
        let china = EmbeddedHolidaysProvider.allEvents(calendar: cal)
            .filter { $0.calendarId == EmbeddedHolidaysProvider.chinaCalendarId }
        let expected = ["Spring Festival": (1, 1), "Dragon Boat Festival": (5, 5), "Mid-Autumn Festival": (8, 15)]

        for year in 2026...2030 {
            let ofYear = china.filter { cal.component(.year, from: $0.startDate) == year }
            #expect(ofYear.count == 13)
            for (title, day) in expected {
                // The first of the title's days, at noon to stay clear of day boundaries.
                guard let first = ofYear.filter({ $0.title == title }).map(\.startDate).min() else {
                    Issue.record("Missing \(title) \(year)")
                    continue
                }
                let parts = lunar.dateComponents([.month, .day], from: first.addingTimeInterval(12 * 3600))
                #expect(parts.month == day.0 && parts.day == day.1, "\(title) \(year)")
            }
        }
        #expect(UserCountry.fromRegionCode("CN") == .china)
        #expect(UserCountry.china.holidayCalendarId == EmbeddedHolidaysProvider.chinaCalendarId)
    }

    @Test("CalendarStore surfaces embedded holidays, respects visibility toggles, and blocks deletion")
    func storeEmbeddedHolidayIntegration() {
        let id = UUID().uuidString
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCalendarAppHolidayTests-\(id)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("calendar-store.json", isDirectory: false)
        let suiteName = "MacCalendarAppHolidayTests.\(id)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer {
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = CalendarStore(
            persistence: PersistenceManager(fileURL: fileURL),
            userDefaults: userDefaults
        )

        #expect(store.embeddedCalendars.count == 4)
        #expect(store.localCalendars.allSatisfy { !$0.isEmbedded })
        #expect(store.events.isEmpty)

        // 2026-12-24 has Poland Wigilia
        let wigiliaDay = makeDate(year: 2026, month: 12, day: 24)
        #expect(store.occurrences(on: wigiliaDay).contains { $0.calendarId == EmbeddedHolidaysProvider.polandCalendarId })

        // Toggling visibility hides Poland holidays
        store.toggleCalendarVisibility(id: EmbeddedHolidaysProvider.polandCalendarId)
        #expect(!store.occurrences(on: wigiliaDay).contains { $0.calendarId == EmbeddedHolidaysProvider.polandCalendarId })

        // Attempting to delete an embedded calendar is ignored
        store.deleteCalendar(id: EmbeddedHolidaysProvider.polandCalendarId)
        #expect(store.calendarItem(for: EmbeddedHolidaysProvider.polandCalendarId) != nil)
    }

    @Test("UserCountry setting persists and drives matched-country local public holiday detection")
    func userCountryHolidayMatchingAndPersistence() {
        let id = UUID().uuidString
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacCalendarAppCountryTests-\(id)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("calendar-store.json", isDirectory: false)
        let suiteName = "MacCalendarAppCountryTests.\(id)"
        let userDefaults = UserDefaults(suiteName: suiteName)!
        defer {
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }

        let store = CalendarStore(
            persistence: PersistenceManager(fileURL: fileURL),
            userDefaults: userDefaults
        )

        let wigiliaDay = makeDate(year: 2026, month: 12, day: 24)
        let ukBoxingSubDay = makeDate(year: 2026, month: 12, day: 28)

        // Setting country to Poland matches Poland holidays only
        store.userCountry = .poland
        #expect(store.activeLocalHolidayCalendarId == EmbeddedHolidaysProvider.polandCalendarId)
        let plHolidays = store.localPublicHolidays(on: wigiliaDay)
        #expect(plHolidays.count == 1)
        #expect(plHolidays.allSatisfy { store.isLocalPublicHoliday($0) })
        #expect(store.localPublicHolidays(on: ukBoxingSubDay).isEmpty)

        // Hiding Poland holiday calendar disables whole-day local holiday match
        store.toggleCalendarVisibility(id: EmbeddedHolidaysProvider.polandCalendarId)
        #expect(store.activeLocalHolidayCalendarId == nil)
        #expect(store.localPublicHolidays(on: wigiliaDay).isEmpty)

        // Switching to United Kingdom persists across reloads and matches UK holidays
        store.userCountry = .unitedKingdom
        let reloaded = CalendarStore(
            persistence: PersistenceManager(fileURL: fileURL),
            userDefaults: userDefaults
        )
        #expect(reloaded.userCountry == .unitedKingdom)
        #expect(reloaded.activeLocalHolidayCalendarId == EmbeddedHolidaysProvider.ukCalendarId)
        #expect(reloaded.localPublicHolidays(on: ukBoxingSubDay).count == 1)

        // Setting to .none disables whole-day matching
        reloaded.userCountry = .none
        #expect(reloaded.activeLocalHolidayCalendarId == nil)
        #expect(reloaded.localPublicHolidays(on: ukBoxingSubDay).isEmpty)
    }
}
