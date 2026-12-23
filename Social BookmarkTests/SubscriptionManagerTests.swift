import XCTest
@testable import Social_Bookmark

private actor MockProAuthRepository: AuthRepositoryProtocol {
    var currentUser: AuthUser?
    var profile: UserProfile?

    func setCurrentUser(_ user: AuthUser?) {
        currentUser = user
    }

    func setProfile(_ profile: UserProfile?) {
        self.profile = profile
    }

    func signInAnonymously() async throws -> AuthUser {
        throw AuthError.unknown("not_implemented")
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
        currentUser = nil
        profile = nil
    }

    func getCurrentUser() async -> AuthUser? {
        currentUser
    }

    func getCurrentUserProfile() async -> UserProfile? {
        profile
    }

    nonisolated var authStateChanges: AsyncStream<AuthEvent> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }
}

private final class Mock403URLProtocol: URLProtocol, @unchecked Sendable {
    static var responseStatusCode: Int = 403
    static var responseData: Data = Data(#"{"code":"plan_limit_reached"}"#.utf8)

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: Self.responseStatusCode,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Self.responseData)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@MainActor
final class SubscriptionManagerTests: XCTestCase {

    private var defaultsSuiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "SubscriptionManagerTests.\(UUID().uuidString)"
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

    func testProfileIsProTrueDoesNotGrantProWhenRevenueCatIsInactive() async throws {
        let userID = UUID()
        let profileJSON = """
        {
          "id": "\(userID.uuidString)",
          "email": "pro-flag@example.com",
          "display_name": "Stale Profile",
          "is_anonymous": false,
          "is_pro": true
        }
        """
        let profile = try JSONDecoder().decode(UserProfile.self, from: Data(profileJSON.utf8))
        XCTAssertTrue(profile.isPro)

        let repository = MockProAuthRepository()
        await repository.setCurrentUser(AuthUser(id: userID, email: "pro-flag@example.com", isAnonymous: false))
        await repository.setProfile(profile)

        let authService = AuthService(repository: repository, defaults: defaults)
        let sessionStore = SessionStore(
            authService: authService,
            repository: repository,
            defaults: defaults,
            clearLocalData: {},
            clearCaches: {},
            hasToken: { true }
        )

        let manager = SubscriptionManager(
            defaults: defaults,
            fetchEntitlement: { ProEntitlementSnapshot(isPro: false) }
        )
        manager.setupObservers(sessionStore: sessionStore)

        await sessionStore.initialize()
        await Task.yield()

        XCTAssertEqual(sessionStore.userProfile?.isPro, true)
        XCTAssertFalse(manager.isPro, "Server profile is_pro=true must not enable Pro when RevenueCat is inactive")
        XCTAssertFalse(defaults.bool(forKey: SubscriptionManager.appGroupProKey))

        _ = await manager.refreshCustomerInfo()
        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testRevenueCatActiveGrantsProAndPersistsToAppGroup() async {
        let manager = SubscriptionManager(
            defaults: defaults,
            fetchEntitlement: { ProEntitlementSnapshot(isPro: true) }
        )

        XCTAssertFalse(manager.isPro)
        let refreshed = await manager.refreshCustomerInfo()
        XCTAssertTrue(refreshed)
        XCTAssertTrue(manager.hasReceivedRevenueCatResponse)
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testAppGroupCacheIsUsedTemporarilyBeforeRevenueCatRespondsAndOverwrittenOnResponse() async {
        defaults.set(true, forKey: SubscriptionManager.appGroupProKey)

        var nextSnapshot = ProEntitlementSnapshot(isPro: false)
        var shouldFailFetch = true

        let manager = SubscriptionManager(
            defaults: defaults,
            fetchEntitlement: {
                if shouldFailFetch {
                    throw NSError(domain: "Offline", code: -1009)
                }
                return nextSnapshot
            }
        )

        // Before RevenueCat responds (cold launch / offline), cached App Group value is used.
        XCTAssertFalse(manager.hasReceivedRevenueCatResponse)
        XCTAssertTrue(manager.isPro)

        let failedRefresh = await manager.refreshCustomerInfo()
        XCTAssertFalse(failedRefresh)
        XCTAssertFalse(manager.hasReceivedRevenueCatResponse)
        XCTAssertTrue(manager.isPro)

        // Once RevenueCat responds with FREE, cached value is overwritten.
        shouldFailFetch = false
        nextSnapshot = ProEntitlementSnapshot(isPro: false)
        let succeededRefresh = await manager.refreshCustomerInfo()
        XCTAssertTrue(succeededRefresh)
        XCTAssertTrue(manager.hasReceivedRevenueCatResponse)
        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testSubscriptionExpirationTransitionsToFreeAndUpdatesAppGroup() {
        let manager = SubscriptionManager(
            defaults: defaults,
            fetchEntitlement: { ProEntitlementSnapshot(isPro: true) }
        )

        manager.applyEntitlement(ProEntitlementSnapshot(isPro: true))
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(defaults.bool(forKey: SubscriptionManager.appGroupProKey))

        manager.applyEntitlement(ProEntitlementSnapshot(isPro: false))
        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testExtensionModeIgnoresFreeUpdateWhenAlreadyPro() {
        defaults.set(true, forKey: SubscriptionManager.appGroupProKey)

        let extensionManager = SubscriptionManager(
            defaults: defaults,
            isExtension: { true },
            fetchEntitlement: { ProEntitlementSnapshot(isPro: false) }
        )

        XCTAssertTrue(extensionManager.isPro)
        extensionManager.applyEntitlement(ProEntitlementSnapshot(isPro: false))
        XCTAssertTrue(extensionManager.isPro, "Extension mode must keep existing PRO status on FREE update")
        XCTAssertTrue(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testServer403ProErrorRequeriesRevenueCatAndAppliesResult() async {
        defaults.set(true, forKey: SubscriptionManager.appGroupProKey)

        var fetchCount = 0
        let manager = SubscriptionManager(
            defaults: defaults,
            fetchEntitlement: {
                fetchCount += 1
                return ProEntitlementSnapshot(isPro: false)
            }
        )
        XCTAssertTrue(manager.isPro)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Mock403URLProtocol.self]
        let session = URLSession(configuration: config)

        let networkManager = NetworkManager(
            session: session,
            onProForbidden: {
                await manager.refreshCustomerInfo()
            }
        )

        Mock403URLProtocol.responseStatusCode = 403
        Mock403URLProtocol.responseData = Data(#"{"message":"Pro required"}"#.utf8)

        do {
            let _: EmptyResponse = try await networkManager.request(
                endpoint: APIConstants.Endpoints.aiSummarize,
                method: "POST"
            )
            XCTFail("Expected NetworkError.forbidden")
        } catch NetworkError.forbidden {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(fetchCount, 1)
        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    // MARK: - RevenueCat identity

    func testColdLaunchNilUserDoesNotLogOutSubscriber() async {
        defaults.set(true, forKey: SubscriptionManager.appGroupProKey)
        let identity = FakeRevenueCatIdentity(appUserID: "user-a")
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser(nil)
        manager.identifyRevenueCatUser("USER-A")
        await drainMainActor()

        XCTAssertEqual(identity.logOutCompletions.count, 0)
        XCTAssertEqual(identity.logInCalls.count, 0)
        XCTAssertEqual(identity.appUserID, "user-a")
        XCTAssertTrue(manager.isPro)
    }

    func testRealSignOutLogsOutAndDropsPro() async {
        defaults.set(true, forKey: SubscriptionManager.appGroupProKey)
        let identity = FakeRevenueCatIdentity(appUserID: "user-a")
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser("USER-A")
        manager.identifyRevenueCatUser(nil)
        XCTAssertEqual(identity.logOutCompletions.count, 1)
        identity.logOutCompletions[0](.success(ProEntitlementSnapshot(isPro: false)))
        await drainMainActor()

        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testLateLogOutResponseDoesNotOverwriteNewLogin() async {
        let identity = FakeRevenueCatIdentity(appUserID: "user-a")
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser("user-a")
        manager.identifyRevenueCatUser(nil)
        manager.identifyRevenueCatUser("user-b")
        XCTAssertEqual(identity.logInCalls.count, 0, "Login waits for the pending logout")

        identity.finishLogOut(0)
        await drainMainActor()
        XCTAssertEqual(identity.logInCalls.map(\.id), ["user-b"])
        identity.finishLogIn(0, isPro: true)
        await drainMainActor()

        XCTAssertTrue(manager.isPro)
    }

    func testSigningBackInDuringLogOutStillLogsIn() async {
        let identity = FakeRevenueCatIdentity(appUserID: "user-a")
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser("user-a")
        manager.identifyRevenueCatUser(nil)
        manager.identifyRevenueCatUser("user-a")
        identity.finishLogOut(0)
        await drainMainActor()

        XCTAssertEqual(identity.logInCalls.map(\.id), ["user-a"])
    }

    func testActiveStorePurchaseIsAttachedToSignedInUser() async {
        let identity = FakeRevenueCatIdentity(appUserID: "$RCAnonymousID:1")
        identity.hasActiveStorePurchase = true
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser("user-a")
        identity.finishLogIn(0, isPro: false)
        await drainMainActor()
        XCTAssertEqual(identity.syncCompletions.count, 1)

        identity.syncCompletions[0](.success(ProEntitlementSnapshot(isPro: true)))
        await drainMainActor()
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(defaults.bool(forKey: SubscriptionManager.appGroupProKey))
    }

    func testPurchaseSyncRunsWhenIdentityIsAlreadyCorrectAndOnlyOnce() async {
        let identity = FakeRevenueCatIdentity(appUserID: "user-a")
        identity.hasActiveStorePurchase = true
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        // RevenueCat answers before the session is restored.
        manager.applyEntitlement(ProEntitlementSnapshot(isPro: false))
        await drainMainActor()
        XCTAssertEqual(identity.syncCompletions.count, 0)

        manager.identifyRevenueCatUser("user-a")
        await drainMainActor()
        identity.syncCompletions.first?(.success(ProEntitlementSnapshot(isPro: false)))
        await drainMainActor()
        manager.applyEntitlement(ProEntitlementSnapshot(isPro: false))
        await drainMainActor()
        XCTAssertEqual(identity.syncCompletions.count, 1)
    }

    func testNoPurchaseSyncWithoutActiveStorePurchase() async {
        let identity = FakeRevenueCatIdentity(appUserID: "user-a")
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser("user-a")
        manager.applyEntitlement(ProEntitlementSnapshot(isPro: false))
        await drainMainActor()

        XCTAssertEqual(identity.syncCompletions.count, 0)
        XCTAssertFalse(manager.isPro)
    }

    func testFailedLoginKeepsLastKnownProStatus() async {
        defaults.set(true, forKey: SubscriptionManager.appGroupProKey)
        let identity = FakeRevenueCatIdentity(appUserID: "$RCAnonymousID:1")
        let manager = SubscriptionManager(defaults: defaults, identityClient: identity.client)

        manager.identifyRevenueCatUser("user-a")
        identity.logInCalls[0].completion(.failure(NSError(domain: "Offline", code: -1009)))
        await drainMainActor()

        XCTAssertTrue(manager.isPro)
    }

    private func drainMainActor() async {
        for _ in 0..<20 { await Task.yield() }
    }
}

@MainActor
private final class FakeRevenueCatIdentity {
    var appUserID: String
    var logInCalls: [(id: String, completion: RevenueCatIdentityClient.Completion)] = []
    var logOutCompletions: [RevenueCatIdentityClient.Completion] = []
    var syncCompletions: [RevenueCatIdentityClient.Completion] = []
    var hasActiveStorePurchase = false

    init(appUserID: String) {
        self.appUserID = appUserID
    }

    /// Like the SDK, the identity changes only when the call finishes.
    func finishLogOut(_ index: Int) {
        appUserID = "$RCAnonymousID:test"
        logOutCompletions[index](.success(ProEntitlementSnapshot(isPro: false)))
    }

    func finishLogIn(_ index: Int, isPro: Bool) {
        appUserID = logInCalls[index].id
        logInCalls[index].completion(.success(ProEntitlementSnapshot(isPro: isPro)))
    }

    var client: RevenueCatIdentityClient {
        RevenueCatIdentityClient(
            appUserID: { self.appUserID },
            isAnonymous: { self.appUserID.hasPrefix("$RCAnonymousID:") },
            logIn: { id, completion in
                self.logInCalls.append((id, completion))
            },
            logOut: { completion in
                self.logOutCompletions.append(completion)
            },
            hasActiveStorePurchase: { self.hasActiveStorePurchase },
            syncPurchases: { completion in
                self.syncCompletions.append(completion)
            }
        )
    }
}
