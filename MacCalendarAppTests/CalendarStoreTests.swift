import AppKit
import Foundation
import Testing
@testable import MacCalendarApp

private actor RequestRecorder {
    private(set) var urls: [URL] = []
    private(set) var ranOnMainThread = false

    func record(_ url: URL, onMainThread: Bool) {
        urls.append(url)
        ranOnMainThread = ranOnMainThread || onMainThread
    }
}

private actor MockFeedProvider {
    private var payload: String

    init(payload: String) {
        self.payload = payload
    }

    func setPayload(_ newPayload: String) {
        payload = newPayload
    }

    func currentData() -> Data {
        Data(payload.utf8)
    }
}

@Suite("CalendarStore Tests")
@MainActor
struct CalendarStoreTests {
    @MainActor
    private struct IsolatedEnvironment {
        let tempDir: URL
        let fileURL: URL
        let suiteName: String
        let userDefaults: UserDefaults
        let credentials = CredentialStore.inMemory()

        init() {
            let id = UUID().uuidString
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("MacCalendarAppTests-\(id)", isDirectory: true)
            self.tempDir = dir
            self.fileURL = dir.appendingPathComponent("calendar-store.json", isDirectory: false)
            self.suiteName = "MacCalendarAppTests.\(id)"
            self.userDefaults = UserDefaults(suiteName: suiteName)!
            // Most tests edit; the read-only default has its own test.
            userDefaults.set(false, forKey: AppPreferences.readOnlyKey)
        }

        private static let testLocalCalendars: [CalendarItem] = [
            CalendarItem(id: "work", name: "Work", hexColor: "#0A84FF"),
            CalendarItem(id: "personal", name: "Personal", hexColor: "#30D158"),
            CalendarItem(id: "family", name: "Family", hexColor: "#FF9F0A")
        ]

        func makeStore(
            subscriptionService: SubscriptionService = SubscriptionService(),
            seedTestLocalCalendars: Bool = true
        ) -> CalendarStore {
            let store = CalendarStore(
                persistence: PersistenceManager(fileURL: fileURL),
                subscriptionService: subscriptionService,
                userDefaults: userDefaults,
                credentials: credentials,
                log: AppLog(folder: tempDir.appendingPathComponent("Logs", isDirectory: true))
            )
            if seedTestLocalCalendars && store.localCalendars.isEmpty {
                for item in Self.testLocalCalendars {
                    store.addCalendar(item)
                }
            }
            return store
        }

        func cleanup() {
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeLocalDate(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) -> Date {
        let cal = BilingualDateFormatter.makeMondayFirstCalendar()
        return cal.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        )!
    }

    @Test("Event CRUD persists and reloads cleanly across CalendarStore instances")
    func eventCRUDAndPersistenceRoundTrip() throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        #expect(store.events.isEmpty)

        var event = CalendarEvent(
            id: "evt-1",
            uid: "uid-evt-1",
            title: "Architecture Sync",
            startDate: makeLocalDate(year: 2026, month: 11, day: 18, hour: 10),
            endDate: makeLocalDate(year: 2026, month: 11, day: 18, hour: 11),
            location: "Room 401",
            notes: "Initial notes",
            calendarId: "work"
        )
        store.addEvent(event)
        #expect(store.events.count == 1)

        // Update event
        event.title = "Architecture Sync (Updated)"
        event.location = "Room 502"
        event.notes = "Updated notes"
        store.updateEvent(event)
        #expect(store.events.count == 1)
        #expect(store.events.first?.title == "Architecture Sync (Updated)")

        // Reload from the exact same persistence fileURL
        let reloadedStore = env.makeStore()
        #expect(reloadedStore.events.count == 1)
        let persisted = try #require(reloadedStore.events.first)
        #expect(persisted.id == "evt-1")
        #expect(persisted.title == "Architecture Sync (Updated)")
        #expect(persisted.location == "Room 502")
        #expect(persisted.notes == "Updated notes")

        // Delete event and verify deletion persists on reload
        reloadedStore.deleteEvent(id: "evt-1")
        #expect(reloadedStore.events.isEmpty)

        let afterDeleteStore = env.makeStore()
        #expect(afterDeleteStore.events.isEmpty)
    }

