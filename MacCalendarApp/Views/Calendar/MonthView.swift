import AppKit
import SwiftUI

/// Native macOS Calendar Month view with Monday–Sunday columns, bilingual English / Polish header,
/// zoom-responsive row heights & typography, weekend shading, overflow day popovers, and event inspection.
public struct MonthView: View {
    private let store: CalendarStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var activeEventPopoverKey: String?
    @State private var activeOverflowDay: Date?
    @State private var overflowInspectedOccurrence: EventOccurrence?

    public init(store: CalendarStore) {
        self.store = store
    }

    public var body: some View {
        let cal = store.calendar
        let weeks = makeWeeks(for: store.displayedDate, calendar: cal)
        let gridData = computeMonthData(for: weeks, calendar: cal)
        let zoom = store.zoomLevel

        VStack(spacing: 0) {
            // Bilingual Month / Year Sub-Header
            monthHeader(calendar: cal, zoom: zoom)

            // Monday–Sunday Weekday Bar
            weekdayHeaderBar

            Divider()

            // Month Grid (fits window at <= 1.05 zoom; scrolls vertically when zoomed in > 1.05)
            GeometryReader { geometry in
                let rowCount = CGFloat(max(1, weeks.count))
                let availableHeight = max(280, geometry.size.height)
                let isScrollableZoom = zoom > 1.05
                let rowHeight: CGFloat = isScrollableZoom
                    ? max(108.0, availableHeight / rowCount) * zoom
                    : max(56.0, availableHeight / rowCount)

                if isScrollableZoom {
                    ScrollView(.vertical) {
                        monthGridContent(
                            weeks: weeks,
                            eventsByDay: gridData.events,
                            holidaysByDay: gridData.localHolidays,
                            rowHeight: rowHeight,
                            zoom: zoom,
                            calendar: cal
                        )
                    }
                } else {
                    monthGridContent(
                        weeks: weeks,
                        eventsByDay: gridData.events,
                        holidaysByDay: gridData.localHolidays,
                        rowHeight: rowHeight,
                        zoom: zoom,
                        calendar: cal
                    )
                }
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Header Bars

    @ViewBuilder
    private func monthHeader(calendar: Calendar, zoom: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(BilingualDateFormatter.bilingualMonthYear(for: store.displayedDate, calendar: calendar))
                .font(.system(size: max(16, min(26, 20 * zoom)), weight: .bold))
                .foregroundStyle(.primary)

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var weekdayHeaderBar: some View {
        HStack(spacing: 0) {
            ForEach(Array(BilingualDateFormatter.weekdayHeadersMondayFirst.enumerated()), id: \.offset) { index, header in
                let isWeekend = index >= 5
                Text(header)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isWeekend ? Color.secondary.opacity(0.8) : Color.secondary)
                    .tracking(0.4)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(isWeekend ? weekendTint : Color.clear)
            }
        }
    }

    // MARK: - Grid

    @ViewBuilder
    private func monthGridContent(
        weeks: [[Date]],
        eventsByDay: [Date: [EventOccurrence]],
        holidaysByDay: [Date: [EventOccurrence]],
        rowHeight: CGFloat,
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { rowIndex, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.element) { colIndex, day in
                        dayCell(
                            for: day,
                            occurrences: eventsByDay[day] ?? [],
                            localHolidays: holidaysByDay[day] ?? [],
                            isWeekend: colIndex >= 5,
                            isCurrentMonth: calendar.isDate(day, equalTo: store.displayedDate, toGranularity: .month),
                            isToday: calendar.isDateInToday(day),
                            isSelected: calendar.isDate(day, inSameDayAs: store.selectedDate),
                            rowHeight: rowHeight,
                            zoom: zoom,
                            calendar: calendar
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: rowHeight)
                        .overlay(alignment: .trailing) {
                            if colIndex < 6 {
                                Rectangle()
                                    .fill(Color(NSColor.separatorColor).opacity(0.6))
                                    .frame(width: 0.5)
                            }
                        }
                    }
                }
                .overlay(alignment: .bottom) {
                    if rowIndex < weeks.count - 1 {
                        Rectangle()
                            .fill(Color(NSColor.separatorColor).opacity(0.6))
                            .frame(height: 0.5)
                    }
                }
            }
        }
    }

    // MARK: - Day Cell

