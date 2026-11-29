import SwiftUI

/// Sheet for creating a new local calendar or editing an existing local/subscribed calendar's metadata.
public struct CalendarEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    private let store: CalendarStore
    private let calendarToEdit: CalendarItem?

    @State private var name: String
    @State private var selectedHexColor: String
    @State private var refreshInterval: CalendarRefreshInterval

    public init(
        store: CalendarStore,
        calendarToEdit: CalendarItem? = nil
    ) {
        self.store = store
        self.calendarToEdit = calendarToEdit

        let defaultHex = CalendarItem.colorPalette.first?.hex ?? "#0A84FF"
        _name = State(initialValue: calendarToEdit?.name ?? "")
        _selectedHexColor = State(initialValue: calendarToEdit?.hexColor ?? defaultHex)
        _refreshInterval = State(initialValue: calendarToEdit?.refreshInterval ?? .hourly)
    }

    private var isEditing: Bool {
        calendarToEdit != nil
    }

    private var liveCalendar: CalendarItem? {
        guard let calendarToEdit else { return nil }
        return store.calendarItem(for: calendarToEdit.id) ?? calendarToEdit
    }

    private var isSubscribed: Bool {
        liveCalendar?.isSubscribed == true
    }

    private var isSyncing: Bool {
        guard let id = liveCalendar?.id else { return false }
        return store.syncingCalendarIds.contains(id)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var selectedColorName: String {
        CalendarItem.colorPalette.first(where: {
            $0.hex.caseInsensitiveCompare(selectedHexColor) == .orderedSame
        })?.name ?? "Custom"
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Calendar") {
                    TextField("Name", text: $name, prompt: Text("e.g. Projects, Travel"))
                }

                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Color")
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(Color(hex: selectedHexColor))
                                    .frame(width: 10, height: 10)
                                Text(selectedColorName)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        ColorSwatchGrid(selection: $selectedHexColor)
                    }
                    .padding(.vertical, 4)
                }

                if isSubscribed, let subscribedCalendar = liveCalendar {
                    subscriptionSection(for: subscribedCalendar)
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isEditing ? "Edit Calendar" : "New Calendar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(isEditing ? "Save" : "Add") {
                        saveCalendar()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                }
            }
        }
        .frame(minWidth: 400, idealWidth: 430, minHeight: isSubscribed ? 460 : 320, idealHeight: isSubscribed ? 490 : 340)
    }

    private func subscriptionSection(for calendar: CalendarItem) -> some View {
        Section("Subscription") {
            Picker("Auto-Refresh", selection: $refreshInterval) {
                ForEach(CalendarRefreshInterval.allCases) { interval in
                    Text(interval.displayName).tag(interval)
                }
            }

            if let url = calendar.subscriptionURL, !url.isEmpty {
                LabeledContent("Feed URL") {
                    Text(url)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
            }

            LabeledContent("Sync Status") {
                if isSyncing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Syncing…")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else if let error = calendar.lastSyncError, !error.isEmpty {
                    VStack(alignment: .trailing, spacing: 2) {
                        Label("Sync Failed", systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                } else if let lastSyncedAt = calendar.lastSyncedAt {
                    Label(
                        lastSyncedAt.formatted(date: .abbreviated, time: .shortened),
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                } else {
                    Text("Not yet synced")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button {
                    Task {
                        await store.refreshSubscription(calendarId: calendar.id)
                    }
                } label: {
                    Label("Refresh Now", systemImage: "arrow.clockwise")
                }
                .disabled(isSyncing)
            }
        }
    }

    private func saveCalendar() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        if var existing = liveCalendar {
            existing.name = trimmedName
            existing.hexColor = selectedHexColor
            if existing.isSubscribed {
                existing.refreshInterval = refreshInterval
            }
            store.updateCalendar(existing)
        } else {
            let created = CalendarItem(
                name: trimmedName,
                hexColor: selectedHexColor,
                isVisible: true
            )
            store.addCalendar(created)
        }

        dismiss()
    }
}

/// Six-column grid of the calendar color swatches, shared by the calendar, import and subscribe sheets.
struct ColorSwatchGrid: View {
    @Binding var selection: String

    var body: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(CalendarItem.colorPalette, id: \.hex) { swatch in
                let isSelected = selection.caseInsensitiveCompare(swatch.hex) == .orderedSame
                Button {
                    selection = swatch.hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(hex: swatch.hex))
                            .frame(width: 26, height: 26)

                        if isSelected {
                            Circle()
                                .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
                                .frame(width: 22, height: 22)
                            Image(systemName: "checkmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(3)
                    .overlay(
                        Circle()
                            .strokeBorder(isSelected ? Color(hex: swatch.hex) : .clear, lineWidth: 2)
                    )
                }
                .buttonStyle(.plain)
                .help(swatch.name)
                .accessibilityLabel(swatch.name)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
    }
}
