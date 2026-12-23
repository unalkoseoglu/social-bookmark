//
//  AuthServiceTests.swift
//  Social BookmarkTests
//

import XCTest
import Combine
@testable import Social_Bookmark

private actor MockAuthRepository: AuthRepositoryProtocol {
    var currentUser: AuthUser?
    var anonymousUserToReturn = AuthUser(id: UUID(), email: nil, isAnonymous: true)
    var anonymousSignInDelayNanoseconds: UInt64 = 0
    var anonymousSignInError: Error?

    private(set) var anonymousSignInCallCount = 0
    private(set) var signOutCallCount = 0

    func setCurrentUser(_ user: AuthUser?) {
        currentUser = user
    }

    func setAnonymousSignInDelay(_ nanoseconds: UInt64) {
        anonymousSignInDelayNanoseconds = nanoseconds
    }

    func setAnonymousSignInError(_ error: Error?) {
        anonymousSignInError = error
    }

    func setAnonymousUser(_ user: AuthUser) {
        anonymousUserToReturn = user
    }

    func signInAnonymously() async throws -> AuthUser {
        anonymousSignInCallCount += 1
        if anonymousSignInDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: anonymousSignInDelayNanoseconds)
        }
        if let error = anonymousSignInError {
            throw error
        }
        currentUser = anonymousUserToReturn
        return anonymousUserToReturn
    }

    func signInWithApple(idToken: String, nonce: String) async throws -> AuthUser {
        throw AuthError.appleSignInFailed("not_implemented")
    }

    func signUp(email: String, password: String, fullName: String?) async throws -> AuthUser {
        throw AuthError.unknown("not_implemented")
    }

    func signIn(email: String, password: String) async throws -> AuthUser {
        throw AuthError.unknown("not_implemented")
    }

    func signOut() async throws {
        signOutCallCount += 1
        currentUser = nil
    }

    func getCurrentUser() async -> AuthUser? {
        currentUser
    }

    func getCurrentUserProfile() async -> UserProfile? {
        nil
    }

    nonisolated var authStateChanges: AsyncStream<AuthEvent> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }
}

