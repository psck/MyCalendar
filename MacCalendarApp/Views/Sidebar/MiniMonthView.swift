import SwiftUI

/// Compact Monday-first mini month calendar with bilingual English / Polish header,
/// Today and selection highlights, and event indicator dots.
public struct MiniMonthView: View {
    private let store: CalendarStore
    private let displayedMonth: Date
    private let onSelectDate: (Date) -> Void
    private let onNavigateMonth: ((Int) -> Void)?
    private let showHeader: Bool
    private let isCompact: Bool

    @State private var hoveredDay: Date?

    private let columns = Array(repeating: GridItem(.flexible(minimum: 18), spacing: 2), count: 7)

    public init(
        store: CalendarStore,
        displayedMonth: Date,
        onSelectDate: @escaping (Date) -> Void,
        onNavigateMonth: ((Int) -> Void)? = nil,
        showHeader: Bool = true,
        isCompact: Bool = false
    ) {
        self.store = store
        self.displayedMonth = displayedMonth
        self.onSelectDate = onSelectDate
        self.onNavigateMonth = onNavigateMonth
        self.showHeader = showHeader
        self.isCompact = isCompact
    }

    public var body: some View {
        let cal = store.calendar
        let gridDates = makeGridDates(calendar: cal)
        let dayFlags = computeDayFlags(for: gridDates, calendar: cal)

        VStack(alignment: .leading, spacing: isCompact ? 5 : 8) {
            if showHeader {
                headerView(calendar: cal)
            }

            // Monday-first weekday initials (M T W T F S S)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(BilingualDateFormatter.weekdayInitialsMondayFirst.enumerated()), id: \.offset) { index, symbol in
                    Text(symbol)
                        .font(.system(size: isCompact ? 9.5 : 10, weight: .semibold))
                        .foregroundStyle(index >= 5 ? Color.secondary.opacity(0.65) : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 1)
                }
            }

