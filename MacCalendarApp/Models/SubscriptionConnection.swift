import Foundation

/// Non-secret connection settings of a subscribed feed; secrets live in `CredentialStore`.
public nonisolated struct SubscriptionConnection: Hashable, Codable, Sendable {
    public enum Auth: String, CaseIterable, Codable, Sendable {
        case none, password, bearer, header

        public var displayName: String {
            switch self {
            case .none: return "None"
            case .password: return "Username & Password"
            case .bearer: return "Bearer Token"
            case .header: return "Custom Header"
            }
        }
    }

    public enum Proxy: String, CaseIterable, Codable, Sendable {
        case system, none, http, https, socks

        public var displayName: String {
            switch self {
            case .system: return "System Settings"
            case .none: return "No Proxy"
            case .http: return "HTTP Proxy"
            case .https: return "HTTPS Proxy (TLS to proxy)"
            case .socks: return "SOCKS Proxy"
            }
        }

        public var isManual: Bool { self == .http || self == .https || self == .socks }
    }

    public var auth: Auth = .none
    public var username: String = ""
    public var headerName: String = ""
    public var proxy: Proxy = .system
    public var proxyHost: String = ""
    public var proxyPort: Int = 8080
    public var proxyUsername: String = ""
    /// SHA-256 fingerprints of certificates the user approved although system verification failed.
    public var trustedCertificateSHA256: [String] = []
    public var allowInsecureHTTP: Bool = false

    public init() {}
}

/// Secret values of one subscription. Never persisted in JSON and never logged.
public nonisolated struct SubscriptionSecrets: Equatable, Sendable {
    /// Password, bearer token or custom header value, depending on `SubscriptionConnection.auth`.
    public var auth: String
    public var proxyPassword: String

    public init(auth: String = "", proxyPassword: String = "") {
        self.auth = auth
        self.proxyPassword = proxyPassword
    }
}
