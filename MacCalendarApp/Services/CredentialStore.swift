import Foundation
import Security
import Synchronization

/// Keychain storage for subscription secrets, injectable so tests stay out of the user's keychain.
public nonisolated struct CredentialStore: Sendable {
    public var read: @Sendable (_ account: String) -> String?
    /// An empty value removes the item.
    public var write: @Sendable (_ value: String, _ account: String) throws -> Void

    public struct KeychainError: LocalizedError {
        let status: OSStatus

        public var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "status \(status)"
            return "Could not store the secret in the Keychain: \(detail)"
        }
    }

    private static let service = "MacCalendarApp.subscription"

    public static let keychain = CredentialStore(
        read: { account in
            var query = baseQuery(account)
            query[kSecReturnData as String] = true
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        },
        write: { value, account in
            let query = baseQuery(account)
            var status: OSStatus
            if value.isEmpty {
                status = SecItemDelete(query as CFDictionary)
                if status == errSecItemNotFound { status = errSecSuccess }
            } else {
                let data = [kSecValueData as String: Data(value.utf8)]
                status = SecItemUpdate(query as CFDictionary, data as CFDictionary)
                if status == errSecItemNotFound {
                    status = SecItemAdd(query.merging(data) { $1 } as CFDictionary, nil)
                }
            }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }
    )

    public static func inMemory() -> CredentialStore {
        let storage = InMemoryStorage()
        return CredentialStore(
            read: { account in storage.values.withLock { $0[account] } },
            write: { value, account in storage.values.withLock { $0[account] = value.isEmpty ? nil : value } }
        )
    }

    private final class InMemoryStorage: Sendable {
        let values = Mutex<[String: String]>([:])
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    public func secrets(for calendarId: String) -> SubscriptionSecrets {
        SubscriptionSecrets(
            auth: read("\(calendarId).auth") ?? "",
            proxyPassword: read("\(calendarId).proxy") ?? ""
        )
    }

    public func save(_ secrets: SubscriptionSecrets, for calendarId: String) throws {
        try write(secrets.auth, "\(calendarId).auth")
        try write(secrets.proxyPassword, "\(calendarId).proxy")
    }
}
