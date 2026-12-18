
import Foundation
import OSLog
import Combine
#if canImport(UIKit)
import UIKit
#endif

/// Auth event types (mirrors Supabase for compatibility)
enum AuthEvent {
    case initialSession
    case signedIn
    case signedOut
    case tokenRefreshed
    case userUpdated
}

/// Protocol for authentication operations (enables testing)
protocol AuthRepositoryProtocol: Sendable {
    func signInAnonymously() async throws -> AuthUser
    func signInWithApple(idToken: String, nonce: String) async throws -> AuthUser
    func signUp(email: String, password: String, fullName: String?) async throws -> AuthUser
    func signIn(email: String, password: String) async throws -> AuthUser
    func signOut() async throws
    func getCurrentUser() async -> AuthUser?
    func getCurrentUserProfile() async -> UserProfile?
    
    /// Stream of auth state changes
    var authStateChanges: AsyncStream<AuthEvent> { get }
}

/// Payload sent when registering an anonymous account.
/// `device_id` and `app_version` are optional analytics metadata.
struct AnonymousRegisterRequest: Encodable, Equatable {
    let isAnonymous: Bool
    let deviceId: String?
    let appVersion: String?

    enum CodingKeys: String, CodingKey {
        case isAnonymous = "is_anonymous"
        case deviceId = "device_id"
        case appVersion = "app_version"
    }

    init(
        isAnonymous: Bool = true,
        deviceId: String?,
        appVersion: String?
    ) {
        self.isAnonymous = isAnonymous
        self.deviceId = deviceId
        self.appVersion = appVersion
    }

    @MainActor
    static func current(bundle: Bundle = .main) -> AnonymousRegisterRequest {
        AnonymousRegisterRequest(
            isAnonymous: true,
            deviceId: currentDeviceId(),
            appVersion: currentAppVersion(bundle: bundle)
        )
    }

    @MainActor
    static func currentDeviceId() -> String? {
        #if canImport(UIKit)
        return UIDevice.current.identifierForVendor?.uuidString
        #else
        return nil
        #endif
    }

