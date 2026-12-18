//
//  AuthService.swift
//  Social Bookmark
//
//  Core/Auth/AuthService.swift
//
import Foundation
import AuthenticationServices
import CryptoKit
import Combine
import OSLog
import Security

/// Pure decision logic for session recovery and local data wipe protection.
enum SessionRecovery: Equatable {
    case createAnonymous          // bu cihazda hiç oturum olmamış
    case replaceExpiredAnonymous  // anonim oturumun token'ı reddedildi
    case requireSignIn            // giriş yapmış oturumun token'ı reddedildi

    static func decide(lastUserId: String?, lastWasAnonymous: Bool) -> SessionRecovery {
        guard let lastUserId, !lastUserId.isEmpty else {
            return .createAnonymous
        }
        return lastWasAnonymous ? .replaceExpiredAnonymous : .requireSignIn
    }

    static func shouldWipeLocalData(lastId: String?, newId: String, adoptFlag: Bool) -> Bool {
        if adoptFlag {
            return false
        }
        guard let lastId, !lastId.isEmpty else {
            return true
        }
        return lastId != newId
    }
}

/// Business logic layer for authentication
/// Handles Apple Sign In flow and coordinates with AuthRepository
@MainActor
final class AuthService: ObservableObject {

    static let shared = AuthService()

    private let repository: AuthRepositoryProtocol
    private let defaultsStorage: UserDefaults?
    private var ensureTask: Task<AuthUser, Error>?

    private var defaults: UserDefaults {
        defaultsStorage ?? UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
    }

    /// Apple Sign-In için nonce
    private var currentNonce: String?

    /// İşlem devam ediyor mu?
    @Published private(set) var isLoading = false

    /// Son hata mesajı (localization key)
    @Published var errorMessage: String?

    init(
        repository: AuthRepositoryProtocol = AuthRepository(),
        defaults: UserDefaults? = nil
    ) {
        self.repository = repository
        self.defaultsStorage = defaults
    }

    // MARK: - Properties

    /// Mevcut kullanıcıyı repository'den alır
    func getCurrentUser() async -> AuthUser? {
        await repository.getCurrentUser()
    }

    // MARK: - Ensure authenticated (anon fallback)

    func ensureAuthenticated() async throws -> AuthUser {
        if let task = ensureTask { return try await task.value }

        let task = Task<AuthUser, Error> {
            if let user = await getCurrentUser() { return user }

            let lastUserId = defaults.string(forKey: APIConstants.Keys.sessionLastUserId)
            let lastWasAnonymous = defaults.bool(forKey: APIConstants.Keys.sessionIsAnonymous)

            switch SessionRecovery.decide(lastUserId: lastUserId, lastWasAnonymous: lastWasAnonymous) {
            case .createAnonymous:
                return try await repository.signInAnonymously()
            case .replaceExpiredAnonymous:
                defaults.set(true, forKey: APIConstants.Keys.sessionAdoptLocalData)
                do {
                    return try await repository.signInAnonymously()
                } catch {
                    defaults.removeObject(forKey: APIConstants.Keys.sessionAdoptLocalData)
                    throw error
                }
            case .requireSignIn:
                Logger.auth.warning("🔒 [AuthService] Signed-in session expired; requiring explicit sign-in")
                throw AuthError.sessionExpired
            }
        }

        ensureTask = task
        defer { ensureTask = nil }

        return try await task.value
    }

    // MARK: - Anonymous Auth

