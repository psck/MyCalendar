import Foundation

/// Versioned persistence snapshot stored on disk for `CalendarStore`.
public nonisolated struct CalendarStoreSnapshot: Codable, Sendable {
    /// Schema v2 removes legacy v1 pre-populated local calendars and sample events.
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var calendars: [CalendarItem]
    public var events: [CalendarEvent]

    public init(
        schemaVersion: Int = CalendarStoreSnapshot.currentSchemaVersion,
        calendars: [CalendarItem],
        events: [CalendarEvent]
    ) {
        self.schemaVersion = schemaVersion
        self.calendars = calendars
        self.events = events
    }
}

/// Manages atomic JSON persistence of calendars and events under Application Support.
public nonisolated struct PersistenceManager: Sendable {
    public let fileURL: URL

    /// Creates a persistence manager backed by `fileURL`, defaulting to
    /// `~/Library/Application Support/MacCalendarApp/calendar-store.json`.
    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let baseDirectory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
            self.fileURL = baseDirectory
                .appendingPathComponent("MacCalendarApp", isDirectory: true)
                .appendingPathComponent("calendar-store.json", isDirectory: false)
        }
    }

    /// Loads the stored snapshot from disk, or returns `nil` when no snapshot exists yet.
    public func load() throws -> CalendarStoreSnapshot? {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(CalendarStoreSnapshot.self, from: data)
    }

    /// Moves a snapshot that failed to load to a unique name so a later save cannot overwrite it.
    public func backUpUnreadableFile() throws -> URL {
        let backupURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("calendar-store.unreadable-\(UUID().uuidString).json", isDirectory: false)
        try FileManager.default.moveItem(at: fileURL, to: backupURL)
        return backupURL
    }

    /// Atomically persists `snapshot` to disk, creating intermediate directories as needed.
    public func save(_ snapshot: CalendarStoreSnapshot) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601

        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: [.atomic])
    }
}