    static func currentAppVersion(bundle: Bundle = .main) -> String? {
        let shortVersion = (bundle.infoDictionary?["CFBundleShortVersionString"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let buildNumber = (bundle.infoDictionary?["CFBundleVersion"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        switch (shortVersion, buildNumber) {
        case let (short?, build?) where !short.isEmpty && !build.isEmpty:
            return "\(short) (\(build))"
        case let (short?, _) where !short.isEmpty:
            return short
        case let (_, build?) where !build.isEmpty:
            return build
        default:
            return nil
        }
    }
}

/// Laravel implementation of AuthRepository
final class AuthRepository: AuthRepositoryProtocol, @unchecked Sendable {
    
    private let network = NetworkManager.shared
    private let authSubject = PassthroughSubject<AuthEvent, Never>()
    
    private var defaults: UserDefaults {
        UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
    }
    
    init() {}
    
    // MARK: - Anonymous Sign In
    
    func signInAnonymously() async throws -> AuthUser {
        Logger.auth.info("Attempting anonymous sign in with Laravel API")

        let payload = await AnonymousRegisterRequest.current()
        let response: AuthResponse = try await network.request(
            endpoint: APIConstants.Endpoints.register,
            method: "POST",
            body: try JSONEncoder().encode(payload)
        )
        
        
        try saveToken(response.accessToken)
        clearUserCache() // Clear cache for fresh user data
        authSubject.send(.signedIn)
        return response.user
    }
    
    // MARK: - Apple Sign In
    
    func signInWithApple(idToken: String, nonce: String) async throws -> AuthUser {
        Logger.auth.info("Attempting Apple sign in with Laravel API")
        
        let response: AuthResponse = try await network.request(
            endpoint: APIConstants.Endpoints.login,
            method: "POST",
            body: try JSONEncoder().encode([
                "provider": "apple",
                "id_token": idToken,
                "nonce": nonce
            ])
        )
        
        try saveToken(response.accessToken)
        
        clearUserCache() // Clear cache for fresh user data
        authSubject.send(.signedIn)
        return response.user
    }
    
    // MARK: - Email Auth
    
    func signUp(email: String, password: String, fullName: String?) async throws -> AuthUser {
        let response: AuthResponse = try await network.request(
            endpoint: APIConstants.Endpoints.register,
            method: "POST",
            body: try JSONEncoder().encode([
                "email": email,
                "password": password,
                "full_name": fullName
            ])
        )
        
        try saveToken(response.accessToken)
        authSubject.send(.signedIn)
        return response.user
    }
    
    func signIn(email: String, password: String) async throws -> AuthUser {
        let response: AuthResponse = try await network.request(
            endpoint: APIConstants.Endpoints.login,
            method: "POST",
            body: try JSONEncoder().encode([
                "email": email,
                "password": password
            ])
        )
        
        try saveToken(response.accessToken)
        clearUserCache() // Clear cache for fresh user data
        authSubject.send(.signedIn)
        return response.user
    }
    
    // MARK: - Sign Out
    
    func signOut() async throws {
        _ = try? await network.request(endpoint: APIConstants.Endpoints.logout, method: "POST") as EmptyResponse
        try AuthTokenStore.delete()
        clearUserCache() // Clear cached user on sign out
        authSubject.send(.signedOut)
    }
    
    // MARK: - User Management
    
    private var cachedUser: AuthUser?
    private var cachedProfile: UserProfile?
    private var lastUserFetch: Date?
    private let cacheValidityDuration: TimeInterval = 60 // 60 seconds
    
    func getCurrentUser() async -> AuthUser? {
        // Check if we have a valid token first
        guard AuthTokenStore.hasToken else {
            Logger.auth.debug("🔒 No token found, user not authenticated")
            cachedUser = nil
            cachedProfile = nil
            return nil
        }
        
        // Return cached user if still valid
        if let cached = cachedUser,
           let lastFetch = lastUserFetch,
           Date().timeIntervalSince(lastFetch) < cacheValidityDuration {
            Logger.auth.debug("✓ Returning cached user: \(cached.id.uuidString)")
            return cached
        }
        
        // Fetch fresh user data (Skip in extension to speed up startup)
        let isExtension = Bundle.main.bundlePath.hasSuffix(".appex")
        let token = AuthTokenStore.token
        
        if isExtension {
             Logger.auth.info("🚀 [AuthRepo] Extension mode: Attempting shallow session restoration")
             if let token = token, let lastId = defaults.string(forKey: APIConstants.Keys.sessionLastUserId), let uuid = UUID(uuidString: lastId) {
                 let isAnon = defaults.bool(forKey: APIConstants.Keys.sessionIsAnonymous)
                 let user = AuthUser(id: uuid, email: nil, isAnonymous: isAnon)
                 Logger.auth.info("✅ [AuthRepo] Shallow session restored for: \(lastId)")
                 return user
             }
             Logger.auth.warning("⚠️ [AuthRepo] Extension mode: No token or lastUserId found")
             return nil
        }
        
        Logger.auth.debug("📡 Fetching user profile from API...")
        let profile: UserProfile?
        do {
            profile = try await network.request(endpoint: APIConstants.Endpoints.profile)
        } catch NetworkError.unauthorized {
            // The server rejected the token: clear stored token and caches so there is no session.
            try? AuthTokenStore.delete()
            clearUserCache()
            Logger.auth.warning("🔒 Token rejected (401); cleared stored token and user cache")
            return nil
        } catch {
            // Offline, timeout or a server error says nothing about the session. Treating it as
            // "no user" made the app open a new account and wipe local data, so keep the last user
            // without caching it so the next call retries against the server.
            if let lastId = defaults.string(forKey: APIConstants.Keys.sessionLastUserId), let uuid = UUID(uuidString: lastId) {
                Logger.auth.warning("⚠️ Profile fetch failed (\(error.localizedDescription)); keeping last session offline")
                return AuthUser(id: uuid, email: nil, isAnonymous: defaults.bool(forKey: APIConstants.Keys.sessionIsAnonymous))
            }
            profile = nil
        }
        if let profile {
            let user = AuthUser(id: profile.id, email: profile.email, isAnonymous: profile.isAnonymous)
            cachedUser = user
            cachedProfile = profile // Cache the full profile too
            lastUserFetch = Date()
            Logger.auth.info("✅ User and profile fetched and cached: \(user.id.uuidString)")
            return user
        }
        
        // No user found, clear cache
        cachedUser = nil
        cachedProfile = nil
        lastUserFetch = nil
        Logger.auth.warning("⚠️ Failed to fetch user profile")
        return nil
    }
    
    func getCurrentUserProfile() async -> UserProfile? {
        // Check if we have a valid token first
        guard AuthTokenStore.hasToken else {
            Logger.auth.debug("🔒 No token found, clearing profile cache")
            clearUserCache()
            return nil
        }
        
        // Return cached profile if available and valid
        if let cached = cachedProfile,
           let lastFetch = lastUserFetch,
           Date().timeIntervalSince(lastFetch) < cacheValidityDuration {
            Logger.auth.debug("✓ Returning cached profile: \(cached.displayName)")
            return cached
        }
        
        // Fetch fresh profile from API with error handling
        Logger.auth.debug("📡 Fetching user profile from API...")
        do {
            let profile: UserProfile = try await network.request(endpoint: APIConstants.Endpoints.profile)
            cachedProfile = profile
            lastUserFetch = Date()
            Logger.auth.info("✅ Profile fetched and cached: \(profile.displayName)")
            return profile
        } catch let error as NetworkError {
            Logger.auth.error("❌ Failed to fetch profile (NetworkError): \(error.localizedDescription)")
            // Don't clear cache on transient errors - return stale data if available
            return cachedProfile
        } catch {
            Logger.auth.error("❌ Failed to fetch profile (Unknown): \(error.localizedDescription)")
            return cachedProfile
        }
    }
    
    func clearUserCache() {
        cachedUser = nil
        cachedProfile = nil
        lastUserFetch = nil
        Logger.auth.debug("🧹 User and profile cache cleared")
    }
    
    // MARK: - Auth State Stream
    
    var authStateChanges: AsyncStream<AuthEvent> {
        AsyncStream { continuation in
            let cancellable = authSubject.sink { event in
                continuation.yield(event)
            }
            
            continuation.onTermination = { _ in
                cancellable.cancel()
            }
        }
    }
    
    // MARK: - Helpers
    
    private func saveToken(_ token: String) throws {
        try AuthTokenStore.save(token)
        Logger.auth.info("Authentication token saved securely")
    }
}
