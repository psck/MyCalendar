import Foundation

/// Errors thrown when normalizing, fetching, or parsing a remote iCalendar subscription.
public nonisolated enum SubscriptionError: LocalizedError, Sendable {
    case invalidURL
    case unsupportedScheme
    case httpError(Int)
    case networkError(String)
    case parseError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Please enter a valid calendar subscription URL."
        case .unsupportedScheme:
            return "Only https://, webcal://, and webcals:// calendar URLs are supported (http:// is upgraded to https://)."
        case .httpError(let statusCode):
            return "The calendar server responded with HTTP status \(statusCode)."
        case .networkError(let details):
            return "Failed to download the calendar feed: \(details)"
        case .parseError(let details):
            return "The downloaded feed could not be parsed as an iCalendar: \(details)"
        }
    }
}

/// Fetches and parses remote read-only iCalendar feeds over HTTPS (including `webcal://` URLs).
public nonisolated struct SubscriptionService: Sendable {
    public typealias DataLoader = @Sendable (URL) async throws -> (Data, URLResponse)

    private let dataLoader: DataLoader
    private let parser: ICalParser

    /// Normalizes a user-provided subscription string by trimming whitespace, converting
    /// `webcal://`, `webcals://` and `http://` to `https://`, and verifying the scheme and host.
    public static func normalizedURL(from raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SubscriptionError.invalidURL
        }

        let lowered = trimmed.lowercased()
        let rewritten: String
        if lowered.hasPrefix("webcals://") {
            rewritten = "https://" + String(trimmed.dropFirst("webcals://".count))
        } else if lowered.hasPrefix("webcal://") {
            rewritten = "https://" + String(trimmed.dropFirst("webcal://".count))
        } else {
            rewritten = trimmed
        }

        guard var components = URLComponents(string: rewritten),
              let scheme = components.scheme?.lowercased() else {
            throw SubscriptionError.invalidURL
        }

        guard scheme == "http" || scheme == "https" else {
            throw SubscriptionError.unsupportedScheme
        }

        // App Transport Security blocks plain HTTP.
        if scheme == "http" {
            components.scheme = "https"
            if components.port == 80 { components.port = nil }
        }

        guard let host = components.host, !host.isEmpty, let url = components.url else {
            throw SubscriptionError.invalidURL
        }

        return url
    }

    public init(dataLoader: (@Sendable (URL) async throws -> (Data, URLResponse))? = nil) {
        if let dataLoader {
            self.dataLoader = dataLoader
        } else {
            self.dataLoader = { url in
                var request = URLRequest(url: url)
                request.cachePolicy = .reloadIgnoringLocalCacheData
                request.timeoutInterval = 60
                request.setValue("MacCalendarApp/1.0", forHTTPHeaderField: "User-Agent")
                request.setValue("text/calendar, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
                request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
                request.setValue("no-cache", forHTTPHeaderField: "Pragma")
                return try await URLSession.shared.data(for: request)
            }
        }
        self.parser = ICalParser()
    }

    /// Downloads and parses a remote iCalendar subscription feed, marking all resulting events read-only.
    @concurrent
    public func fetchCalendar(from rawURL: String, calendarId: String) async throws -> ParsedICalendar {
        let url = try Self.normalizedURL(from: rawURL)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await dataLoader(url)
        } catch let error as SubscriptionError {
            throw error
        } catch {
            throw SubscriptionError.networkError(error.localizedDescription)
        }

        if let httpResponse = response as? HTTPURLResponse,
           !(200..<300).contains(httpResponse.statusCode) {
            throw SubscriptionError.httpError(httpResponse.statusCode)
        }

        do {
            return try parser.parse(data: data, defaultCalendarId: calendarId, isReadOnly: true)
        } catch {
            throw SubscriptionError.parseError(error.localizedDescription)
        }
    }
}
