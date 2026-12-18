import Foundation
import OSLog
import RevenueCat
import SwiftUI
import Combine

struct ProEntitlementSnapshot: Equatable, Sendable {
    let isPro: Bool

    static let proEntitlementIdentifiers: Set<String> = [
        "pro",
        "premium",
        "all_features",
        "com.unal.Social-Bookmark"
    ]

    init(isPro: Bool) {
        self.isPro = isPro
    }

    init(customerInfo: CustomerInfo) {
        self.isPro = Self.proEntitlementIdentifiers.contains {
            customerInfo.entitlements[$0]?.isActive == true
        }
    }
}

/// IAP ve Abonelik durumunu yöneten Singleton
@MainActor
final class SubscriptionManager: NSObject, ObservableObject {
    
    static let shared = SubscriptionManager()
    static let appGroupProKey = "isProUser"
    
    // MARK: - Published Properties
    
    /// Kullanıcı Premium mu?
    @Published var isPro: Bool = false
    
    /// Mevcut satın alma paketleri
    @Published var packages: [Package] = []
    
    /// Yükleniyor mu?
    @Published var isLoading: Bool = false
    
    /// Hata mesajı
    @Published var errorMessage: String?
    
    /// Kullanıcı satın alma işlemini kendisi iptal etti mi?
    @Published private(set) var lastPurchaseWasCancelled: Bool = false

    /// Mevcut paketler için intro/deneme uygunluk durumu (productIdentifier -> IntroEligibilityStatus)
    @Published private(set) var introEligibilityByProductID: [String: IntroEligibilityStatus] = [:]

    /// RevenueCat API Key (Info.plist üzerinden alınır)
    private var apiKey: String {
        Bundle.main.object(forInfoDictionaryKey: "REVENUECAT_API_KEY") as? String ?? ""
    }
    private var cancellables = Set<AnyCancellable>()
    private let defaults: UserDefaults
    private let isExtensionProvider: () -> Bool
    private let fetchEntitlement: () async throws -> ProEntitlementSnapshot

    private(set) var hasReceivedRevenueCatResponse = false
    private var customerInfoStreamTask: Task<Void, Never>?
    
