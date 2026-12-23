import Combine
import Foundation
import RevenueCat

// MARK: - Paywall Reason

enum PaywallReason: String, Equatable, Hashable, CaseIterable, Identifiable, Sendable {
    case podcast
    case aiSummary
    case bookmarkLimit
    case categoryLimit
    case sync
    case document
    case ocr
    case general

    var id: Self { self }

    nonisolated var headlineKey: String {
        switch self {
        case .podcast: return "paywall.reason.podcast.title"
        case .aiSummary: return "paywall.reason.ai_summary.title"
        case .bookmarkLimit: return "paywall.reason.bookmark_limit.title"
        case .categoryLimit: return "paywall.reason.category_limit.title"
        case .sync: return "paywall.reason.sync.title"
        case .document: return "paywall.reason.document.title"
        case .ocr: return "paywall.reason.ocr.title"
        case .general: return "paywall.reason.general.title"
        }
    }

    nonisolated var subtitleKey: String {
        switch self {
        case .podcast: return "paywall.reason.podcast.subtitle"
        case .aiSummary: return "paywall.reason.ai_summary.subtitle"
        case .bookmarkLimit: return "paywall.reason.bookmark_limit.subtitle"
        case .categoryLimit: return "paywall.reason.category_limit.subtitle"
        case .sync: return "paywall.reason.sync.subtitle"
        case .document: return "paywall.reason.document.subtitle"
        case .ocr: return "paywall.reason.ocr.subtitle"
        case .general: return "paywall.reason.general.subtitle"
        }
    }

    nonisolated var heroCenterSymbol: String {
        switch self {
        case .podcast: return "headphones"
        case .aiSummary: return "sparkles"
        case .bookmarkLimit: return "bookmark.fill"
        case .categoryLimit: return "folder.fill"
        case .sync: return "arrow.triangle.2.circlepath"
        case .document: return "doc.text.fill"
        case .ocr: return "text.viewfinder"
        case .general: return "sparkles"
        }
    }

    nonisolated var highlightedBenefitID: PaywallBenefitID? {
        switch self {
        case .podcast:
            return .aiPodcast
        case .aiSummary:
            return .aiSummaries
        case .bookmarkLimit, .categoryLimit, .document, .ocr:
            return .unlimitedSavesAndCategories
        case .sync:
            return .cloudSync
        case .general:
            return nil
        }
    }
}

// MARK: - Benefits

enum PaywallBenefitID: String, Equatable, Hashable, CaseIterable, Sendable {
    case aiSummaries
    case aiPodcast
    case unlimitedSavesAndCategories
    case cloudSync

    nonisolated var iconName: String {
        switch self {
        case .aiSummaries: return "sparkles"
        case .aiPodcast: return "headphones"
        case .unlimitedSavesAndCategories: return "infinity"
        case .cloudSync: return "arrow.triangle.2.circlepath.icloud.fill"
        }
    }

    nonisolated var titleKey: String {
        switch self {
        case .aiSummaries: return "paywall.benefit.ai_summaries.title"
        case .aiPodcast: return "paywall.benefit.ai_podcast.title"
        case .unlimitedSavesAndCategories: return "paywall.benefit.unlimited.title"
        case .cloudSync: return "paywall.benefit.sync.title"
        }
    }

    nonisolated var subtitleKey: String {
        switch self {
        case .aiSummaries: return "paywall.benefit.ai_summaries.subtitle"
        case .aiPodcast: return "paywall.benefit.ai_podcast.subtitle"
        case .unlimitedSavesAndCategories: return "paywall.benefit.unlimited.subtitle"
        case .cloudSync: return "paywall.benefit.sync.subtitle"
        }
    }
}

struct PaywallBenefit: Identifiable, Equatable, Sendable {
    let id: PaywallBenefitID
    let iconName: String
    let titleKey: String
    let subtitleKey: String
    let isHighlighted: Bool
}

// MARK: - Plans & Pricing

