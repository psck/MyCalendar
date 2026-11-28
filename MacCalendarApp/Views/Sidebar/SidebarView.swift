import AppKit
import SwiftUI

/// Native macOS Calendar sidebar with a bilingual MiniMonthView, Local & Subscribed calendar lists,
/// sync status indicators, and quick action buttons.
public struct SidebarView: View {
    private let store: CalendarStore

    @State private var miniMonthDate: Date
    @State private var hoveredCalendarId: String?

    public init(store: CalendarStore) {
        self.store = store
        self._miniMonthDate = State(initialValue: store.displayedDate)
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top Mini Month
            MiniMonthView(
                store: store,
                displayedMonth: miniMonthDate,
                onSelectDate: { date in
                    store.selectDate(date)
                },
                onNavigateMonth: { delta in
                    if let next = store.calendar.date(byAdding: .month, value: delta, to: miniMonthDate) {
                        miniMonthDate = next
                    }
                }
            )
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 12)

            Divider()

            // Scrollable Calendar Lists
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    localCalendarsSection
                    holidayCalendarsSection
                    subscribedCalendarsSection
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }

            Divider()

            // Bottom Quick Action Footer
            footerBar
        }
        .background(Color(NSColor.controlBackgroundColor).opacity(0.45))
        .onChange(of: store.displayedDate) { _, newDate in
            let cal = store.calendar
            if !cal.isDate(miniMonthDate, equalTo: newDate, toGranularity: .month) {
                miniMonthDate = newDate
            }
        }
    }

    // MARK: - Local Calendars Section

    private var localCalendarsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("LOCAL CALENDARS")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)

                Spacer()

                Button {
                    store.isPresentingNewCalendarSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New Calendar")
                .accessibilityLabel("New Calendar")
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

            ForEach(store.localCalendars) { calendarItem in
                localCalendarRow(calendarItem)
            }
        }
    }

    @ViewBuilder
    private func localCalendarRow(_ item: CalendarItem) -> some View {
        let isHovered = hoveredCalendarId == item.id
        let canDelete = store.localCalendars.count > 1

        HStack(spacing: 8) {
            calendarCheckbox(item)

            Text(item.name)
                .font(.system(size: 13))
                .foregroundStyle(item.isVisible ? .primary : .secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if isHovered {
                Button {
                    store.editingCalendar = item
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Edit Calendar")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredCalendarId = hovering ? item.id : (hoveredCalendarId == item.id ? nil : hoveredCalendarId)
        }
        .contextMenu {
            Button("Edit Calendar…") {
                store.editingCalendar = item
            }

            Button(item.isVisible ? "Hide Calendar" : "Show Calendar") {
                store.toggleCalendarVisibility(id: item.id)
            }

            if canDelete {
                Divider()
                Button("Delete Calendar", role: .destructive) {
                    store.deleteCalendar(id: item.id)
                }
            }
        }
    }

    // MARK: - Embedded Holiday Calendars Section

    private var holidayCalendarsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("HOLIDAYS (2026–2030)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)

                Spacer()
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

            ForEach(store.embeddedCalendars) { calendarItem in
                embeddedCalendarRow(calendarItem)
            }
        }
    }

    @ViewBuilder
    private func embeddedCalendarRow(_ item: CalendarItem) -> some View {
        let isHovered = hoveredCalendarId == item.id

        HStack(spacing: 8) {
            calendarCheckbox(item)

            Text(item.name)
                .font(.system(size: 13))
                .foregroundStyle(item.isVisible ? .primary : .secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Image(systemName: "globe")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredCalendarId = hovering ? item.id : (hoveredCalendarId == item.id ? nil : hoveredCalendarId)
        }
        .contextMenu {
            Button(item.isVisible ? "Hide Calendar" : "Show Calendar") {
                store.toggleCalendarVisibility(id: item.id)
            }
        }
    }

    // MARK: - Subscribed Calendars Section

    private var subscribedCalendarsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text("SUBSCRIBED")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)

                Spacer()

                if !store.subscribedCalendars.isEmpty {
                    Button {
                        Task {
                            await store.refreshAllSubscriptions()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Refresh All Subscriptions")
                    .accessibilityLabel("Refresh All Subscriptions")
                }

                Button {
                    store.isPresentingSubscribeSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Subscribe to Calendar URL")
                .accessibilityLabel("Subscribe to Calendar URL")
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

            if store.subscribedCalendars.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No subscribed calendars")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            } else {
                ForEach(store.subscribedCalendars) { calendarItem in
                    subscribedCalendarRow(calendarItem)
                }
            }
        }
    }

    @ViewBuilder
    private func subscribedCalendarRow(_ item: CalendarItem) -> some View {
        let isSyncing = store.syncingCalendarIds.contains(item.id)
        let isHovered = hoveredCalendarId == item.id

        HStack(alignment: .center, spacing: 8) {
            calendarCheckbox(item)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 4) {
                    Text(item.name)
                        .font(.system(size: 13))
                        .foregroundStyle(item.isVisible ? .primary : .secondary)
                        .lineLimit(1)

                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                }

                subscribedSubtitle(for: item, isSyncing: isSyncing)
            }

            Spacer(minLength: 4)

            if isSyncing {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
                    .frame(width: 18, height: 18)
            } else if let error = item.lastSyncError {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .help(error)
            } else if isHovered {
                Button {
                    Task {
                        await store.refreshSubscription(calendarId: item.id)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Refresh Now")
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering in
            hoveredCalendarId = hovering ? item.id : (hoveredCalendarId == item.id ? nil : hoveredCalendarId)
        }
        .contextMenu {
            Button("Refresh Now") {
                Task {
                    await store.refreshSubscription(calendarId: item.id)
                }
            }
            .disabled(isSyncing)

            Button("Edit Subscription…") {
                store.editingCalendar = item
            }

            Button(item.isVisible ? "Hide Calendar" : "Show Calendar") {
                store.toggleCalendarVisibility(id: item.id)
            }

            Divider()

            Button("Unsubscribe", role: .destructive) {
                store.deleteCalendar(id: item.id)
            }
        }
    }

    @ViewBuilder
    private func subscribedSubtitle(for item: CalendarItem, isSyncing: Bool) -> some View {
        if isSyncing {
            Text("Syncing…")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if let error = item.lastSyncError {
            Text("Sync failed")
                .font(.system(size: 10.5))
                .foregroundStyle(.orange)
                .lineLimit(1)
                .help(error)
        } else if let lastSyncedAt = item.lastSyncedAt {
            Text("Synced \(relativeTimestamp(for: lastSyncedAt))")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Text("Not synced yet")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    // MARK: - Shared Controls

    @ViewBuilder
    private func calendarCheckbox(_ item: CalendarItem) -> some View {
        Button {
            store.toggleCalendarVisibility(id: item.id)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(item.isVisible ? item.color : Color.clear)
                    .frame(width: 14, height: 14)

                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(item.color, lineWidth: 1.5)
                    .frame(width: 14, height: 14)

                if item.isVisible {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 18, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isVisible ? "Hide \(item.name)" : "Show \(item.name)")
    }

    private var footerBar: some View {
        VStack(spacing: 6) {
            Button {
                store.isPresentingNewCalendarSheet = true
            } label: {
                Label("New Calendar", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button {
                    store.isPresentingFileImporter = true
                } label: {
                    Label("Import .ics", systemImage: "square.and.arrow.down")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                }
                .buttonStyle(.plain)
                .help("Import events from an .ics file")

                Button {
                    store.isPresentingSubscribeSheet = true
                } label: {
                    Label("Subscribe URL", systemImage: "link.badge.plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )
                }
                .buttonStyle(.plain)
                .help("Subscribe to a remote iCal URL")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
    }

    private func relativeTimestamp(for date: Date) -> String {
        let elapsed = Date().timeIntervalSince(date)
        if abs(elapsed) < 45 {
            return "just now"
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
