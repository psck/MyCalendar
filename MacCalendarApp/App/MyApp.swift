import AppKit
import SwiftUI

@main
struct MyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = CalendarStore()

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { store.appearance },
            set: { newValue in
                store.appearance = newValue
                newValue.applyToApplication()
            }
        )
    }

    private func shortcutKey(for density: LayoutDensity) -> KeyEquivalent {
        switch density {
        case .compact: return "-"
        case .normal: return "0"
        case .large: return "+"
        }
    }

    var body: some Scene {
        Window("MacCalendar", id: AppWindowID.mainCalendar) {
            ContentView(store: store, appDelegate: appDelegate)
                .preferredColorScheme(store.appearance.colorScheme)
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Event") {
                    appDelegate.showMainWindow()
                    store.presentNewEventSheet(initialDate: store.selectedDate)
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(store.isReadOnly)

                Button("New Calendar") {
                    appDelegate.showMainWindow()
                    store.editingCalendar = nil
                    store.isPresentingNewCalendarSheet = true
                }
                .keyboardShortcut("n", modifiers: [.option, .command])
                .disabled(store.isReadOnly)

                Divider()

                Button("Import iCal File…") {
                    appDelegate.showMainWindow()
                    store.isPresentingFileImporter = true
                }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(store.isReadOnly)

                Button("Subscribe to iCal URL…") {
                    appDelegate.showMainWindow()
                    store.isPresentingSubscribeSheet = true
                }
                .keyboardShortcut("s", modifiers: [.option, .command])

                Button("Refresh All Subscriptions") {
                    Task {
                        await store.refreshAllSubscriptions()
                    }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.subscribedCalendars.isEmpty)
            }

            CommandMenu("Calendar") {
                Button("Day") {
                    store.viewMode = .day
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Week") {
                    store.viewMode = .week
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Month") {
                    store.viewMode = .month
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("Year") {
                    store.viewMode = .year
                }
                .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button("Go to Today") {
                    store.goToToday()
                }
                .keyboardShortcut("t", modifiers: .command)

                Button("Previous Period") {
                    store.navigatePeriod(by: -1)
                }
                .keyboardShortcut(.leftArrow, modifiers: .command)

                Button("Next Period") {
                    store.navigatePeriod(by: 1)
                }
                .keyboardShortcut(.rightArrow, modifiers: .command)

                Divider()

                // Toggles rather than a Picker so each layout can keep a keyboard shortcut.
                ForEach(LayoutDensity.allCases) { density in
                    Toggle("\(density.displayName) Layout", isOn: Binding(
                        get: { store.layoutDensity == density },
                        set: { _ in store.layoutDensity = density }
                    ))
                    .keyboardShortcut(shortcutKey(for: density), modifiers: .command)
                }

                Divider()

                Picker("Appearance", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
            }
        }

        #if os(macOS)
        Settings {
            SettingsView(store: store)
                .preferredColorScheme(store.appearance.colorScheme)
        }

        Window("Logs", id: AppWindowID.logs) {
            LogsView(store: store)
                .preferredColorScheme(store.appearance.colorScheme)
        }
        .keyboardShortcut("l", modifiers: [.option, .command])
        .defaultSize(width: 860, height: 520)
        .defaultLaunchBehavior(.suppressed)

        MenuBarExtra("MacCalendar", systemImage: "calendar") {
            MenuBarCalendarView(store: store)
                .preferredColorScheme(store.appearance.colorScheme)
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}