@MainActor
final class AuthServiceTests: XCTestCase {

    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "AuthServiceTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
    }

    override func tearDown() {
        if let suiteName = defaultsSuiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        defaults = nil
        defaultsSuiteName = nil
        super.tearDown()
    }

    func testConcurrentEnsureAuthenticatedAndSignInAnonymouslySendSingleRequest() async throws {
        let repository = MockAuthRepository()
        let expectedUser = AuthUser(id: UUID(), email: nil, isAnonymous: true)
        await repository.setAnonymousUser(expectedUser)
        await repository.setAnonymousSignInDelay(150_000_000)

        let service = AuthService(repository: repository, defaults: defaults)

        async let firstEnsure = service.ensureAuthenticated()
        async let secondEnsure = service.ensureAuthenticated()
        async let directAnonymous = service.signInAnonymously()

        let users = try await [firstEnsure, secondEnsure, directAnonymous]

        let callCount = await repository.anonymousSignInCallCount
        XCTAssertEqual(callCount, 1, "Concurrent ensureAuthenticated + signInAnonymously calls must share one in-flight task")
        XCTAssertTrue(users.allSatisfy { $0.id == expectedUser.id })
    }

    func testSignInAnonymouslyReturnsExistingUserWithoutNewRegistration() async throws {
        let repository = MockAuthRepository()
        let existingUser = AuthUser(id: UUID(), email: "user@example.com", isAnonymous: false)
        await repository.setCurrentUser(existingUser)

        let service = AuthService(repository: repository, defaults: defaults)

        let returnedUser = try await service.signInAnonymously()
        let callCount = await repository.anonymousSignInCallCount

        XCTAssertEqual(returnedUser.id, existingUser.id)
        XCTAssertEqual(callCount, 0)
    }

    func testExpiredSignedInSessionRequiresSignInWithoutCreatingAnonymousAccount() async {
        let repository = MockAuthRepository()
        defaults.set("signed-in-user-id", forKey: APIConstants.Keys.sessionLastUserId)
        defaults.set(false, forKey: APIConstants.Keys.sessionIsAnonymous)

        let service = AuthService(repository: repository, defaults: defaults)

        do {
            _ = try await service.ensureAuthenticated()
            XCTFail("Expected AuthError.sessionExpired")
        } catch AuthError.sessionExpired {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        do {
            _ = try await service.signInAnonymously()
            XCTFail("Expected AuthError.sessionExpired from signInAnonymously when signed-in session expired")
        } catch AuthError.sessionExpired {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        let callCount = await repository.anonymousSignInCallCount
        XCTAssertEqual(callCount, 0)
    }

    func testExpiredAnonymousSessionSetsAdoptFlagAndClearsOnFailure() async throws {
        let repository = MockAuthRepository()
        defaults.set("anon-user-id", forKey: APIConstants.Keys.sessionLastUserId)
        defaults.set(true, forKey: APIConstants.Keys.sessionIsAnonymous)
        await repository.setAnonymousSignInError(NetworkError.serverError("temporary"))

        let service = AuthService(repository: repository, defaults: defaults)

        do {
            _ = try await service.ensureAuthenticated()
            XCTFail("Expected error")
        } catch {
            XCTAssertFalse(
                defaults.bool(forKey: APIConstants.Keys.sessionAdoptLocalData),
                "Adopt flag should be cleared when recovery fails"
            )
        }

        await repository.setAnonymousSignInError(nil)
        let recovered = try await service.ensureAuthenticated()
        let callCount = await repository.anonymousSignInCallCount

        XCTAssertTrue(recovered.isAnonymous)
        XCTAssertEqual(callCount, 2, "ensureTask must be cleared after failure so retry proceeds")
        XCTAssertTrue(
            defaults.bool(forKey: APIConstants.Keys.sessionAdoptLocalData),
            "Adopt flag must be set when replacing an expired anonymous session"
        )
    }

    func testSignOutAndRestartCreatesSingleAnonymousAccount() async throws {
        let repository = MockAuthRepository()
        let oldUser = AuthUser(id: UUID(), email: "member@example.com", isAnonymous: false)
        let newAnonUser = AuthUser(id: UUID(), email: nil, isAnonymous: true)
        await repository.setCurrentUser(oldUser)
        await repository.setAnonymousUser(newAnonUser)

        let service = AuthService(repository: repository, defaults: defaults)
        let notificationCenter = NotificationCenter()
        var receivedNotifications: [Notification.Name] = []
        let cancellables: [NSObjectProtocol] = [
            notificationCenter.addObserver(forName: .userDidSignOut, object: nil, queue: nil) { _ in
                receivedNotifications.append(.userDidSignOut)
            },
            notificationCenter.addObserver(forName: .appShouldRestart, object: nil, queue: nil) { _ in
                receivedNotifications.append(.appShouldRestart)
            }
        ]
        defer { cancellables.forEach(notificationCenter.removeObserver) }

        var clearedLocalData = false
        var clearedCaches = false

        let store = SessionStore(
            authService: service,
            repository: repository,
            defaults: defaults,
            clearLocalData: { clearedLocalData = true },
            clearCaches: { clearedCaches = true },
            notificationCenter: notificationCenter
        )

        defaults.set(oldUser.id.uuidString, forKey: APIConstants.Keys.sessionLastUserId)
        defaults.set(false, forKey: APIConstants.Keys.sessionIsAnonymous)

        await store.signOutAndClearData()

        let signOutCalls = await repository.signOutCallCount
        let callsAfterSignOut = await repository.anonymousSignInCallCount

        XCTAssertEqual(signOutCalls, 1)
        XCTAssertTrue(clearedLocalData)
        XCTAssertTrue(clearedCaches)
        XCTAssertFalse(store.isAuthenticated)
        XCTAssertNil(defaults.string(forKey: APIConstants.Keys.sessionLastUserId))
        XCTAssertEqual(receivedNotifications, [.userDidSignOut, .appShouldRestart])
        XCTAssertEqual(callsAfterSignOut, 0, "signOutAndClearData must not create an anonymous user before restart")

        // Simulate RootView.initializeAuth() after .appShouldRestart
        await store.initialize()
        if !store.isAuthenticated {
            await store.ensureAuthenticated()
        }

        let totalAnonCalls = await repository.anonymousSignInCallCount
        XCTAssertEqual(totalAnonCalls, 1, "Sign out + restart flow must create exactly one anonymous account")
        XCTAssertTrue(store.isAuthenticated)
        XCTAssertTrue(store.isAnonymous)
        XCTAssertEqual(store.userId, newAnonUser.id.uuidString)
    }

    func testAnonymousRegisterRequestEncodesDeviceIdAndAppVersion() throws {
        let payload = AnonymousRegisterRequest(
            isAnonymous: true,
            deviceId: "12345678-1234-1234-1234-1234567890AB",
            appVersion: "1.0.5 (17)"
        )

        let data = try JSONEncoder().encode(payload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["is_anonymous"] as? Bool, true)
        XCTAssertEqual(json["device_id"] as? String, "12345678-1234-1234-1234-1234567890AB")
        XCTAssertEqual(json["app_version"] as? String, "1.0.5 (17)")
    }

    func testAnonymousRegisterRequestCurrentIncludesMetadata() throws {
        let payload = AnonymousRegisterRequest.current()
        let data = try JSONEncoder().encode(payload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["is_anonymous"] as? Bool, true)
        XCTAssertFalse((json["device_id"] as? String ?? "").isEmpty, "Expected device_id on iOS simulator")
        XCTAssertFalse((json["app_version"] as? String ?? "").isEmpty, "Expected app_version from main bundle")
        XCTAssertTrue((json["app_version"] as? String ?? "").contains("("), "Expected 'version (build)' format")
    }
}
