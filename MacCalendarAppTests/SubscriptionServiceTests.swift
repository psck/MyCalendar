import Foundation
import Network
import Testing
@testable import MacCalendarApp

@Suite("Subscription connection and logging Tests")
struct SubscriptionServiceTests {
    private let url = URL(string: "https://cal.example.com/feed.ics")!

    private func connection(_ change: (inout SubscriptionConnection) -> Void) -> SubscriptionConnection {
        var value = SubscriptionConnection()
        change(&value)
        return value
    }

    @Test("Token authentication builds headers and rejects unusable values")
    func authHeaders() throws {
        let bearer = try SubscriptionService.makeRequest(
            url: url, connection: connection { $0.auth = .bearer }, secrets: SubscriptionSecrets(auth: " abc\n")
        )
        #expect(bearer.value(forHTTPHeaderField: "Authorization") == "Bearer abc")

        let custom = connection { $0.auth = .header; $0.headerName = "X-API-Key" }
        let header = try SubscriptionService.makeRequest(url: url, connection: custom, secrets: SubscriptionSecrets(auth: "k"))
        #expect(header.value(forHTTPHeaderField: "X-API-Key") == "k")
        #expect(header.value(forHTTPHeaderField: "Authorization") == nil)

        #expect(throws: SubscriptionError.self) {
            try SubscriptionService.makeRequest(url: url, connection: custom, secrets: SubscriptionSecrets(auth: "a\r\nb"))
        }
        #expect(throws: SubscriptionError.self) {
            try SubscriptionService.makeRequest(
                url: url, connection: connection { $0.auth = .header; $0.headerName = "Bad Name:" },
                secrets: SubscriptionSecrets(auth: "k")
            )
        }
    }

    @Test("Credentials leave the URL and http survives only when allowed")
    func urlHandling() throws {
        let clean = SubscriptionService.extractingCredentials(
            from: "https://al%40corp:p%3Aw@cal.example.com/a.ics",
            connection: SubscriptionConnection(), secrets: SubscriptionSecrets()
        )
        #expect(clean.url == "https://cal.example.com/a.ics")
        #expect(clean.connection.username == "al@corp")
        #expect(clean.secrets.auth == "p:w")

        let allowed = try SubscriptionService.normalizedURL(from: "http://intranet/a.ics", allowInsecureHTTP: true)
        #expect(allowed.absoluteString == "http://intranet/a.ics")
        let upgraded = try SubscriptionService.normalizedURL(from: "http://intranet/a.ics")
        #expect(upgraded.absoluteString == "https://intranet/a.ics")
    }

    @Test("Save files without connection settings still decode")
    func legacyCalendarDecodes() throws {
        let json = ##"{"id":"a","name":"A","hexColor":"#000000","isVisible":true,"refreshInterval":"hourly"}"##
        let item = try JSONDecoder().decode(CalendarItem.self, from: Data(json.utf8))
        #expect(item.connection == nil)
    }

    @Test("Proxy settings leave the system proxy alone and never silently bypass a chosen one")
    func proxyConfiguration() throws {
        func configured(_ proxy: SubscriptionConnection.Proxy) throws -> URLSessionConfiguration {
            let configuration = URLSessionConfiguration.ephemeral
            try FeedLoader.applyProxy(
                connection { $0.proxy = proxy; $0.proxyHost = "proxy.local"; $0.proxyPort = 3128 },
                password: "", to: configuration
            )
            return configuration
        }
        func value(_ configuration: URLSessionConfiguration, _ key: CFString) -> Any? {
            configuration.connectionProxyDictionary?[key as String]
        }

        #expect(try configured(.system).connectionProxyDictionary == nil)
        let direct = try configured(.none)
        #expect(value(direct, kCFNetworkProxiesHTTPSEnable) as? Int == 0)
        for manual in [SubscriptionConnection.Proxy.http, .https, .socks] {
            let proxies = try configured(manual).proxyConfigurations
            #expect(proxies.count == 1)
            #expect(proxies.first?.allowFailover == false)
        }
        #expect(throws: SubscriptionError.self) {
            try FeedLoader.applyProxy(connection { $0.proxy = .http }, password: "", to: .ephemeral)
        }
    }

    @Test("Only the system verdict or an approved fingerprint trusts a certificate")
    func certificateTrust() {
        #expect(FeedLoader.isTrusted(evaluationPassed: true, leafSHA256: "AA", pinned: []))
        #expect(FeedLoader.isTrusted(evaluationPassed: false, leafSHA256: "AA", pinned: ["AA"]))
        #expect(!FeedLoader.isTrusted(evaluationPassed: false, leafSHA256: "BB", pinned: ["AA"]))
    }

    @Test("Redirects keep secrets on the same server only and refuse unapproved downgrades")
    func redirects() throws {
        let custom = connection { $0.auth = .header; $0.headerName = "X-Key" }
        let request = try SubscriptionService.makeRequest(url: url, connection: custom, secrets: SubscriptionSecrets(auth: "k"))
        var feed = FeedRequest(urlRequest: request, calendarId: "c", connection: custom, secrets: SubscriptionSecrets(auth: "k"))
        func follow(_ target: String) -> URLRequest? {
            var proposed = request
            proposed.url = URL(string: target)
            proposed.setValue("Bearer leaked", forHTTPHeaderField: "Authorization")
            return FeedLoader.redirectedRequest(proposed, for: feed)
        }

        #expect(follow("https://cal.example.com/other.ics")?.value(forHTTPHeaderField: "X-Key") == "k")
        for elsewhere in ["https://evil.example.com/a", "https://cal.example.com:8443/a"] {
            let next = try #require(follow(elsewhere))
            #expect(next.value(forHTTPHeaderField: "X-Key") == nil)
            #expect(next.value(forHTTPHeaderField: "Authorization") == nil)
        }
        #expect(follow("http://cal.example.com/a") == nil)
        feed.connection.allowInsecureHTTP = true
        #expect(try #require(follow("http://cal.example.com/a")).value(forHTTPHeaderField: "X-Key") == nil)
    }

    @Test("Logged URLs carry no credentials, query values or path tokens")
    func redaction() {
        let redacted = AppLog.redact(
            url: "https://me:pw@calendar.google.com/calendar/ical/me%40x.com/private-0123abcd/basic.ics?key=SECRET&a=1#frag"
        )
        for secret in ["me:pw", "pw@", "SECRET", "0123abcd", "frag"] {
            #expect(!redacted.contains(secret), "\(redacted)")
        }
        #expect(redacted.hasPrefix("https://calendar.google.com/calendar/ical/"))
        #expect(redacted.hasSuffix("basic.ics?key=…&a=…"))
        #expect(!AppLog.redact(url: "https://h/owa/calendar/0f8fad5bd9cb469fa16570867728950e/calendar.ics").contains("0f8fad"))
    }

    @Test("The log rotates at its size limit and survives a restart")
    func logRotation() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppLogTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }

        let log = AppLog(folder: folder, maxBytes: 600)
        for index in 0..<20 {
            await log.log(.info, "test", "message \(index)")
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        #expect(files == [AppLog.rotatedFileName, AppLog.fileName].sorted())
        for name in files {
            #expect(try Data(contentsOf: folder.appendingPathComponent(name)).count <= 600)
        }
        let reopened = await AppLog(folder: folder, maxBytes: 600).entries()
        #expect(reopened.last?.message == "message 19")

        await log.clear()
        #expect(await log.entries().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test("An unwritable log folder falls back to memory and says so")
    func logFallback() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("AppLogTests-\(UUID().uuidString)")
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        let log = AppLog(folder: file.appendingPathComponent("Logs"))
        await log.log(.error, "test", "kept")
        #expect(await log.entries().map(\.message) == ["kept"])
        #expect(await log.folderError != nil)
    }

    @Test("The Keychain wrapper stores, replaces and removes a secret")
    func keychainRoundTrip() throws {
        let account = "test-\(UUID().uuidString)"
        let store = CredentialStore.keychain
        defer { try? store.write("", account) }

        try store.write("one", account)
        try store.write("two", account)
        #expect(store.read(account) == "two")
        try store.write("", account)
        #expect(store.read(account) == nil)
    }
}
