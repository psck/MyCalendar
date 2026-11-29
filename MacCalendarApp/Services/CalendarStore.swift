import Foundation
import Observation
import SwiftUI

/// A destructive action waiting for the user's confirmation.
public nonisolated enum PendingDeletion: Equatable, Sendable {
    case event(CalendarEvent)
    case calendar(CalendarItem)
}

/// Central `@Observable` application store managing calendars, events, view navigation,
/// preferences, local persistence, `.ics` imports, and remote iCal subscriptions.
@Observable
@MainActor
public final class CalendarStore {
    // MARK: - Persisted Domain State

    public var calendars: [CalendarItem] = []
    public var events: [CalendarEvent] = []

    // MARK: - Navigation & Preferences State

    public var selectedDate: Date
    public var displayedDate: Date {
        // Runs on every assignment, so "Today" also resets a sidebar month browsed elsewhere.
        didSet { miniMonthDate = displayedDate }
    }
    /// Month shown by the sidebar mini calendar; its arrows move it without moving the main view.
    public var miniMonthDate: Date

    public var viewMode: CalendarViewMode {
        didSet {
            userDefaults.set(viewMode.rawValue, forKey: AppPreferences.viewModeKey)
        }
    }

    /// Bumped by every jump (arrows, Today, date selection) so scrolling views move there.
    public private(set) var navigationRequest = 0

    public var searchQuery: String = ""

    public var layoutDensity: LayoutDensity {
        didSet {
            userDefaults.set(layoutDensity.rawValue, forKey: AppPreferences.layoutDensityKey)
        }
    }

    /// Day number size in Month and Week views; follows the layout.
    public var dayFontSize: Double {
        AppPreferences.defaultDayFontSize * layoutDensity.scale
    }

    public var hourLineInterval: Int {
        didSet {
            let valid = AppPreferences.validHourLineInterval(hourLineInterval)
            if valid != hourLineInterval {
                hourLineInterval = valid
                return
            }
            userDefaults.set(hourLineInterval, forKey: AppPreferences.hourLineIntervalKey)
        }
    }

    /// Whether the Day view shows the agenda side panel.
    public var showDayAgenda: Bool {
        didSet {
            userDefaults.set(showDayAgenda, forKey: AppPreferences.showDayAgendaKey)
        }
    }

    public var appearance: AppAppearance {
        didSet {
            userDefaults.set(appearance.rawValue, forKey: AppPreferences.appearanceKey)
        }
    }

    public var userCountry: UserCountry {
        didSet {
            userDefaults.set(userCountry.rawValue, forKey: AppPreferences.userCountryKey)
        }
    }

    /// Blocks user changes to events, invites (`.ics` imports) and local calendars; on by default.
    /// Visibility toggles and managing subscriptions (the data sources) stay available.
    public var isReadOnly: Bool {
        didSet {
            userDefaults.set(isReadOnly, forKey: AppPreferences.readOnlyKey)
            guard isReadOnly else { return }
            isPresentingNewEventSheet = false
            editingEvent = nil
            isPresentingNewCalendarSheet = false
            if editingCalendar?.isSubscribed == false { editingCalendar = nil }
            isPresentingFileImporter = false
            pendingImport = nil
            if let pendingDeletion, !isAllowedWhileReadOnly(pendingDeletion) { self.pendingDeletion = nil }
        }
    }

    // MARK: - Sync & Error State

    public var syncingCalendarIds: Set<String> = []
    public var lastErrorMessage: String?

    // MARK: - UI Presentation State

    public var isPresentingNewEventSheet: Bool = false {
        didSet {
            if isReadOnly && isPresentingNewEventSheet { isPresentingNewEventSheet = false }
        }
    }
    public var newEventInitialDate: Date = Date()
    public var editingEvent: CalendarEvent? {
        didSet {
            if isReadOnly && editingEvent != nil { editingEvent = nil }
        }
    }
    public var isPresentingNewCalendarSheet: Bool = false
    public var editingCalendar: CalendarItem?
    public var isPresentingSubscribeSheet: Bool = false
    public var isPresentingFileImporter: Bool = false
    public var pendingImport: ParsedICalendar?
    /// Set by popovers and context menus; confirmed by the main window, which outlives them.
    public var pendingDeletion: PendingDeletion? {
        didSet {
            if isReadOnly, let pendingDeletion, !isAllowedWhileReadOnly(pendingDeletion) { self.pendingDeletion = nil }
        }
    }