    @ViewBuilder
    private func dayCell(
        for day: Date,
        occurrences: [EventOccurrence],
        localHolidays: [EventOccurrence],
        isWeekend: Bool,
        isCurrentMonth: Bool,
        isToday: Bool,
        isSelected: Bool,
        rowHeight: CGFloat,
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let isLocalHoliday = !localHolidays.isEmpty
        let holidayTitle = localHolidays.map(\.title).joined(separator: " • ")
        let dayNumber = calendar.component(.day, from: day)
        let dayFontSize = max(10.5, min(18.0, 12.5 * zoom))
        let eventFontSize = max(9.5, min(16.0, 11.0 * zoom))
        let pillHeight = max(16.0, 19.0 * zoom)
        let badgeSize = max(20.0, 23.0 * zoom)
        let headerSpace = badgeSize + 10.0
        let itemSpacing: CGFloat = 2.0
        let usableHeight = max(0, rowHeight - headerSpace - 4.0)

        let maxIfAllFit = Int(floor((usableHeight + itemSpacing) / (pillHeight + itemSpacing)))
        let needsOverflow = occurrences.count > maxIfAllFit
        let visibleCount: Int = {
            if !needsOverflow {
                return occurrences.count
            }
            let reservedForMore = pillHeight + itemSpacing
            let slots = Int(floor((max(0, usableHeight - reservedForMore) + itemSpacing) / (pillHeight + itemSpacing)))
            return max(0, min(occurrences.count, slots))
        }()
        let hiddenCount = max(0, occurrences.count - visibleCount)

        VStack(alignment: .leading, spacing: itemSpacing) {
            // Day Number Header
            HStack(spacing: 4) {
                if dayNumber == 1 {
                    let monthIdx = max(0, min(11, calendar.component(.month, from: day) - 1))
                    Text("\(BilingualDateFormatter.englishShortMonths[monthIdx]) / \(BilingualDateFormatter.polishShortMonths[monthIdx])")
                        .font(.system(size: max(9.5, dayFontSize - 1.5), weight: .semibold))
                        .foregroundStyle(isCurrentMonth ? .secondary : .tertiary)
                        .lineLimit(1)
                } else if isLocalHoliday {
                    Text(holidayTitle)
                        .font(.system(size: max(9.0, dayFontSize - 2.0), weight: .semibold))
                        .foregroundStyle(store.localHolidayHighlightColor.opacity(isCurrentMonth ? 0.95 : 0.6))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(holidayTitle)
                }

                Spacer(minLength: 2)

                ZStack {
                    if isToday {
                        Circle()
                            .fill(Color.red)
                            .frame(width: badgeSize, height: badgeSize)
                    } else if isSelected {
                        Circle()
                            .fill(Color.accentColor.opacity(0.2))
                            .frame(width: badgeSize, height: badgeSize)
                        Circle()
                            .strokeBorder(Color.accentColor, lineWidth: 1.25)
                            .frame(width: badgeSize, height: badgeSize)
                    }

                    Text("\(dayNumber)")
                        .font(.system(size: dayFontSize, weight: (isToday || isSelected || isLocalHoliday) ? .semibold : .regular))
                        .foregroundStyle(
                            dayNumberColor(
                                isToday: isToday,
                                isSelected: isSelected,
                                isCurrentMonth: isCurrentMonth,
                                isLocalHoliday: isLocalHoliday
                            )
                        )
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 4)

            // Visible Event Pills
            ForEach(Array(occurrences.prefix(visibleCount))) { occurrence in
                monthEventPill(
                    occurrence: occurrence,
                    day: day,
                    fontSize: eventFontSize,
                    pillHeight: pillHeight
                )
            }

            // "+N more" Overflow Button
            if hiddenCount > 0 {
                Button {
                    overflowInspectedOccurrence = nil
                    activeOverflowDay = day
                } label: {
                    Text("+\(hiddenCount) more")
                        .font(.system(size: max(9.5, eventFontSize - 0.5), weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .frame(height: pillHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(
                    isPresented: Binding(
                        get: { activeOverflowDay == day },
                        set: { isPresented in
                            if !isPresented && activeOverflowDay == day {
                                activeOverflowDay = nil
                                overflowInspectedOccurrence = nil
                            }
                        }
                    ),
                    arrowEdge: .trailing
                ) {
                    overflowPopoverContent(for: day, occurrences: occurrences, calendar: calendar)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            cellBackground(
                isWeekend: isWeekend,
                isToday: isToday,
                isSelected: isSelected,
                isCurrentMonth: isCurrentMonth,
                isLocalHoliday: isLocalHoliday
            )
        )
        .help(isLocalHoliday ? holidayTitle : "")
        .contentShape(Rectangle())
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                openNewEvent(on: day, calendar: calendar)
            }
        )
        .onTapGesture(count: 1) {
            store.selectedDate = day
        }
    }

    // MARK: - Event Pill

    @ViewBuilder
    private func monthEventPill(
        occurrence: EventOccurrence,
        day: Date,
        fontSize: CGFloat,
        pillHeight: CGFloat
    ) -> some View {
        let calColor = store.color(forCalendarId: occurrence.calendarId)
        let popoverKey = "\(occurrence.id)_\(Int(day.timeIntervalSince1970))"

        Group {
            if occurrence.isAllDay {
                HStack(spacing: 4) {
                    Text(occurrence.title)
                        .font(.system(size: fontSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if occurrence.isRecurringInstance {
                        Image(systemName: "repeat")
                            .font(.system(size: max(8, fontSize - 2), weight: .semibold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, minHeight: pillHeight, maxHeight: pillHeight, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(calColor.opacity(colorScheme == .dark ? 0.80 : 0.88))
                )
            } else {
                HStack(spacing: 4) {
                    Circle()
                        .fill(calColor)
                        .frame(width: max(5.5, fontSize * 0.55), height: max(5.5, fontSize * 0.55))

                    Text(BilingualDateFormatter.timeString(for: occurrence.startDate))
                        .font(.system(size: max(9, fontSize - 0.5), weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()

                    Text(occurrence.title)
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, minHeight: pillHeight, maxHeight: pillHeight, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            activeEventPopoverKey == popoverKey
                                ? calColor.opacity(colorScheme == .dark ? 0.30 : 0.20)
                                : Color.clear
                        )
                )
            }
        }
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                activeEventPopoverKey = nil
                if !occurrence.isReadOnly {
                    store.editingEvent = occurrence.event
                }
            }
        )
        .onTapGesture(count: 1) {
            store.selectedDate = day
            activeEventPopoverKey = popoverKey
        }
        .popover(
            isPresented: Binding(
                get: { activeEventPopoverKey == popoverKey },
                set: { isPresented in
                    if !isPresented && activeEventPopoverKey == popoverKey {
                        activeEventPopoverKey = nil
                    }
                }
            ),
            arrowEdge: .trailing
        ) {
            EventDetailPopover(store: store, occurrence: occurrence, onDismiss: {
                activeEventPopoverKey = nil
            })
        }
    }

    // MARK: - Overflow Day Popover

    @ViewBuilder
    private func overflowPopoverContent(
        for day: Date,
        occurrences: [EventOccurrence],
        calendar: Calendar
    ) -> some View {
        if let inspected = overflowInspectedOccurrence {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Button {
                        overflowInspectedOccurrence = nil
                    } label: {
                        Label("All Events", systemImage: "chevron.left")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)

                Divider()

                EventDetailPopover(store: store, occurrence: inspected, onDismiss: {
                    overflowInspectedOccurrence = nil
                    activeOverflowDay = nil
                })
            }
            .frame(minWidth: 280)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(BilingualDateFormatter.bilingualDayTitle(for: day, calendar: calendar))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Spacer(minLength: 8)

                    Button {
                        activeOverflowDay = nil
                        openNewEvent(on: day, calendar: calendar)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help("New Event")
                    .disabled(store.isReadOnly)
                }

                Divider()

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(occurrences) { occurrence in
                            let calColor = store.color(forCalendarId: occurrence.calendarId)
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(calColor)
                                    .frame(width: 3.5, height: 28)

                                VStack(alignment: .leading, spacing: 1.5) {
                                    Text(occurrence.title)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    Text(
                                        BilingualDateFormatter.timeRangeString(
                                            start: occurrence.startDate,
                                            end: occurrence.endDate,
                                            isAllDay: occurrence.isAllDay
                                        )
                                    )
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                }

                                Spacer(minLength: 4)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(calColor.opacity(colorScheme == .dark ? 0.16 : 0.10))
                            )
                            .contentShape(Rectangle())
                            .highPriorityGesture(
                                TapGesture(count: 2).onEnded {
                                    activeOverflowDay = nil
                                    if !occurrence.isReadOnly {
                                        store.editingEvent = occurrence.event
                                    }
                                }
                            )
                            .onTapGesture(count: 1) {
                                overflowInspectedOccurrence = occurrence
                            }
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            .padding(12)
            .frame(width: 280)
        }
    }

    // MARK: - Helpers

    private var weekendTint: Color {
        colorScheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.025)
    }

    private func cellBackground(
        isWeekend: Bool,
        isToday: Bool,
        isSelected: Bool,
        isCurrentMonth: Bool,
        isLocalHoliday: Bool
    ) -> Color {
        if isLocalHoliday {
            let opacity: Double
            if !isCurrentMonth {
                opacity = colorScheme == .dark ? 0.09 : 0.06
            } else {
                opacity = colorScheme == .dark ? 0.18 : 0.12
            }
            return store.localHolidayHighlightColor.opacity(opacity)
        }
        if isToday {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.08 : 0.05)
        }
        if isSelected {
            return Color.accentColor.opacity(colorScheme == .dark ? 0.06 : 0.04)
        }
        if !isCurrentMonth {
            return colorScheme == .dark ? Color.black.opacity(0.16) : Color.black.opacity(0.03)
        }
        if isWeekend {
            return weekendTint
        }
        return Color.clear
    }

    private func dayNumberColor(isToday: Bool, isSelected: Bool, isCurrentMonth: Bool, isLocalHoliday: Bool) -> Color {
        if isToday { return .white }
        if isSelected { return .accentColor }
        if isLocalHoliday {
            return store.localHolidayHighlightColor.opacity(isCurrentMonth ? 1.0 : 0.55)
        }
        return isCurrentMonth ? .primary : .secondary.opacity(0.45)
    }

    private func openNewEvent(on day: Date, calendar: Calendar) {
        store.selectedDate = day
        let initialDate = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
        store.newEventInitialDate = initialDate
        store.editingEvent = nil
        store.isPresentingNewEventSheet = true
    }

    private func makeWeeks(for date: Date, calendar: Calendar) -> [[Date]] {
        let components = calendar.dateComponents([.year, .month], from: date)
        guard let firstOfMonth = calendar.date(from: components),
              let dayRange = calendar.range(of: .day, in: .month, for: firstOfMonth),
              let lastOfMonth = calendar.date(byAdding: .day, value: dayRange.count - 1, to: firstOfMonth) else {
            return []
        }

        let firstWeekday = calendar.component(.weekday, from: firstOfMonth)
        let leadingDays = (firstWeekday + 5) % 7
        guard let gridStart = calendar.date(byAdding: .day, value: -leadingDays, to: firstOfMonth) else {
            return []
        }

        let lastWeekday = calendar.component(.weekday, from: lastOfMonth)
        let trailingDays = (7 - ((lastWeekday + 5) % 7 + 1))
        let totalDays = leadingDays + dayRange.count + trailingDays
        let weekCount = max(5, Int(ceil(Double(totalDays) / 7.0)))

        var weeks: [[Date]] = []
        weeks.reserveCapacity(weekCount)

        for weekIndex in 0..<weekCount {
            var row: [Date] = []
            row.reserveCapacity(7)
            for dayIndex in 0..<7 {
                let offset = weekIndex * 7 + dayIndex
                if let cellDate = calendar.date(byAdding: .day, value: offset, to: gridStart) {
                    row.append(calendar.startOfDay(for: cellDate))
                }
            }
            if row.count == 7 {
                weeks.append(row)
            }
        }
        return weeks
    }

    private func computeMonthData(
        for weeks: [[Date]],
        calendar: Calendar
    ) -> (events: [Date: [EventOccurrence]], localHolidays: [Date: [EventOccurrence]]) {
        guard let firstDay = weeks.first?.first,
              let lastDay = weeks.last?.last,
              let gridEnd = calendar.date(byAdding: .day, value: 1, to: lastDay) else {
            return ([:], [:])
        }

        let allOccurrences = store.occurrences(in: DateInterval(start: firstDay, end: gridEnd))
        var buckets: [Date: [EventOccurrence]] = [:]
        var holidayBuckets: [Date: [EventOccurrence]] = [:]

        for occurrence in allOccurrences {
            let isLocalHoliday = store.isLocalPublicHoliday(occurrence)
            let startDay = max(calendar.startOfDay(for: occurrence.startDate), firstDay)
            var cursor = startDay

            if occurrence.endDate <= occurrence.startDate {
                if cursor < gridEnd {
                    if isLocalHoliday {
                        holidayBuckets[cursor, default: []].append(occurrence)
                    } else {
                        buckets[cursor, default: []].append(occurrence)
                    }
                }
                continue
            }

            while cursor < gridEnd && cursor < occurrence.endDate {
                if isLocalHoliday {
                    holidayBuckets[cursor, default: []].append(occurrence)
                } else {
                    buckets[cursor, default: []].append(occurrence)
                }
                guard let nextDay = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = nextDay
            }
        }

        for (day, list) in buckets {
            buckets[day] = list.sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay {
                    return lhs.isAllDay && !rhs.isAllDay
                }
                if lhs.startDate != rhs.startDate {
                    return lhs.startDate < rhs.startDate
                }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        }

        return (buckets, holidayBuckets)
    }
}
