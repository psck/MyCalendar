import AppKit
import SwiftUI

/// Native macOS Settings window allowing the user to configure their location/country
/// (for whole-day public holiday highlighting), appearance, layout, hour lines, and the log folder.
public struct SettingsView: View {
    @Bindable private var store: CalendarStore

    @Environment(\.openWindow) private var openWindow
    @State private var logFolderPath = ""
    @State private var logFolderError: String?

    public init(store: CalendarStore) {
        self._store = Bindable(store)
    }

    private func chooseLogFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setLogFolder(url)
    }

    private func setLogFolder(_ url: URL?) {
        Task {
            await AppLog.shared.chooseFolder(url)
            await refreshLogFolder()
        }
    }

    private func refreshLogFolder() async {
        logFolderPath = await AppLog.shared.folder.path
        logFolderError = await AppLog.shared.folderError
    }

    public var body: some View {
        Form {
            Section {
                Picker("Country / Region", selection: $store.userCountry) {
                    ForEach(UserCountry.allCases) { country in
                        Text("\(country.flag) \(country.displayName)")
                            .tag(country)
                    }
                }
            } header: {
                Text("Location & Public Holidays")
            } footer: {
                Text(
                    "When your location matches an enabled Public Holidays calendar, those holidays highlight the entire day in the calendar instead of appearing as regular event pills."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Read-Only Mode", isOn: $store.isReadOnly)
            } header: {
                Text("Editing")
            } footer: {
                Text(
                    "On by default. Prevents creating, editing, deleting, and importing events and invites, and changing local calendars. Subscriptions can always be added, changed, and refreshed."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("Appearance & View") {
                Picker("Appearance", selection: Binding(
                    get: { store.appearance },
                    set: { newValue in
                        store.appearance = newValue
                        newValue.applyToApplication()
                    }
                )) {
                    ForEach(AppAppearance.allCases) { mode in
                        Label(mode.rawValue, systemImage: mode.systemImage)
                            .tag(mode)
                    }
                }

                Picker("Layout", selection: $store.layoutDensity) {
                    ForEach(LayoutDensity.allCases) { density in
                        Text(density.displayName).tag(density)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Show Day Agenda panel", isOn: $store.showDayAgenda)

                Picker("Emphasize hour lines", selection: $store.hourLineInterval) {
                    ForEach(AppPreferences.hourLineIntervals, id: \.self) { hours in
                        Text(hours == 0 ? "Off" : hours == 1 ? "Every hour" : "Every \(hours) hours")
                            .tag(hours)
                    }
                }
            }

            Section {
                LabeledContent("Folder") {
                    Text(logFolderPath)
                        .font(.caption)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Choose Log Folder…") { chooseLogFolder() }
                    Button("Use Default") { setLogFolder(nil) }
                    Spacer()
                    Button("Show Logs") { openWindow(id: AppWindowID.logs) }
                }
            } header: {
                Text("Logs")
            } footer: {
                if let logFolderError {
                    Text(logFolderError)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 700)
        .task { await refreshLogFolder() }
    }
}
