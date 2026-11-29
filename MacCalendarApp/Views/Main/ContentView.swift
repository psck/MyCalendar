import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Main application window shell hosting the calendar sidebar, active calendar view canvas,
/// native macOS toolbar, pinch-to-zoom, `.ics` drag-and-drop/file import, and modal sheets.
public struct ContentView: View {
    @Bindable private var store: CalendarStore
    private let appDelegate: AppDelegate?

    @Environment(\.openWindow) private var openWindow

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isShowingSearchPopover: Bool = false
    @State private var isDropTargeted: Bool = false
    @State private var pinchBaseZoom: Double?

    private static let icsContentType: UTType = UTType(filenameExtension: "ics") ?? .data
    private static let appleCalendarRed = Color(hex: "#FF3B30")

    public init(store: CalendarStore, appDelegate: AppDelegate? = nil) {
        self._store = Bindable(store)
        self.appDelegate = appDelegate
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 225, ideal: 260, max: 320)
        } detail: {
            calendarCanvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
                .simultaneousGesture(pinchToZoomGesture)
                .onDrop(of: store.isReadOnly ? [] : [.fileURL], isTargeted: $isDropTargeted) { providers in
                    handleDroppedProviders(providers)
                }
                .overlay {
                    if isDropTargeted {
                        icsDropOverlay
                    }
                }
                .navigationTitle("")
        }
        .frame(minWidth: 880, minHeight: 580)
        .toolbar {
            leadingToolbarItems
            principalToolbarItem
            trailingToolbarItems
        }
        .onAppear {
            appDelegate?.reopenMainWindowAction = { [openWindow] in
                openWindow(id: AppWindowID.mainCalendar)
            }
            store.appearance.applyToApplication()
            store.startBackgroundRefreshLoop()
        }
        .onChange(of: store.appearance) { _, newAppearance in
            newAppearance.applyToApplication()
        }
        .fileImporter(
            isPresented: $store.isPresentingFileImporter,
            allowedContentTypes: [Self.icsContentType]
        ) { result in
            switch result {
            case .success(let url):
                importICalFile(at: url)
            case .failure(let error):
                store.lastErrorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $store.isPresentingNewEventSheet) {
            EventEditSheet(store: store, initialDate: store.newEventInitialDate)
        }
        .sheet(item: $store.editingEvent) { event in
            EventEditSheet(store: store, initialDate: event.startDate, eventToEdit: event)
        }
        .sheet(isPresented: $store.isPresentingNewCalendarSheet) {
            CalendarEditSheet(store: store)
        }
        .sheet(item: $store.editingCalendar) { calendarItem in
            CalendarEditSheet(store: store, calendarToEdit: calendarItem)
        }
        .sheet(isPresented: $store.isPresentingSubscribeSheet) {
            SubscribeCalendarSheet(store: store)
        }
        .sheet(isPresented: hasPendingImportBinding) {
            if let parsed = store.pendingImport {
                ICalImportSheet(store: store, parsedCalendar: parsed) {
                    store.pendingImport = nil
                }
            }
        }
        .confirmationDialog(
            store.pendingDeletion?.dialogTitle ?? "",
            isPresented: hasPendingDeletionBinding,
            titleVisibility: .visible,
            presenting: store.pendingDeletion
        ) { deletion in
            Button(deletion.actionTitle, role: .destructive) {
                store.delete(deletion)
            }
            Button("Cancel", role: .cancel) {}
        } message: { deletion in
            Text(deletion.message)
        }
        .alert("Calendar Notice", isPresented: hasErrorBinding) {
            Button("OK", role: .cancel) {
                store.lastErrorMessage = nil
            }
        } message: {
            Text(store.lastErrorMessage ?? "")
        }
    }

    // MARK: - Active Calendar Canvas

    @ViewBuilder
    private var calendarCanvas: some View {
        switch store.viewMode {
        case .day:
            DayView(store: store)
        case .week:
            WeekView(store: store)
        case .month:
            MonthView(store: store)
        case .year:
            YearView(store: store)
        }
    }

    // MARK: - Toolbar

    private var periodTitle: String {
        switch store.viewMode {
        case .day:
            return BilingualDateFormatter.bilingualDayTitle(
                for: store.displayedDate,
                calendar: store.calendar
            )
        case .week:
            return BilingualDateFormatter.bilingualWeekTitle(
                containing: store.displayedDate,
                calendar: store.calendar
            )
        case .month:
            return BilingualDateFormatter.bilingualMonthYear(
                for: store.displayedDate,
                calendar: store.calendar
            )
        case .year:
            return BilingualDateFormatter.yearTitle(
                for: store.displayedDate,
                calendar: store.calendar
            )
        }
    }

    @ToolbarContentBuilder
    private var leadingToolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button("Today") {
                store.goToToday()
            }
            .help("Go to Today (⌘T)")

            HStack(spacing: 2) {
                Button {
                    store.navigatePeriod(by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .help("Previous Period (⌘←)")

                Button {
                    store.navigatePeriod(by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .help("Next Period (⌘→)")
            }

            Text(periodTitle)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 4)
        }
    }

    @ToolbarContentBuilder
    private var principalToolbarItem: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Calendar View", selection: $store.viewMode) {
                ForEach(CalendarViewMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
        }
    }

    @ToolbarContentBuilder
    private var trailingToolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            zoomControls

            appearanceMenu

            SettingsLink {
                Image(systemName: "gearshape")
            }
            .help("Settings (⌘,)")

            if !store.subscribedCalendars.isEmpty {
                subscriptionRefreshButton
            }

            searchButton

            Button {
                store.presentNewEventSheet(initialDate: store.selectedDate)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Self.appleCalendarRed))
            }
            .buttonStyle(.plain)
            .help("New Event (⌘N)")
            .disabled(store.isReadOnly)
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button {
                store.zoomOut()
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(store.zoomLevel <= AppPreferences.minZoom + 0.001)
            .help("Zoom Out (⌘-)")

            Button {
                store.resetZoom()
            } label: {
                Text("\(Int((store.zoomLevel * 100).rounded()))%")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .frame(minWidth: 38)
            }
            .buttonStyle(.borderless)
            .help("Reset Zoom to 100% (⌘0)")

            Button {
                store.zoomIn()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 20, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(store.zoomLevel >= AppPreferences.maxZoom - 0.001)
            .help("Zoom In (⌘+)")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }

    private var appearanceMenu: some View {
        Menu {
            ForEach(AppAppearance.allCases) { mode in
                Button {
                    store.appearance = mode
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
        }
        .help("Appearance: \(store.appearance.rawValue)")
    }

    @ViewBuilder
    private var subscriptionRefreshButton: some View {
        if !store.syncingCalendarIds.isEmpty {
            ProgressView()
                .controlSize(.small)
                .frame(width: 24, height: 24)
                .help("Refreshing subscribed calendars…")
        } else {
            Button {
                Task {
                    await store.refreshAllSubscriptions()
                }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("Refresh All Subscriptions (⌘R)")
        }
    }

    private var searchButton: some View {
        Button {
            isShowingSearchPopover.toggle()
        } label: {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(store.searchQuery.isEmpty ? Color.primary : Color.accentColor)
        }
        .help("Search Events")
        .popover(isPresented: $isShowingSearchPopover, arrowEdge: .bottom) {
            SearchEventsPopover(store: store) { occurrence in
                let targetMode: CalendarViewMode? = store.viewMode == .year ? .month : nil
                store.selectDate(occurrence.startDate, switchTo: targetMode)
                isShowingSearchPopover = false
            }
        }
    }

    // MARK: - Pinch-to-Zoom & Drag-and-Drop

    private var pinchToZoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchBaseZoom == nil {
                    pinchBaseZoom = store.zoomLevel
                }
                let base = pinchBaseZoom ?? store.zoomLevel
                store.setZoom(base * Double(value.magnification))
            }
            .onEnded { _ in
                pinchBaseZoom = nil
            }
    }

    private var icsDropOverlay: some View {
        ZStack {
            Color.accentColor.opacity(0.08)
            VStack(spacing: 10) {
                Image(systemName: "calendar.badge.plus")
                    .font(.system(size: 36, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text("Drop .ics File to Import Events")
                    .font(.headline)
                Text("Release to preview and choose a destination calendar")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            )
        }
        .allowsHitTesting(false)
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }) else {
            return false
        }

        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, error in
            Task { @MainActor in
                if let error {
                    store.lastErrorMessage = error.localizedDescription
                    return
                }
                guard let data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else {
                    store.lastErrorMessage = "Could not read the dropped file URL."
                    return
                }
                guard url.pathExtension.lowercased() == "ics" else {
                    store.lastErrorMessage = "Only iCalendar (.ics) files can be imported."
                    return
                }
                importICalFile(at: url)
            }
        }
        return true
    }

    private func importICalFile(at url: URL) {
        do {
            let parsed = try store.previewICalFile(at: url)
            store.pendingImport = parsed
        } catch {
            store.lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Bindings

    private var hasPendingImportBinding: Binding<Bool> {
        Binding(
            get: { store.pendingImport != nil },
            set: { isPresented in
                if !isPresented {
                    store.pendingImport = nil
                }
            }
        )
    }

    private var hasPendingDeletionBinding: Binding<Bool> {
        Binding(
            get: { store.pendingDeletion != nil },
            set: { isPresented in
                if !isPresented {
                    store.pendingDeletion = nil
                }
            }
        )
    }

    private var hasErrorBinding: Binding<Bool> {
        Binding(
            get: { store.lastErrorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    store.lastErrorMessage = nil
                }
            }
        )
    }
}

// MARK: - Deletion Confirmation Text

private extension PendingDeletion {
    var dialogTitle: String {
        switch self {
        case .event:
            return "Delete this event?"
        case .calendar(let item):
            return item.isSubscribed ? "Unsubscribe from \"\(item.name)\"?" : "Delete \"\(item.name)\"?"
        }
    }

    var actionTitle: String {
        switch self {
        case .event: return "Delete Event"
        case .calendar(let item): return item.isSubscribed ? "Unsubscribe" : "Delete Calendar"
        }
    }

    var message: String {
        switch self {
        case .event(let event):
            return event.recurrenceRule != nil
                ? "This will permanently remove this recurring event and all of its occurrences."
                : "This action cannot be undone."
        case .calendar(let item):
            return item.isSubscribed
                ? "The calendar and its events will be removed from this Mac."
                : "This will permanently remove the calendar and all of its events."
        }
    }
}

// MARK: - Search Popover

private struct SearchEventsPopover: View {
    @Bindable var store: CalendarStore
    let onSelectOccurrence: (EventOccurrence) -> Void

    @FocusState private var isSearchFieldFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("Search events, locations, calendars…", text: $store.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($isSearchFieldFocused)

                if !store.searchQuery.isEmpty {
                    Button {
                        store.searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            let trimmed = store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text("Type to search visible calendars")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 140)
            } else {
                let results = store.searchResults
                if results.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "calendar.badge.exclamationmark")
                            .font(.system(size: 24))
                            .foregroundStyle(.tertiary)
                        Text("No Matching Events")
                            .font(.subheadline.weight(.medium))
                        Text("Try a different keyword or enable more calendars.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 140)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(results.prefix(50)) { occurrence in
                                Button {
                                    onSelectOccurrence(occurrence)
                                } label: {
                                    HStack(spacing: 10) {
                                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                                            .fill(store.color(forCalendarId: occurrence.calendarId))
                                            .frame(width: 4, height: 32)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(occurrence.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)

                                            HStack(spacing: 6) {
                                                Text(
                                                    BilingualDateFormatter.bilingualShortDayHeader(
                                                        for: occurrence.startDate,
                                                        calendar: store.calendar
                                                    )
                                                )
                                                Text("•")
                                                Text(
                                                    BilingualDateFormatter.timeRangeString(
                                                        start: occurrence.startDate,
                                                        end: occurrence.endDate,
                                                        isAllDay: occurrence.isAllDay
                                                    )
                                                )
                                            }
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        }

                                        Spacer(minLength: 4)

                                        if !occurrence.location.isEmpty {
                                            Text(occurrence.location)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .frame(maxHeight: 300)
                }
            }
        }
        .frame(width: 360)
        .onAppear {
            isSearchFieldFocused = true
        }
    }
}
