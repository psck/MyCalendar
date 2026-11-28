import AppKit
import SwiftUI

/// Compact macOS Menu Bar quick-view popover displaying a bilingual mini month calendar,
/// the selected day's agenda, quick event creation, and a one-click launcher for the main window.
public struct MenuBarCalendarView: View {
    @Bindable private var store: CalendarStore
    @Environment(\.openWindow) private var openWindow

    @State private var displayedMonth: Date
    @State private var isPresentingQuickEventSheet: Bool = false

    private static let appleCalendarRed = Color(hex: "#FF3B30")

    public init(store: CalendarStore) {
        self._store = Bindable(store)
        self._displayedMonth = State(initialValue: store.selectedDate)
    }

    public var body: some View {
        VStack(spacing: 0) {
            monthHeader
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

            MiniMonthView(
                store: store,
                displayedMonth: displayedMonth,
                onSelectDate: { date in
                    store.selectDate(date)
                    displayedMonth = date
                },
                onNavigateMonth: { delta in
                    shiftDisplayedMonth(by: delta)
                },
                showHeader: false,
                isCompact: false
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 10)

            Divider()

            selectedDayAgendaSection

            Divider()

            footerBar
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
        }
        .frame(width: 344)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            displayedMonth = store.selectedDate
            store.appearance.applyToApplication()
        }
        .onChange(of: store.selectedDate) { _, newDate in
            let cal = store.calendar
            let displayedComps = cal.dateComponents([.year, .month], from: displayedMonth)
            let selectedComps = cal.dateComponents([.year, .month], from: newDate)
            if displayedComps.year != selectedComps.year || displayedComps.month != selectedComps.month {
                displayedMonth = newDate
            }
        }
        .sheet(isPresented: $isPresentingQuickEventSheet) {
            EventEditSheet(store: store, initialDate: store.selectedDate)
        }
    }

    // MARK: - Month Header

    private var monthHeader: some View {
        HStack(spacing: 8) {
            Text(
                BilingualDateFormatter.bilingualMonthYear(
                    for: displayedMonth,
                    calendar: store.calendar
                )
            )
            .font(.system(size: 14, weight: .semibold))
            .lineLimit(1)

            Spacer(minLength: 4)

            HStack(spacing: 4) {
                Button {
                    shiftDisplayedMonth(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Previous Month")

                Button("Today") {
                    store.goToToday()
                    displayedMonth = store.selectedDate
                }
                .font(.system(size: 11, weight: .medium))
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    shiftDisplayedMonth(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Next Month")
            }
        }
    }

    // MARK: - Selected Day Agenda

    private var selectedDayAgendaSection: some View {
        let occurrences = store.occurrences(on: store.selectedDate)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(
                    BilingualDateFormatter.bilingualDayTitle(
                        for: store.selectedDate,
                        calendar: store.calendar
                    )
                )
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    isPresentingQuickEventSheet = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Self.appleCalendarRed))
                }
                .buttonStyle(.plain)
                .help("New Event on Selected Day")
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            if occurrences.isEmpty {
                VStack(spacing: 6) {
                    Text("No events scheduled")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    Button("Add Event") {
                        isPresentingQuickEventSheet = true
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
                .padding(.bottom, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(occurrences) { occurrence in
                            agendaRow(for: occurrence)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
                }
                .frame(minHeight: 96, maxHeight: 196)
            }
        }
    }

    private func agendaRow(for occurrence: EventOccurrence) -> some View {
        Button {
            store.selectDate(occurrence.startDate)
            openMainCalendarWindow()
        } label: {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(store.color(forCalendarId: occurrence.calendarId))
                    .frame(width: 4, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(occurrence.title)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        if occurrence.isRecurringInstance {
                            Image(systemName: "repeat")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }

                        if occurrence.isReadOnly {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(
                            BilingualDateFormatter.timeRangeString(
                                start: occurrence.startDate,
                                end: occurrence.endDate,
                                isAllDay: occurrence.isAllDay
                            )
                        )
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()

                        if !occurrence.location.isEmpty {
                            Text("• \(occurrence.location)")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.045))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack {
            Button {
                openMainCalendarWindow()
            } label: {
                Label("Open MacCalendar", systemImage: "macwindow")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            Spacer()

            Menu {
                ForEach(AppAppearance.allCases) { mode in
                    Button {
                        store.appearance = mode
                        mode.applyToApplication()
                    } label: {
                        if store.appearance == mode {
                            Label(mode.rawValue, systemImage: "checkmark")
                        } else {
                            Label(mode.rawValue, systemImage: mode.systemImage)
                        }
                    }
                }
            } label: {
                Image(systemName: store.appearance.systemImage)
                    .font(.system(size: 12))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Appearance: \(store.appearance.rawValue)")
        }
    }

    // MARK: - Actions

    private func shiftDisplayedMonth(by delta: Int) {
        if let shifted = store.calendar.date(byAdding: .month, value: delta, to: displayedMonth) {
            displayedMonth = shifted
        }
    }

    private func openMainCalendarWindow() {
        if let existingWindow = NSApp.windows.first(where: { window in
            guard !(window is NSPanel), window.canBecomeMain else { return false }
            let identifier = window.identifier?.rawValue ?? ""
            return identifier.contains(AppWindowID.mainCalendar) || window.level == .normal
        }) {
            if existingWindow.isMiniaturized {
                existingWindow.deminiaturize(nil)
            }
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        openWindow(id: AppWindowID.mainCalendar)
        NSApp.activate(ignoringOtherApps: true)
    }
}