    @discardableResult
    func signInAnonymously() async throws -> AuthUser {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            return try await ensureAuthenticated()
        } catch {
            errorMessage = mapAuthError(error)
            throw error
        }
    }

    // MARK: - Email/Password Auth

    func signUp(email: String, password: String, fullName: String? = nil) async throws -> AuthUser {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            return try await repository.signUp(email: email, password: password, fullName: fullName)
        } catch {
            errorMessage = mapAuthError(error)
            throw error
        }
    }

    func signIn(email: String, password: String) async throws -> AuthUser {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            return try await repository.signIn(email: email, password: password)
        } catch {
            errorMessage = mapAuthError(error)
            throw error
        }
    }
    
    /// Anonim hesabı email ile upgrade et (Laravel tarafında aynı login/register mantığı kullanılabilir)
    func linkEmail(_ email: String, password: String) async throws -> AuthUser {
        return try await signUp(email: email, password: password)
    }

    // MARK: - Apple Sign-In

    func configureAppleRequest(_ request: ASAuthorizationAppleIDRequest) {
        request.requestedScopes = [.fullName, .email]

        do {
            let nonce = try randomNonceString()
            currentNonce = nonce
            request.nonce = sha256(nonce)
        } catch {
            currentNonce = nil
            errorMessage = "auth.error.nonce_generation"
            Logger.auth.error("Apple Sign-In nonce generation failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func signInWithApple(credential: ASAuthorizationAppleIDCredential) async throws -> AuthUser {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            guard let identityToken = credential.identityToken,
                  let tokenString = String(data: identityToken, encoding: .utf8) else {
                throw AuthError.appleSignInFailed("auth.error.apple_token_missing")
            }

            guard let nonce = currentNonce else {
                throw AuthError.nonceGenerationFailed
            }
            let user = try await repository.signInWithApple(idToken: tokenString, nonce: nonce)

            currentNonce = nil
            return user
        } catch {
            errorMessage = mapAuthError(error)
            throw error
        }
    }

    // MARK: - Profile Management

    func getCurrentUserProfile() async -> UserProfile? {
        return await repository.getCurrentUserProfile()
    }

    func updateDisplayName(_ newName: String) async throws {
        _ = try await NetworkManager.shared.request(
            endpoint: APIConstants.Endpoints.profile,
            method: "PATCH",
            body: try JSONEncoder().encode(["display_name": newName])
        ) as UserProfile?
    }
    
    func updateProStatus(isPro: Bool) async throws {
        _ = try await NetworkManager.shared.request(
            endpoint: APIConstants.Endpoints.profile,
            method: "PATCH",
            body: try JSONEncoder().encode(["is_pro": isPro])
        ) as UserProfile?
    }

    // MARK: - Sign Out

    func signOut() async throws {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        try await repository.signOut()
    }

    // MARK: - Account Deletion

    func deleteAccount() async throws {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        _ = try await NetworkManager.shared.request(endpoint: APIConstants.Endpoints.profile, method: "DELETE") as EmptyResponse
        try await signOut()
    }

    // MARK: - Error Mapping

    private func mapAuthError(_ error: Error) -> String {
        if let authError = error as? AuthError {
            return authError.localizationKey
        }
        
        if let networkError = error as? NetworkError {
            switch networkError {
            case .serverError(let message):
                return message
            case .invalidURL:
                return "auth.error.invalid_url"
            case .noData:
                return "auth.error.no_data"
            case .decodingError:
                return "auth.error.decoding"
            case .unauthorized:
                return "auth.error.unauthorized"
            case .forbidden:
                return "auth.error.forbidden"
            case .unexpectedStatusCode(let code):
                return LanguageManager.shared.localized("auth.error.server_status %lld", code)
            }
        }
        
        return error.localizedDescription
    }

    // MARK: - Nonce helpers

    private func randomNonceString(length: Int = 32) throws -> String {
        guard length > 0 else {
            throw AuthError.nonceGenerationFailed
        }
        let charset: [Character] = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var remaining = length

        while remaining > 0 {
            var randoms = [UInt8](repeating: 0, count: 16)
            let status = SecRandomCopyBytes(kSecRandomDefault, randoms.count, &randoms)
            if status != errSecSuccess {
                throw AuthError.nonceGenerationFailed
            }

            for r in randoms {
                if remaining == 0 { break }
                if r < charset.count {
                    result.append(charset[Int(r)])
                    remaining -= 1
                }
            }
        }

        return result
    }

    private func sha256(_ input: String) -> String {
        let inputData = Data(input.utf8)
        let hashed = SHA256.hash(data: inputData)
        return hashed.map { String(format: "%02x", $0) }.joined()
    }
}
