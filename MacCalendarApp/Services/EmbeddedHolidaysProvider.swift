import Foundation

/// Built-in, read-only bank holiday calendars for Poland, the United Kingdom (England & Wales),
/// and India covering 2026 through 2030.
public nonisolated enum EmbeddedHolidaysProvider {
    public static let polandCalendarId = "holidays-pl"
    public static let ukCalendarId = "holidays-uk"
    public static let indiaCalendarId = "holidays-in"

    public static let supportedYears: ClosedRange<Int> = 2026...2030

    public static let calendarIds: Set<String> = [
        polandCalendarId,
        ukCalendarId,
        indiaCalendarId
    ]

    /// Built-in holiday calendar definitions shown in the sidebar's Holidays section.
    public static let calendars: [CalendarItem] = [
        CalendarItem(
            id: polandCalendarId,
            name: "Poland Bank Holidays",
            hexColor: "#FF375F",
            isVisible: true
        ),
        CalendarItem(
            id: ukCalendarId,
            name: "UK Bank Holidays",
            hexColor: "#5E5CE6",
            isVisible: true
        ),
        CalendarItem(
            id: indiaCalendarId,
            name: "India Bank Holidays",
            hexColor: "#64D2FF",
            isVisible: true
        )
    ]

    private struct HolidayEntry {
        let year: Int
        let month: Int
        let day: Int
        let title: String
        let notes: String
    }

    /// Generates all read-only all-day holiday events for Poland, UK, and India from 2026 through 2030.
    public static func allEvents(
        calendar: Calendar = BilingualDateFormatter.makeMondayFirstCalendar()
    ) -> [CalendarEvent] {
        var result: [CalendarEvent] = []
        result.reserveCapacity(170)

        result.append(contentsOf: makeEvents(polandEntries(), calendarId: polandCalendarId, location: "Poland", calendar: calendar))
        result.append(contentsOf: makeEvents(ukEntries(), calendarId: ukCalendarId, location: "United Kingdom", calendar: calendar))
        result.append(contentsOf: makeEvents(indiaEntries(), calendarId: indiaCalendarId, location: "India", calendar: calendar))

        return result
    }

    private static func makeEvents(
        _ entries: [HolidayEntry],
        calendarId: String,
        location: String,
        calendar: Calendar
    ) -> [CalendarEvent] {
        entries.compactMap { entry in
            guard let start = calendar.date(from: DateComponents(year: entry.year, month: entry.month, day: entry.day)),
                  let end = calendar.date(bySettingHour: 23, minute: 59, second: 59, of: start) else {
                return nil
            }
            let slug = String(format: "%@-%04d-%02d-%02d-%@", calendarId, entry.year, entry.month, entry.day, entry.title)
            return CalendarEvent(
                id: slug,
                uid: slug,
                title: entry.title,
                startDate: start,
                endDate: end,
                isAllDay: true,
                location: location,
                notes: entry.notes,
                calendarId: calendarId,
                isReadOnly: true
            )
        }
    }

    // MARK: - Poland (Statutory Public / Bank Holidays, 2026–2030)

    private static func polandEntries() -> [HolidayEntry] {
        // Movable holidays: (year, easterMonth, easterDay, easterMonMonth, easterMonDay, pentecostMonth, pentecostDay, corpusMonth, corpusDay)
        let movable: [(Int, Int, Int, Int, Int, Int, Int, Int, Int)] = [
            (2026, 4, 5, 4, 6, 5, 24, 6, 4),
            (2027, 3, 28, 3, 29, 5, 16, 5, 27),
            (2028, 4, 16, 4, 17, 6, 4, 6, 15),
            (2029, 4, 1, 4, 2, 5, 20, 5, 31),
            (2030, 4, 21, 4, 22, 6, 9, 6, 20)
        ]

        var entries: [HolidayEntry] = []
        for (year, em, ed, emm, emd, pm, pd, cm, cd) in movable {
            let note = "Polish statutory public holiday"
            entries.append(contentsOf: [
                HolidayEntry(year: year, month: 1, day: 1, title: "New Year's Day / Nowy Rok", notes: note),
                HolidayEntry(year: year, month: 1, day: 6, title: "Epiphany / Święto Trzech Króli", notes: note),
                HolidayEntry(year: year, month: em, day: ed, title: "Easter Sunday / Wielkanoc", notes: note),
                HolidayEntry(year: year, month: emm, day: emd, title: "Easter Monday / Poniedziałek Wielkanocny", notes: note),
                HolidayEntry(year: year, month: 5, day: 1, title: "Labour Day / Święto Pracy", notes: note),
                HolidayEntry(year: year, month: 5, day: 3, title: "Constitution Day / Święto Konstytucji 3 Maja", notes: note),
                HolidayEntry(year: year, month: pm, day: pd, title: "Pentecost / Zielone Świątki", notes: note),
                HolidayEntry(year: year, month: cm, day: cd, title: "Corpus Christi / Boże Ciało", notes: note),
                HolidayEntry(year: year, month: 8, day: 15, title: "Assumption Day / Wniebowzięcie NMP", notes: note),
                HolidayEntry(year: year, month: 11, day: 1, title: "All Saints' Day / Wszystkich Świętych", notes: note),
                HolidayEntry(year: year, month: 11, day: 11, title: "Independence Day / Święto Niepodległości", notes: note),
                HolidayEntry(year: year, month: 12, day: 24, title: "Christmas Eve / Wigilia", notes: note),
                HolidayEntry(year: year, month: 12, day: 25, title: "Christmas Day / Boże Narodzenie", notes: note),
                HolidayEntry(year: year, month: 12, day: 26, title: "Second Day of Christmas / Drugi dzień Świąt", notes: note)
            ])
        }
        return entries
    }

    // MARK: - United Kingdom (England & Wales Bank Holidays, 2026–2030)

    private static func ukEntries() -> [HolidayEntry] {
        let note = "UK bank holiday (England & Wales)"
        let subNote = "UK bank holiday (England & Wales, substitute day)"
        return [
            // 2026
            HolidayEntry(year: 2026, month: 1, day: 1, title: "New Year's Day", notes: note),
            HolidayEntry(year: 2026, month: 4, day: 3, title: "Good Friday", notes: note),
            HolidayEntry(year: 2026, month: 4, day: 6, title: "Easter Monday", notes: note),
            HolidayEntry(year: 2026, month: 5, day: 4, title: "Early May Bank Holiday", notes: note),
            HolidayEntry(year: 2026, month: 5, day: 25, title: "Spring Bank Holiday", notes: note),
            HolidayEntry(year: 2026, month: 8, day: 31, title: "Summer Bank Holiday", notes: note),
            HolidayEntry(year: 2026, month: 12, day: 25, title: "Christmas Day", notes: note),
            HolidayEntry(year: 2026, month: 12, day: 28, title: "Boxing Day (Substitute)", notes: subNote),

            // 2027
            HolidayEntry(year: 2027, month: 1, day: 1, title: "New Year's Day", notes: note),
            HolidayEntry(year: 2027, month: 3, day: 26, title: "Good Friday", notes: note),
            HolidayEntry(year: 2027, month: 3, day: 29, title: "Easter Monday", notes: note),
            HolidayEntry(year: 2027, month: 5, day: 3, title: "Early May Bank Holiday", notes: note),
            HolidayEntry(year: 2027, month: 5, day: 31, title: "Spring Bank Holiday", notes: note),
            HolidayEntry(year: 2027, month: 8, day: 30, title: "Summer Bank Holiday", notes: note),
            HolidayEntry(year: 2027, month: 12, day: 27, title: "Christmas Day (Substitute)", notes: subNote),
            HolidayEntry(year: 2027, month: 12, day: 28, title: "Boxing Day (Substitute)", notes: subNote),

            // 2028
            HolidayEntry(year: 2028, month: 1, day: 3, title: "New Year's Day (Substitute)", notes: subNote),
            HolidayEntry(year: 2028, month: 4, day: 14, title: "Good Friday", notes: note),
            HolidayEntry(year: 2028, month: 4, day: 17, title: "Easter Monday", notes: note),
            HolidayEntry(year: 2028, month: 5, day: 1, title: "Early May Bank Holiday", notes: note),
            HolidayEntry(year: 2028, month: 5, day: 29, title: "Spring Bank Holiday", notes: note),
            HolidayEntry(year: 2028, month: 8, day: 28, title: "Summer Bank Holiday", notes: note),
            HolidayEntry(year: 2028, month: 12, day: 25, title: "Christmas Day", notes: note),
            HolidayEntry(year: 2028, month: 12, day: 26, title: "Boxing Day", notes: note),

            // 2029
            HolidayEntry(year: 2029, month: 1, day: 1, title: "New Year's Day", notes: note),
            HolidayEntry(year: 2029, month: 3, day: 30, title: "Good Friday", notes: note),
            HolidayEntry(year: 2029, month: 4, day: 2, title: "Easter Monday", notes: note),
            HolidayEntry(year: 2029, month: 5, day: 7, title: "Early May Bank Holiday", notes: note),
            HolidayEntry(year: 2029, month: 5, day: 28, title: "Spring Bank Holiday", notes: note),
            HolidayEntry(year: 2029, month: 8, day: 27, title: "Summer Bank Holiday", notes: note),
            HolidayEntry(year: 2029, month: 12, day: 25, title: "Christmas Day", notes: note),
            HolidayEntry(year: 2029, month: 12, day: 26, title: "Boxing Day", notes: note),

            // 2030
            HolidayEntry(year: 2030, month: 1, day: 1, title: "New Year's Day", notes: note),
            HolidayEntry(year: 2030, month: 4, day: 19, title: "Good Friday", notes: note),
            HolidayEntry(year: 2030, month: 4, day: 22, title: "Easter Monday", notes: note),
            HolidayEntry(year: 2030, month: 5, day: 6, title: "Early May Bank Holiday", notes: note),
            HolidayEntry(year: 2030, month: 5, day: 27, title: "Spring Bank Holiday", notes: note),
            HolidayEntry(year: 2030, month: 8, day: 26, title: "Summer Bank Holiday", notes: note),
            HolidayEntry(year: 2030, month: 12, day: 25, title: "Christmas Day", notes: note),
            HolidayEntry(year: 2030, month: 12, day: 26, title: "Boxing Day", notes: note)
        ]
    }

    // MARK: - India (National & Major RBI Gazetted Bank Holidays, 2026–2030)

    private static func indiaEntries() -> [HolidayEntry] {
        let nationalNote = "India national gazetted bank holiday"
        let gazettedNote = "India gazetted bank holiday"
        let lunarNote = "India gazetted bank holiday (subject to moon sighting / regional calendar)"

        // (year, holi, eidFitr, goodFriday, buddhaPurnima, bakrid, dussehra, diwali, guruNanak)
        let yearlyMovable: [(Int, (Int, Int), (Int, Int), (Int, Int), (Int, Int), (Int, Int), (Int, Int), (Int, Int), (Int, Int))] = [
            (2026, (3, 4), (3, 21), (4, 3), (5, 1), (5, 28), (10, 20), (11, 8), (11, 24)),
            (2027, (3, 22), (3, 10), (3, 26), (5, 20), (5, 16), (10, 9), (10, 29), (11, 14)),
            (2028, (3, 11), (2, 27), (4, 14), (5, 8), (5, 5), (9, 27), (10, 17), (11, 2)),
            (2029, (3, 1), (2, 15), (3, 30), (5, 20), (4, 24), (10, 16), (11, 5), (11, 21)),
            (2030, (3, 20), (2, 5), (4, 19), (5, 17), (4, 13), (10, 6), (10, 26), (11, 10))
        ]

        var entries: [HolidayEntry] = []
        for (year, holi, eidFitr, goodFriday, buddha, bakrid, dussehra, diwali, guruNanak) in yearlyMovable {
            entries.append(contentsOf: [
                HolidayEntry(year: year, month: 1, day: 26, title: "Republic Day", notes: nationalNote),
                HolidayEntry(year: year, month: holi.0, day: holi.1, title: "Holi", notes: gazettedNote),
                HolidayEntry(year: year, month: eidFitr.0, day: eidFitr.1, title: "Eid-ul-Fitr (Ramzan Id)", notes: lunarNote),
                HolidayEntry(year: year, month: goodFriday.0, day: goodFriday.1, title: "Good Friday", notes: gazettedNote),
                HolidayEntry(year: year, month: buddha.0, day: buddha.1, title: "Buddha Purnima", notes: gazettedNote),
                HolidayEntry(year: year, month: bakrid.0, day: bakrid.1, title: "Bakrid / Eid-ul-Adha", notes: lunarNote),
                HolidayEntry(year: year, month: 8, day: 15, title: "Independence Day", notes: nationalNote),
                HolidayEntry(year: year, month: 10, day: 2, title: "Gandhi Jayanti", notes: nationalNote),
                HolidayEntry(year: year, month: dussehra.0, day: dussehra.1, title: "Dussehra (Vijayadashami)", notes: gazettedNote),
                HolidayEntry(year: year, month: diwali.0, day: diwali.1, title: "Diwali (Deepavali)", notes: gazettedNote),
                HolidayEntry(year: year, month: guruNanak.0, day: guruNanak.1, title: "Guru Nanak Jayanti", notes: gazettedNote),
                HolidayEntry(year: year, month: 12, day: 25, title: "Christmas Day", notes: gazettedNote)
            ])
        }
        return entries
    }
}
