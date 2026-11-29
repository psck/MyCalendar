import AppKit
import SwiftUI

/// Compact macOS Menu Bar quick-view popover displaying a bilingual mini month calendar
/// and a one-click launcher for the main window.
public struct MenuBarCalendarView: View {
    @Bindable private var store: CalendarStore
    @Environment(\.openWindow) private var openWindow

    @State private var displayedMonth: Date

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
                showHeader: false
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 10)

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
        if let app = NSApp, AppDelegate.focusExistingMainWindow(in: app) {
            return
        }

        openWindow(id: AppWindowID.mainCalendar)
        NSApp?.activate()
    }
}
