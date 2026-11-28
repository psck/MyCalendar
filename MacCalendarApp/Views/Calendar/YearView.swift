import AppKit
import SwiftUI

/// Native macOS Calendar Year overview displaying all 12 months with bilingual English / Polish headers,
/// Monday-first grids, zoom-responsive tile layout & fonts, and subtle event-density heat indicators.
public struct YearView: View {
    private let store: CalendarStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredDay: Date?

    public init(store: CalendarStore) {
        self.store = store
    }

    public var body: some View {
        let cal = store.calendar
        let year = cal.component(.year, from: store.displayedDate)
        let zoom = store.zoomLevel
        let yearData = computeYearData(year: year, calendar: cal)

        VStack(spacing: 0) {
            // Year Header Bar
            yearHeader(year: year, zoom: zoom)

            Divider()

            // Adaptive 12-Month Grid
            GeometryReader { geometry in
                let spacing: CGFloat = max(10, 14 * zoom)
                let horizontalPadding: CGFloat = 18
                let usableWidth = max(200, geometry.size.width - horizontalPadding * 2)
                let desiredTileWidth: CGFloat = max(170, 225 * zoom)
                let columnCount = max(1, min(4, Int((usableWidth + spacing) / (desiredTileWidth + spacing))))
                let gridColumns = Array(repeating: GridItem(.flexible(minimum: 150), spacing: spacing), count: columnCount)

                ScrollView(.vertical) {
                    LazyVGrid(columns: gridColumns, spacing: spacing) {
                        ForEach(1...12, id: \.self) { monthNumber in
                            monthTile(
                                year: year,
                                monthNumber: monthNumber,
                                eventCounts: yearData.eventCounts,
                                holidaysByDay: yearData.localHolidays,
                                zoom: zoom,
                                calendar: cal
                            )
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, 16)
                }
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Header

    @ViewBuilder
    private func yearHeader(year: Int, zoom: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(year))
                .font(.system(size: max(18, min(30, 24 * zoom)), weight: .bold))
                .foregroundStyle(.primary)

            Spacer()

            // Subtle Event Density Legend
            HStack(spacing: 5) {
                Text("Less")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                ForEach(0..<4, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(densityFill(for: level))
                        .frame(width: 10, height: 10)
                        .overlay(
                            RoundedRectangle(cornerRadius: 2.5)
                                .strokeBorder(Color(NSColor.separatorColor).opacity(0.4), lineWidth: 0.5)
                        )
                }

                Text("More")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: - Month Tile

    @ViewBuilder
    private func monthTile(
        year: Int,
        monthNumber: Int,
        eventCounts: [Date: Int],
        holidaysByDay: [Date: [EventOccurrence]],
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let firstOfMonth = calendar.date(from: DateComponents(year: year, month: monthNumber, day: 1)) ?? store.displayedDate
        let isCurrentMonth = calendar.isDate(firstOfMonth, equalTo: Date(), toGranularity: .month)
        let slots = makeMonthSlots(year: year, month: monthNumber, calendar: calendar)
        let dayColumns = Array(repeating: GridItem(.flexible(minimum: 14), spacing: 2), count: 7)
        let headerFontSize = max(11.0, min(18.0, 13.0 * zoom))
        let weekdayFontSize = max(8.5, min(12.5, 9.5 * zoom))
        let dayFontSize = max(9.0, min(15.0, 10.5 * zoom))
        let cellSize = max(18.0, min(34.0, 22.0 * zoom))

        VStack(alignment: .leading, spacing: max(5, 7 * zoom)) {
            // Bilingual Month Header (click to jump to Month view)
            Button {
                store.selectDate(firstOfMonth, switchTo: .month)
            } label: {
                HStack(spacing: 4) {
                    Text(BilingualDateFormatter.bilingualMonth(for: monthNumber))
                        .font(.system(size: headerFontSize, weight: .semibold))
                        .foregroundStyle(isCurrentMonth ? Color.red : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)

                    Spacer(minLength: 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(BilingualDateFormatter.bilingualMonth(for: monthNumber)) \(year)")

            // Monday-First Weekday Initials (M T W T F S S)
            LazyVGrid(columns: dayColumns, spacing: 2) {
                ForEach(Array(BilingualDateFormatter.weekdayInitialsMondayFirst.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.system(size: weekdayFontSize, weight: .semibold))
                        .foregroundStyle(index >= 5 ? Color.secondary.opacity(0.6) : Color.secondary)
                        .frame(maxWidth: .infinity)
                }
            }

            // 6x7 Day Cells
            LazyVGrid(columns: dayColumns, spacing: max(2, 3 * zoom)) {
                ForEach(Array(slots.enumerated()), id: \.offset) { index, optionalDay in
                    if let day = optionalDay {
                        let count = eventCounts[day] ?? 0
                        let holidays = holidaysByDay[day] ?? []
                        let isToday = calendar.isDateInToday(day)
                        let isSelected = calendar.isDate(day, inSameDayAs: store.selectedDate)
                        let isWeekend = (index % 7) >= 5

                        yearDayCell(
                            day: day,
                            eventCount: count,
                            localHolidays: holidays,
                            isToday: isToday,
                            isSelected: isSelected,
                            isWeekend: isWeekend,
                            dayFontSize: dayFontSize,
                            cellSize: cellSize,
                            calendar: calendar
                        )
                    } else {
                        Color.clear
                            .frame(height: cellSize + 4)
                    }
                }
            }
        }
        .padding(max(10, 12 * zoom))
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(NSColor.controlBackgroundColor).opacity(colorScheme == .dark ? 0.55 : 0.7))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isCurrentMonth
                        ? Color.red.opacity(0.45)
                        : Color(NSColor.separatorColor).opacity(0.55),
                    lineWidth: isCurrentMonth ? 1.0 : 0.5
                )
        )
    }

    @ViewBuilder
    private func yearDayCell(
        day: Date,
        eventCount: Int,
        localHolidays: [EventOccurrence],
        isToday: Bool,
        isSelected: Bool,
        isWeekend: Bool,
        dayFontSize: CGFloat,
        cellSize: CGFloat,
        calendar: Calendar
    ) -> some View {
        let dayNum = calendar.component(.day, from: day)
        let isHovered = hoveredDay == day
        let isLocalHoliday = !localHolidays.isEmpty
        let holidayTitle = localHolidays.map(\.title).joined(separator: " • ")
        let helpText: String = {
            let countText = eventCount == 0 ? "" : (eventCount == 1 ? "1 event" : "\(eventCount) events")
            if isLocalHoliday && !countText.isEmpty {
                return "\(holidayTitle) • \(countText)"
            }
            return isLocalHoliday ? holidayTitle : countText
        }()

        VStack(spacing: 1) {
            ZStack {
                if isToday {
                    Circle()
                        .fill(Color.red)
                        .frame(width: cellSize, height: cellSize)
                } else if isSelected {
                    Circle()
                        .fill(Color.accentColor.opacity(0.24))
                        .frame(width: cellSize, height: cellSize)
                    Circle()
                        .strokeBorder(Color.accentColor, lineWidth: 1.25)
                        .frame(width: cellSize, height: cellSize)
                } else if isLocalHoliday {
                    RoundedRectangle(cornerRadius: cellSize * 0.3, style: .continuous)
                        .fill(store.localHolidayHighlightColor.opacity(colorScheme == .dark ? 0.34 : 0.22))
                        .frame(width: cellSize, height: cellSize)
                } else if eventCount > 0 {
                    RoundedRectangle(cornerRadius: cellSize * 0.3, style: .continuous)
                        .fill(densityFill(for: eventCount))
                        .frame(width: cellSize, height: cellSize)
                } else if isHovered {
                    Circle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: cellSize, height: cellSize)
                }

                Text("\(dayNum)")
                    .font(.system(
                        size: dayFontSize,
                        weight: (isToday || isSelected || isLocalHoliday || eventCount > 0) ? .semibold : .regular
                    ))
                    .foregroundStyle(
                        dayForegroundColor(
                            isToday: isToday,
                            isSelected: isSelected,
                            isWeekend: isWeekend,
                            isLocalHoliday: isLocalHoliday
                        )
                    )
            }
            .frame(width: cellSize, height: cellSize)

            Circle()
                .fill(isToday ? Color.red : Color.accentColor)
                .frame(width: 3, height: 3)
                .opacity(eventCount > 0 ? 0.85 : 0.0)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .help(helpText)
        .onHover { hovering in
            if hovering {
                hoveredDay = day
            } else if hoveredDay == day {
                hoveredDay = nil
            }
        }
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                store.selectDate(day, switchTo: .day)
            }
        )
        .onTapGesture(count: 1) {
            store.selectedDate = day
        }
    }

    // MARK: - Helpers

    private func densityFill(for count: Int) -> Color {
        switch count {
        case ...0:
            return Color.clear
        case 1:
            return Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
        case 2...3:
            return Color.accentColor.opacity(colorScheme == .dark ? 0.38 : 0.26)
        default:
            return Color.accentColor.opacity(colorScheme == .dark ? 0.56 : 0.42)
        }
    }

    private func dayForegroundColor(isToday: Bool, isSelected: Bool, isWeekend: Bool, isLocalHoliday: Bool) -> Color {
        if isToday { return .white }
        if isSelected { return .accentColor }
        if isLocalHoliday { return store.localHolidayHighlightColor }
        return isWeekend ? .secondary : .primary
    }

    private func makeMonthSlots(year: Int, month: Int, calendar: Calendar) -> [Date?] {
        guard let firstOfMonth = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth) else {
            return Array(repeating: nil, count: 42)
        }

        let weekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingBlanks = (weekday + 5) % 7 // Monday = 0, ..., Sunday = 6

        var slots: [Date?] = Array(repeating: nil, count: leadingBlanks)
        for day in dayRange {
            if let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) {
                slots.append(calendar.startOfDay(for: date))
            }
        }
        while slots.count < 42 {
            slots.append(nil)
        }
        return slots
    }

    private func computeYearData(
        year: Int,
        calendar: Calendar
    ) -> (eventCounts: [Date: Int], localHolidays: [Date: [EventOccurrence]]) {
        guard let yearStart = calendar.date(from: DateComponents(year: year, month: 1, day: 1)),
              let yearEnd = calendar.date(from: DateComponents(year: year + 1, month: 1, day: 1)) else {
            return ([:], [:])
        }

        let occurrences = store.occurrences(in: DateInterval(start: yearStart, end: yearEnd))
        guard !occurrences.isEmpty else { return ([:], [:]) }

        var counts: [Date: Int] = [:]
        var holidays: [Date: [EventOccurrence]] = [:]
        for occurrence in occurrences {
            let isLocalHoliday = store.isLocalPublicHoliday(occurrence)
            let startDay = max(calendar.startOfDay(for: occurrence.startDate), yearStart)
            var cursor = startDay

            if occurrence.endDate <= occurrence.startDate {
                if cursor < yearEnd {
                    if isLocalHoliday {
                        holidays[cursor, default: []].append(occurrence)
                    } else {
                        counts[cursor, default: 0] += 1
                    }
                }
                continue
            }

            while cursor < yearEnd && cursor < occurrence.endDate {
                if isLocalHoliday {
                    holidays[cursor, default: []].append(occurrence)
                } else {
                    counts[cursor, default: 0] += 1
                }
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = nextDay
            }
        }
        return (counts, holidays)
    }
}