    // MARK: - Calendar Configuration & Dependencies

    /// Monday-first Gregorian calendar (`firstWeekday = 2`) used across all calculations.
    public var calendar: Calendar {
        BilingualDateFormatter.makeMondayFirstCalendar()
    }

    @ObservationIgnored private let persistence: PersistenceManager
    @ObservationIgnored private let subscriptionService: SubscriptionService
    @ObservationIgnored private let userDefaults: UserDefaults
    @ObservationIgnored private let credentials: CredentialStore
    @ObservationIgnored private let log: AppLog
    @ObservationIgnored private let recurrenceExpander = RecurrenceExpander()
    @ObservationIgnored private let icalParser = ICalParser()
    @ObservationIgnored private let embeddedEvents: [CalendarEvent]
    @ObservationIgnored private var backgroundRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefreshAttempts: [String: Date] = [:]
    /// Set when an unreadable save file could not be moved aside; nothing may be saved over it.
    @ObservationIgnored private var saveBlockedMessage: String?

    // MARK: - Initialization

    public init(
        persistence: PersistenceManager = PersistenceManager(),
        subscriptionService: SubscriptionService = SubscriptionService(),
        userDefaults: UserDefaults = .standard,
        credentials: CredentialStore = .keychain,
        log: AppLog = .shared
    ) {
        self.persistence = persistence
        self.subscriptionService = subscriptionService
        self.userDefaults = userDefaults
        self.credentials = credentials
        self.log = log

        let now = Date()
        let cal = BilingualDateFormatter.makeMondayFirstCalendar()
        self.selectedDate = cal.startOfDay(for: now)
        self.displayedDate = cal.startOfDay(for: now)
        self.miniMonthDate = cal.startOfDay(for: now)
        self.embeddedEvents = EmbeddedHolidaysProvider.allEvents(calendar: cal)

        if let storedMode = userDefaults.string(forKey: AppPreferences.viewModeKey),
           let parsedMode = CalendarViewMode(rawValue: storedMode) {
            self.viewMode = parsedMode
        } else {
            self.viewMode = .month
        }

        self.layoutDensity = userDefaults.string(forKey: AppPreferences.layoutDensityKey)
            .flatMap(LayoutDensity.init(rawValue:)) ?? .compact
        self.hourLineInterval = AppPreferences.validHourLineInterval(
            userDefaults.object(forKey: AppPreferences.hourLineIntervalKey) as? Int
                ?? AppPreferences.defaultHourLineInterval
        )
        userDefaults.removeObject(forKey: "MacCalendarApp.zoomLevel") // retired zoom setting
        userDefaults.removeObject(forKey: "MacCalendarApp.dayFontSize") // follows the layout now

        if let storedAppearance = userDefaults.string(forKey: AppPreferences.appearanceKey),
           let parsedAppearance = AppAppearance(rawValue: storedAppearance) {
            self.appearance = parsedAppearance
        } else {
            self.appearance = .system
        }

        if let storedCountry = userDefaults.string(forKey: AppPreferences.userCountryKey),
           let parsedCountry = UserCountry(rawValue: storedCountry) {
            self.userCountry = parsedCountry
        } else {
            self.userCountry = UserCountry.fromCurrentLocale()
        }

        self.isReadOnly = userDefaults.object(forKey: AppPreferences.readOnlyKey) as? Bool ?? true
        self.showDayAgenda = userDefaults.bool(forKey: AppPreferences.showDayAgendaKey)

        loadInitialState()
        moveStoredURLCredentialsToKeychain()
    }

    // MARK: - Calendar Helpers

