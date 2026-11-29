import AppKit
import SwiftUI

/// Native macOS Calendar Week view with 7 Monday–Sunday columns, bilingual week title,
/// sticky All-Day strip, layout-scaled 24-hour timeline, current-time indicator, and side-by-side overlap layout.
public struct WeekView: View {
    private let store: CalendarStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var activePopoverKey: String?
    @State private var didPerformInitialScroll = false
    /// First of the seven visible days.
    @State private var leadingDay: Int
    @State private var strip = StripOffset()

    private let gutterWidth: CGFloat = 58.0

    public init(store: CalendarStore) {
        self.store = store
        _leadingDay = State(initialValue: Self.mondayIndex(for: store))
    }

    /// Jumps show whole Monday-first weeks; scrolling may then start the window on any day.
    private static func mondayIndex(for store: CalendarStore) -> Int {
        ScrollIndex.week(of: store.displayedDate, calendar: store.calendar) * 7
    }

    public var body: some View {
        let cal = store.calendar
        let target = Self.mondayIndex(for: store)
        let range = ScrollIndex.dayRange(including: target, calendar: cal)
        let weekDays = (leadingDay..<leadingDay + 7).map { ScrollIndex.date(day: $0, calendar: cal) }
        // Computed once per scroll step for the visible days and a week on each side.
        let bufferedDays = (leadingDay - 7..<leadingDay + 14).map { ScrollIndex.date(day: $0, calendar: cal) }
        let zoom = store.layoutDensity.scale
        let hourHeight = max(32.0, 56.0 * zoom)
        let dayData = computeWeekData(for: bufferedDays, calendar: cal)
        let headerDays = Array(leadingDay - 1...leadingDay + 7)
        let hasAnyAllDay = weekDays.contains { !(dayData.allDay[$0] ?? []).isEmpty }

        VStack(spacing: 0) {
            // Bilingual Week Header
            weekTitleHeader(weekDays: weekDays, calendar: cal, zoom: zoom)

            // Weekday + Date Badge Bar, following the scrolled columns
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: gutterWidth, height: 1)

                GeometryReader { geometry in
                    StripFollower(
                        offset: strip, days: headerDays, leading: leadingDay,
                        lowerBound: range.lowerBound, fallbackWidth: geometry.size.width / 7
                    ) { index in
                        let day = ScrollIndex.date(day: index, calendar: cal)
                        dayColumnHeader(day: day, holidays: dayData.localHolidays[day] ?? [], calendar: cal)
                    }
                }
                .frame(height: headerHeight(hasHoliday: weekDays.contains { dayData.localHolidays[$0] != nil }))
            }

            Divider()

            // Sticky All-Day Strip
            if hasAnyAllDay {
                allDayStrip(
                    weekDays: weekDays,
                    headerDays: headerDays,
                    lowerBound: range.lowerBound,
                    allDayByDay: dayData.allDay,
                    holidaysByDay: dayData.localHolidays,
                    zoom: zoom,
                    calendar: cal
                )
                Divider()
            }

