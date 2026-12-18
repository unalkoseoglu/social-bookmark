import Foundation
import Security

enum APIConstants {
    #if DEBUG
    /// Debug builds can point at another server (e.g. a local one) with the
    /// `API_BASE_URL` launch environment variable; release builds never read it.
    static let baseURLString = ProcessInfo.processInfo.environment["API_BASE_URL"]
        ?? "https://linkbookmark.tarikmaden.com/api/v1"
    #else
    static let baseURLString = "https://linkbookmark.tarikmaden.com/api/v1"
    #endif
    
    static let appGroupId = "group.com.unal.socialbookmark"
    
    enum Endpoints {
        static let login = "/auth/login"
        static let register = "/auth/register"
        static let logout = "/auth/logout"
        static let profile = "/profile"
        static let bookmarks = "/bookmarks"
        static let bookmarksUpsert = "/bookmarks/upsert"
        static let categories = "/categories"
        static let categoriesUpsert = "/categories/upsert"
        static let upload = "/media/upload"
        static let syncDelta = "/sync/delta"
        /// AI özet (bulut) — uzun içerik için Claude backend'i.
        /// Backend sözleşmesi: POST body { text, url?, language? } → { summary, key_points[], tags[] }
        static let aiSummarize = "/ai/summarize"
        /// Kaynaklara bağlı, iki sunuculu podcast senaryosu üretimi (geriye dönük uyumluluk).
        static let aiPodcastScript = "/ai/podcast/script"
        /// Asenkron sesli podcast oluşturma / durum / silme ucu.
        static let aiPodcast = "/ai/podcast"
        static let aiPodcastEntitlement = "/ai/podcast/entitlement"
        static func aiPodcast(id: UUID) -> String {
            "\(aiPodcast)/\(id.uuidString.lowercased())"
        }
    }
    
    enum Keys {
        static let token = "api_auth_token"
        static let lastSync = "api_last_sync_timestamp"
        static let sessionLastUserId = "session_last_user_id"
        static let sessionIsAnonymous = "session_is_anonymous"
        static let sessionDisplayName = "session_display_name"
        static let sessionAdoptLocalData = "session_adopt_local_data"
        static let pendingFullReupload = "sync_pending_full_reupload"
    }

    enum Legal {
        /// Single source of truth for legal URLs (shared across Paywall, SignIn, and Settings).
        static let termsOfUseURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
        static let privacyPolicyURL = URL(string: "https://linkbookmark.tarikmaden.com/privacy")!
    }
}

// MARK: - Authentication Token Storage

/// Stores the API bearer token in the shared Keychain access group configured
/// for the app and its extensions. The legacy App Group UserDefaults value is
/// migrated on first access so existing sessions are preserved.
enum AuthTokenStore {
    private static let service = "com.unal.socialbookmark.authentication"
    private static let account = "api_bearer_token"

    static var token: String? {
        if let keychainToken = readFromKeychain() {
            removeLegacyToken()
            return keychainToken
        }

        guard let legacyToken = legacyDefaults.string(forKey: APIConstants.Keys.token),
              !legacyToken.isEmpty else {
            return nil
        }

        // Preserve the session if Keychain is temporarily unavailable. The
        // legacy value is removed only after a successful migration.
        if (try? save(legacyToken)) != nil {
            removeLegacyToken()
        }
        return legacyToken
    }

    static var hasToken: Bool {
        token != nil
    }

    static func save(_ token: String) throws {
        guard !token.isEmpty else {
            throw AuthTokenStoreError.emptyToken
        }

        let tokenData = Data(token.utf8)
        let lookupQuery = baseQuery
        let updateAttributes: [String: Any] = [
            kSecValueData as String: tokenData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(
            lookupQuery as CFDictionary,
            updateAttributes as CFDictionary
        )

        if updateStatus == errSecItemNotFound {
            var addQuery = lookupQuery
            addQuery[kSecValueData as String] = tokenData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw AuthTokenStoreError.keychain(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw AuthTokenStoreError.keychain(updateStatus)
        }

        removeLegacyToken()
    }

    static func delete() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AuthTokenStoreError.keychain(status)
        }
        removeLegacyToken()
    }

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static var legacyDefaults: UserDefaults {
        UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
    }

    private static func readFromKeychain() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    private static func removeLegacyToken() {
        legacyDefaults.removeObject(forKey: APIConstants.Keys.token)
    }
}

enum AuthTokenStoreError: LocalizedError {
    case emptyToken
    case keychain(OSStatus)

    var errorDescription: String? {
        switch self {
        case .emptyToken:
            return "Authentication token is empty."
        case .keychain(let status):
            let message = SecCopyErrorMessageString(status, nil) as String?
            return message ?? "Keychain error (\(status))."
        }
    }
}
