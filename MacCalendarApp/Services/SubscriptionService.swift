import Foundation

/// Errors thrown when normalizing, fetching, or parsing a remote iCalendar subscription.
public nonisolated enum SubscriptionError: LocalizedError, Sendable {
    case invalidURL
    case unsupportedScheme
    case invalidHeader
    case invalidProxy
    case insecureRedirect
    case untrustedCertificate(CertificateInfo)
    case httpError(Int)
    case networkError(String)
    case parseError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Please enter a valid calendar subscription URL."
        case .unsupportedScheme:
            return "Only https://, webcal://, webcals:// and (when allowed) http:// calendar URLs are supported."
        case .invalidHeader:
            return "Enter a valid header name and a single-line value."
        case .invalidProxy:
            return "Enter a proxy host and a port between 1 and 65535."
        case .insecureRedirect:
            return "The server redirected to insecure http. Allow insecure http for this subscription to follow it."
        case .untrustedCertificate(let info):
            return "The certificate of \(info.host) is not trusted: \(info.reason) "
                + "Open the subscription and use Test Connection to review it."
        case .httpError(401):
            return "The server requires authentication or rejected the credentials (HTTP 401)."
        case .httpError(407):
            return "The proxy requires authentication or rejected the credentials (HTTP 407)."
        case .httpError(let statusCode):
            return "The calendar server responded with HTTP status \(statusCode)."
        case .networkError(let details):
            return "Failed to download the calendar feed: \(details)"
        case .parseError(let details):
            return "The downloaded feed could not be parsed as an iCalendar: \(details)"
        }
    }
}

/// Everything the loader needs for one download.
public nonisolated struct FeedRequest: Sendable {
    public var urlRequest: URLRequest
    public var calendarId: String
    public var connection: SubscriptionConnection
    public var secrets: SubscriptionSecrets
}

public nonisolated struct FeedResult: Sendable {
    public var calendar: ParsedICalendar
    public var statusCode: Int?
    public var byteCount: Int
}

