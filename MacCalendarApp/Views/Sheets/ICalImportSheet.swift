import SwiftUI

/// Preview and destination selection sheet shown before committing an imported `.ics` calendar.
public struct ICalImportSheet: View {
    private enum DestinationMode: String, CaseIterable, Identifiable {
        case createNew
        case existingCalendar

        var id: String { rawValue }

        var title: String {
            switch self {
            case .createNew: return "Create New Calendar"
            case .existingCalendar: return "Add to Existing Calendar"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    private let store: CalendarStore
    private let parsedCalendar: ParsedICalendar
    private let onFinish: () -> Void

    @State private var destinationMode: DestinationMode
    @State private var newCalendarName: String
    @State private var newCalendarHexColor: String
    @State private var selectedExistingCalendarId: String

    public init(
        store: CalendarStore,
        parsedCalendar: ParsedICalendar,
        onFinish: @escaping () -> Void
    ) {
        self.store = store
        self.parsedCalendar = parsedCalendar
        self.onFinish = onFinish

        let detectedName = parsedCalendar.calendarName?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName = (detectedName?.isEmpty == false ? detectedName : nil) ?? "Imported Calendar"
        let defaultColor = CalendarItem.colorPalette.first?.hex ?? "#0A84FF"
        let defaultExistingId = store.localCalendars.first?.id ?? ""

        _destinationMode = State(initialValue: .createNew)
        _newCalendarName = State(initialValue: resolvedName)
        _newCalendarHexColor = State(initialValue: defaultColor)
        _selectedExistingCalendarId = State(initialValue: defaultExistingId)
    }

    private var detectedTitle: String {
        let trimmed = parsedCalendar.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Imported Calendar" : trimmed
    }

    private var previewEvents: [CalendarEvent] {
        Array(parsedCalendar.events.prefix(5))
    }

    private var remainingEventsCount: Int {
        max(0, parsedCalendar.events.count - previewEvents.count)
    }

    private var canImport: Bool {
        switch destinationMode {
        case .createNew:
            return !newCalendarName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .existingCalendar:
            return store.localCalendars.contains(where: { $0.id == selectedExistingCalendarId })
        }
    }

    public var body: some View {
        NavigationStack {
            Form {
                summarySection
                if !parsedCalendar.warnings.isEmpty {
                    warningsSection
                }
                destinationSection
            }
            .formStyle(.grouped)
            .navigationTitle("Import iCalendar")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        store.pendingImport = nil
                        onFinish()
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        performImport()
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canImport)
                }
            }
        }
        .frame(minWidth: 460, idealWidth: 510, minHeight: 500, idealHeight: 580)
    }

    private var summarySection: some View {
        Section("Import Summary") {
            LabeledContent("Detected Calendar") {
                Text(detectedTitle)
                    .fontWeight(.medium)
            }

            if let description = parsedCalendar.calendarDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
               !description.isEmpty {
                LabeledContent("Description") {
                    Text(description)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.trailing)
                }
            }

            LabeledContent("Events Found") {
                Text("\(parsedCalendar.events.count) \(parsedCalendar.events.count == 1 ? "event" : "events")")
                    .fontWeight(.medium)
                    .foregroundStyle(parsedCalendar.events.isEmpty ? .orange : .primary)
            }

            if !previewEvents.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)

                    ForEach(previewEvents) { event in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(event.title.isEmpty ? "Untitled Event" : event.title)
                                .font(.subheadline)
                                .lineLimit(1)

                            Spacer(minLength: 8)

                            Text(
                                "\(BilingualDateFormatter.bilingualShortDayHeader(for: event.startDate)) · \(BilingualDateFormatter.timeRangeString(start: event.startDate, end: event.endDate, isAllDay: event.isAllDay))"
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        }
                    }

                    if remainingEventsCount > 0 {
                        Text("+ \(remainingEventsCount) more \(remainingEventsCount == 1 ? "event" : "events")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var warningsSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    "\(parsedCalendar.warnings.count) Parser \(parsedCalendar.warnings.count == 1 ? "Warning" : "Warnings")",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)

                ForEach(Array(parsedCalendar.warnings.prefix(5).enumerated()), id: \.offset) { _, warning in
                    Text("• \(warning)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if parsedCalendar.warnings.count > 5 {
                    Text("+ \(parsedCalendar.warnings.count - 5) additional warnings")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var destinationSection: some View {
        Section("Destination") {
            Picker("Import Into", selection: $destinationMode) {
                Text(DestinationMode.createNew.title).tag(DestinationMode.createNew)
                if !store.localCalendars.isEmpty {
                    Text(DestinationMode.existingCalendar.title).tag(DestinationMode.existingCalendar)
                }
            }
            .pickerStyle(.radioGroup)

            switch destinationMode {
            case .createNew:
                TextField("Calendar Name", text: $newCalendarName, prompt: Text("Imported Calendar"))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Calendar Color")
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(hex: newCalendarHexColor))
                                .frame(width: 10, height: 10)
                            Text(selectedColorName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    colorSwatchGrid
                }
                .padding(.vertical, 4)

            case .existingCalendar:
                Picker("Calendar", selection: $selectedExistingCalendarId) {
                    ForEach(store.localCalendars) { calendarItem in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(calendarItem.color)
                                .frame(width: 10, height: 10)
                            Text(calendarItem.name)
                        }
                        .tag(calendarItem.id)
                    }
                }

                Label(
                    "Events with matching UIDs in the selected calendar will be updated automatically instead of duplicated.",
                    systemImage: "arrow.triangle.merge"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    private var selectedColorName: String {
        CalendarItem.colorPalette.first(where: {
            $0.hex.caseInsensitiveCompare(newCalendarHexColor) == .orderedSame
        })?.name ?? "Custom"
    }

    private var colorSwatchGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 6)

        return LazyVGrid(columns: columns, spacing: 10) {
            ForEach(CalendarItem.colorPalette, id: \.hex) { swatch in
                let isSelected = newCalendarHexColor.caseInsensitiveCompare(swatch.hex) == .orderedSame
                Button {
                    newCalendarHexColor = swatch.hex
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color(hex: swatch.hex))
                            .frame(width: 24, height: 24)

                        if isSelected {
                            Circle()
                                .strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
                                .frame(width: 20, height: 20)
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

    private func performImport() {
        guard canImport else { return }

        switch destinationMode {
        case .createNew:
            let trimmedName = newCalendarName.trimmingCharacters(in: .whitespacesAndNewlines)
            store.commitImport(
                parsedCalendar,
                targetCalendarId: nil,
                newCalendarName: trimmedName,
                newCalendarHexColor: newCalendarHexColor
            )
        case .existingCalendar:
            store.commitImport(
                parsedCalendar,
                targetCalendarId: selectedExistingCalendarId,
                newCalendarName: nil,
                newCalendarHexColor: nil
            )
        }

        onFinish()
        dismiss()
    }
}