    convenience override private init() {
        self.init(
            defaults: UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard,
            isExtension: { Bundle.main.bundlePath.hasSuffix(".appex") },
            fetchEntitlement: {
                let info = try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent)
                return ProEntitlementSnapshot(customerInfo: info)
            }
        )
    }

    init(
        defaults: UserDefaults,
        isExtension: @escaping () -> Bool = { false },
        fetchEntitlement: @escaping () async throws -> ProEntitlementSnapshot = {
            let info = try await Purchases.shared.customerInfo(fetchPolicy: .fetchCurrent)
            return ProEntitlementSnapshot(customerInfo: info)
        }
    ) {
        self.defaults = defaults
        self.isExtensionProvider = isExtension
        self.fetchEntitlement = fetchEntitlement
        super.init()
        // RevenueCat henüz yanıt vermediyse (ilk açılış / çevrimdışı) son bilinen App Group değerini geçici kullan.
        self.isPro = defaults.bool(forKey: Self.appGroupProKey)
    }
    
    func setupObservers(sessionStore: SessionStore) {
        // Identify the RevenueCat customer with the backend user id, so the server can
        // verify a subscription (RevenueCat webhook / REST) instead of trusting the app.
        sessionStore.$userId
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] userId in
                self?.identifyRevenueCatUser(userId)
            }
            .store(in: &cancellables)
    }

    private func identifyRevenueCatUser(_ userId: String?) {
        guard isConfigured, !isExtensionProvider() else { return }

        guard let userId, !userId.isEmpty else {
            guard !Purchases.shared.isAnonymous else { return }
            Purchases.shared.logOut { [weak self] customerInfo, error in
                if let error {
                    Logger.app.logError("❌ [IAP] RevenueCat logOut failed: \(error.localizedDescription)")
                    return
                }
                if let customerInfo {
                    Task { @MainActor [weak self] in
                        self?.updateProStatus(from: customerInfo)
                    }
                }
            }
            return
        }

        let appUserID = userId.lowercased()
        guard Purchases.shared.appUserID != appUserID else { return }
        Purchases.shared.logIn(appUserID) { [weak self] customerInfo, _, error in
            if let error {
                Logger.app.logError("❌ [IAP] RevenueCat logIn failed: \(error.localizedDescription)")
                return
            }
            if let customerInfo {
                Task { @MainActor [weak self] in
                    self?.updateProStatus(from: customerInfo)
                }
            }
        }
    }
    
    /// Oturum kapatıldığında durumu sıfırla
    func reset() {
        Logger.app.logDebug("🧹 [IAP] Resetting subscription status...")
        isPro = false
        hasReceivedRevenueCatResponse = false
        errorMessage = nil
        isLoading = false
        if !isExtensionProvider() {
            defaults.set(false, forKey: Self.appGroupProKey)
        }
    }
    
    // MARK: - Setup
    
    private var isConfigured = false
    
    /// `shouldFetch`: Paketleri ve durumu hemen çeksin mi? (Extension'lar için false tercih edilebilir)
    func configure(shouldFetch: Bool = true) {
        guard !isConfigured else { return }
        
        Purchases.logLevel = .info
        
        let configuration = Configuration.Builder(withAPIKey: apiKey)
            .with(userDefaults: defaults)
            .build()
            
        Purchases.configure(with: configuration)
        if shouldFetch {
            Purchases.shared.delegate = self
            startCustomerInfoStream()
            checkSubscriptionStatus()
            fetchOfferings()
        } else {
            // Extension modunda cache'den oku
            self.isPro = defaults.bool(forKey: Self.appGroupProKey)
            Logger.app.logDebug("📱 [IAP] Extension mode: Initial Pro status loaded from App Group: \(self.isPro)")
        }
        
        isConfigured = true
    }

    private func startCustomerInfoStream() {
        customerInfoStreamTask?.cancel()
        customerInfoStreamTask = Task { @MainActor [weak self] in
            for await customerInfo in Purchases.shared.customerInfoStream {
                guard !Task.isCancelled else { break }
                self?.updateProStatus(from: customerInfo)
            }
        }
    }
    
    // MARK: - Fetching

    func ensureConfiguredAndFetchOfferings() {
        if !isConfigured && !Purchases.isConfigured {
            guard !apiKey.isEmpty else {
                errorMessage = LanguageManager.shared.localized("paywall.error.load_failed")
                return
            }
            configure(shouldFetch: true)
            return
        }
        fetchOfferings()
    }
    
    func fetchOfferings() {
        guard isConfigured || Purchases.isConfigured else {
            Logger.app.logWarning("⚠️ [IAP] fetchOfferings called before Purchases configured")
            return
        }
        isLoading = true
        errorMessage = nil
        Purchases.shared.getOfferings { [weak self] (offerings, error) in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isLoading = false
                
                if let error = error {
                    Logger.app.logError("❌ [IAP] Error fetching offerings: \(error.localizedDescription)")
                    self.errorMessage = error.localizedDescription
                    return
                }
                
                let availablePackages = offerings?.current?.availablePackages ?? []
                self.packages = availablePackages
                Logger.app.logDebug("✅ [IAP] Fetched \(self.packages.count) packages")
                if availablePackages.isEmpty {
                    self.errorMessage = LanguageManager.shared.localized("paywall.error.no_plans")
                } else {
                    await self.refreshIntroEligibility(for: availablePackages)
                }
            }
        }
    }

    private func refreshIntroEligibility(for packages: [Package]) async {
        let productIDs = packages.map { $0.storeProduct.productIdentifier }
        guard !productIDs.isEmpty else { return }
        let eligibility = await Purchases.shared.checkTrialOrIntroDiscountEligibility(productIdentifiers: productIDs)
        self.introEligibilityByProductID = eligibility.mapValues { $0.status }
    }
    
    func checkSubscriptionStatus() {
        Purchases.shared.getCustomerInfo { [weak self] (info, _) in
            guard let info else { return }
            Task { @MainActor [weak self] in
                self?.updateProStatus(from: info)
            }
        }
    }

    @discardableResult
    func refreshCustomerInfo() async -> Bool {
        do {
            let snapshot = try await fetchEntitlement()
            applyEntitlement(snapshot)
            return true
        } catch {
            Logger.app.logWarning("⚠️ [IAP] Failed to refresh RevenueCat customerInfo: \(error.localizedDescription)")
            return false
        }
    }

    func refreshCustomerInfoIfConfigured() async {
        guard isConfigured, !isExtensionProvider() else { return }
        await refreshCustomerInfo()
    }
    
    // MARK: - Actions
    
    func purchase(package: Package) async -> Bool {
        isLoading = true
        errorMessage = nil
        lastPurchaseWasCancelled = false
        
        do {
            let result = try await Purchases.shared.purchase(package: package)
            isLoading = false
            
            if !result.userCancelled {
                updateProStatus(from: result.customerInfo)
                return true
            } else {
                lastPurchaseWasCancelled = true
                return false
            }
        } catch {
            isLoading = false
            if Self.isPurchaseCancelledError(error) {
                lastPurchaseWasCancelled = true
                return false
            }
            Logger.app.logError("❌ [IAP] Purchase failed: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
            return false
        }
    }

    private static func isPurchaseCancelledError(_ error: Error) -> Bool {
        if let rcError = error as? RevenueCat.ErrorCode, rcError == .purchaseCancelledError {
            return true
        }
        let nsError = error as NSError
        return nsError.domain == RevenueCat.ErrorCode.errorDomain
            && nsError.code == RevenueCat.ErrorCode.purchaseCancelledError.rawValue
    }
    
    func restorePurchases() async -> Bool {
        isLoading = true
        errorMessage = nil
        
        do {
            let info = try await Purchases.shared.restorePurchases()
            isLoading = false
            updateProStatus(from: info)
            return isPro
        } catch {
            isLoading = false
            Logger.app.logError("❌ [IAP] Restore failed: \(error.localizedDescription)")
            errorMessage = error.localizedDescription
            return false
        }
    }
    
    // MARK: - Helpers

    func applyCustomerInfo(_ customerInfo: CustomerInfo) {
        updateProStatus(from: customerInfo)
    }

    func applyEntitlement(_ snapshot: ProEntitlementSnapshot) {
        let proActive = snapshot.isPro
        let isExtension = isExtensionProvider()

        // Extension modundaysak ve yeni durum FREE ise,
        // ana uygulamadan gelen PRO durumunu ezmemek için güncellemeyi atla.
        if isExtension && !proActive && self.isPro {
            Logger.app.logWarning("⚠️ [IAP] Extension mode: Ignoring FREE update from RevenueCat to keep existing PRO status.")
            return
        }

        hasReceivedRevenueCatResponse = true
        isPro = proActive

        if proActive {
            Logger.app.logDebug("✅ [IAP] User status updated to: PRO (via RevenueCat)")
        } else {
            Logger.app.logDebug("ℹ️ [IAP] User status updated to: FREE (via RevenueCat)")
        }

        // App Group'a kaydet (Share Extension da hemen görsün)
        defaults.set(proActive, forKey: Self.appGroupProKey)
        Logger.app.logDebug("💾 [IAP] Pro status synced to App Group: \(proActive ? "PRO" : "FREE")")
    }
    
    private func updateProStatus(from customerInfo: CustomerInfo) {
        let activeEntitlements = customerInfo.entitlements.active.keys
        Logger.app.logDebug("📦 [IAP] Active Entitlements: \(activeEntitlements)")
        applyEntitlement(ProEntitlementSnapshot(customerInfo: customerInfo))
    }
}

// MARK: - Delegate

extension SubscriptionManager: PurchasesDelegate {
    nonisolated func purchases(_ purchases: Purchases, receivedUpdated customerInfo: CustomerInfo) {
        Task { @MainActor [weak self] in
            self?.updateProStatus(from: customerInfo)
        }
    }
}