enum PaywallPlanKind: Int, Equatable, Hashable, CaseIterable, Sendable {
    case annual = 0
    case monthly = 1
    case lifetime = 2
    case other = 3
}

enum PaywallPeriodUnit: Equatable, Hashable, Sendable {
    case day
    case week
    case month
    case year
}

enum PaywallAnnualBadge: Equatable, Sendable {
    case savingsPercent(Int)
    case bestValue
}

struct PaywallPlan: Identifiable, Equatable, Sendable {
    let id: String
    let kind: PaywallPlanKind
    let price: Decimal
    let localizedPriceString: String
    let localizedPricePerMonth: String?
    let trialDays: Int?
    let periodUnit: PaywallPeriodUnit?
    let periodValue: Int

    nonisolated init(
        id: String,
        kind: PaywallPlanKind,
        price: Decimal,
        localizedPriceString: String,
        localizedPricePerMonth: String? = nil,
        trialDays: Int? = nil,
        periodUnit: PaywallPeriodUnit? = nil,
        periodValue: Int = 1
    ) {
        self.id = id
        self.kind = kind
        self.price = price
        self.localizedPriceString = localizedPriceString
        self.localizedPricePerMonth = localizedPricePerMonth
        self.trialDays = trialDays
        self.periodUnit = periodUnit
        self.periodValue = periodValue
    }
}

// MARK: - ViewModel

@MainActor
final class PaywallViewModel: ObservableObject {

    // MARK: - Published State

    @Published private(set) var plans: [PaywallPlan] = []
    @Published var selectedPlanID: String?
    @Published private(set) var isLoadingOfferings: Bool = false
    @Published private(set) var offeringsErrorMessage: String?
    @Published private(set) var isProcessingPurchase: Bool = false
    @Published var purchaseAlertMessage: String?
    @Published var showingNoActiveSubscriptionAlert: Bool = false
    @Published private(set) var didUnlockPro: Bool = false
    @Published private(set) var successHapticCount: Int = 0

    let reason: PaywallReason
    let customSubtitle: String?

    // MARK: - Dependencies

    private var cancellables = Set<AnyCancellable>()
    private let subscriptionManager: SubscriptionManager?
    private let loadOfferingsHandler: () -> Void
    private let purchasePlanHandler: (PaywallPlan) async -> (succeeded: Bool, cancelled: Bool, errorMessage: String?)
    private let restoreHandler: () async -> (isPro: Bool, errorMessage: String?)

    deinit {
        cancellables.removeAll()
    }

    // MARK: - Computed Properties

    var selectedPlan: PaywallPlan? {
        if let selectedPlanID, let match = plans.first(where: { $0.id == selectedPlanID }) {
            return match
        }
        return plans.first
    }

    var annualBadge: PaywallAnnualBadge? {
        Self.annualBadge(for: plans)
    }

    var orderedBenefits: [PaywallBenefit] {
        Self.orderedBenefits(for: reason)
    }

    var ctaTitleKey: String {
        Self.ctaTitleKey(for: selectedPlan)
    }

    // MARK: - Initialization

    convenience init(reason: PaywallReason = .general, customSubtitle: String? = nil) {
        self.init(
            reason: reason,
            customSubtitle: customSubtitle,
            subscriptionManager: .shared
        )
    }

    init(
        reason: PaywallReason = .general,
        customSubtitle: String? = nil,
        subscriptionManager: SubscriptionManager
    ) {
        self.reason = reason
        let trimmed = customSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customSubtitle = (trimmed?.isEmpty == false) ? trimmed : nil
        self.subscriptionManager = subscriptionManager

        self.loadOfferingsHandler = { [weak subscriptionManager] in
            subscriptionManager?.ensureConfiguredAndFetchOfferings()
        }
        self.purchasePlanHandler = { [weak subscriptionManager] plan in
            guard let subscriptionManager else {
                return (false, false, LanguageManager.shared.localized("paywall.error.purchase_failed"))
            }
            guard let package = Self.findPackage(id: plan.id, in: subscriptionManager.packages) else {
                return (false, false, LanguageManager.shared.localized("paywall.error.purchase_failed"))
            }
            let succeeded = await subscriptionManager.purchase(package: package)
            return (succeeded, subscriptionManager.lastPurchaseWasCancelled, subscriptionManager.errorMessage)
        }
        self.restoreHandler = { [weak subscriptionManager] in
            guard let subscriptionManager else {
                return (false, LanguageManager.shared.localized("paywall.error.restore_failed"))
            }
            let isPro = await subscriptionManager.restorePurchases()
            return (isPro, subscriptionManager.errorMessage)
        }

        bindSubscriptionManager(subscriptionManager)
        syncFromSubscriptionManager(subscriptionManager)
    }

