import Foundation
import os

public nonisolated enum LogLevel: Int, CaseIterable, Codable, Comparable, Sendable {
    case debug, info, warning, error

    public var label: String {
        switch self {
        case .debug: return "DEBUG"
        case .info: return "INFO"
        case .warning: return "WARN"
        case .error: return "ERROR"
        }
    }

    public static func < (lhs: LogLevel, rhs: LogLevel) -> Bool { lhs.rawValue < rhs.rawValue }
}

public nonisolated struct LogEntry: Identifiable, Codable, Sendable {
    public var id = UUID()
    public var date = Date()
    public var level: LogLevel
    public var category: String
    public var calendarId: String?
    public var message: String

    public var line: String {
        "\(date.formatted(.iso8601.time(includingFractionalSeconds: true).year().month().day())) "
            + "\(level.label) [\(category)] \(message)"
    }
}

/// In-app log: mirrored to `os.Logger`, kept in memory for the viewer, and appended to a rotating file.
/// Callers must never pass secrets or header values; URLs go through `redact(url:)`.
public actor AppLog {
    public static let shared = AppLog(bookmarkDefaultsKey: AppPreferences.logFolderBookmarkKey)

    public static let fileName = "MacCalendarApp.log"
    public static let rotatedFileName = "MacCalendarApp.1.log"
    private static let memoryLimit = 5000

    public private(set) var folder: URL
    /// Set when the folder cannot be written; entries are then kept in memory only.
    public private(set) var folderError: String?

    private let maxBytes: Int
    private let bookmarkDefaultsKey: String?
    private var memory: [LogEntry] = []
    private var accessedFolder: URL?
    private var isLoaded = false

    public static var defaultFolder: URL {
        PersistenceManager().fileURL.deletingLastPathComponent()
            .appendingPathComponent("Logs", isDirectory: true)
    }

    public init(folder: URL? = nil, maxBytes: Int = 5 * 1024 * 1024, bookmarkDefaultsKey: String? = nil) {
        self.folder = folder ?? Self.defaultFolder
        self.maxBytes = maxBytes
        self.bookmarkDefaultsKey = bookmarkDefaultsKey
    }

    public func log(_ level: LogLevel, _ category: String, _ message: String, calendarId: String? = nil) {
        loadIfNeeded()
        let entry = LogEntry(level: level, category: category, calendarId: calendarId, message: message)
        let osLevel: OSLogType = level == .error ? .error : level == .debug ? .debug : .default
        Logger(subsystem: "MacCalendarApp", category: category).log(level: osLevel, "\(message, privacy: .public)")
        remember([entry])
        append(entry)
    }

    public func entries() -> [LogEntry] {
        loadIfNeeded()
        return memory
    }

    public func clear() {
        loadIfNeeded()
        memory = []
        for name in [Self.fileName, Self.rotatedFileName] {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Switches to a user-selected folder (remembered as a security-scoped bookmark), or `nil` for the default.
    public func chooseFolder(_ url: URL?) {
        loadIfNeeded()
        folderError = nil
        accessedFolder?.stopAccessingSecurityScopedResource()
        accessedFolder = nil
        folder = url ?? Self.defaultFolder

        guard let bookmarkDefaultsKey else { return }
        guard let url else {
            UserDefaults.standard.removeObject(forKey: bookmarkDefaultsKey)
            return
        }
        if url.startAccessingSecurityScopedResource() { accessedFolder = url }
        do {
            let bookmark = try url.bookmarkData(options: .withSecurityScope)
            UserDefaults.standard.set(bookmark, forKey: bookmarkDefaultsKey)
        } catch {
            folderError = "The folder is used until quit but could not be remembered: \(error.localizedDescription)"
        }
    }

    /// Strips credentials, query values, the fragment, and path segments that look like secret tokens.
    public nonisolated static func redact(url raw: String) -> String {
        guard var components = URLComponents(string: raw) else { return "<unreadable URL>" }
        components.user = nil
        components.password = nil
        components.fragment = nil
        // Secret calendar addresses (Google "private-…", Outlook published feeds) put the token in the path.
        components.path = components.path.split(separator: "/", omittingEmptySubsequences: false).map { segment in
            let name = segment as NSString
            let isSecret = segment.hasPrefix("private-") || name.deletingPathExtension.count >= 20
            guard isSecret else { return String(segment) }
            return name.pathExtension.isEmpty ? "…" : "….\(name.pathExtension)"
        }.joined(separator: "/")
        let query = components.queryItems?.map { "\($0.name)=…" }.joined(separator: "&")
        components.query = nil
        let base = (components.string ?? "<unreadable URL>").replacingOccurrences(of: "%E2%80%A6", with: "…")
        return query.map { "\(base)?\($0)" } ?? base
    }

    private func loadIfNeeded() {
        guard !isLoaded else { return }
        isLoaded = true

        if let bookmarkDefaultsKey, let bookmark = UserDefaults.standard.data(forKey: bookmarkDefaultsKey) {
            do {
                var isStale = false
                let url = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope, bookmarkDataIsStale: &isStale)
                if url.startAccessingSecurityScopedResource() { accessedFolder = url }
                folder = url
                if isStale, let fresh = try? url.bookmarkData(options: .withSecurityScope) {
                    UserDefaults.standard.set(fresh, forKey: bookmarkDefaultsKey)
                }
            } catch {
                folderError = "The chosen log folder is unavailable, using the default: \(error.localizedDescription)"
            }
        }

        let decoder = JSONDecoder()
        for name in [Self.rotatedFileName, Self.fileName] {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { continue }
            remember(data.split(separator: UInt8(ascii: "\n")).compactMap {
                try? decoder.decode(LogEntry.self, from: Data($0))
            })
        }
    }

    private func remember(_ entries: [LogEntry]) {
        memory.append(contentsOf: entries)
        if memory.count > Self.memoryLimit {
            memory.removeFirst(memory.count - Self.memoryLimit)
        }
    }

    private func append(_ entry: LogEntry) {
        let fileURL = folder.appendingPathComponent(Self.fileName)
        do {
            var line = try JSONEncoder().encode(entry)
            line.append(UInt8(ascii: "\n"))
            let files = FileManager.default
            try files.createDirectory(at: folder, withIntermediateDirectories: true)

            let size = (try? files.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
            if size > 0, size + line.count > maxBytes {
                let rotated = folder.appendingPathComponent(Self.rotatedFileName)
                try? files.removeItem(at: rotated)
                try files.moveItem(at: fileURL, to: rotated)
            }
            if !files.fileExists(atPath: fileURL.path) {
                try line.write(to: fileURL)
            } else {
                let handle = try FileHandle(forWritingTo: fileURL)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: line)
            }
            folderError = nil
        } catch {
            folderError = "Logs cannot be written to \(folder.path) and are kept in memory only: \(error.localizedDescription)"
        }
    }
}