    public var localCalendars: [CalendarItem] {
        calendars.filter { !$0.isSubscribed && !$0.isEmbedded }
    }

    public var embeddedCalendars: [CalendarItem] {
        calendars.filter(\.isEmbedded)
    }

    public var subscribedCalendars: [CalendarItem] {
        calendars.filter(\.isSubscribed)
    }

    public var visibleCalendarIds: Set<String> {
        Set(calendars.filter(\.isVisible).map(\.id))
    }

    public func calendarItem(for id: String) -> CalendarItem? {
        calendars.first { $0.id == id }
    }

    public func color(forCalendarId id: String) -> Color {
        calendarItem(for: id)?.color ?? .accentColor
    }

    /// Calendar ID of the embedded public holiday calendar matching `userCountry` when enabled/visible.
    public var activeLocalHolidayCalendarId: String? {
        guard let holidayId = userCountry.holidayCalendarId,
              visibleCalendarIds.contains(holidayId) else {
            return nil
        }
        return holidayId
    }

    /// Color used for whole-day public holiday highlighting when `userCountry` matches an enabled holiday calendar.
    public var localHolidayHighlightColor: Color {
        guard let holidayId = activeLocalHolidayCalendarId else {
            return .pink
        }
        return color(forCalendarId: holidayId)
    }

    /// Returns `true` when `occurrence` belongs to the user's matched, visible country public holiday calendar.
    public func isLocalPublicHoliday(_ occurrence: EventOccurrence) -> Bool {
        guard let activeId = activeLocalHolidayCalendarId else { return false }
        return occurrence.calendarId == activeId
    }

    /// Returns matched-country public holiday occurrences falling on `date`.
    public func localPublicHolidays(on date: Date) -> [EventOccurrence] {
        guard let activeId = activeLocalHolidayCalendarId else { return [] }
        return occurrences(on: date).filter { $0.calendarId == activeId }
    }

    // MARK: - Query API

    /// Returns all visible event occurrences overlapping `range`, sorted chronologically.
    public func occurrences(in range: DateInterval) -> [EventOccurrence] {
        guard range.end > range.start else { return [] }
        let visibleIds = visibleCalendarIds
        let cal = calendar

        var results: [EventOccurrence] = []
        for event in events where visibleIds.contains(event.calendarId) {
            let expanded = recurrenceExpander.occurrences(of: event, in: range, calendar: cal)
            results.append(contentsOf: expanded)
        }
        for event in embeddedEvents where visibleIds.contains(event.calendarId) {
            let expanded = recurrenceExpander.occurrences(of: event, in: range, calendar: cal)
            results.append(contentsOf: expanded)
        }

        return sortOccurrences(results)
    }