    /// Testable initializer without StoreKit / RevenueCat dependency.
    init(
        reason: PaywallReason = .general,
        customSubtitle: String? = nil,
        initialPlans: [PaywallPlan],
        isLoadingOfferings: Bool = false,
        offeringsErrorMessage: String? = nil,
        loadOfferingsHandler: @escaping () -> Void = {},
        purchasePlanHandler: @escaping (PaywallPlan) async -> (succeeded: Bool, cancelled: Bool, errorMessage: String?) = { _ in (false, false, nil) },
        restoreHandler: @escaping () async -> (isPro: Bool, errorMessage: String?) = { (false, nil) }
    ) {
        self.reason = reason
        let trimmed = customSubtitle?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.customSubtitle = (trimmed?.isEmpty == false) ? trimmed : nil
        self.subscriptionManager = nil
        self.loadOfferingsHandler = loadOfferingsHandler
        self.purchasePlanHandler = purchasePlanHandler
        self.restoreHandler = restoreHandler
        self.isLoadingOfferings = isLoadingOfferings
        self.offeringsErrorMessage = offeringsErrorMessage
        applyPlans(initialPlans)
    }

    // MARK: - Intents

    func onAppear() {
        if plans.isEmpty {
            loadOfferingsHandler()
        }
    }

    func retryLoadOfferings() {
        offeringsErrorMessage = nil
        isLoadingOfferings = true
        loadOfferingsHandler()
    }

    func selectPlan(_ id: String) {
        guard !isProcessingPurchase, plans.contains(where: { $0.id == id }) else { return }
        selectedPlanID = id
    }

    func purchaseSelected() async {
        guard !isProcessingPurchase, let plan = selectedPlan else { return }
        isProcessingPurchase = true
        purchaseAlertMessage = nil

        let result = await purchasePlanHandler(plan)
        isProcessingPurchase = false

        if result.succeeded {
            successHapticCount += 1
            didUnlockPro = true
        } else if result.cancelled {
            // User cancelled silently
        } else {
            purchaseAlertMessage = result.errorMessage ?? LanguageManager.shared.localized("paywall.error.purchase_failed")
        }
    }

    func restorePurchases() async {
        guard !isProcessingPurchase else { return }
        isProcessingPurchase = true
        purchaseAlertMessage = nil
        showingNoActiveSubscriptionAlert = false

        let result = await restoreHandler()
        isProcessingPurchase = false

        if result.isPro {
            successHapticCount += 1
            didUnlockPro = true
        } else if let errorMessage = result.errorMessage, !errorMessage.isEmpty {
            purchaseAlertMessage = errorMessage
        } else {
            showingNoActiveSubscriptionAlert = true
        }
    }

    // MARK: - SubscriptionManager Sync

