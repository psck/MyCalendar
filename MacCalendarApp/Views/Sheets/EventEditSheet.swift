import SwiftUI

/// Sheet for creating a new local calendar event or editing an existing one.
/// Displays a read-only notice when inspecting an event belonging to a subscribed calendar.
public struct EventEditSheet: View {
    private enum RepeatOption: String, CaseIterable, Identifiable {
        case none
        case daily
        case weekly
        case monthly
        case yearly

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .none: return "Never"
            case .daily: return "Daily"
            case .weekly: return "Weekly"
            case .monthly: return "Monthly"
            case .yearly: return "Yearly"
            }
        }

        var frequency: RecurrenceFrequency? {
            switch self {
            case .none: return nil
            case .daily: return .daily
            case .weekly: return .weekly
            case .monthly: return .monthly
            case .yearly: return .yearly
            }
        }

        init(frequency: RecurrenceFrequency?) {
            switch frequency {
            case .none: self = .none
            case .daily: self = .daily
            case .weekly: self = .weekly
            case .monthly: self = .monthly
            case .yearly: self = .yearly
            }
        }

        func unitLabel(for interval: Int) -> String {
            let singular: String
            let plural: String
            switch self {
            case .none:
                return ""
            case .daily:
                singular = "day"
                plural = "days"
            case .weekly:
                singular = "week"
                plural = "weeks"
            case .monthly:
                singular = "month"
                plural = "months"
            case .yearly:
                singular = "year"
                plural = "years"
            }
            return interval == 1 ? singular : plural
        }
    }

    private enum RepeatEndOption: String, CaseIterable, Identifiable {
        case never
        case onDate
        case afterCount

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .never: return "Never"
            case .onDate: return "On Date"
            case .afterCount: return "After"
            }
        }
    }

    @Environment(\.dismiss) private var dismiss

    private let store: CalendarStore
    private let eventToEdit: CalendarEvent?

    @State private var title: String
    @State private var location: String
    @State private var urlString: String
    @State private var selectedCalendarId: String
    @State private var isAllDay: Bool
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var repeatOption: RepeatOption
    @State private var repeatInterval: Int
    @State private var repeatEndOption: RepeatEndOption
    @State private var repeatUntilDate: Date
    @State private var repeatCount: Int
    @State private var notes: String
    @State private var isShowingDeleteConfirmation: Bool = false

    public init(
        store: CalendarStore,
        initialDate: Date? = nil,
        eventToEdit: CalendarEvent? = nil
    ) {
        self.store = store
        self.eventToEdit = eventToEdit

        let cal = store.calendar

        if let event = eventToEdit {
            _title = State(initialValue: event.title)
            _location = State(initialValue: event.location)
            _urlString = State(initialValue: event.urlString)
            _selectedCalendarId = State(initialValue: event.calendarId)
            _isAllDay = State(initialValue: event.isAllDay)
            _startDate = State(initialValue: event.startDate)
            _endDate = State(initialValue: max(event.endDate, event.startDate))
            _notes = State(initialValue: event.notes)

            if let rule = event.recurrenceRule {
                _repeatOption = State(initialValue: RepeatOption(frequency: rule.frequency))
                _repeatInterval = State(initialValue: max(1, rule.interval))
                if let until = rule.until {
                    _repeatEndOption = State(initialValue: .onDate)
                    _repeatUntilDate = State(initialValue: until)
                    _repeatCount = State(initialValue: 10)
                } else if let count = rule.count {
                    _repeatEndOption = State(initialValue: .afterCount)
                    _repeatCount = State(initialValue: max(1, count))
                    let defaultUntil = cal.date(byAdding: .month, value: 3, to: event.startDate) ?? event.startDate
                    _repeatUntilDate = State(initialValue: defaultUntil)
                } else {
                    _repeatEndOption = State(initialValue: .never)
                    let defaultUntil = cal.date(byAdding: .month, value: 3, to: event.startDate) ?? event.startDate
                    _repeatUntilDate = State(initialValue: defaultUntil)
                    _repeatCount = State(initialValue: 10)
                }
            } else {
                _repeatOption = State(initialValue: .none)
                _repeatInterval = State(initialValue: 1)
                _repeatEndOption = State(initialValue: .never)
                let defaultUntil = cal.date(byAdding: .month, value: 3, to: event.startDate) ?? event.startDate
                _repeatUntilDate = State(initialValue: defaultUntil)
                _repeatCount = State(initialValue: 10)
            }
        } else {
            let baseDate = initialDate ?? store.selectedDate
            let defaultStart = Self.defaultStartDate(from: baseDate, calendar: cal)
            let defaultEnd = cal.date(byAdding: .hour, value: 1, to: defaultStart)
                ?? defaultStart.addingTimeInterval(3600)
            let defaultCalendarId = store.localCalendars.first(where: { $0.isVisible })?.id
                ?? store.localCalendars.first?.id
                ?? ""

            _title = State(initialValue: "")
            _location = State(initialValue: "")
            _urlString = State(initialValue: "")
            _selectedCalendarId = State(initialValue: defaultCalendarId)
            _isAllDay = State(initialValue: false)
            _startDate = State(initialValue: defaultStart)
            _endDate = State(initialValue: defaultEnd)
            _repeatOption = State(initialValue: .none)
            _repeatInterval = State(initialValue: 1)
            _repeatEndOption = State(initialValue: .never)
            let defaultUntil = cal.date(byAdding: .month, value: 3, to: defaultStart) ?? defaultStart
            _repeatUntilDate = State(initialValue: defaultUntil)
            _repeatCount = State(initialValue: 10)
            _notes = State(initialValue: "")
        }
    }

    private var isEditing: Bool {
        eventToEdit != nil
    }

    private var isReadOnly: Bool {
        eventToEdit?.isReadOnly == true
    }

    private var canSave: Bool {
        !isReadOnly
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !store.localCalendars.isEmpty
    }

    private var builtRecurrenceRule: RecurrenceRule? {
        guard let frequency = repeatOption.frequency else { return nil }

        let preservedRule: RecurrenceRule?
        if let existing = eventToEdit?.recurrenceRule, existing.frequency == frequency {
            preservedRule = existing
        } else {
            preservedRule = nil
        }

        return RecurrenceRule(
            frequency: frequency,
            interval: max(1, repeatInterval),
            count: repeatEndOption == .afterCount ? max(1, repeatCount) : nil,
            // The picker's raw value; `reconciled(with:calendar:)` turns it into the saved UNTIL.
            until: repeatEndOption == .onDate ? repeatUntilDate : nil,
            byDay: preservedRule?.byDay ?? [],
            byMonthDay: preservedRule?.byMonthDay ?? [],
            byMonth: preservedRule?.byMonth ?? [],
            weekStart: preservedRule?.weekStart ?? .monday,
            bySetPos: preservedRule?.bySetPos
        )
    }

    /// Zone the series repeats in, so "End Date" names a day of the series rather than of this Mac.
    private var repeatTimeZone: TimeZone {
        guard !isAllDay, eventToEdit?.recurrenceRule != nil,
              let zone = eventToEdit?.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) else {
            return .current
        }
        return zone
    }

    public var body: some View {
        NavigationStack {
            Form {
                if isReadOnly {
                    readOnlyNoticeSection
                }

                detailsSection
                scheduleSection
                recurrenceSection
                notesSection

                if isEditing && !isReadOnly {
                    deleteSection
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isReadOnly ? "Event Details" : (isEditing ? "Edit Event" : "New Event"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isReadOnly ? "Close" : "Cancel") {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)
                }

                if !isReadOnly {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(isEditing ? "Save" : "Add") {
                            saveEvent()
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSave)
                    }
                }
            }
        }
        .frame(minWidth: 460, idealWidth: 500, minHeight: 540, idealHeight: 620)
        .onChange(of: startDate) { oldValue, newValue in
            handleStartDateChange(from: oldValue, to: newValue)
        }
        .onChange(of: endDate) { _, newValue in
            if newValue < startDate {
                endDate = startDate
            }
        }
        .onChange(of: isAllDay) { _, newIsAllDay in
            handleAllDayToggle(isAllDay: newIsAllDay)
        }
        .confirmationDialog(
            "Delete this event?",
            isPresented: $isShowingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("Delete Event", role: .destructive) {
                if let event = eventToEdit {
                    store.deleteEvent(id: event.id)
                }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if eventToEdit?.recurrenceRule != nil {
                Text("This will permanently remove this recurring event and all of its occurrences.")
            } else {
                Text("This action cannot be undone.")
            }
        }
    }

    private var readOnlyNoticeSection: some View {
        let calItem = store.calendarItem(for: selectedCalendarId)
        let isEmbedded = calItem?.isEmbedded == true

        return Section {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isEmbedded ? "globe" : "lock.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(isEmbedded ? "Read-Only Built-in Holiday" : "Read-Only Subscribed Event")
                        .font(.headline)
                    if let calName = calItem?.name {
                        Text("This event belongs to \"\(calName)\" and cannot be modified or deleted locally.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("This event belongs to a read-only calendar and cannot be modified or deleted locally.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var detailsSection: some View {
        Section("Event Details") {
            TextField("Title", text: $title, prompt: Text("Event title"))
                .disabled(isReadOnly)

            TextField("Location", text: $location, prompt: Text("Add location or video link"))
                .disabled(isReadOnly)

            TextField("URL", text: $urlString, prompt: Text("https://example.com"))
                .autocorrectionDisabled()
                .disabled(isReadOnly)

            if isReadOnly {
                LabeledContent("Calendar") {
                    if let cal = store.calendarItem(for: selectedCalendarId) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(cal.color)
                                .frame(width: 10, height: 10)
                            Text(cal.name)
                        }
                    } else {
                        Text("Subscribed Calendar")
                            .foregroundStyle(.secondary)
                    }
                }
            } else if store.localCalendars.isEmpty {
                LabeledContent("Calendar") {
                    Text("No local calendars available")
                        .foregroundStyle(.secondary)
                }
            } else {
                Picker("Calendar", selection: $selectedCalendarId) {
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
            }
        }
    }

    private var scheduleSection: some View {
        Section("Date & Time") {
            Toggle("All-day", isOn: $isAllDay)
                .disabled(isReadOnly)

            DatePicker(
                "Starts",
                selection: $startDate,
                displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
            )
            .disabled(isReadOnly)

            DatePicker(
                "Ends",
                selection: $endDate,
                in: startDate...,
                displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute]
            )
            .disabled(isReadOnly)
        }
    }

    private var recurrenceSection: some View {
        Section {
            Picker("Repeat", selection: $repeatOption) {
                ForEach(RepeatOption.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .disabled(isReadOnly)

            if repeatOption != .none {
                Stepper(value: $repeatInterval, in: 1...99) {
                    HStack {
                        Text("Frequency")
                        Spacer()
                        Text("Every \(repeatInterval) \(repeatOption.unitLabel(for: repeatInterval))")
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(isReadOnly)

                Picker("End Repeat", selection: $repeatEndOption) {
                    ForEach(RepeatEndOption.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .disabled(isReadOnly)

                switch repeatEndOption {
                case .never:
                    EmptyView()
                case .onDate:
                    DatePicker(
                        "End Date",
                        selection: $repeatUntilDate,
                        in: startDate...,
                        displayedComponents: [.date]
                    )
                    .environment(\.timeZone, repeatTimeZone)
                    .disabled(isReadOnly)
                case .afterCount:
                    Stepper(value: $repeatCount, in: 1...999) {
                        HStack {
                            Text("Occurrences")
                            Spacer()
                            Text("\(repeatCount) \(repeatCount == 1 ? "time" : "times")")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(isReadOnly)
                }
            }
        } header: {
            Text("Repeat")
        } footer: {
            if let summary = builtRecurrenceRule?.summaryText {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var notesSection: some View {
        Section("Notes") {
            ZStack(alignment: .topLeading) {
                if notes.isEmpty && !isReadOnly {
                    Text("Add notes, agenda, or meeting details…")
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $notes)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 84, maxHeight: 160)
                    .disabled(isReadOnly)
            }
            .padding(6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor), lineWidth: 0.75)
            )
        }
    }

    private var deleteSection: some View {
        Section {
            HStack {
                Spacer()
                Button(role: .destructive) {
                    isShowingDeleteConfirmation = true
                } label: {
                    Label("Delete Event", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                Spacer()
            }
        }
    }

    // MARK: - Actions & Date Normalization

    private func handleStartDateChange(from oldValue: Date, to newValue: Date) {
        if isAllDay {
            if endDate < newValue {
                endDate = newValue
            }
        } else {
            let previousDuration = max(0, endDate.timeIntervalSince(oldValue))
            if newValue >= endDate {
                let adjustedDuration = previousDuration > 0 ? previousDuration : 3600
                endDate = newValue.addingTimeInterval(adjustedDuration)
            }
        }

        if repeatUntilDate < newValue {
            repeatUntilDate = newValue
        }
    }

    private func handleAllDayToggle(isAllDay: Bool) {
        let cal = store.calendar
        if isAllDay {
            startDate = cal.startOfDay(for: startDate)
            let endDay = max(cal.startOfDay(for: endDate), startDate)
            endDate = cal.date(bySettingHour: 23, minute: 59, second: 59, of: endDay) ?? endDay
        } else {
            let comps = cal.dateComponents([.hour, .minute], from: startDate)
            if (comps.hour ?? 0) == 0 && (comps.minute ?? 0) == 0 {
                let timedStart = cal.date(bySettingHour: 9, minute: 0, second: 0, of: startDate) ?? startDate
                startDate = timedStart
                endDate = cal.date(byAdding: .hour, value: 1, to: timedStart)
                    ?? timedStart.addingTimeInterval(3600)
            } else if endDate <= startDate {
                endDate = cal.date(byAdding: .hour, value: 1, to: startDate)
                    ?? startDate.addingTimeInterval(3600)
            }
        }
    }

    private func saveEvent() {
        guard canSave else { return }

        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLocation = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)

        let cal = store.calendar
        let resolvedStart: Date
        let resolvedEnd: Date

        if isAllDay {
            resolvedStart = cal.startOfDay(for: startDate)
            let endDay = max(cal.startOfDay(for: endDate), resolvedStart)
            resolvedEnd = cal.date(bySettingHour: 23, minute: 59, second: 59, of: endDay) ?? endDay
        } else {
            resolvedStart = startDate
            resolvedEnd = max(endDate, startDate)
        }

        let targetCalendarId: String
        if store.localCalendars.contains(where: { $0.id == selectedCalendarId }) {
            targetCalendarId = selectedCalendarId
        } else {
            targetCalendarId = store.localCalendars.first?.id ?? selectedCalendarId
        }

        if let existing = eventToEdit {
            let updated = CalendarEvent(
                id: existing.id,
                uid: existing.uid,
                title: trimmedTitle,
                startDate: resolvedStart,
                endDate: resolvedEnd,
                isAllDay: isAllDay,
                location: trimmedLocation,
                notes: trimmedNotes,
                urlString: trimmedURL,
                calendarId: targetCalendarId,
                recurrenceRule: builtRecurrenceRule,
                exceptionDates: existing.exceptionDates,
                isReadOnly: false,
                timeZoneIdentifier: existing.timeZoneIdentifier
            )
            store.updateEvent(updated.reconciled(with: existing, calendar: cal))
        } else {
            let created = CalendarEvent(
                title: trimmedTitle,
                startDate: resolvedStart,
                endDate: resolvedEnd,
                isAllDay: isAllDay,
                location: trimmedLocation,
                notes: trimmedNotes,
                urlString: trimmedURL,
                calendarId: targetCalendarId,
                recurrenceRule: builtRecurrenceRule,
                isReadOnly: false
            )
            store.addEvent(created.reconciled(with: nil, calendar: cal))
        }

        dismiss()
    }

    private static func defaultStartDate(from baseDate: Date, calendar: Calendar) -> Date {
        let timeComps = calendar.dateComponents([.hour, .minute, .second], from: baseDate)
        let isMidnight = (timeComps.hour ?? 0) == 0
            && (timeComps.minute ?? 0) == 0
            && (timeComps.second ?? 0) == 0

        guard isMidnight else {
            return baseDate
        }

        let now = Date()
        if calendar.isDate(baseDate, inSameDayAs: now) {
            let currentHour = calendar.component(.hour, from: now)
            let nextHour = min(currentHour + 1, 23)
            return calendar.date(bySettingHour: nextHour, minute: 0, second: 0, of: baseDate) ?? baseDate
        }

        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: baseDate) ?? baseDate
    }
}

nonisolated extension CalendarEvent {
    /// Makes an edited event's series fit the `original` it was edited from (`nil` for a new event).
    /// On input `recurrenceRule.until` is the date picker's raw value. Days are judged in the event's own zone.
    func reconciled(with original: CalendarEvent?, calendar: Calendar) -> CalendarEvent {
        var event = self
        guard var rule = recurrenceRule else { return event }
        let oldRule = original?.recurrenceRule
        // A one-off's zone only fixed its instant; a series made from it follows the viewer's clock.
        if original != nil && oldRule == nil { event.timeZoneIdentifier = nil }

        func zoned(_ item: CalendarEvent) -> Calendar {
            var result = calendar
            if let zone = item.timeZoneIdentifier.flatMap(TimeZone.init(identifier:)) { result.timeZone = zone }
            return result
        }
        let newCalendar = zoned(event)
        func lastSecond(of date: Date) -> Date {
            newCalendar.date(bySettingHour: 23, minute: 59, second: 59, of: date) ?? date
        }

        let isUntilUntouched = rule.until == oldRule?.until
        if let until = rule.until, !isUntilUntouched {
            rule.until = lastSecond(of: max(until, event.startDate))
        }

        if let original, oldRule != nil,
           original.startDate != event.startDate || original.isAllDay != event.isAllDay {
            let oldCalendar = zoned(original)
            /// The calendar day `date` had in the original, as a midnight of the new calendar.
            func carriedDay(_ date: Date) -> Date {
                newCalendar.date(from: oldCalendar.dateComponents([.year, .month, .day], from: date)) ?? date
            }
            let oldStartDay = carriedDay(original.startDate)
            let newStartDay = newCalendar.startOfDay(for: event.startDate)
            let dayChanged = oldStartDay != newStartDay

            /// Whether the rule's limits, anchored at the new start, produce `day`.
            func isOnPattern(_ day: Date) -> Bool {
                var pattern = rule
                (pattern.interval, pattern.count, pattern.until) = (1, nil, nil)
                let probe = CalendarEvent(title: "", startDate: newStartDay, endDate: newStartDay, recurrenceRule: pattern)
                let range = DateInterval(start: day, duration: 1)
                return !RecurrenceExpander().occurrences(of: probe, in: range, calendar: newCalendar).isEmpty
            }
            func mondayIndex(_ date: Date) -> Int {
                (newCalendar.component(.weekday, from: date) + 5) % 7
            }

            // The chosen date must be an occurrence: swap the weekly weekday, otherwise drop the limits.
            if dayChanged && !isOnPattern(newStartDay) {
                if rule.frequency == .weekly {
                    let oldWeekday = RecurrenceWeekday.allCases[mondayIndex(oldStartDay)]
                    let newWeekday = RecurrenceWeekday.allCases[mondayIndex(newStartDay)]
                    rule.byDay = rule.byDay.map { $0.weekday == oldWeekday ? ByDayRule(weekday: newWeekday) : $0 }
                }
                if !isOnPattern(newStartDay) {
                    (rule.byDay, rule.byMonthDay, rule.byMonth, rule.bySetPos) = ([], [], [], nil)
                }
            }

            /// Where a day of the old series lands in the new one.
            func movedDay(_ date: Date) -> Date {
                let day = carriedDay(date)
                guard dayChanged, !isOnPattern(day) else { return day }
                var parts = newCalendar.dateComponents([.year, .month, .day], from: day)
                let start = newCalendar.dateComponents([.month, .day], from: newStartDay)
                switch rule.frequency {
                case .daily:
                    return day
                case .weekly:
                    let offset = mondayIndex(newStartDay) - mondayIndex(oldStartDay)
                    return newCalendar.date(byAdding: .day, value: offset, to: day) ?? day
                case .monthly:
                    parts.day = start.day
                case .yearly:
                    (parts.month, parts.day) = (start.month, start.day)
                }
                return newCalendar.date(from: parts) ?? day
            }

            let time = newCalendar.dateComponents([.hour, .minute, .second], from: event.startDate)
            event.exceptionDates = event.exceptionDates.compactMap { excluded in
                let day = movedDay(excluded)
                if dayChanged && day == newStartDay { return nil }
                var parts = newCalendar.dateComponents([.year, .month, .day], from: day)
                (parts.hour, parts.minute, parts.second) = (time.hour, time.minute, time.second)
                return newCalendar.date(from: parts)
            }
            // A moved series must not lose its last instance to an UNTIL the user never touched.
            if isUntilUntouched, let until = rule.until {
                rule.until = max(until, lastSecond(of: movedDay(until)))
            }
        }

        event.recurrenceRule = rule
        return event
    }
}