            // 6-week date grid
            LazyVGrid(columns: columns, spacing: isCompact ? 2 : 3) {
                ForEach(gridDates, id: \.self) { day in
                    dayCell(
                        for: day,
                        isCurrentMonth: cal.isDate(day, equalTo: displayedMonth, toGranularity: .month),
                        isToday: cal.isDateInToday(day),
                        isSelected: cal.isDate(day, inSameDayAs: store.selectedDate),
                        hasEvents: dayFlags.eventDays.contains(day),
                        isLocalHoliday: dayFlags.localHolidayDays.contains(day),
                        calendar: cal
                    )
                }
            }
        }
    }

    // MARK: - Subviews

    @ViewBuilder
    private func headerView(calendar: Calendar) -> some View {
        HStack(spacing: 4) {
            Text(
                isCompact
                    ? BilingualDateFormatter.bilingualMonth(for: displayedMonth, calendar: calendar)
                    : BilingualDateFormatter.bilingualMonthYear(for: displayedMonth, calendar: calendar)
            )
            .font(.system(size: isCompact ? 11.5 : 12.5, weight: .semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.78)

            Spacer(minLength: 4)

            if let onNavigateMonth {
                HStack(spacing: 2) {
                    Button {
                        onNavigateMonth(-1)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Previous Month")
                    .accessibilityLabel("Previous Month")

                    Button {
                        onNavigateMonth(1)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Next Month")
                    .accessibilityLabel("Next Month")
                }
            }
        }
    }

    @ViewBuilder
    private func dayCell(
        for day: Date,
        isCurrentMonth: Bool,
        isToday: Bool,
        isSelected: Bool,
        hasEvents: Bool,
        isLocalHoliday: Bool,
        calendar: Calendar
    ) -> some View {
        let dayNumber = calendar.component(.day, from: day)
        let weekday = calendar.component(.weekday, from: day)
        let isWeekend = (weekday == 1 || weekday == 7)
        let isHovered = hoveredDay == day
        let circleSize: CGFloat = isCompact ? 20 : 22

        Button {
            onSelectDate(day)
        } label: {
            VStack(spacing: 1.5) {
                ZStack {
                    if isToday {
                        Circle()
                            .fill(Color.red)
                            .frame(width: circleSize, height: circleSize)
                        if isSelected {
                            Circle()
                                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                                .frame(width: circleSize + 4, height: circleSize + 4)
                        }
                    } else if isSelected {
                        Circle()
                            .fill(Color.accentColor.opacity(0.22))
                            .frame(width: circleSize, height: circleSize)
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 1.25)
                            .frame(width: circleSize, height: circleSize)
                    } else if isLocalHoliday {
                        Circle()
                            .fill(store.localHolidayHighlightColor.opacity(isCurrentMonth ? 0.22 : 0.11))
                            .frame(width: circleSize, height: circleSize)
                    } else if isHovered {
                        Circle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: circleSize, height: circleSize)
                    }

                    Text("\(dayNumber)")
                        .font(.system(
                            size: isCompact ? 10 : 11,
                            weight: (isToday || isSelected || isLocalHoliday) ? .semibold : .regular
                        ))
                        .foregroundStyle(
                            dayForegroundStyle(
                                isToday: isToday,
                                isSelected: isSelected,
                                isCurrentMonth: isCurrentMonth,
                                isWeekend: isWeekend,
                                isLocalHoliday: isLocalHoliday
                            )
                        )
                }
                .frame(width: circleSize + 2, height: circleSize + 2)

                Circle()
                    .fill(dotColor(isToday: isToday, isSelected: isSelected, isCurrentMonth: isCurrentMonth))
                    .frame(width: 3.5, height: 3.5)
                    .opacity(hasEvents ? 1.0 : 0.0)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                hoveredDay = day
            } else if hoveredDay == day {
                hoveredDay = nil
            }
        }
    }

    // MARK: - Helpers

    private func dayForegroundStyle(
        isToday: Bool,
        isSelected: Bool,
        isCurrentMonth: Bool,
        isWeekend: Bool,
        isLocalHoliday: Bool
    ) -> Color {
        if isToday {
            return .white
        }
        if isSelected {
            return .accentColor
        }
        if isLocalHoliday {
            return store.localHolidayHighlightColor.opacity(isCurrentMonth ? 1.0 : 0.5)
        }
        if !isCurrentMonth {
            return .secondary.opacity(0.4)
        }
        if isWeekend {
            return .secondary
        }
        return .primary
    }

    private func dotColor(isToday: Bool, isSelected: Bool, isCurrentMonth: Bool) -> Color {
        if isToday {
            return .red
        }
        if isSelected {
            return .accentColor
        }
        return isCurrentMonth ? Color.accentColor.opacity(0.75) : Color.secondary.opacity(0.35)
    }

    private func makeGridDates(calendar: Calendar) -> [Date] {
        let components = calendar.dateComponents([.year, .month], from: displayedMonth)
        guard let firstOfMonth = calendar.date(from: components) else {
            return []
        }
        let weekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingDays = (weekday + 5) % 7 // Monday = 0, ..., Sunday = 6
        guard let gridStart = calendar.date(byAdding: .day, value: -leadingDays, to: firstOfMonth) else {
            return []
        }

        return (0..<42).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: gridStart).map { calendar.startOfDay(for: $0) }
        }
    }

    private func computeDayFlags(for gridDates: [Date], calendar: Calendar) -> (eventDays: Set<Date>, localHolidayDays: Set<Date>) {
        guard let firstDay = gridDates.first,
              let lastDay = gridDates.last,
              let gridEnd = calendar.date(byAdding: .day, value: 1, to: lastDay) else {
            return ([], [])
        }

        let occurrences = store.occurrences(in: DateInterval(start: firstDay, end: gridEnd))
        guard !occurrences.isEmpty else { return ([], []) }

        var daysWithEvents: Set<Date> = []
        var holidayDays: Set<Date> = []
        for occurrence in occurrences {
            let isLocalHoliday = store.isLocalPublicHoliday(occurrence)
            let startDay = max(calendar.startOfDay(for: occurrence.startDate), firstDay)
            var cursor = startDay

            if occurrence.endDate <= occurrence.startDate {
                if cursor < gridEnd {
                    if isLocalHoliday {
                        holidayDays.insert(cursor)
                    } else {
                        daysWithEvents.insert(cursor)
                    }
                }
                continue
            }

            while cursor < gridEnd && cursor < occurrence.endDate {
                if isLocalHoliday {
                    holidayDays.insert(cursor)
                } else {
                    daysWithEvents.insert(cursor)
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
            }
        }
        return (daysWithEvents, holidayDays)
    }
}
