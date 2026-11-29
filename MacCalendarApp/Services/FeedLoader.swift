import CryptoKit
import Foundation
import Network
import Security
import Synchronization

/// What the user needs to see before approving a certificate that failed verification.
public nonisolated struct CertificateInfo: Equatable, Sendable {
    public var host: String
    public var subject: String
    public var issuer: String
    public var notBefore: Date?
    public var notAfter: Date?
    public var sha256: String
    public var reason: String
}

/// The real network loader: one ephemeral session per fetch with the subscription's proxy,
/// authentication, certificate pins and redirect rules.
public nonisolated enum FeedLoader {
    static func load(_ feed: FeedRequest, log: AppLog) async throws -> (Data, URLResponse) {
        let configuration = URLSessionConfiguration.ephemeral
        try applyProxy(feed.connection, password: feed.secrets.proxyPassword, to: configuration)

        let delegate = FeedSessionDelegate(feed: feed, log: log)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        do {
            let result = try await session.data(for: feed.urlRequest)
            if delegate.refusedRedirect { throw SubscriptionError.insecureRedirect }
            return result
        } catch {
            if let certificate = delegate.rejectedCertificate {
                throw SubscriptionError.untrustedCertificate(certificate)
            }
            throw error
        }
    }

    /// Leaves the configuration untouched for the system proxy (including PAC/WPAD).
    static func applyProxy(
        _ connection: SubscriptionConnection,
        password: String,
        to configuration: URLSessionConfiguration
    ) throws {
        switch connection.proxy {
        case .system:
            return
        case .none:
            configuration.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: 0,
                kCFNetworkProxiesHTTPSEnable as String: 0,
                kCFNetworkProxiesSOCKSEnable as String: 0,
                kCFNetworkProxiesProxyAutoConfigEnable as String: 0,
                kCFNetworkProxiesProxyAutoDiscoveryEnable as String: 0
            ]
            return
        case .http, .https, .socks:
            break
        }

        let host = connection.proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, (1...65535).contains(connection.proxyPort),
              let port = NWEndpoint.Port(rawValue: UInt16(connection.proxyPort)) else {
            throw SubscriptionError.invalidProxy
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: port)

        // `connectionProxyDictionary` neither authenticates to plain-http proxies nor fails closed for SOCKS.
        // shortcut: http feeds are tunneled with CONNECT, and macOS reaches local-network addresses directly;
        // revisit if a proxy refuses CONNECT to port 80 or local feeds must go through it.
        var proxy = connection.proxy == .socks
            ? ProxyConfiguration(socksv5Proxy: endpoint)
            : ProxyConfiguration(
                httpCONNECTProxy: endpoint,
                tlsOptions: connection.proxy == .https ? NWProtocolTLS.Options() : nil
            )
        proxy.allowFailover = false
        if !connection.proxyUsername.isEmpty {
            proxy.applyCredential(username: connection.proxyUsername, password: password)
        }
        configuration.proxyConfigurations = [proxy]
    }

    /// System verification first (covers corporate CAs); otherwise only a user-approved fingerprint.
    static func isTrusted(evaluationPassed: Bool, leafSHA256: String, pinned: [String]) -> Bool {
        evaluationPassed || pinned.contains(leafSHA256)
    }

    /// Whether `host`/`port`/`scheme` is the feed's own server, the only place credentials may go.
    static func isSameOrigin(scheme: String?, host: String?, port: Int?, as original: URL) -> Bool {
        let scheme = scheme?.lowercased()
        let originalScheme = original.scheme?.lowercased()
        func resolved(_ port: Int?, _ scheme: String?) -> Int {
            if let port, port > 0 { return port }
            return scheme == "http" ? 80 : 443
        }
        guard host?.lowercased() == original.host?.lowercased() else { return false }
        if originalScheme == "http" && scheme == "https" {
            return resolved(original.port, originalScheme) == 80 && resolved(port, scheme) == 443
                || resolved(original.port, originalScheme) == resolved(port, scheme)
        }
        return scheme == originalScheme && resolved(port, scheme) == resolved(original.port, originalScheme)
    }

    /// Returns the request to follow, or `nil` to refuse a downgrade to http that was not allowed.
    static func redirectedRequest(_ proposed: URLRequest, for feed: FeedRequest) -> URLRequest? {
        guard let original = feed.urlRequest.url, let target = proposed.url,
              let scheme = target.scheme?.lowercased() else { return nil }
        guard scheme == "https" || (scheme == "http" && feed.connection.allowInsecureHTTP) else { return nil }

        var request = proposed
        var secretHeaders = ["Authorization"]
        if feed.connection.auth == .header {
            secretHeaders.append(feed.connection.headerName.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let keepSecrets = isSameOrigin(scheme: scheme, host: target.host, port: target.port, as: original)
        for name in secretHeaders where !name.isEmpty {
            request.setValue(keepSecrets ? feed.urlRequest.value(forHTTPHeaderField: name) : nil, forHTTPHeaderField: name)
        }
        return request
    }

    static func certificateInfo(_ certificate: SecCertificate, host: String, reason: String) -> CertificateInfo {
        let values = SecCertificateCopyValues(certificate, [kSecOIDX509V1IssuerName] as CFArray, nil) as? [String: Any]
        let issuerEntry = values?[kSecOIDX509V1IssuerName as String] as? [String: Any]
        let issuerParts = issuerEntry?[kSecPropertyKeyValue as String] as? [[String: Any]] ?? []
        let digest = SHA256.hash(data: SecCertificateCopyData(certificate) as Data)
        return CertificateInfo(
            host: host,
            subject: SecCertificateCopySubjectSummary(certificate) as String? ?? "Unknown",
            issuer: issuerParts.compactMap { $0[kSecPropertyKeyValue as String] as? String }.joined(separator: ", "),
            notBefore: SecCertificateCopyNotValidBeforeDate(certificate) as Date?,
            notAfter: SecCertificateCopyNotValidAfterDate(certificate) as Date?,
            sha256: digest.map { String(format: "%02X", $0) }.joined(separator: ":"),
            reason: reason
        )
    }
}

private nonisolated final class FeedSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    private struct State {
        var rejectedCertificate: CertificateInfo?
        var refusedRedirect = false
    }

    private let feed: FeedRequest
    private let log: AppLog
    private let state = Mutex(State())

    var rejectedCertificate: CertificateInfo? { state.withLock { $0.rejectedCertificate } }
    var refusedRedirect: Bool { state.withLock { $0.refusedRedirect } }

    init(feed: FeedRequest, log: AppLog) {
        self.feed = feed
        self.log = log
    }

    @concurrent
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        let method = space.authenticationMethod

        if method == NSURLAuthenticationMethodServerTrust {
            return await evaluate(space)
        }
        if method == NSURLAuthenticationMethodClientCertificate {
            await note(.warning, "\(space.host) asked for a client certificate, which is not supported.")
            return (.performDefaultHandling, nil)
        }

        let kind = space.isProxy() ? "Proxy" : "Server"
        await note(.info, "\(kind) \(space.host):\(space.port) requests \(method)")

        let user: String
        let password: String
        if space.isProxy() {
            user = feed.connection.proxyUsername
            password = feed.secrets.proxyPassword
        } else if feed.connection.auth == .password, let original = feed.urlRequest.url,
                  FeedLoader.isSameOrigin(scheme: space.protocol, host: space.host, port: space.port, as: original) {
            user = feed.connection.username
            password = feed.secrets.auth
        } else {
            return (.performDefaultHandling, nil)
        }
        guard !user.isEmpty, challenge.previousFailureCount == 0 else {
            await note(.warning, user.isEmpty ? "No \(kind.lowercased()) username configured." : "\(kind) rejected the credentials.")
            return (.performDefaultHandling, nil)
        }
        return (.useCredential, URLCredential(user: user, password: password, persistence: .forSession))
    }

    @concurrent
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        let target = AppLog.redact(url: request.url?.absoluteString ?? "")
        guard let next = FeedLoader.redirectedRequest(request, for: feed) else {
            state.withLock { $0.refusedRedirect = true }
            await note(.error, "Refused redirect (HTTP \(response.statusCode)) to \(target)")
            return nil
        }
        await note(.info, "Redirect (HTTP \(response.statusCode)) to \(target)")
        return next
    }

    private func evaluate(_ space: URLProtectionSpace) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
        var error: CFError?
        let passed = SecTrustEvaluateWithError(trust, &error)
        if passed { return (.performDefaultHandling, nil) }

        let reason = error.map { CFErrorCopyDescription($0) as String } ?? "Verification failed."
        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
            await note(.error, "TLS verification of \(space.host) failed without a certificate: \(reason)")
            return (.cancelAuthenticationChallenge, nil)
        }
        let info = FeedLoader.certificateInfo(leaf, host: space.host, reason: reason)
        if FeedLoader.isTrusted(evaluationPassed: passed, leafSHA256: info.sha256, pinned: feed.connection.trustedCertificateSHA256) {
            await note(.warning, "Accepting user-approved certificate of \(space.host), SHA-256 \(info.sha256)")
            return (.useCredential, URLCredential(trust: trust))
        }
        state.withLock { $0.rejectedCertificate = info }
        await note(
            .error,
            "TLS verification of \(space.host) failed: \(reason) subject=\(info.subject) issuer=\(info.issuer) SHA-256 \(info.sha256)"
        )
        return (.cancelAuthenticationChallenge, nil)
    }

    private func note(_ level: LogLevel, _ message: String) async {
        await log.log(level, "network", message, calendarId: feed.calendarId)
    }
}