    @Test("Read-only mode blocks event, invite and calendar changes and persists")
    func readOnlyModeBlocksModifications() async throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        let event = CalendarEvent(
            id: "evt-ro",
            uid: "uid-ro",
            title: "Original",
            startDate: makeLocalDate(year: 2026, month: 11, day: 19, hour: 10),
            endDate: makeLocalDate(year: 2026, month: 11, day: 19, hour: 11),
            calendarId: "work"
        )
        store.addEvent(event)
        let calendarsBefore = store.calendars

        store.editingEvent = event
        store.isReadOnly = true
        #expect(store.editingEvent == nil)

        var changed = event
        changed.title = "Changed"
        store.updateEvent(changed)
        store.addEvent(
            CalendarEvent(title: "New", startDate: event.startDate, endDate: event.endDate, calendarId: "work")
        )
        store.deleteEvent(id: event.id)
        store.addCalendar(CalendarItem(id: "new", name: "New", hexColor: "#0A84FF"))
        store.updateCalendar(CalendarItem(id: "work", name: "Renamed", hexColor: "#0A84FF"))
        store.deleteCalendar(id: "work")

        let invite = [
            "BEGIN:VCALENDAR", "BEGIN:VEVENT", "UID:invite", "DTSTART:20261120T100000Z",
            "SUMMARY:Invite", "END:VEVENT", "END:VCALENDAR"
        ].joined(separator: "\r\n")
        let parsed = try ICalParser().parse(data: Data(invite.utf8), defaultCalendarId: "work", isReadOnly: false)
        #expect(parsed.events.count == 1)
        #expect(
            store.commitImport(parsed, targetCalendarId: "work", newCalendarName: nil, newCalendarHexColor: nil) == 0
        )
        store.presentNewEventSheet()
        store.editingEvent = event
        #expect(!store.isPresentingNewEventSheet)
        #expect(store.editingEvent == nil)

        let reloaded = env.makeStore()
        #expect(reloaded.isReadOnly)
        #expect(reloaded.events.map(\.title) == ["Original"])
        #expect(reloaded.calendars.map(\.name) == calendarsBefore.map(\.name))

        reloaded.isReadOnly = false
        reloaded.deleteEvent(id: event.id)
        #expect(reloaded.events.isEmpty)
    }

    @Test("A fresh store is read-only, yet subscriptions can be added, changed and removed with secrets kept out of JSON")
    func readOnlyByDefaultStillManagesSubscriptions() async throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }
        env.userDefaults.removeObject(forKey: AppPreferences.readOnlyKey)

        let service = recordingService(RequestRecorder())
        let store = env.makeStore(subscriptionService: service, seedTestLocalCalendars: false)
        #expect(store.isReadOnly)

        try await store.subscribeToCalendar(
            urlString: "https://alice:s3cret@mock.local/a.ics",
            name: "Feed", hexColor: "#0A84FF", refreshInterval: .manual, calendarId: "feed"
        )
        let item = try #require(store.calendarItem(for: "feed"))
        #expect(item.subscriptionURL == "https://mock.local/a.ics")
        #expect(item.connection?.auth == .password)
        #expect(item.connection?.username == "alice")
        #expect(env.credentials.secrets(for: "feed").auth == "s3cret")
        #expect(try !String(contentsOf: env.fileURL, encoding: .utf8).contains("s3cret"))

        var connection = try #require(item.connection)
        connection.auth = .bearer
        try store.updateSubscription(
            calendarId: "feed", urlString: "https://mock.local/b.ics", name: "Renamed", hexColor: "#0A84FF",
            refreshInterval: .daily, connection: connection, secrets: SubscriptionSecrets(auth: "tok")
        )
        #expect(store.calendarItem(for: "feed")?.name == "Renamed")
        #expect(store.events.isEmpty)
        #expect(env.credentials.secrets(for: "feed").auth == "tok")

        store.pendingDeletion = .calendar(try #require(store.calendarItem(for: "feed")))
        #expect(store.pendingDeletion != nil)
        store.delete(try #require(store.pendingDeletion))
        #expect(store.calendarItem(for: "feed") == nil)
        #expect(env.credentials.secrets(for: "feed") == SubscriptionSecrets())

        env.userDefaults.set(false, forKey: AppPreferences.readOnlyKey)
        #expect(!env.makeStore(seedTestLocalCalendars: false).isReadOnly)
    }

    @Test("A password stored inside an old feed URL moves to the keychain on launch")
    func storedURLCredentialsAreMoved() throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        try PersistenceManager(fileURL: env.fileURL).save(CalendarStoreSnapshot(
            calendars: [CalendarItem(id: "old", name: "Old", hexColor: "#0A84FF", subscriptionURL: "https://bob:pw@mock.local/a.ics")],
            events: []
        ))
        let store = env.makeStore(seedTestLocalCalendars: false)

        #expect(store.calendarItem(for: "old")?.subscriptionURL == "https://mock.local/a.ics")
        #expect(env.credentials.secrets(for: "old").auth == "pw")
    }

    @Test("Calendar visibility toggles filter returned occurrences")
    func calendarVisibilityFiltering() {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        let day = makeLocalDate(year: 2026, month: 11, day: 19, hour: 0)

        store.addEvent(
            CalendarEvent(
                title: "Work Meeting",
                startDate: makeLocalDate(year: 2026, month: 11, day: 19, hour: 10),
                endDate: makeLocalDate(year: 2026, month: 11, day: 19, hour: 11),
                calendarId: "work"
            )
        )
        store.addEvent(
            CalendarEvent(
                title: "Personal Errand",
                startDate: makeLocalDate(year: 2026, month: 11, day: 19, hour: 14),
                endDate: makeLocalDate(year: 2026, month: 11, day: 19, hour: 15),
                calendarId: "personal"
            )
        )

        #expect(store.occurrences(on: day).count == 2)

        store.toggleCalendarVisibility(id: "work")
        let visibleAfterHide = store.occurrences(on: day)
        #expect(visibleAfterHide.count == 1)
        #expect(visibleAfterHide.first?.title == "Personal Errand")

        store.toggleCalendarVisibility(id: "work")
        #expect(store.occurrences(on: day).count == 2)
    }

    @Test("commitImport creates a new calendar and deduplicates by UID when merging into an existing calendar")
    func commitImportNewCalendarAndUIDDeduplication() throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        let start1 = makeLocalDate(year: 2026, month: 11, day: 20, hour: 9)
        let end1 = makeLocalDate(year: 2026, month: 11, day: 20, hour: 10)
        let start2 = makeLocalDate(year: 2026, month: 11, day: 21, hour: 11)
        let end2 = makeLocalDate(year: 2026, month: 11, day: 21, hour: 12)

        // 1. Import into a brand new calendar
        let firstImport = ParsedICalendar(
            calendarName: "Team Milestones",
            events: [
                CalendarEvent(uid: "uid-new-1", title: "Alpha Release", startDate: start1, endDate: end1, isReadOnly: true)
            ]
        )
        let createdCount = store.commitImport(
            firstImport,
            targetCalendarId: nil,
            newCalendarName: "Imported Releases",
            newCalendarHexColor: "#FF9F0A"
        )
        #expect(createdCount == 1)
        let createdCal = try #require(store.calendars.first { $0.name == "Imported Releases" })
        #expect(createdCal.hexColor == "#FF9F0A")
        let importedEvent = try #require(store.events.first { $0.uid == "uid-new-1" })
        #expect(importedEvent.calendarId == createdCal.id)
        #expect(importedEvent.isReadOnly == false)

        // 2. Merge into existing "work" calendar and re-import same UID to verify deduplication
        let batchA = ParsedICalendar(
            events: [
                CalendarEvent(uid: "shared-uid-1", title: "Original Title", startDate: start1, endDate: end1),
                CalendarEvent(uid: "shared-uid-2", title: "Second Event", startDate: start2, endDate: end2)
            ]
        )
        let countA = store.commitImport(
            batchA,
            targetCalendarId: "work",
            newCalendarName: nil,
            newCalendarHexColor: nil
        )
        #expect(countA == 2)
        let originalId = try #require(store.events.first { $0.calendarId == "work" && $0.uid == "shared-uid-1" }?.id)

        let batchB = ParsedICalendar(
            events: [
                CalendarEvent(uid: "shared-uid-1", title: "Updated Title", startDate: start1, endDate: end1),
                CalendarEvent(uid: "shared-uid-3", title: "Third Event", startDate: start2, endDate: end2)
            ]
        )
        let countB = store.commitImport(
            batchB,
            targetCalendarId: "work",
            newCalendarName: nil,
            newCalendarHexColor: nil
        )
        #expect(countB == 2)

        let workEvents = store.events.filter { $0.calendarId == "work" }
        #expect(workEvents.count == 3)
        let updated = try #require(workEvents.first { $0.uid == "shared-uid-1" })
        #expect(updated.title == "Updated Title")
        #expect(updated.id == originalId)
    }

    @Test("SubscriptionService.normalizedURL rewrites webcal:// to https:// and rejects unsupported schemes")
    func subscriptionURLNormalization() throws {
        let webcal = try SubscriptionService.normalizedURL(from: "  webcal://example.com/holidays.ics  ")
        #expect(webcal.absoluteString == "https://example.com/holidays.ics")

        let webcals = try SubscriptionService.normalizedURL(from: "webcals://calendar.example.org/feed.ics")
        #expect(webcals.absoluteString == "https://calendar.example.org/feed.ics")

        let https = try SubscriptionService.normalizedURL(from: "https://example.com/work.ics")
        #expect(https.absoluteString == "https://example.com/work.ics")

        let http = try SubscriptionService.normalizedURL(from: "HTTP://example.com:80/work.ics?key=1")
        #expect(http.absoluteString == "https://example.com/work.ics?key=1")

        let customPort = try SubscriptionService.normalizedURL(from: "http://example.com:8443/work.ics")
        #expect(customPort.absoluteString == "https://example.com:8443/work.ics")

        let fileErr = #expect(throws: SubscriptionError.self) {
            try SubscriptionService.normalizedURL(from: "file:///etc/passwd")
        }
        if case .unsupportedScheme = fileErr {
            // Expected
        } else {
            Issue.record("Expected unsupportedScheme for file://, got \(String(describing: fileErr))")
        }

        let ftpErr = #expect(throws: SubscriptionError.self) {
            try SubscriptionService.normalizedURL(from: "ftp://example.com/cal.ics")
        }
        if case .unsupportedScheme = ftpErr {
            // Expected
        } else {
            Issue.record("Expected unsupportedScheme for ftp://, got \(String(describing: ftpErr))")
        }

        let emptyErr = #expect(throws: SubscriptionError.self) {
            try SubscriptionService.normalizedURL(from: "   ")
        }
        if case .invalidURL = emptyErr {
            // Expected
        } else {
            Issue.record("Expected invalidURL for blank string, got \(String(describing: emptyErr))")
        }
    }

    @Test("subscribeToCalendar and refreshSubscription add and cleanly replace read-only events")
    func subscribeAndRefreshWithMockedService() async throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let initialICS = """
        BEGIN:VCALENDAR
        VERSION:2.0
        X-WR-CALNAME:Polish Holidays
        BEGIN:VEVENT
        UID:holiday-1
        DTSTART;VALUE=DATE:20261111
        DTEND;VALUE=DATE:20261112
        SUMMARY:Święto Niepodległości
        END:VEVENT
        END:VCALENDAR
        """

        let updatedICS = """
        BEGIN:VCALENDAR
        VERSION:2.0
        X-WR-CALNAME:Polish Holidays
        BEGIN:VEVENT
        UID:holiday-2
        DTSTART;VALUE=DATE:20261225
        DTEND;VALUE=DATE:20261226
        SUMMARY:Boże Narodzenie
        END:VEVENT
        BEGIN:VEVENT
        UID:holiday-3
        DTSTART;VALUE=DATE:20261226
        DTEND;VALUE=DATE:20261227
        SUMMARY:Drugi dzień Świąt
        END:VEVENT
        END:VCALENDAR
        """

        let mockFeed = MockFeedProvider(payload: initialICS)
        let mockService = SubscriptionService(dataLoader: { request in
            let data = await mockFeed.currentData()
            let response = HTTPURLResponse(
                url: request.urlRequest.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/calendar; charset=utf-8"]
            )!
            return (data, response)
        }, log: Self.testLog)

        let store = env.makeStore(subscriptionService: mockService)

        try await store.subscribeToCalendar(
            urlString: "webcal://mock.local/polish-holidays.ics",
            name: nil,
            hexColor: "#FF453A",
            refreshInterval: .hourly
        )

        let subscribedCal = try #require(store.subscribedCalendars.first)
        #expect(subscribedCal.name == "Polish Holidays")
        #expect(subscribedCal.subscriptionURL == "https://mock.local/polish-holidays.ics")
        #expect(subscribedCal.lastSyncedAt != nil)
        #expect(subscribedCal.lastSyncError == nil)

        let initialEvents = store.events.filter { $0.calendarId == subscribedCal.id }
        #expect(initialEvents.count == 1)
        #expect(initialEvents.first?.title == "Święto Niepodległości")
        #expect(initialEvents.first?.isReadOnly == true)

        // Update remote feed and refresh subscription
        await mockFeed.setPayload(updatedICS)
        await store.refreshSubscription(calendarId: subscribedCal.id)

        let refreshedEvents = store.events.filter { $0.calendarId == subscribedCal.id }
        #expect(refreshedEvents.count == 2)
        let allReadOnly = refreshedEvents.allSatisfy(\.isReadOnly)
        #expect(allReadOnly)
        #expect(!refreshedEvents.contains { $0.uid == "holiday-1" })
        #expect(Set(refreshedEvents.map(\.uid)) == Set(["holiday-2", "holiday-3"]))
        #expect(store.calendarItem(for: subscribedCal.id)?.lastSyncError == nil)
    }

    private static let testLog = AppLog(
        folder: FileManager.default.temporaryDirectory.appendingPathComponent("MacCalendarAppTests-Logs", isDirectory: true)
    )

    private static let duplicateUIDFeed = [
        "BEGIN:VCALENDAR",
        "BEGIN:VEVENT", "UID:dup", "DTSTART:20261201T100000Z", "SUMMARY:Old", "END:VEVENT",
        "BEGIN:VEVENT", "UID:dup", "DTSTART:20261201T110000Z", "SUMMARY:New", "END:VEVENT",
        "END:VCALENDAR"
    ].joined(separator: "\r\n")

    private func recordingService(_ recorder: RequestRecorder, statusCode: Int = 200) -> SubscriptionService {
        let payload = Data(Self.duplicateUIDFeed.utf8)
        return SubscriptionService(dataLoader: { request in
            let url = request.urlRequest.url!
            await recorder.record(url, onMainThread: pthread_main_np() != 0)
            let response = HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: nil)!
            return (payload, response)
        }, log: Self.testLog)
    }

    @Test("A stored http feed is fetched over https, off the main thread, with stable deduplicated events")
    func storedHTTPSubscriptionRefresh() async throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let recorder = RequestRecorder()
        let store = env.makeStore(subscriptionService: recordingService(recorder))
        store.addCalendar(
            CalendarItem(id: "feed", name: "Feed", hexColor: "#0A84FF", subscriptionURL: "http://mock.local/a.ics")
        )

        await store.refreshSubscription(calendarId: "feed")
        let first = store.events
        await store.refreshSubscription(calendarId: "feed")

        #expect(first.map(\.title) == ["New"])
        #expect(store.events.map(\.id) == first.map(\.id))
        let urls = await recorder.urls
        #expect(urls.map(\.absoluteString) == Array(repeating: "https://mock.local/a.ics", count: 2))
        let ranOnMainThread = await recorder.ranOnMainThread
        #expect(!ranOnMainThread)
    }

    @Test("A failed feed waits a full interval and only a manual refresh raises an alert")
    func failedSubscriptionBackoff() async {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let recorder = RequestRecorder()
        let store = env.makeStore(subscriptionService: recordingService(recorder, statusCode: 500))
        let now = makeLocalDate(year: 2026, month: 11, day: 20, hour: 12)
        store.addCalendar(
            CalendarItem(
                id: "feed",
                name: "Feed",
                hexColor: "#0A84FF",
                subscriptionURL: "https://mock.local/a.ics",
                refreshInterval: .hourly,
                lastSyncedAt: now.addingTimeInterval(-7200)
            )
        )

        for offset in [0.0, 60, 3599] {
            await store.refreshDueSubscriptions(now: now.addingTimeInterval(offset))
        }
        var requests = await recorder.urls.count
        #expect(requests == 1)
        #expect(store.lastErrorMessage == nil)
        #expect(store.calendarItem(for: "feed")?.lastSyncError != nil)

        await store.refreshDueSubscriptions(now: now.addingTimeInterval(3600))
        requests = await recorder.urls.count
        #expect(requests == 2)
        #expect(store.lastErrorMessage == nil)

        await store.refreshSubscription(calendarId: "feed")
        requests = await recorder.urls.count
        #expect(requests == 3)
        #expect(store.lastErrorMessage != nil)
    }

    @Test("An unreadable save file is backed up before anything can save over it", arguments: [false, true])
    func unreadableSaveFileIsBackedUp(isReadOnly: Bool) throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let broken = Data("{ not json".utf8)
        try FileManager.default.createDirectory(at: env.tempDir, withIntermediateDirectories: true)
        try broken.write(to: env.fileURL)
        env.userDefaults.set(isReadOnly, forKey: AppPreferences.readOnlyKey)

        let store = env.makeStore(seedTestLocalCalendars: false)
        // A visibility toggle saves in both modes.
        store.toggleCalendarVisibility(id: EmbeddedHolidaysProvider.polandCalendarId)

        let backups = try FileManager.default.contentsOfDirectory(atPath: env.tempDir.path)
            .filter { $0.hasPrefix("calendar-store.unreadable-") }
        #expect(backups.count == 1)
        let backupName = try #require(backups.first)
        #expect(try Data(contentsOf: env.tempDir.appendingPathComponent(backupName)) == broken)
        #expect(store.lastErrorMessage?.contains(backupName) == true)
        #expect(try PersistenceManager(fileURL: env.fileURL).load() != nil)
    }

    @Test("An unreadable save file that cannot be backed up is never overwritten")
    func unreadableSaveFileWithoutBackupIsKept() throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let broken = Data("{ not json".utf8)
        let files = FileManager.default
        try files.createDirectory(at: env.tempDir, withIntermediateDirectories: true)
        try broken.write(to: env.fileURL)

        // A non-writable directory makes the backup move fail.
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: env.tempDir.path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: env.tempDir.path) }
        let store = env.makeStore(seedTestLocalCalendars: false)
        #expect(store.lastErrorMessage?.contains("could not be backed up") == true)

        // Writing would succeed again now, so only the store's own guard protects the file.
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: env.tempDir.path)
        store.lastErrorMessage = nil
        store.addCalendar(CalendarItem(id: "new", name: "New", hexColor: "#0A84FF"))

        #expect(try Data(contentsOf: env.fileURL) == broken)
        #expect(store.lastErrorMessage?.contains("could not be backed up") == true)
    }

    @Test("searchResults lists matches from the displayed day first, then older ones newest first")
    func searchResultsOrdering() {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        // The "today" match starts before the displayed time but on the displayed day.
        store.displayedDate = makeLocalDate(year: 2026, month: 11, day: 20, hour: 15)
        for (title, month, day) in [("old", 3, 1), ("later", 12, 5), ("recent", 11, 19), ("today", 11, 20)] {
            store.addEvent(
                CalendarEvent(
                    title: "Sync \(title)",
                    startDate: makeLocalDate(year: 2026, month: month, day: day, hour: 9),
                    endDate: makeLocalDate(year: 2026, month: month, day: day, hour: 10),
                    calendarId: "work"
                )
            )
        }
        store.searchQuery = "sync"

        #expect(store.searchResults.map(\.title) == ["Sync today", "Sync later", "Sync recent", "Sync old"])
    }

    @Test("Layout and hour line interval are persisted and day number size follows the layout")
    func layoutPreferences() {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        #expect(store.layoutDensity == .compact)
        #expect(store.dayFontSize == AppPreferences.defaultDayFontSize * LayoutDensity.compact.scale)
        #expect(store.hourLineInterval == 2)
        #expect(!store.showDayAgenda)

        store.showDayAgenda = true
        store.hourLineInterval = 5
        #expect(store.hourLineInterval == 2)

        store.layoutDensity = .large
        store.hourLineInterval = 0

        let reloaded = env.makeStore()
        #expect(reloaded.layoutDensity == .large)
        #expect(reloaded.dayFontSize == AppPreferences.defaultDayFontSize * LayoutDensity.large.scale)
        #expect(reloaded.hourLineInterval == 0)
        #expect(reloaded.showDayAgenda)

        let emphasized = (0..<24).filter { AppPreferences.isEmphasizedHour($0, interval: 2) }
        #expect(emphasized == Array(stride(from: 0, to: 24, by: 2)))
        #expect(!AppPreferences.isEmphasizedHour(8, interval: 0))
    }

    @Test("goToToday brings both the main view and a browsed mini month back to today")
    func goToTodayResetsMiniMonth() {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        let today = store.calendar.startOfDay(for: Date())
        // The main view is already on today; only the mini month has been browsed away.
        store.miniMonthDate = makeLocalDate(year: 2001, month: 3, day: 1, hour: 0)
        store.goToToday()
        #expect(store.displayedDate == today)
        #expect(store.miniMonthDate == today)

        store.selectDate(makeLocalDate(year: 2030, month: 5, day: 7, hour: 0))
        #expect(store.miniMonthDate == store.displayedDate)
    }

    @Test("searchResults matches title, location, and notes across visible calendars")
    func searchResultsFiltering() {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore()
        let baseDate = makeLocalDate(year: 2026, month: 11, day: 20, hour: 0)
        store.displayedDate = baseDate

        store.addEvent(
            CalendarEvent(
                title: "Design Critique",
                startDate: makeLocalDate(year: 2026, month: 11, day: 20, hour: 10),
                endDate: makeLocalDate(year: 2026, month: 11, day: 20, hour: 11),
                location: "Warsaw Office",
                notes: "Typography review",
                calendarId: "work"
            )
        )
        store.addEvent(
            CalendarEvent(
                title: "Dentist Appointment",
                startDate: makeLocalDate(year: 2026, month: 11, day: 21, hour: 14),
                endDate: makeLocalDate(year: 2026, month: 11, day: 21, hour: 15),
                location: "Krakow Clinic",
                notes: "Bring X-ray results",
                calendarId: "personal"
            )
        )
        store.addEvent(
            CalendarEvent(
                title: "Hidden Design Sync",
                startDate: makeLocalDate(year: 2026, month: 11, day: 22, hour: 9),
                endDate: makeLocalDate(year: 2026, month: 11, day: 22, hour: 10),
                calendarId: "family"
            )
        )
        store.toggleCalendarVisibility(id: "family")

        // Empty query returns no results
        store.searchQuery = "   "
        #expect(store.searchResults.isEmpty)

        // Title match (hidden calendar excluded)
        store.searchQuery = "design"
        #expect(store.searchResults.count == 1)
        #expect(store.searchResults.first?.title == "Design Critique")

        // Location match
        store.searchQuery = "krakow"
        #expect(store.searchResults.count == 1)
        #expect(store.searchResults.first?.title == "Dentist Appointment")

        // Notes match
        store.searchQuery = "X-RAY"
        #expect(store.searchResults.count == 1)
        #expect(store.searchResults.first?.title == "Dentist Appointment")
    }

    @Test("Fresh CalendarStore does not add default local calendars")
    func freshStoreHasNoDefaultLocalCalendars() {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let store = env.makeStore(seedTestLocalCalendars: false)
        #expect(store.localCalendars.isEmpty)
        #expect(store.embeddedCalendars.count == 4)
        #expect(store.events.isEmpty)
    }

    @Test("Legacy v1 snapshot migrates away pre-populated local calendars and sample events")
    func migratesLegacyV1PrepopulatedCalendarsAndSampleEvents() throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let persistence = PersistenceManager(fileURL: env.fileURL)
        let legacySnapshot = CalendarStoreSnapshot(
            schemaVersion: 1,
            calendars: [
                CalendarItem(id: "work", name: "Work", hexColor: "#0A84FF", isVisible: false),
                CalendarItem(id: "personal", name: "Personal", hexColor: "#30D158", isVisible: false),
                CalendarItem(id: "family", name: "Family", hexColor: "#FF9F0A", isVisible: false),
                CalendarItem(id: "birthdays", name: "Birthdays", hexColor: "#BF5AF2", isVisible: false),
                CalendarItem(id: "important", name: "Important", hexColor: "#FF453A", isVisible: false),
                CalendarItem(id: EmbeddedHolidaysProvider.polandCalendarId, name: "Poland Bank Holidays", hexColor: "#FF375F", isVisible: true),
                CalendarItem(id: EmbeddedHolidaysProvider.ukCalendarId, name: "UK Bank Holidays", hexColor: "#5E5CE6", isVisible: false)
            ],
            events: [
                CalendarEvent(
                    title: "Team Standup",
                    startDate: makeLocalDate(year: 2026, month: 11, day: 23, hour: 9, minute: 30),
                    endDate: makeLocalDate(year: 2026, month: 11, day: 23, hour: 10),
                    notes: "Daily engineering sync and blockers check-in.",
                    calendarId: "work"
                ),
                CalendarEvent(
                    title: "Evening Run",
                    startDate: makeLocalDate(year: 2026, month: 11, day: 28, hour: 18),
                    endDate: makeLocalDate(year: 2026, month: 11, day: 28, hour: 19),
                    notes: "Easy 8 km recovery run.",
                    calendarId: "personal"
                )
            ]
        )
        try persistence.save(legacySnapshot)

        let store = env.makeStore(seedTestLocalCalendars: false)
        #expect(store.localCalendars.isEmpty)
        #expect(store.events.isEmpty)
        #expect(store.embeddedCalendars.count == 4)
        #expect(store.calendarItem(for: EmbeddedHolidaysProvider.polandCalendarId)?.isVisible == true)
        #expect(store.calendarItem(for: EmbeddedHolidaysProvider.ukCalendarId)?.isVisible == false)

        let persisted = try #require(try persistence.load())
        #expect(persisted.schemaVersion == CalendarStoreSnapshot.currentSchemaVersion)
        #expect(persisted.events.isEmpty)
        #expect(persisted.calendars.allSatisfy { $0.isEmbedded })
    }

    @Test("Legacy v1 migration preserves user-created calendars and events")
    func legacyV1MigrationPreservesUserData() throws {
        let env = IsolatedEnvironment()
        defer { env.cleanup() }

        let persistence = PersistenceManager(fileURL: env.fileURL)
        let customCalendar = CalendarItem(id: "custom-cal-1", name: "My Schedule", hexColor: "#30D158")
        let legacySnapshot = CalendarStoreSnapshot(
            schemaVersion: 1,
            calendars: [
                CalendarItem(id: "work", name: "Work", hexColor: "#0A84FF"),
                CalendarItem(id: "personal", name: "Personal", hexColor: "#30D158"),
                customCalendar
            ],
            events: [
                CalendarEvent(
                    title: "Design Review",
                    startDate: makeLocalDate(year: 2026, month: 11, day: 28, hour: 11),
                    endDate: makeLocalDate(year: 2026, month: 11, day: 28, hour: 12),
                    notes: "Review calendar typography, bilingual headers, and dark mode contrast.",
                    calendarId: "work"
                ),
                CalendarEvent(
                    title: "Client Demo",
                    startDate: makeLocalDate(year: 2026, month: 11, day: 29, hour: 14),
                    endDate: makeLocalDate(year: 2026, month: 11, day: 29, hour: 15),
                    notes: "User-created event",
                    calendarId: "work"
                )
            ]
        )
        try persistence.save(legacySnapshot)

        let store = env.makeStore(seedTestLocalCalendars: false)
        #expect(Set(store.localCalendars.map(\.id)) == Set(["work", "custom-cal-1"]))
        #expect(store.events.count == 1)
        #expect(store.events.first?.title == "Client Demo")
    }

    @Test("AppDelegate.isEligibleMainWindow rejects non-keyable windows and panels")
    func mainWindowEligibilityFiltering() {
        final class NonKeyableWindow: NSWindow {
            override var canBecomeMain: Bool { true }
            override var canBecomeKey: Bool { false }
        }

        let nonKeyable = NonKeyableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        #expect(AppDelegate.isEligibleMainWindow(nonKeyable) == false)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.titled, .utilityWindow],
            backing: .buffered,
            defer: true
        )
        #expect(AppDelegate.isEligibleMainWindow(panel) == false)

        let borderless = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
        )
        #expect(AppDelegate.isEligibleMainWindow(borderless) == false)

        let standardWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: true
        )
        #expect(AppDelegate.isEligibleMainWindow(standardWindow) == true)
    }
}