    /// Returns all visible occurrences falling on the calendar day of `date`.
    public func occurrences(on date: Date) -> [EventOccurrence] {
        let cal = calendar
        let dayStart = cal.startOfDay(for: date)
        guard let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart) else {
            return []
        }
        return occurrences(in: DateInterval(start: dayStart, end: dayEnd))
    }

    /// Live search matches across visible calendars for `searchQuery`: those from the start of the
    /// displayed day onwards first (soonest first), then older ones (most recent first).
    public var searchResults: [EventOccurrence] {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let loweredQuery = trimmed.lowercased()
        let cal = calendar
        let visibleIds = visibleCalendarIds
        let calendarNames = Dictionary(uniqueKeysWithValues: calendars.map { ($0.id, $0.name.lowercased()) })

        let referenceStart = cal.date(byAdding: .year, value: -1, to: displayedDate) ?? displayedDate
        let referenceEnd = cal.date(byAdding: .year, value: 2, to: displayedDate) ?? displayedDate
        let searchInterval = DateInterval(start: referenceStart, end: referenceEnd)

        var matches: [EventOccurrence] = []
        for event in events + embeddedEvents where visibleIds.contains(event.calendarId) {
            let calName = calendarNames[event.calendarId] ?? ""
            let isMatch = event.title.lowercased().contains(loweredQuery)
                || event.location.lowercased().contains(loweredQuery)
                || event.notes.lowercased().contains(loweredQuery)
                || calName.contains(loweredQuery)

            guard isMatch else { continue }

            let expanded = recurrenceExpander.occurrences(of: event, in: searchInterval, calendar: cal)
            if expanded.isEmpty {
                matches.append(
                    EventOccurrence(
                        event: event,
                        startDate: event.startDate,
                        endDate: event.endDate,
                        isRecurringInstance: event.recurrenceRule != nil
                    )
                )
            } else {
                matches.append(contentsOf: expanded)
            }
        }

        let sorted = sortOccurrences(matches)
        let dayStart = cal.startOfDay(for: displayedDate)
        let isUpcoming = { (match: EventOccurrence) in match.startDate >= dayStart || match.endDate > dayStart }
        return sorted.filter(isUpcoming) + sorted.reversed().filter { !isUpcoming($0) }
    }

    // MARK: - Event CRUD API

    public func addEvent(_ event: CalendarEvent) {
        guard !isReadOnly else { return }
        events.append(event)
        persist()
    }

    public func updateEvent(_ event: CalendarEvent) {
        guard !isReadOnly else { return }
        guard let index = events.firstIndex(where: { $0.id == event.id }) else {
            addEvent(event)
            return
        }
        events[index] = event
        persist()
    }

    public func deleteEvent(id: String) {
        guard !isReadOnly else { return }
        events.removeAll { $0.id == id }
        if editingEvent?.id == id {
            editingEvent = nil
        }
        persist()
    }

    // MARK: - Calendar CRUD API

    public func addCalendar(_ calendarItem: CalendarItem) {
        guard !isReadOnly else { return }
        calendars.append(calendarItem)
        persist()
    }

    public func updateCalendar(_ calendarItem: CalendarItem) {
        guard !isReadOnly else { return }
        guard let index = calendars.firstIndex(where: { $0.id == calendarItem.id }) else {
            addCalendar(calendarItem)
            return
        }
        calendars[index] = calendarItem
        persist()
    }

    public func deleteCalendar(id: String) {
        guard !EmbeddedHolidaysProvider.calendarIds.contains(id),
              !isReadOnly || calendarItem(for: id)?.isSubscribed == true else { return }
        if calendarItem(for: id)?.isSubscribed == true {
            do {
                try credentials.save(SubscriptionSecrets(), for: id)
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
        calendars.removeAll { $0.id == id }
        events.removeAll { $0.calendarId == id }
        if editingCalendar?.id == id {
            editingCalendar = nil
        }
        persist()
    }

    /// Carries out a confirmed deletion.
    public func delete(_ deletion: PendingDeletion) {
        switch deletion {
        case .event(let event):
            deleteEvent(id: event.id)
        case .calendar(let item):
            deleteCalendar(id: item.id)
        }
    }

    public func toggleCalendarVisibility(id: String) {
        guard let index = calendars.firstIndex(where: { $0.id == id }) else { return }
        calendars[index].isVisible.toggle()
        persist()
    }

    // MARK: - iCal File Import & Subscriptions

    /// Reads and parses a local `.ics` file for preview before committing to the store.
    public func previewICalFile(at url: URL) throws -> ParsedICalendar {
        let didStartAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let defaultTarget = localCalendars.first?.id ?? ""
        do {
            let data = try Data(contentsOf: url)
            return try icalParser.parse(data: data, defaultCalendarId: defaultTarget, isReadOnly: false)
        } catch {
            logError("import", "Could not read the .ics file: \(error.localizedDescription)")
            throw error
        }
    }

    /// Commits a previously parsed `.ics` calendar into either an existing calendar or a newly created one.
    /// Deduplicates events by `uid` within the destination calendar and returns the number of imported events.
    @discardableResult
    public func commitImport(
        _ parsed: ParsedICalendar,
        targetCalendarId: String?,
        newCalendarName: String?,
        newCalendarHexColor: String?
    ) -> Int {
        guard !isReadOnly else { return 0 }
        let destinationId: String

        if let trimmedName = newCalendarName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedName.isEmpty {
            let colorHex = newCalendarHexColor ?? CalendarItem.colorPalette.first?.hex ?? "#0A84FF"
            let created = CalendarItem(name: trimmedName, hexColor: colorHex, isVisible: true)
            calendars.append(created)
            destinationId = created.id
        } else if let targetCalendarId, calendars.contains(where: { $0.id == targetCalendarId }) {
            destinationId = targetCalendarId
        } else if let fallback = localCalendars.first?.id {
            destinationId = fallback
        } else {
            let created = CalendarItem(
                name: parsed.calendarName ?? "Imported Calendar",
                hexColor: newCalendarHexColor ?? "#0A84FF",
                isVisible: true
            )
            calendars.append(created)
            destinationId = created.id
        }

        var importedCount = 0
        for var event in parsed.events {
            event.calendarId = destinationId
            event.isReadOnly = false

            if let existingIndex = events.firstIndex(where: { $0.calendarId == destinationId && $0.uid == event.uid }) {
                event.id = events[existingIndex].id
                events[existingIndex] = event
            } else {
                events.append(event)
            }
            importedCount += 1
        }

        pendingImport = nil
        persist()
        let log = log
        let summary = "Imported \(importedCount) events, \(parsed.warnings.count) warnings"
        Task { await log.log(.info, "import", summary, calendarId: destinationId) }
        return importedCount
    }

    /// Subscribes to a remote iCal URL, performs an initial sync, and adds the read-only calendar and its events.
    public func subscribeToCalendar(
        urlString: String,
        name: String?,
        hexColor: String,
        refreshInterval: CalendarRefreshInterval,
        connection: SubscriptionConnection = SubscriptionConnection(),
        secrets: SubscriptionSecrets = SubscriptionSecrets(),
        calendarId: String = UUID().uuidString
    ) async throws {
        let source = try preparedSource(urlString, connection: connection, secrets: secrets)

        syncingCalendarIds.insert(calendarId)
        defer { syncingCalendarIds.remove(calendarId) }

        let parsed = try await subscriptionService.fetchCalendar(
            from: source.url.absoluteString,
            calendarId: calendarId,
            connection: source.connection,
            secrets: source.secrets
        )
        // The sheet may have been cancelled while awaiting the network.
        try Task.checkCancellation()
        try credentials.save(source.secrets, for: calendarId)

        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedName: String
        if !trimmedName.isEmpty {
            resolvedName = trimmedName
        } else if let parsedName = parsed.calendarName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !parsedName.isEmpty {
            resolvedName = parsedName
        } else {
            resolvedName = source.url.host ?? "Subscribed Calendar"
        }

        let item = CalendarItem(
            id: calendarId,
            name: resolvedName,
            hexColor: hexColor,
            isVisible: true,
            subscriptionURL: source.url.absoluteString,
            refreshInterval: refreshInterval,
            lastSyncedAt: Date(),
            lastSyncError: nil,
            connection: source.connection
        )

        calendars.append(item)
        events.append(contentsOf: parsed.events)
        lastErrorMessage = nil
        persist()
    }

    /// Saves changed settings of an existing subscription. Call `refreshSubscription` to apply them.
    public func updateSubscription(
        calendarId: String,
        urlString: String,
        name: String,
        hexColor: String,
        refreshInterval: CalendarRefreshInterval,
        connection: SubscriptionConnection,
        secrets: SubscriptionSecrets
    ) throws {
        let source = try preparedSource(urlString, connection: connection, secrets: secrets)
        guard let index = calendars.firstIndex(where: { $0.id == calendarId }) else { return }
        try credentials.save(source.secrets, for: calendarId)

        var item = calendars[index]
        if item.subscriptionURL != source.url.absoluteString {
            // Events of the previous address must not be shown under the new one.
            events.removeAll { $0.calendarId == calendarId }
            item.lastSyncedAt = nil
        }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { item.name = trimmedName }
        item.hexColor = hexColor
        item.subscriptionURL = source.url.absoluteString
        item.refreshInterval = refreshInterval
        item.connection = source.connection
        item.lastSyncError = nil
        calendars[index] = item
        lastRefreshAttempts[calendarId] = nil
        persist()
    }

    /// Downloads a feed with the given settings without saving anything.
    public func testSubscription(
        calendarId: String,
        urlString: String,
        connection: SubscriptionConnection,
        secrets: SubscriptionSecrets
    ) async throws -> FeedResult {
        let source = try preparedSource(urlString, connection: connection, secrets: secrets)
        return try await subscriptionService.fetchFeed(
            from: source.url.absoluteString,
            calendarId: calendarId,
            connection: source.connection,
            secrets: source.secrets
        )
    }

    public func subscriptionSecrets(for calendarId: String) -> SubscriptionSecrets {
        credentials.secrets(for: calendarId)
    }

    /// Refreshes a single subscribed calendar by downloading its latest `.ics` feed and replacing its events.
    /// A background refresh records a failure on the calendar only, without raising an alert.
    public func refreshSubscription(calendarId: String, isBackground: Bool = false, now: Date = Date()) async {
        guard let item = calendarItem(for: calendarId),
              let rawURL = item.subscriptionURL,
              !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }

        guard !syncingCalendarIds.contains(calendarId) else { return }
        syncingCalendarIds.insert(calendarId)
        defer { syncingCalendarIds.remove(calendarId) }
        lastRefreshAttempts[calendarId] = now

        // Settings edited while downloading make this result stale.
        func currentIndex() -> Int? {
            calendars.firstIndex {
                $0.id == calendarId && $0.subscriptionURL == rawURL && $0.connection == item.connection
            }
        }

        do {
            let parsed = try await subscriptionService.fetchCalendar(
                from: rawURL,
                calendarId: calendarId,
                connection: item.connection ?? SubscriptionConnection(),
                secrets: credentials.secrets(for: calendarId)
            )

            // Re-fetch index in case calendars mutated while awaiting network response.
            guard let updatedIndex = currentIndex() else { return }

            events.removeAll { $0.calendarId == calendarId }
            events.append(contentsOf: parsed.events)
            calendars[updatedIndex].lastSyncedAt = Date()
            calendars[updatedIndex].lastSyncError = nil
            persist()
        } catch {
            guard let updatedIndex = currentIndex() else { return }
            calendars[updatedIndex].lastSyncError = error.localizedDescription
            if !isBackground {
                lastErrorMessage = error.localizedDescription
            }
            persist()
        }
    }

    /// Refreshes all subscribed calendars.
    public func refreshAllSubscriptions() async {
        let subscribedIds = subscribedCalendars.map(\.id)
        for calendarId in subscribedIds {
            await refreshSubscription(calendarId: calendarId)
        }
    }

    /// Starts a periodic background loop that refreshes subscribed calendars whose refresh interval has elapsed.
    public func startBackgroundRefreshLoop() {
        stopBackgroundRefreshLoop()

        backgroundRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(60))
                } catch {
                    break
                }
                guard let self, !Task.isCancelled else { break }
                await self.refreshDueSubscriptions()
            }
        }
    }

    /// Cancels the periodic subscription refresh loop.
    public func stopBackgroundRefreshLoop() {
        backgroundRefreshTask?.cancel()
        backgroundRefreshTask = nil
    }

    // MARK: - Navigation API

    public func goToToday() {
        let today = calendar.startOfDay(for: Date())
        selectedDate = today
        displayedDate = today
        navigationRequest += 1
    }

    public func navigatePeriod(by delta: Int) {
        let cal = calendar
        let component: Calendar.Component
        switch viewMode {
        case .day:
            component = .day
        case .week:
            component = .weekOfYear
        case .month:
            component = .month
        case .year:
            component = .year
        }

        if let nextDate = cal.date(byAdding: component, value: delta, to: displayedDate) {
            displayedDate = cal.startOfDay(for: nextDate)
            if viewMode == .day {
                selectedDate = displayedDate
            }
            navigationRequest += 1
        }
    }

    public func selectDate(_ date: Date, switchTo mode: CalendarViewMode? = nil) {
        let normalized = calendar.startOfDay(for: date)
        selectedDate = normalized
        displayedDate = normalized
        if let mode {
            viewMode = mode
        }
        navigationRequest += 1
    }

    /// Records where the user scrolled to, without asking the views to jump.
    public func showScrolledDate(_ date: Date) {
        displayedDate = calendar.startOfDay(for: date)
        if viewMode == .day {
            selectedDate = displayedDate
        }
    }

    public func presentNewEventSheet(initialDate: Date? = nil) {
        newEventInitialDate = initialDate ?? selectedDate
        editingEvent = nil
        isPresentingNewEventSheet = true
    }

    // MARK: - Internal Helpers

    /// Refreshes the feeds whose interval has passed since the last success or attempt.
    func refreshDueSubscriptions(now: Date = Date()) async {
        let dueIds = subscribedCalendars.compactMap { item -> String? in
            guard let interval = item.refreshInterval.timeInterval else { return nil }
            if let lastTried = [item.lastSyncedAt, lastRefreshAttempts[item.id]].compactMap({ $0 }).max() {
                return now.timeIntervalSince(lastTried) >= interval ? item.id : nil
            }
            return item.id
        }

        if !dueIds.isEmpty {
            await log.log(.debug, "refresh", "Background refresh of \(dueIds.count) due subscription(s)")
        }

        for id in dueIds {
            await refreshSubscription(calendarId: id, isBackground: true, now: now)
        }
    }

    private func sortOccurrences(_ list: [EventOccurrence]) -> [EventOccurrence] {
        list.sorted { lhs, rhs in
            let lhsDay = calendar.startOfDay(for: lhs.startDate)
            let rhsDay = calendar.startOfDay(for: rhs.startDate)
            if lhsDay != rhsDay {
                return lhsDay < rhsDay
            }
            if lhs.isAllDay != rhs.isAllDay {
                return lhs.isAllDay && !rhs.isAllDay
            }
            if lhs.startDate != rhs.startDate {
                return lhs.startDate < rhs.startDate
            }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    private func isAllowedWhileReadOnly(_ deletion: PendingDeletion) -> Bool {
        if case .calendar(let item) = deletion { return item.isSubscribed }
        return false
    }

    /// Normalizes a subscription address, moving any `user:password@` out of it.
    private func preparedSource(
        _ urlString: String,
        connection: SubscriptionConnection,
        secrets: SubscriptionSecrets
    ) throws -> (url: URL, connection: SubscriptionConnection, secrets: SubscriptionSecrets) {
        let clean = SubscriptionService.extractingCredentials(from: urlString, connection: connection, secrets: secrets)
        var connection = clean.connection
        var secrets = clean.secrets
        // Only keep secrets that the chosen settings actually use.
        if connection.auth == .none { secrets.auth = "" }
        if connection.proxy == .none { secrets.proxyPassword = "" }
        connection.proxyHost = connection.proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = try SubscriptionService.normalizedURL(from: clean.url, allowInsecureHTTP: connection.allowInsecureHTTP)
        return (url, connection, secrets)
    }

    /// Older saves may hold `user:password@` inside a feed URL.
    private func moveStoredURLCredentialsToKeychain() {
        var changed = false
        for index in calendars.indices {
            guard let raw = calendars[index].subscriptionURL else { continue }
            let id = calendars[index].id
            let original = calendars[index].connection ?? SubscriptionConnection()
            let clean = SubscriptionService.extractingCredentials(
                from: raw, connection: original, secrets: credentials.secrets(for: id)
            )
            guard clean.url != raw.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
            do {
                try credentials.save(clean.secrets, for: id)
                calendars[index].subscriptionURL = clean.url
                calendars[index].connection = clean.connection
                changed = true
            } catch {
                lastErrorMessage = error.localizedDescription
            }
        }
        if changed { persist() }
    }

    private func persist() {
        if let saveBlockedMessage {
            lastErrorMessage = saveBlockedMessage
            return
        }
        let snapshot = CalendarStoreSnapshot(calendars: calendars, events: events)
        do {
            try persistence.save(snapshot)
        } catch {
            lastErrorMessage = "Could not save calendar data: \(error.localizedDescription)"
            logError("persistence", "Could not save calendar data: \(error.localizedDescription)")
        }
    }

    private func logError(_ category: String, _ message: String) {
        let log = log
        Task { await log.log(.error, category, message) }
    }

    private struct LegacySampleEventKey: Hashable {
        let calendarId: String
        let title: String
        let notes: String
    }

    private static let legacyDefaultLocalCalendarIds: Set<String> = [
        "work",
        "personal",
        "family",
        "birthdays",
        "important"
    ]

    private static let legacySampleEventKeys: Set<LegacySampleEventKey> = [
        LegacySampleEventKey(
            calendarId: "work",
            title: "Team Standup",
            notes: "Daily engineering sync and blockers check-in."
        ),
        LegacySampleEventKey(
            calendarId: "work",
            title: "Design Review",
            notes: "Review calendar typography, bilingual headers, and dark mode contrast."
        ),
        LegacySampleEventKey(
            calendarId: "personal",
            title: "Evening Run",
            notes: "Easy 8 km recovery run."
        ),
        LegacySampleEventKey(
            calendarId: "family",
            title: "Family Dinner",
            notes: "Weekend catch-up with family."
        ),
        LegacySampleEventKey(
            calendarId: "important",
            title: "Sprint Planning Deadline",
            notes: "Finalize roadmap milestones and release scope."
        ),
        LegacySampleEventKey(
            calendarId: "birthdays",
            title: "Anna's Birthday",
            notes: "Pick up flowers and birthday card."
        )
    ]

    private func loadInitialState() {
        do {
            if let snapshot = try persistence.load() {
                calendars = snapshot.calendars
                events = snapshot.events

                if snapshot.schemaVersion < CalendarStoreSnapshot.currentSchemaVersion {
                    migrateLegacyPrepopulatedLocalCalendars()
                    ensureEmbeddedHolidayCalendars()
                    persist()
                } else {
                    ensureEmbeddedHolidayCalendars()
                }
                return
            }
        } catch {
            let reason = "Could not load saved calendar data: \(error.localizedDescription)"
            logError("persistence", reason)
            do {
                let backup = try persistence.backUpUnreadableFile()
                lastErrorMessage = "\(reason)\nThe unreadable file was kept as \(backup.path)"
            } catch {
                saveBlockedMessage = "\(reason)\nThe file could not be backed up, so changes will not be saved "
                    + "until it is moved or repaired and the app is restarted: \(persistence.fileURL.path)"
                lastErrorMessage = saveBlockedMessage
            }
        }

        calendars = []
        events = []
        ensureEmbeddedHolidayCalendars()
    }

    /// Removes legacy v1 pre-populated sample events and any unused legacy default local calendars
    /// (`work`, `personal`, `family`, `birthdays`, `important`), while preserving user-created events
    /// and calendars.
    private func migrateLegacyPrepopulatedLocalCalendars() {
        events.removeAll { event in
            Self.legacySampleEventKeys.contains(
                LegacySampleEventKey(
                    calendarId: event.calendarId,
                    title: event.title,
                    notes: event.notes
                )
            )
        }

        let calendarIdsWithRemainingEvents = Set(events.map(\.calendarId))
        calendars.removeAll { item in
            Self.legacyDefaultLocalCalendarIds.contains(item.id)
                && !item.isSubscribed
                && !item.isEmbedded
                && !calendarIdsWithRemainingEvents.contains(item.id)
        }
    }

    private func ensureEmbeddedHolidayCalendars() {
        let existingIds = Set(calendars.map(\.id))
        for embedded in EmbeddedHolidaysProvider.calendars where !existingIds.contains(embedded.id) {
            calendars.append(embedded)
        }
    }
}