    private func bindSubscriptionManager(_ manager: SubscriptionManager) {
        Publishers.CombineLatest4(
            manager.$packages,
            manager.$isLoading,
            manager.$errorMessage,
            manager.$introEligibilityByProductID
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self, weak manager] _, _, _, _ in
            guard let self, let manager else { return }
            self.syncFromSubscriptionManager(manager)
        }
        .store(in: &cancellables)
    }

    private func syncFromSubscriptionManager(_ manager: SubscriptionManager) {
        let mappedPlans = manager.packages.map { package in
            Self.makePlan(
                from: package,
                eligibility: manager.introEligibilityByProductID[package.storeProduct.productIdentifier]
            )
        }
        applyPlans(mappedPlans)

        if !isProcessingPurchase {
            isLoadingOfferings = manager.isLoading && plans.isEmpty
            offeringsErrorMessage = plans.isEmpty ? manager.errorMessage : nil
        }
    }

    func applyPlans(_ rawPlans: [PaywallPlan]) {
        let sorted = Self.orderedPlans(from: rawPlans)
        self.plans = sorted
        if let current = selectedPlanID, sorted.contains(where: { $0.id == current }) {
            return
        }
        self.selectedPlanID = Self.defaultSelectedPlanID(in: sorted)
    }

    // MARK: - Pure Business Logic (Unit Tested)

    nonisolated static func orderedPlans(from rawPlans: [PaywallPlan]) -> [PaywallPlan] {
        rawPlans.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.kind.rawValue != rhs.element.kind.rawValue {
                    return lhs.element.kind.rawValue < rhs.element.kind.rawValue
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    nonisolated static func defaultSelectedPlanID(in plans: [PaywallPlan]) -> String? {
        if let annual = plans.first(where: { $0.kind == .annual }) {
            return annual.id
        }
        return plans.first?.id
    }

    nonisolated static func annualBadge(for plans: [PaywallPlan]) -> PaywallAnnualBadge? {
        let annual = plans.first(where: { $0.kind == .annual })
        let monthly = plans.first(where: { $0.kind == .monthly })
        return annualBadge(annualPrice: annual?.price, monthlyPrice: monthly?.price)
    }

    /// Calculates annual savings percentage from StoreKit prices: `1 - annual / (monthly * 12)`,
    /// rounded to the nearest 5%. Returns `.bestValue` if no monthly package is available.
    nonisolated static func annualBadge(annualPrice: Decimal?, monthlyPrice: Decimal?) -> PaywallAnnualBadge? {
        guard let annualPrice, annualPrice > 0 else { return nil }
        guard let monthlyPrice, monthlyPrice > 0 else { return .bestValue }

        let yearlyAtMonthlyRate = monthlyPrice * 12
        guard yearlyAtMonthlyRate > 0 else { return .bestValue }

        let annualDouble = NSDecimalNumber(decimal: annualPrice).doubleValue
        let yearlyDouble = NSDecimalNumber(decimal: yearlyAtMonthlyRate).doubleValue
        let rawPercent = (1.0 - (annualDouble / yearlyDouble)) * 100.0
        let rounded = Int((rawPercent / 5.0).rounded()) * 5

        guard rounded >= 5 else { return nil }
        return .savingsPercent(rounded)
    }

    nonisolated static func trialDays(
        value: Int,
        unit: PaywallPeriodUnit,
        numberOfPeriods: Int = 1
    ) -> Int? {
        guard value > 0, numberOfPeriods > 0 else { return nil }
        switch unit {
        case .day:
            return value * numberOfPeriods
        case .week:
            return value * 7 * numberOfPeriods
        case .month:
            return value * 30 * numberOfPeriods
        case .year:
            return value * 365 * numberOfPeriods
        }
    }

    nonisolated static func ctaTitleKey(for plan: PaywallPlan?) -> String {
        guard let plan else { return "paywall.cta.continue_pro" }
        if plan.trialDays != nil {
            return "paywall.cta.start_trial"
        }
        switch plan.kind {
        case .annual: return "paywall.cta.continue_annual"
        case .monthly: return "paywall.cta.continue_monthly"
        case .lifetime: return "paywall.cta.buy_lifetime"
        case .other: return "paywall.cta.continue_pro"
        }
    }

    nonisolated static func orderedBenefits(for reason: PaywallReason) -> [PaywallBenefit] {
        let highlightedID = reason.highlightedBenefitID
        var orderedIDs = PaywallBenefitID.allCases

        if let highlightedID, let index = orderedIDs.firstIndex(of: highlightedID) {
            orderedIDs.remove(at: index)
            orderedIDs.insert(highlightedID, at: 0)
        }

        return orderedIDs.map { id in
            PaywallBenefit(
                id: id,
                iconName: id.iconName,
                titleKey: id.titleKey,
                subtitleKey: id.subtitleKey,
                isHighlighted: id == highlightedID
            )
        }
    }

    nonisolated static func periodShortKey(for plan: PaywallPlan) -> String {
        switch plan.periodUnit {
        case .year: return "paywall.period.year_short"
        case .month: return "paywall.period.month_short"
        case .week: return "paywall.period.week_short"
        case .day: return "paywall.period.day_short"
        case nil:
            switch plan.kind {
            case .annual: return "paywall.period.year_short"
            case .monthly: return "paywall.period.month_short"
            case .lifetime, .other: return "paywall.period.month_short"
            }
        }
    }

    nonisolated static func billingNote(
        for plan: PaywallPlan?,
        localized: (String) -> String,
        localizedFormat: (String, CVarArg...) -> String
    ) -> String {
        guard let plan else {
            return localized("paywall.billing.cancel_anytime")
        }

        if plan.kind == .lifetime {
            return localizedFormat("paywall.billing.lifetime %@", plan.localizedPriceString)
        }

        let periodShort = localized(periodShortKey(for: plan))
        if let trialDays = plan.trialDays {
            return localizedFormat(
                "paywall.billing.trial_subscription %lld %@ %@",
                trialDays,
                plan.localizedPriceString,
                periodShort
            )
        }

        return localizedFormat(
            "paywall.billing.auto_renew %@ %@",
            plan.localizedPriceString,
            periodShort
        )
    }

    // MARK: - RevenueCat Package Mapping

    nonisolated static func makePlan(
        from package: Package,
        eligibility: IntroEligibilityStatus? = nil
    ) -> PaywallPlan {
        let product = package.storeProduct
        let kind = mapPackageType(package.packageType)
        let periodUnit = product.subscriptionPeriod.map { mapPeriodUnit($0.unit) }
        let periodValue = product.subscriptionPeriod?.value ?? 1

        var localizedPerMonth: String? = nil
        if kind == .annual {
            if let direct = product.localizedPricePerMonth {
                localizedPerMonth = direct
            } else if let formatter = product.priceFormatter {
                let monthlyDecimal = (product.price as NSDecimalNumber)
                    .dividing(by: NSDecimalNumber(value: 12))
                localizedPerMonth = formatter.string(from: monthlyDecimal)
            }
        }

        let computedTrialDays: Int?
        if eligibility != .ineligible,
           let intro = product.introductoryDiscount,
           intro.paymentMode == .freeTrial {
            computedTrialDays = trialDays(
                value: intro.subscriptionPeriod.value,
                unit: mapPeriodUnit(intro.subscriptionPeriod.unit),
                numberOfPeriods: intro.numberOfPeriods
            )
        } else {
            computedTrialDays = nil
        }

        return PaywallPlan(
            id: package.identifier,
            kind: kind,
            price: product.price,
            localizedPriceString: product.localizedPriceString,
            localizedPricePerMonth: localizedPerMonth,
            trialDays: computedTrialDays,
            periodUnit: periodUnit,
            periodValue: periodValue
        )
    }

    nonisolated private static func mapPackageType(_ packageType: PackageType) -> PaywallPlanKind {
        switch packageType {
        case .annual: return .annual
        case .monthly: return .monthly
        case .lifetime: return .lifetime
        default: return .other
        }
    }

    nonisolated private static func mapPeriodUnit(_ unit: RevenueCat.SubscriptionPeriod.Unit) -> PaywallPeriodUnit {
        switch unit {
        case .day: return .day
        case .week: return .week
        case .month: return .month
        case .year: return .year
        @unknown default: return .month
        }
    }

    private static func findPackage(id: String, in packages: [Package]) -> Package? {
        packages.first(where: { $0.identifier == id })
    }
}