/// Fetches and parses remote read-only iCalendar feeds (including `webcal://` URLs).
public nonisolated struct SubscriptionService: Sendable {
    public typealias DataLoader = @Sendable (FeedRequest) async throws -> (Data, URLResponse)

    private let dataLoader: DataLoader
    private let parser: ICalParser
    private let log: AppLog

    /// Normalizes a user-provided subscription string by trimming whitespace, converting
    /// `webcal://` and `webcals://` to `https://`, upgrading `http://` unless it is allowed,
    /// and verifying the scheme and host.
    public static func normalizedURL(from raw: String, allowInsecureHTTP: Bool = false) throws -> URL {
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

        // ATS is open for opted-in feeds, so this upgrade is what keeps everything else on https.
        if scheme == "http" && !allowInsecureHTTP {
            components.scheme = "https"
            if components.port == 80 { components.port = nil }
        }

        guard let host = components.host, !host.isEmpty, let url = components.url else {
            throw SubscriptionError.invalidURL
        }

        return url
    }

    /// Moves `user:password@` out of a URL string into password authentication, so it is never stored in the URL.
    public static func extractingCredentials(
        from raw: String,
        connection: SubscriptionConnection,
        secrets: SubscriptionSecrets
    ) -> (url: String, connection: SubscriptionConnection, secrets: SubscriptionSecrets) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              components.user != nil || components.password != nil else {
            return (trimmed, connection, secrets)
        }
        var connection = connection
        var secrets = secrets
        if connection.auth == .none {
            connection.auth = .password
            connection.username = components.user ?? ""
            secrets.auth = components.password ?? ""
        }
        components.user = nil
        components.password = nil
        return (components.string ?? trimmed, connection, secrets)
    }

    /// Builds the download request, adding token authentication headers.
    public static func makeRequest(
        url: URL,
        connection: SubscriptionConnection,
        secrets: SubscriptionSecrets
    ) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        request.setValue("MacCalendarApp/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("text/calendar, text/plain;q=0.9, */*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        let secret = secrets.auth.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSingleLine = !secret.unicodeScalars.contains { CharacterSet.newlines.contains($0) }
        switch connection.auth {
        case .none, .password:
            break
        case .bearer:
            guard !secret.isEmpty, isSingleLine else { throw SubscriptionError.invalidHeader }
            request.setValue("Bearer \(secret)", forHTTPHeaderField: "Authorization")
        case .header:
            let name = connection.headerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let allowed = CharacterSet(charactersIn: "!#$%&'*+-.^_`|~0123456789"
                + "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
            guard !name.isEmpty, name.unicodeScalars.allSatisfy(allowed.contains),
                  !secret.isEmpty, isSingleLine else { throw SubscriptionError.invalidHeader }
            request.setValue(secret, forHTTPHeaderField: name)
        }
        return request
    }

    public init(dataLoader: DataLoader? = nil, log: AppLog = .shared) {
        self.log = log
        self.dataLoader = dataLoader ?? { request in
            try await FeedLoader.load(request, log: log)
        }
        self.parser = ICalParser()
    }

    /// Downloads and parses a remote iCalendar subscription feed, marking all resulting events read-only.
    @concurrent
    public func fetchCalendar(
        from rawURL: String,
        calendarId: String,
        connection: SubscriptionConnection = SubscriptionConnection(),
        secrets: SubscriptionSecrets = SubscriptionSecrets()
    ) async throws -> ParsedICalendar {
        try await fetchFeed(from: rawURL, calendarId: calendarId, connection: connection, secrets: secrets).calendar
    }

    /// Like `fetchCalendar`, also reporting the HTTP status and download size.
    @concurrent
    public func fetchFeed(
        from rawURL: String,
        calendarId: String,
        connection: SubscriptionConnection,
        secrets: SubscriptionSecrets
    ) async throws -> FeedResult {
        let started = Date()
        do {
            let (cleanURL, connection, secrets) = Self.extractingCredentials(
                from: rawURL, connection: connection, secrets: secrets
            )
            let url = try Self.normalizedURL(from: cleanURL, allowInsecureHTTP: connection.allowInsecureHTTP)
            let request = try Self.makeRequest(url: url, connection: connection, secrets: secrets)

            let proxy = connection.proxy.isManual
                ? "\(connection.proxy.rawValue) \(connection.proxyHost):\(connection.proxyPort)"
                : connection.proxy.rawValue
            let header = connection.auth == .header ? " (header \(connection.headerName))" : ""
            await log.log(
                .info, "fetch",
                "GET \(AppLog.redact(url: url.absoluteString)) proxy=\(proxy) auth=\(connection.auth.rawValue)\(header)",
                calendarId: calendarId
            )
            if url.scheme?.lowercased() == "http" {
                await log.log(.warning, "fetch", "Insecure http: the feed and any credentials travel unencrypted.", calendarId: calendarId)
            }

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await dataLoader(
                    FeedRequest(urlRequest: request, calendarId: calendarId, connection: connection, secrets: secrets)
                )
            } catch let error as SubscriptionError {
                throw error
            } catch {
                let failure = error as NSError
                // How a manual proxy's rejection of the credentials surfaces.
                if connection.proxy.isManual, failure.domain == NSPOSIXErrorDomain, failure.code == Int(EAUTH) {
                    throw SubscriptionError.httpError(407)
                }
                throw SubscriptionError.networkError("\(error.localizedDescription) (\(failure.domain) \(failure.code))")
            }

            let httpResponse = response as? HTTPURLResponse
            if let httpResponse {
                let type = httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "-"
                // Only the scheme: the rest of the challenge can carry server-issued tokens.
                let challenge = httpResponse.value(forHTTPHeaderField: "WWW-Authenticate")?
                    .split(separator: " ").first.map { " www-authenticate=\($0)" } ?? ""
                await log.log(
                    .info, "fetch",
                    "HTTP \(httpResponse.statusCode) type=\(type) bytes=\(data.count)\(challenge)",
                    calendarId: calendarId
                )
                guard (200..<300).contains(httpResponse.statusCode) else {
                    throw SubscriptionError.httpError(httpResponse.statusCode)
                }
            }

            let calendar: ParsedICalendar
            do {
                calendar = try parser.parse(data: data, defaultCalendarId: calendarId, isReadOnly: true)
            } catch {
                throw SubscriptionError.parseError(error.localizedDescription)
            }
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            await log.log(
                .info, "fetch",
                "Parsed \(calendar.events.count) events, \(calendar.warnings.count) warnings in \(elapsed) ms",
                calendarId: calendarId
            )
            for warning in calendar.warnings.prefix(20) {
                await log.log(.warning, "parse", warning, calendarId: calendarId)
            }
            return FeedResult(calendar: calendar, statusCode: httpResponse?.statusCode, byteCount: data.count)
        } catch {
            await log.log(.error, "fetch", error.localizedDescription, calendarId: calendarId)
            throw error
        }
    }
}