            // Scrollable 24-Hour Timeline
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical) {
                    timelineBody(
                        weekDays: weekDays,
                        range: range,
                        target: target,
                        timedByDay: dayData.timed,
                        holidaysByDay: dayData.localHolidays,
                        hourHeight: hourHeight,
                        zoom: zoom,
                        calendar: cal
                    )
                }
                .onAppear {
                    guard !didPerformInitialScroll else { return }
                    didPerformInitialScroll = true
                    let targetHour = initialScrollHour(weekDays: weekDays, calendar: cal)
                    DispatchQueue.main.async {
                        scrollProxy.scrollTo("week-hour-\(targetHour)", anchor: .top)
                    }
                }
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Header & Column Badges

    @ViewBuilder
    private func weekTitleHeader(weekDays: [Date], calendar: Calendar, zoom: Double) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(BilingualDateFormatter.bilingualRangeTitle(
                from: weekDays.first ?? store.displayedDate,
                to: weekDays.last ?? store.displayedDate,
                calendar: calendar
            ))
                .font(.system(size: max(15, min(24, 19 * zoom)), weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    /// The header sits in a `GeometryReader`, so its height has to be stated.
    private func headerHeight(hasHoliday: Bool) -> CGFloat {
        CGFloat(store.dayFontSize * 1.85) + (hasHoliday ? 48 : 32)
    }

    @ViewBuilder
    private func dayColumnHeader(
        day: Date,
        holidays: [EventOccurrence],
        calendar: Calendar
    ) -> some View {
                let isToday = DockIconManager.shared.isToday(day, calendar: calendar)
                let isSelected = calendar.isDate(day, inSameDayAs: store.selectedDate)
                let isWeekend = isWeekendDay(day, calendar: calendar)
                let isLocalHoliday = !holidays.isEmpty
                let holidayTitle = holidays.map(\.title).joined(separator: " • ")
                let dayNum = calendar.component(.day, from: day)
                let weekdayAbbr = BilingualDateFormatter.weekdayAbbreviation(for: day, calendar: calendar)

                let badgeSize = store.dayFontSize * 1.85

                VStack(spacing: 4) {
                    Text(weekdayAbbr)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(
                            isToday
                                ? Color.red
                                : (isLocalHoliday
                                    ? store.localHolidayHighlightColor
                                    : (isWeekend ? Color.secondary.opacity(0.8) : Color.secondary))
                        )
                        .tracking(0.4)

                    ZStack {
                        if isToday {
                            Circle()
                                .fill(Color.red)
                                .frame(width: badgeSize, height: badgeSize)
                        } else if isSelected {
                            Circle()
                                .fill(Color.accentColor.opacity(0.18))
                                .frame(width: badgeSize, height: badgeSize)
                            Circle()
                                .strokeBorder(Color.accentColor, lineWidth: 1.25)
                                .frame(width: badgeSize, height: badgeSize)
                        }

                        Text("\(dayNum)")
                            .font(.system(size: store.dayFontSize, weight: (isToday || isSelected || isLocalHoliday) ? .bold : .medium))
                            .foregroundStyle(
                                isToday
                                    ? .white
                                    : (isSelected
                                        ? Color.accentColor
                                        : (isLocalHoliday ? store.localHolidayHighlightColor : .primary))
                            )
                    }
                    // Fixed height keeps the numbers level whether or not a day has a circle.
                    .frame(height: badgeSize)

                    if isLocalHoliday {
                        Text(holidayTitle)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(store.localHolidayHighlightColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.vertical, 6)
                // Every column's tint fills the full header height.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(
                    isLocalHoliday
                        ? localHolidayColumnTint
                        : (isWeekend ? weekendTint : Color.clear)
                )
                .help(isLocalHoliday ? holidayTitle : "")
                .contentShape(Rectangle())
                .highPriorityGesture(
                    TapGesture(count: 2).onEnded {
                        store.selectDate(day, switchTo: .day)
                    }
                )
                .onTapGesture(count: 1) {
                    store.selectedDate = day
                }
    }

    // MARK: - Sticky All-Day Strip

    @ViewBuilder
    private func allDayStrip(
        weekDays: [Date],
        headerDays: [Int],
        lowerBound: Int,
        allDayByDay: [Date: [EventOccurrence]],
        holidaysByDay: [Date: [EventOccurrence]],
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let maxCount = weekDays.map { (allDayByDay[$0] ?? []).count }.max() ?? 1
        let pillHeight = max(18.0, 20.0 * min(zoom, 1.4))
        let stripHeight = min(88.0, CGFloat(maxCount) * (pillHeight + 3.0) + 8.0)

        HStack(alignment: .top, spacing: 0) {
            // Padding included, the label is exactly as wide as the gutter, keeping the columns aligned.
            Text("all-day")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: gutterWidth - 8, alignment: .trailing)
                .padding(.trailing, 8)
                .padding(.top, 6)

            GeometryReader { geometry in
              ScrollView(.vertical) {
                    StripFollower(
                        offset: strip, days: headerDays, leading: leadingDay,
                        lowerBound: lowerBound, fallbackWidth: geometry.size.width / 7
                    ) { index in
                        let day = ScrollIndex.date(day: index, calendar: calendar)
                        let items = allDayByDay[day] ?? []
                        let isWeekend = isWeekendDay(day, calendar: calendar)
                        let isLocalHoliday = !(holidaysByDay[day] ?? []).isEmpty

                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(items) { occurrence in
                                allDayPill(occurrence: occurrence, day: day, pillHeight: pillHeight, zoom: zoom)
                            }
                        }
                        .padding(.horizontal, 3)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, minHeight: stripHeight, alignment: .topLeading)
                        .background(
                            isLocalHoliday
                                ? localHolidayColumnTint
                                : (isWeekend ? weekendTint : Color.clear)
                        )
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(Color(NSColor.separatorColor).opacity(0.55))
                                .frame(width: 0.5)
                        }
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            TapGesture(count: 2).onEnded {
                                openNewEvent(on: day, hour: 9, calendar: calendar)
                            }
                        )
                    }
              }
            }
            .frame(height: stripHeight)
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.35))
    }

    @ViewBuilder
    private func allDayPill(
        occurrence: EventOccurrence,
        day: Date,
        pillHeight: CGFloat,
        zoom: Double
    ) -> some View {
        let calColor = store.color(forCalendarId: occurrence.calendarId)
        let key = "allday_\(occurrence.id)_\(Int(day.timeIntervalSince1970))"

        HStack(spacing: 4) {
            Text(occurrence.title)
                .font(.system(size: max(10, min(14, 11 * zoom)), weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: pillHeight, maxHeight: pillHeight, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(calColor.opacity(colorScheme == .dark ? 0.80 : 0.88))
        )
        .contentShape(Rectangle())
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                activePopoverKey = nil
                if !occurrence.isReadOnly {
                    store.editingEvent = occurrence.event
                }
            }
        )
        .onTapGesture(count: 1) {
            store.selectedDate = day
            activePopoverKey = key
        }
        .popover(
            isPresented: Binding(
                get: { activePopoverKey == key },
                set: { presented in
                    if !presented && activePopoverKey == key {
                        activePopoverKey = nil
                    }
                }
            ),
            arrowEdge: .bottom
        ) {
            EventDetailPopover(store: store, occurrence: occurrence, onDismiss: {
                activePopoverKey = nil
            })
        }
    }

    // MARK: - 24-Hour Timeline

    @ViewBuilder
    private func timelineBody(
        weekDays: [Date],
        range: ClosedRange<Int>,
        target: Int,
        timedByDay: [Date: [EventOccurrence]],
        holidaysByDay: [Date: [EventOccurrence]],
        hourHeight: CGFloat,
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let totalHeight = hourHeight * 24.0
        let todayIndex = weekDays.firstIndex { DockIconManager.shared.isToday($0, calendar: calendar) }

        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let nowMinutes = currentMinutesOfDay(for: now, calendar: calendar)
            let nowY = CGFloat(nowMinutes / 60.0) * hourHeight

            ZStack(alignment: .topLeading) {
                HStack(alignment: .top, spacing: 0) {
                    // Left Hour Labels + Scroll Anchors
                    ZStack(alignment: .topTrailing) {
                        VStack(spacing: 0) {
                            ForEach(0..<24, id: \.self) { hour in
                                Color.clear
                                    .frame(width: gutterWidth, height: hourHeight)
                                    .id("week-hour-\(hour)")
                            }
                        }

                        ForEach(1..<24, id: \.self) { hour in
                            let isMajor = AppPreferences.isEmphasizedHour(hour, interval: store.hourLineInterval)
                            Text(BilingualDateFormatter.hourLabel(for: hour))
                                .font(.system(size: max(9.5, min(12.5, 10.5 * zoom)), weight: isMajor ? .bold : .medium).monospacedDigit())
                                .foregroundStyle(isMajor ? .primary : .secondary)
                                .padding(.trailing, 8)
                                .offset(y: CGFloat(hour) * hourHeight - 7)
                        }

                        if todayIndex != nil {
                            Text(BilingualDateFormatter.timeString(for: now))
                                .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill(Color.red)
                                )
                                .padding(.trailing, 4)
                                .offset(y: max(0, min(totalHeight - 14, nowY - 7)))
                        }
                    }
                    .frame(width: gutterWidth, height: totalHeight)

                    // Day columns, scrolling sideways one day at a time
                    GeometryReader { geometry in
                        let columnWidth = max(1, geometry.size.width / 7)

                        SteppedScrollView(
                            axis: .horizontal,
                            range: range,
                            itemLength: columnWidth,
                            target: target,
                            jumpToken: store.navigationRequest,
                            offset: strip,
                            onStep: { day, byUser in
                                leadingDay = day
                                if byUser {
                                    store.showScrolledDate(ScrollIndex.date(day: day, calendar: calendar))
                                }
                            }
                        ) { index in
                            let day = ScrollIndex.date(day: index, calendar: calendar)
                            let isToday = DockIconManager.shared.isToday(day, calendar: calendar)

                            dayColumn(
                                day: day,
                                layouts: TimelineLayoutHelper.layout(
                                    occurrences: timedByDay[day] ?? [],
                                    on: day,
                                    calendar: calendar
                                ),
                                hourHeight: hourHeight,
                                totalHeight: totalHeight,
                                zoom: zoom,
                                isWeekend: isWeekendDay(day, calendar: calendar),
                                isToday: isToday,
                                isLocalHoliday: holidaysByDay[day] != nil,
                                nowY: isToday ? nowY : nil,
                                calendar: calendar
                            )
                        }
                    }
                    .frame(height: totalHeight)
                }
            }
            .frame(height: totalHeight)
        }
    }

    @ViewBuilder
    private func dayColumn(
        day: Date,
        layouts: [TimelineEventLayout],
        hourHeight: CGFloat,
        totalHeight: CGFloat,
        zoom: Double,
        isWeekend: Bool,
        isToday: Bool,
        isLocalHoliday: Bool,
        nowY: CGFloat?,
        calendar: Calendar
    ) -> some View {
        ZStack(alignment: .topLeading) {
            // Background Tint
            if isLocalHoliday {
                localHolidayColumnTint
            } else if isToday {
                Color.accentColor.opacity(colorScheme == .dark ? 0.05 : 0.03)
            } else if isWeekend {
                weekendTint
            }

            // 24 Interactive Hour Slots
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    let isMajor = AppPreferences.isEmphasizedHour(hour, interval: store.hourLineInterval)

                    ZStack(alignment: .top) {
                        Rectangle()
                            .fill(isMajor ? Color.primary.opacity(0.28) : Color(NSColor.separatorColor).opacity(0.55))
                            .frame(height: isMajor ? 1 : 0.5)

                        Rectangle()
                            .fill(Color(NSColor.separatorColor).opacity(0.22))
                            .frame(height: 0.5)
                            .offset(y: hourHeight * 0.5)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: hourHeight, alignment: .top)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        TapGesture(count: 2).onEnded {
                            openNewEvent(on: day, hour: hour, calendar: calendar)
                        }
                    )
                    .onTapGesture(count: 1) {
                        store.selectedDate = day
                    }
                }
            }

            // Positioned Timed Event Cards
            GeometryReader { columnGeo in
                let columnWidth = columnGeo.size.width
                let horizontalGap: CGFloat = 2.0

                let conflicts = TimelineLayoutHelper.conflictingIDs(layouts.map(\.occurrence))

                ForEach(layouts) { item in
                    let totalCols = CGFloat(max(1, item.totalColumns))
                    let cardWidth = max(16.0, (columnWidth - horizontalGap * (totalCols + 1)) / totalCols)
                    let xOffset = horizontalGap + CGFloat(item.column) * (cardWidth + horizontalGap)
                    let yOffset = CGFloat(item.startMinutes / 60.0) * hourHeight
                    let cardHeight = max(18.0, CGFloat(item.durationMinutes / 60.0) * hourHeight - 1.5)

                    timedEventCard(
                        item: item,
                        day: day,
                        cardHeight: cardHeight,
                        zoom: zoom,
                        hasConflict: conflicts.contains(item.occurrence.id)
                    )
                    .frame(width: cardWidth, height: cardHeight, alignment: .topLeading)
                    .offset(x: xOffset, y: yOffset)
                }
            }

            // Red Current-Time Indicator Line on Today's Column
            if let nowY {
                HStack(spacing: 0) {
                    Circle()
                        .fill(Color.red)
                        .frame(width: 7.5, height: 7.5)
                        .offset(x: -3.75)

                    Rectangle()
                        .fill(Color.red)
                        .frame(height: 1.5)
                }
                .offset(y: max(0, min(totalHeight - 2, nowY - 3.75)))
                .allowsHitTesting(false)
            }
        }
        .frame(height: totalHeight)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color(NSColor.separatorColor).opacity(0.55))
                .frame(width: 0.5)
        }
    }

    @ViewBuilder
    private func timedEventCard(
        item: TimelineEventLayout,
        day: Date,
        cardHeight: CGFloat,
        zoom: Double,
        hasConflict: Bool
    ) -> some View {
        let occurrence = item.occurrence
        let calColor = store.color(forCalendarId: occurrence.calendarId)
        let titleSize = max(10.0, min(14.5, 11.5 * zoom))
        let detailSize = max(9.0, min(12.5, 10.0 * zoom))
        let key = "timed_\(occurrence.id)_\(Int(day.timeIntervalSince1970))"

        HStack(spacing: 0) {
            Rectangle()
                .fill(calColor)
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 3) {
                    if hasConflict {
                        ConflictMark(size: detailSize)
                    }

                    Text(occurrence.title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(cardHeight > 44 ? 2 : 1)

                    Spacer(minLength: 0)

                    if occurrence.isRecurringInstance && cardHeight >= 24 {
                        Image(systemName: "repeat")
                            .font(.system(size: max(8.5, detailSize - 1)))
                            .foregroundStyle(.secondary)
                    }
                }

                if cardHeight >= 32 {
                    Text(
                        BilingualDateFormatter.timeRangeString(
                            start: occurrence.startDate,
                            end: occurrence.endDate,
                            isAllDay: false
                        )
                    )
                    .font(.system(size: detailSize).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }

                if cardHeight >= 52 && !occurrence.location.isEmpty {
                    HStack(spacing: 2) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: max(8.5, detailSize - 1)))
                        Text(occurrence.location)
                            .font(.system(size: detailSize))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, cardHeight < 24 ? 1.5 : 3.5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(calColor.opacity(colorScheme == .dark ? 0.28 : 0.16))
        )
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(
                    hasConflict ? Color.orange : calColor.opacity(activePopoverKey == key ? 0.95 : 0.45),
                    lineWidth: hasConflict || activePopoverKey == key ? 1.5 : 0.75
                )
        )
        .contentShape(Rectangle())
        .highPriorityGesture(
            TapGesture(count: 2).onEnded {
                activePopoverKey = nil
                if !occurrence.isReadOnly {
                    store.editingEvent = occurrence.event
                }
            }
        )
        .onTapGesture(count: 1) {
            store.selectedDate = day
            activePopoverKey = key
        }
        .popover(
            isPresented: Binding(
                get: { activePopoverKey == key },
                set: { presented in
                    if !presented && activePopoverKey == key {
                        activePopoverKey = nil
                    }
                }
            ),
            arrowEdge: .trailing
        ) {
            EventDetailPopover(store: store, occurrence: occurrence, onDismiss: {
                activePopoverKey = nil
            })
        }
    }

    // MARK: - Helpers

    private var weekendTint: Color {
        colorScheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.022)
    }

    private func isWeekendDay(_ day: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: day)
        return weekday == 1 || weekday == 7
    }

    private var localHolidayColumnTint: Color {
        store.localHolidayHighlightColor.opacity(colorScheme == .dark ? 0.14 : 0.09)
    }

    private func openNewEvent(on day: Date, hour: Int, calendar: Calendar) {
        store.selectedDate = day
        store.presentNewEventSheet(initialDate: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day)
    }

    private func currentMinutesOfDay(for date: Date, calendar: Calendar) -> Double {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
    }

    private func initialScrollHour(weekDays: [Date], calendar: Calendar) -> Int {
        if weekDays.contains(where: { calendar.isDateInToday($0) }) {
            let currentHour = calendar.component(.hour, from: Date())
            if currentHour >= 7 && currentHour <= 20 {
                return max(0, min(currentHour - 1, 16))
            }
        }
        return 7
    }

    private func computeWeekData(
        for weekDays: [Date],
        calendar: Calendar
    ) -> (allDay: [Date: [EventOccurrence]], timed: [Date: [EventOccurrence]], localHolidays: [Date: [EventOccurrence]]) {
        guard let firstDay = weekDays.first,
              let lastDay = weekDays.last,
              let weekEnd = calendar.date(byAdding: .day, value: 1, to: lastDay) else {
            return ([:], [:], [:])
        }

        let occurrences = store.occurrences(in: DateInterval(start: firstDay, end: weekEnd))
        var allDay: [Date: [EventOccurrence]] = [:]
        var timed: [Date: [EventOccurrence]] = [:]
        var localHolidays: [Date: [EventOccurrence]] = [:]

        for occurrence in occurrences {
            let isLocalHoliday = store.isLocalPublicHoliday(occurrence)
            for day in occurrence.coveredDays(from: firstDay, to: weekEnd, calendar: calendar) {
                if isLocalHoliday {
                    localHolidays[day, default: []].append(occurrence)
                } else if occurrence.isAllDay {
                    allDay[day, default: []].append(occurrence)
                } else {
                    timed[day, default: []].append(occurrence)
                }
            }
        }

        return (allDay, timed, localHolidays)
    }
}

/// Warning shown on an event that overlaps another one, shared by the Week and Day views.
struct ConflictMark: View {
    let size: CGFloat

    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .font(.system(size: size))
            .foregroundStyle(.orange)
            .help("Overlaps another event")
            .accessibilityLabel("Overlaps another event")
    }
}
