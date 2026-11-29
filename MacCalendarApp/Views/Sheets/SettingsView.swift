import SwiftUI

/// Native macOS Settings window allowing the user to configure their location/country
/// (for whole-day public holiday highlighting), appearance, and default view zoom.
public struct SettingsView: View {
    @Bindable private var store: CalendarStore

    public init(store: CalendarStore) {
        self._store = Bindable(store)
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
                    "Prevents creating, editing, deleting, and importing events and invites, and changing calendars. Subscribed calendars still refresh."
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

                HStack {
                    Text("View Zoom")
                    Spacer()
                    Text("\(Int((store.zoomLevel * 100).rounded()))%")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Reset") {
                        store.resetZoom()
                    }
                    .controlSize(.small)
                    .disabled(abs(store.zoomLevel - AppPreferences.defaultZoom) < 0.001)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440, height: 390)
    }
}
