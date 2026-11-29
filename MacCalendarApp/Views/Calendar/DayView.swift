import AppKit
import SwiftUI

/// Native macOS Calendar Day view with bilingual day header, sticky All-Day strip,
/// layout-scaled 24-hour timeline, detailed overlap-free event cards, and an optional
/// Day Agenda panel (off by default, enabled in Settings).
public struct DayView: View {
    private let store: CalendarStore

    @Environment(\.colorScheme) private var colorScheme
    @State private var activePopoverKey: String?
    @State private var didPerformInitialScroll = false
    @State private var strip = StripOffset()

    private let gutterWidth: CGFloat = 64.0
    private let agendaPanelWidth: CGFloat = 256.0

    public init(store: CalendarStore) {
        self.store = store
    }

    public var body: some View {
        let cal = store.calendar
        let day = cal.startOfDay(for: store.displayedDate)
        let allOccurrences = store.occurrences(on: day)
        let localHolidays = allOccurrences.filter { store.isLocalPublicHoliday($0) }
        let regularOccurrences = allOccurrences.filter { !store.isLocalPublicHoliday($0) }
        let allDayEvents = regularOccurrences.filter(\.isAllDay)
        let zoom = store.layoutDensity.scale
        let hourHeight = max(36.0, 64.0 * zoom)

        GeometryReader { geometry in
            let showAgenda = store.showDayAgenda && geometry.size.width >= 720

            HStack(spacing: 0) {
                // Main Left Timeline Area
                VStack(spacing: 0) {
                    dayHeader(
                        day: day,
                        totalCount: regularOccurrences.count,
                        localHolidays: localHolidays,
                        zoom: zoom,
                        calendar: cal
                    )

                    Divider()

                    if !allDayEvents.isEmpty {
                        allDayStrip(allDayEvents: allDayEvents, day: day, zoom: zoom)
                        Divider()
                    }

                    ScrollViewReader { scrollProxy in
                        ScrollView(.vertical) {
                            timelineContent(
                                day: day,
                                hourHeight: hourHeight,
                                zoom: zoom,
                                calendar: cal
                            )
                        }
                        .onAppear {
                            guard !didPerformInitialScroll else { return }
                            didPerformInitialScroll = true
                            let targetHour = initialScrollHour(for: day, calendar: cal)
                            DispatchQueue.main.async {
                                scrollProxy.scrollTo("day-hour-\(targetHour)", anchor: .top)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Right Compact Day Agenda Panel
                if showAgenda {
                    Divider()

                    agendaPanel(
                        day: day,
                        occurrences: regularOccurrences,
                        localHolidays: localHolidays,
                        calendar: cal
                    )
                    .frame(width: agendaPanelWidth)
                }
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    // MARK: - Day Header

    @ViewBuilder
    private func dayHeader(
        day: Date,
        totalCount: Int,
        localHolidays: [EventOccurrence],
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let isToday = DockIconManager.shared.isToday(day, calendar: calendar)
        let isLocalHoliday = !localHolidays.isEmpty

        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(BilingualDateFormatter.bilingualDayTitle(for: day, calendar: calendar))
                        .font(.system(size: max(15.5, min(24, 19.5 * zoom)), weight: .bold))
                        .foregroundStyle(isLocalHoliday && !isToday ? store.localHolidayHighlightColor : .primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)

                    if isToday {
                        Text("Today")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.red))
                    }

                    if isLocalHoliday {
                        HStack(spacing: 4) {
                            Image(systemName: "globe")
                                .font(.system(size: 10, weight: .semibold))
                            Text(localHolidays.map(\.title).joined(separator: " • "))
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(store.localHolidayHighlightColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(store.localHolidayHighlightColor.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        )
                    }
                }

                Text(totalCount == 0 ? "No events scheduled" : (totalCount == 1 ? "1 event" : "\(totalCount) events"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            isLocalHoliday
                ? store.localHolidayHighlightColor.opacity(colorScheme == .dark ? 0.13 : 0.08)
                : Color.clear
        )
    }

    // MARK: - Sticky All-Day Strip

    @ViewBuilder
    private func allDayStrip(
        allDayEvents: [EventOccurrence],
        day: Date,
        zoom: Double
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text("all-day")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: gutterWidth, alignment: .trailing)
                .padding(.trailing, 10)
                .padding(.top, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(allDayEvents) { occurrence in
                        allDayPill(occurrence: occurrence, zoom: zoom)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.35))
    }

    @ViewBuilder
    private func allDayPill(occurrence: EventOccurrence, zoom: Double) -> some View {
        let calColor = store.color(forCalendarId: occurrence.calendarId)
        let key = "day_allday_\(occurrence.id)"

        HStack(spacing: 5) {
            Text(occurrence.title)
                .font(.system(size: max(11, min(14.5, 12 * zoom)), weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)

            if occurrence.isRecurringInstance {
                Image(systemName: "repeat")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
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
    private func timelineContent(
        day: Date,
        hourHeight: CGFloat,
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let totalHeight = hourHeight * 24.0
        let isToday = DockIconManager.shared.isToday(day, calendar: calendar)

        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let nowMinutes = currentMinutesOfDay(for: now, calendar: calendar)
            let nowY = CGFloat(nowMinutes / 60.0) * hourHeight

            HStack(alignment: .top, spacing: 0) {
                // Time Gutter
                ZStack(alignment: .topTrailing) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            Color.clear
                                .frame(width: gutterWidth, height: hourHeight)
                                .id("day-hour-\(hour)")
                        }
                    }

                    ForEach(1..<24, id: \.self) { hour in
                        let isMajor = AppPreferences.isEmphasizedHour(hour, interval: store.hourLineInterval)
                        Text(BilingualDateFormatter.hourLabel(for: hour))
                            .font(.system(size: max(10, min(13, 11 * zoom)), weight: isMajor ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(isMajor ? .primary : .secondary)
                            .padding(.trailing, 10)
                            .offset(y: CGFloat(hour) * hourHeight - 7)
                    }

                    if isToday {
                        Text(BilingualDateFormatter.timeString(for: now))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.red))
                            .padding(.trailing, 6)
                            .offset(y: max(0, min(totalHeight - 16, nowY - 8)))
                    }
                }
                .frame(width: gutterWidth, height: totalHeight)

                // Day columns, scrolling sideways one day per page
                GeometryReader { geometry in
                    let target = ScrollIndex.day(of: day, calendar: calendar)

                    SteppedScrollView(
                        axis: .horizontal,
                        range: ScrollIndex.dayRange(including: target, calendar: calendar),
                        itemLength: max(1, geometry.size.width),
                        target: target,
                        jumpToken: store.navigationRequest,
                        offset: strip,
                        onStep: { index, byUser in
                            if byUser {
                                store.showScrolledDate(ScrollIndex.date(day: index, calendar: calendar))
                            }
                        }
                    ) { index in
                        dayTimeline(
                            day: ScrollIndex.date(day: index, calendar: calendar),
                            now: now,
                            hourHeight: hourHeight,
                            zoom: zoom,
                            calendar: calendar
                        )
                    }
                }
                .frame(height: totalHeight)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(Color(NSColor.separatorColor).opacity(0.6))
                        .frame(width: 0.5)
                }
            }
            .frame(height: totalHeight)
        }
    }

    @ViewBuilder
    private func dayTimeline(
        day: Date,
        now: Date,
        hourHeight: CGFloat,
        zoom: Double,
        calendar: Calendar
    ) -> some View {
        let occurrences = store.occurrences(on: day)
        let isLocalHoliday = occurrences.contains { store.isLocalPublicHoliday($0) }
        let layouts = TimelineLayoutHelper.layout(
            occurrences: occurrences.filter { !$0.isAllDay && !store.isLocalPublicHoliday($0) },
            on: day,
            calendar: calendar
        )
        let totalHeight = hourHeight * 24.0
        let isToday = DockIconManager.shared.isToday(day, calendar: calendar)
        let nowY = CGFloat(currentMinutesOfDay(for: now, calendar: calendar) / 60.0) * hourHeight

                ZStack(alignment: .topLeading) {
                    if isLocalHoliday {
                        store.localHolidayHighlightColor.opacity(colorScheme == .dark ? 0.11 : 0.07)
                    }

                    // Hour & Half-Hour Interactive Slots
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            let isMajor = AppPreferences.isEmphasizedHour(hour, interval: store.hourLineInterval)

                            ZStack(alignment: .top) {
                                Rectangle()
                                    .fill(isMajor ? Color.primary.opacity(0.28) : Color(NSColor.separatorColor).opacity(0.6))
                                    .frame(height: isMajor ? 1 : 0.5)

                                Rectangle()
                                    .fill(Color(NSColor.separatorColor).opacity(0.24))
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
                        }
                    }

                    // Positioned Detailed Event Cards
                    GeometryReader { columnGeo in
                        let width = columnGeo.size.width
                        let horizontalInset: CGFloat = 8.0
                        let columnGap: CGFloat = 6.0

                        let conflicts = TimelineLayoutHelper.conflictingIDs(layouts.map(\.occurrence))

                        ForEach(layouts) { item in
                            let totalCols = CGFloat(max(1, item.totalColumns))
                            let usableWidth = max(40.0, width - horizontalInset * 2 - columnGap * (totalCols - 1))
                            let cardWidth = usableWidth / totalCols
                            let xOffset = horizontalInset + CGFloat(item.column) * (cardWidth + columnGap)
                            let yOffset = CGFloat(item.startMinutes / 60.0) * hourHeight
                            let cardHeight = max(22.0, CGFloat(item.durationMinutes / 60.0) * hourHeight - 2.0)

                            detailedEventCard(
                                item: item,
                                cardHeight: cardHeight,
                                zoom: zoom,
                                day: day,
                                hasConflict: conflicts.contains(item.occurrence.id)
                            )
                            .frame(width: cardWidth, height: cardHeight, alignment: .topLeading)
                            .offset(x: xOffset, y: yOffset)
                        }
                    }

                    // Red Current-Time Line
                    if isToday {
                        HStack(spacing: 0) {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 8, height: 8)
                                .offset(x: -4)

                            Rectangle()
                                .fill(Color.red)
                                .frame(height: 1.5)
                        }
                        .offset(y: max(0, min(totalHeight - 2, nowY - 4)))
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: totalHeight)
    }

    @ViewBuilder
    private func detailedEventCard(
        item: TimelineEventLayout,
        cardHeight: CGFloat,
        zoom: Double,
        day: Date,
        hasConflict: Bool
    ) -> some View {
        let occurrence = item.occurrence
        let calColor = store.color(forCalendarId: occurrence.calendarId)
        let calendarName = store.calendarItem(for: occurrence.calendarId)?.name
        let titleSize = max(11.0, min(16.0, 12.5 * zoom))
        let detailSize = max(9.5, min(13.5, 11.0 * zoom))
        let key = "day_timed_\(occurrence.id)_\(Int(day.timeIntervalSince1970))"

        HStack(spacing: 0) {
            Rectangle()
                .fill(calColor)
                .frame(width: 4)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 5) {
                    if hasConflict {
                        ConflictMark(size: detailSize)
                    }

                    Text(occurrence.title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(cardHeight > 54 ? 2 : 1)

                    Spacer(minLength: 4)

                    if occurrence.isRecurringInstance {
                        Image(systemName: "repeat")
                            .font(.system(size: max(9.5, detailSize - 0.5), weight: .medium))
                            .foregroundStyle(.secondary)
                            .help("Recurring Event")
                    }

                    if occurrence.isReadOnly {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: max(9.5, detailSize - 0.5)))
                            .foregroundStyle(.secondary)
                            .help("Subscribed (Read-Only)")
                    }
                }

                if cardHeight >= 34 {
                    HStack(spacing: 8) {
                        Text(
                            BilingualDateFormatter.timeRangeString(
                                start: occurrence.startDate,
                                end: occurrence.endDate,
                                isAllDay: false
                            )
                        )
                        .font(.system(size: detailSize, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)

                        if let calendarName, cardHeight >= 48 {
                            Text("· \(calendarName)")
                                .font(.system(size: detailSize))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }

                if cardHeight >= 56 && !occurrence.location.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: max(9.5, detailSize - 0.5)))
                        Text(occurrence.location)
                            .font(.system(size: detailSize))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }

                if cardHeight >= 84 && !occurrence.notes.isEmpty {
                    Text(occurrence.notes)
                        .font(.system(size: max(9.5, detailSize - 0.5)))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, cardHeight < 30 ? 2 : 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(calColor.opacity(colorScheme == .dark ? 0.28 : 0.15))
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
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

    // MARK: - Right Day Agenda Panel

    @ViewBuilder
    private func agendaPanel(
        day: Date,
        occurrences: [EventOccurrence],
        localHolidays: [EventOccurrence],
        calendar: Calendar
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Day Agenda")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(BilingualDateFormatter.bilingualShortDayHeader(for: day, calendar: calendar))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                if !localHolidays.isEmpty {
                    Text(localHolidays.map(\.title).joined(separator: " • "))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(store.localHolidayHighlightColor)
                        .lineLimit(2)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            Divider()

            if occurrences.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 26))
                        .foregroundStyle(.tertiary)
                    Text("No events today")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        let conflicts = TimelineLayoutHelper.conflictingIDs(occurrences)
                        ForEach(occurrences) { occurrence in
                            agendaRow(occurrence: occurrence, hasConflict: conflicts.contains(occurrence.id))
                        }
                    }
                    .padding(12)
                }
            }

            if !store.isReadOnly {
                Divider()

                Button {
                    openNewEvent(on: day, hour: 9, calendar: calendar)
                } label: {
                    Label("New Event", systemImage: "plus")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor.opacity(colorScheme == .dark ? 0.25 : 0.14))
                        )
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .padding(12)
            }
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.4))
    }

    @ViewBuilder
    private func agendaRow(occurrence: EventOccurrence, hasConflict: Bool) -> some View {
        let calColor = store.color(forCalendarId: occurrence.calendarId)
        let calName = store.calendarItem(for: occurrence.calendarId)?.name ?? ""
        let key = "agenda_\(occurrence.id)"

        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(calColor)
                .frame(width: 3.5)
                .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 4) {
                    if hasConflict {
                        ConflictMark(size: 10.5)
                    }

                    Text(occurrence.title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Spacer(minLength: 2)

                    if occurrence.isRecurringInstance {
                        Image(systemName: "repeat")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Text(
                    BilingualDateFormatter.timeRangeString(
                        start: occurrence.startDate,
                        end: occurrence.endDate,
                        isAllDay: occurrence.isAllDay
                    )
                )
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)

                if !occurrence.location.isEmpty {
                    HStack(spacing: 3) {
                        Image(systemName: "mappin.and.ellipse")
                            .font(.system(size: 9.5))
                        Text(occurrence.location)
                            .font(.system(size: 10.5))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.secondary)
                }

                if !calName.isEmpty {
                    Text(calName)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(calColor.opacity(colorScheme == .dark ? 0.16 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(
                    calColor.opacity(activePopoverKey == key ? 0.85 : 0.25),
                    lineWidth: activePopoverKey == key ? 1.25 : 0.5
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
            arrowEdge: .leading
        ) {
            EventDetailPopover(store: store, occurrence: occurrence, onDismiss: {
                activePopoverKey = nil
            })
        }
    }

    // MARK: - Helpers

    private func openNewEvent(on day: Date, hour: Int, calendar: Calendar) {
        store.selectedDate = day
        store.presentNewEventSheet(initialDate: calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day)
    }

    private func currentMinutesOfDay(for date: Date, calendar: Calendar) -> Double {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return Double((comps.hour ?? 0) * 60 + (comps.minute ?? 0))
    }

    private func initialScrollHour(for day: Date, calendar: Calendar) -> Int {
        if calendar.isDateInToday(day) {
            let currentHour = calendar.component(.hour, from: Date())
            if currentHour >= 7 && currentHour <= 20 {
                return max(0, min(currentHour - 1, 16))
            }
        }
        return 7
    }
}
