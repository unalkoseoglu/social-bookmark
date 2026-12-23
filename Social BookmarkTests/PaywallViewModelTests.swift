import SwiftUI
import XCTest
@testable import Social_Bookmark

@MainActor
final class PaywallViewModelTests: XCTestCase {

    // MARK: - Annual Savings Badge

    func testAnnualBadgeRoundsSavingsToNearestFivePercent() {
        // 1 - 39.99 / (4.99 * 12) = 0.33216 -> 33.2% -> 35%
        let badge35 = PaywallViewModel.annualBadge(
            annualPrice: Decimal(string: "39.99"),
            monthlyPrice: Decimal(string: "4.99")
        )
        XCTAssertEqual(badge35, .savingsPercent(35))

        // 1 - 99.99 / (9.99 * 12) = 0.1659 -> 16.6% -> 15%
        let badge15 = PaywallViewModel.annualBadge(
            annualPrice: Decimal(string: "99.99"),
            monthlyPrice: Decimal(string: "9.99")
        )
        XCTAssertEqual(badge15, .savingsPercent(15))

        // 1 - 99 / 120 = 0.175 -> 17.5% -> 20%
        let badge20 = PaywallViewModel.annualBadge(
            annualPrice: Decimal(99),
            monthlyPrice: Decimal(10)
        )
        XCTAssertEqual(badge20, .savingsPercent(20))
    }

    func testAnnualBadgeReturnsBestValueWhenMonthlyMissing() {
        let badge = PaywallViewModel.annualBadge(
            annualPrice: Decimal(string: "39.99"),
            monthlyPrice: nil
        )
        XCTAssertEqual(badge, .bestValue)
    }

    func testAnnualBadgeReturnsNilWhenAnnualMissingOrZeroSavings() {
        XCTAssertNil(
            PaywallViewModel.annualBadge(annualPrice: nil, monthlyPrice: Decimal(string: "5.99"))
        )
        XCTAssertNil(
            PaywallViewModel.annualBadge(annualPrice: Decimal(60), monthlyPrice: Decimal(5))
        )
        XCTAssertNil(
            PaywallViewModel.annualBadge(annualPrice: Decimal(59), monthlyPrice: Decimal(5))
        )
    }

    // MARK: - Default Selection & Plan Ordering

    func testOrderedPlansAndDefaultSelectionPreferAnnual() {
        let monthly = PaywallPlan(id: "m", kind: .monthly, price: 5.99, localizedPriceString: "$5.99", periodUnit: .month)
        let lifetime = PaywallPlan(id: "l", kind: .lifetime, price: 79.99, localizedPriceString: "$79.99")
        let annual = PaywallPlan(id: "a", kind: .annual, price: 39.99, localizedPriceString: "$39.99", localizedPricePerMonth: "$3.33", periodUnit: .year)

        let vm = PaywallViewModel(initialPlans: [lifetime, monthly, annual])

        XCTAssertEqual(vm.plans.map(\.id), ["a", "m", "l"])
        XCTAssertEqual(vm.selectedPlanID, "a")
        XCTAssertEqual(vm.selectedPlan?.id, "a")
    }

    func testDefaultSelectionFallsBackToFirstWhenNoAnnual() {
        let monthly = PaywallPlan(id: "m", kind: .monthly, price: 5.99, localizedPriceString: "$5.99", periodUnit: .month)
        let lifetime = PaywallPlan(id: "l", kind: .lifetime, price: 79.99, localizedPriceString: "$79.99")

        let vm = PaywallViewModel(initialPlans: [lifetime, monthly])

        XCTAssertEqual(vm.plans.map(\.id), ["m", "l"])
        XCTAssertEqual(vm.selectedPlanID, "m")
        XCTAssertNil(PaywallViewModel.defaultSelectedPlanID(in: []))
    }

    // MARK: - CTA Title & Trial Days

    func testCTATitleKeyMatchesSelectedPlanAndTrialState() {
        let annualNoTrial = PaywallPlan(id: "a", kind: .annual, price: 39.99, localizedPriceString: "$39.99", periodUnit: .year)
        let annualTrial = PaywallPlan(id: "at", kind: .annual, price: 39.99, localizedPriceString: "$39.99", trialDays: 7, periodUnit: .year)
        let monthly = PaywallPlan(id: "m", kind: .monthly, price: 5.99, localizedPriceString: "$5.99", periodUnit: .month)
        let monthlyTrial = PaywallPlan(id: "mt", kind: .monthly, price: 5.99, localizedPriceString: "$5.99", trialDays: 3, periodUnit: .month)
        let lifetime = PaywallPlan(id: "l", kind: .lifetime, price: 79.99, localizedPriceString: "$79.99")

        XCTAssertEqual(PaywallViewModel.ctaTitleKey(for: annualNoTrial), "paywall.cta.continue_annual")
        XCTAssertEqual(PaywallViewModel.ctaTitleKey(for: annualTrial), "paywall.cta.start_trial")
        XCTAssertEqual(PaywallViewModel.ctaTitleKey(for: monthly), "paywall.cta.continue_monthly")
        XCTAssertEqual(PaywallViewModel.ctaTitleKey(for: monthlyTrial), "paywall.cta.start_trial")
        XCTAssertEqual(PaywallViewModel.ctaTitleKey(for: lifetime), "paywall.cta.buy_lifetime")
        XCTAssertEqual(PaywallViewModel.ctaTitleKey(for: nil), "paywall.cta.continue_pro")
    }

    func testTrialDaysConversion() {
        XCTAssertEqual(PaywallViewModel.trialDays(value: 1, unit: .week), 7)
        XCTAssertEqual(PaywallViewModel.trialDays(value: 2, unit: .week), 14)
        XCTAssertEqual(PaywallViewModel.trialDays(value: 3, unit: .day), 3)
        XCTAssertEqual(PaywallViewModel.trialDays(value: 1, unit: .month), 30)
        XCTAssertEqual(PaywallViewModel.trialDays(value: 1, unit: .day, numberOfPeriods: 7), 7)
        XCTAssertNil(PaywallViewModel.trialDays(value: 0, unit: .day))
    }

    // MARK: - Reason -> Headline & Highlighted Benefit Mapping

    func testReasonMapsToHeadlineAndOrdersHighlightedBenefitFirst() {
        let expectations: [(PaywallReason, PaywallBenefitID?)] = [
            (.podcast, .aiPodcast),
            (.aiSummary, .aiSummaries),
            (.bookmarkLimit, .unlimitedSavesAndCategories),
            (.categoryLimit, .unlimitedSavesAndCategories),
            (.document, .unlimitedSavesAndCategories),
            (.ocr, .unlimitedSavesAndCategories),
            (.sync, .cloudSync),
            (.general, nil)
        ]

        for (reason, expectedBenefit) in expectations {
            let benefits = PaywallViewModel.orderedBenefits(for: reason)
            XCTAssertEqual(benefits.count, 4)

            if let expectedBenefit {
                XCTAssertEqual(benefits.first?.id, expectedBenefit, "Expected \(expectedBenefit) first for \(reason)")
                XCTAssertTrue(benefits.first?.isHighlighted == true)
                XCTAssertTrue(benefits.dropFirst().allSatisfy { !$0.isHighlighted })
            } else {
                XCTAssertTrue(benefits.allSatisfy { !$0.isHighlighted })
            }
        }

        // Distinct headline keys per reason
        let headlineKeys = Set(PaywallReason.allCases.map(\.headlineKey))
        XCTAssertEqual(headlineKeys.count, PaywallReason.allCases.count)
    }

    // MARK: - Billing Note

    func testBillingNoteFormatsSubscriptionTrialAndLifetime() {
        let annualTrial = PaywallPlan(id: "a", kind: .annual, price: 39.99, localizedPriceString: "$39.99", trialDays: 7, periodUnit: .year)
        let monthly = PaywallPlan(id: "m", kind: .monthly, price: 5.99, localizedPriceString: "$5.99", periodUnit: .month)
        let lifetime = PaywallPlan(id: "l", kind: .lifetime, price: 79.99, localizedPriceString: "$79.99")

        let trialNote = PaywallViewModel.billingNote(
            for: annualTrial,
            localized: { $0 },
            localizedFormat: { key, args in
                "\(key):\(args.map { "\($0)" }.joined(separator: ","))"
            }
        )
        XCTAssertEqual(trialNote, "paywall.billing.trial_subscription %lld %@ %@:7,$39.99,paywall.period.year_short")

        let monthlyNote = PaywallViewModel.billingNote(
            for: monthly,
            localized: { $0 },
            localizedFormat: { key, args in
                "\(key):\(args.map { "\($0)" }.joined(separator: ","))"
            }
        )
        XCTAssertEqual(monthlyNote, "paywall.billing.auto_renew %@ %@:$5.99,paywall.period.month_short")

        let lifetimeNote = PaywallViewModel.billingNote(
            for: lifetime,
            localized: { $0 },
            localizedFormat: { key, args in
                "\(key):\(args.map { "\($0)" }.joined(separator: ","))"
            }
        )
        XCTAssertEqual(lifetimeNote, "paywall.billing.lifetime %@:$79.99")
    }

    // MARK: - Purchase & Restore Outcomes

    func testPurchaseCancellationIsSilentAndSuccessSetsUnlock() async {
        let annual = PaywallPlan(id: "a", kind: .annual, price: 39.99, localizedPriceString: "$39.99", periodUnit: .year)

        let cancelVM = PaywallViewModel(
            initialPlans: [annual],
            purchasePlanHandler: { _ in (false, true, nil) }
        )
        await cancelVM.purchaseSelected()
        XCTAssertFalse(cancelVM.didUnlockPro)
        XCTAssertNil(cancelVM.purchaseAlertMessage)
        XCTAssertFalse(cancelVM.isProcessingPurchase)

        let errorVM = PaywallViewModel(
            initialPlans: [annual],
            purchasePlanHandler: { _ in (false, false, "Payment failed") }
        )
        await errorVM.purchaseSelected()
        XCTAssertFalse(errorVM.didUnlockPro)
        XCTAssertEqual(errorVM.purchaseAlertMessage, "Payment failed")

        let successVM = PaywallViewModel(
            initialPlans: [annual],
            purchasePlanHandler: { _ in (true, false, nil) }
        )
        await successVM.purchaseSelected()
        XCTAssertTrue(successVM.didUnlockPro)
        XCTAssertEqual(successVM.successHapticCount, 1)
    }

    func testRestoreShowsAlertWhenNoActiveProAndUnlocksWhenFound() async {
        let emptyRestoreVM = PaywallViewModel(
            initialPlans: [],
            restoreHandler: { (false, nil) }
        )
        await emptyRestoreVM.restorePurchases()
        XCTAssertTrue(emptyRestoreVM.showingNoActiveSubscriptionAlert)
        XCTAssertFalse(emptyRestoreVM.didUnlockPro)

        let proRestoreVM = PaywallViewModel(
            initialPlans: [],
            restoreHandler: { (true, nil) }
        )
        await proRestoreVM.restorePurchases()
        XCTAssertFalse(proRestoreVM.showingNoActiveSubscriptionAlert)
        XCTAssertTrue(proRestoreVM.didUnlockPro)
        XCTAssertEqual(proRestoreVM.successHapticCount, 1)
    }

    // MARK: - Localization & Layout

    func testPaywallLocalizationKeysExistInTurkishAndEnglish() {
        var keys: [String] = [
            "common.close",
            "paywall.plan.annual",
            "paywall.plan.monthly",
            "paywall.plan.lifetime",
            "paywall.plan.lifetime_subtitle",
            "paywall.plan.pro",
            "paywall.plan.per_month %@",
            "paywall.period.year_short",
            "paywall.period.month_short",
            "paywall.period.week_short",
            "paywall.period.day_short",
            "paywall.badge.save_percent %lld",
            "paywall.badge.best_value",
            "paywall.badge.trial_days %lld",
            "paywall.cta.start_trial",
            "paywall.cta.continue_annual",
            "paywall.cta.continue_monthly",
            "paywall.cta.buy_lifetime",
            "paywall.cta.continue_pro",
            "paywall.timeline.today",
            "paywall.timeline.full_access",
            "paywall.timeline.two_days_before",
            "paywall.timeline.reminder",
            "paywall.timeline.day_n %lld",
            "paywall.billing.cancel_anytime",
            "paywall.billing.lifetime %@",
            "paywall.billing.trial_subscription %lld %@ %@",
            "paywall.billing.auto_renew %@ %@",
            "paywall.action.restore",
            "paywall.action.retry",
            "paywall.legal.terms",
            "paywall.legal.privacy",
            "paywall.loading_plans",
            "paywall.error.load_failed",
            "paywall.error.no_plans",
            "paywall.error.purchase_failed",
            "paywall.error.restore_failed",
            "paywall.restore.not_found_title",
            "paywall.restore.not_found_message",
            "paywall.success.welcome_title",
            "paywall.signin_prompt",
            "settings.privacy_policy"
        ]
        keys += PaywallReason.allCases.map(\.headlineKey)
        keys += PaywallReason.allCases.map(\.subtitleKey)
        keys += PaywallBenefitID.allCases.map(\.titleKey)
        keys += PaywallBenefitID.allCases.map(\.subtitleKey)

        let appBundle = Bundle(for: SubscriptionManager.self)
        for lang in ["tr", "en"] {
            guard let path = appBundle.path(forResource: lang, ofType: "lproj"),
                  let bundle = Bundle(path: path) else {
                XCTFail("Missing lproj bundle for \(lang)")
                continue
            }
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "__MISSING__", table: nil)
                XCTAssertNotEqual(value, "__MISSING__", "Missing \(lang) localization for \(key)")
                XCTAssertFalse(value.isEmpty, "Empty \(lang) localization for \(key)")
            }

            let removedAdFree = bundle.localizedString(forKey: "paywall.feature.ad_free", value: "__MISSING__", table: nil)
            XCTAssertEqual(removedAdFree, "__MISSING__", "Removed ad-free key still present in \(lang)")
        }
    }

    func testLegalURLConstantsAreValidHTTPSURLs() {
        XCTAssertEqual(APIConstants.Legal.termsOfUseURL.scheme, "https")
        XCTAssertFalse(APIConstants.Legal.termsOfUseURL.host?.isEmpty ?? true)
        XCTAssertEqual(APIConstants.Legal.privacyPolicyURL.scheme, "https")
        XCTAssertFalse(APIConstants.Legal.privacyPolicyURL.host?.isEmpty ?? true)
    }

    func testPaywallContentFitsIPhoneSEWidthAcrossDynamicTypeSizes() {
        let plans = samplePlans()

        for width in [CGFloat(375), CGFloat(440)] {
            for typeSize in [DynamicTypeSize.large, .accessibility2, .accessibility4] {
                let view = PaywallContentView(
                    viewModel: PaywallViewModel(reason: .podcast, initialPlans: plans)
                )
                .environment(\.dynamicTypeSize, typeSize)

                let controller = UIHostingController(rootView: view)
                let size = controller.sizeThatFits(
                    in: CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
                )
                XCTAssertGreaterThan(size.height, 0)
                XCTAssertLessThanOrEqual(size.width, width + 0.5, "PaywallContentView overflowed horizontally at width \(width), \(typeSize)")
            }
        }
    }

    func testPaywallPlanCardsStayCompactAndEqualHeightOnSEAndProMax() {
        let plans = samplePlans()
        let deviceSizes: [(name: String, size: CGSize)] = [
            ("iPhone SE 3rd Gen", CGSize(width: 375, height: 667)),
            ("iPhone 17 Pro Max", CGSize(width: 440, height: 956))
        ]

        for device in deviceSizes {
            let view = PaywallContentView(
                viewModel: PaywallViewModel(reason: .podcast, initialPlans: plans)
            )
            let controller = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(origin: .zero, size: device.size))
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.frame = window.bounds
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

            let frames = collectAccessibilityFrames(in: controller.view)
            let scrollFrame = try? XCTUnwrap(frames["paywall.benefits_scroll"])
            XCTAssertNotNil(scrollFrame, "\(device.name): Missing benefits ScrollView frame")
            if let scrollFrame {
                let minimumScrollHeight: CGFloat = device.size.height > 800 ? 520 : 250
                XCTAssertGreaterThanOrEqual(
                    scrollFrame.height,
                    minimumScrollHeight,
                    "\(device.name): Benefits ScrollView too short (\(scrollFrame.height)pt) — bottom section stretched"
                )
            }

            if let monthlyFrame = frames["paywall.plan.monthly"],
               let lifetimeFrame = frames["paywall.plan.lifetime"] {
                XCTAssertEqual(
                    monthlyFrame.height,
                    lifetimeFrame.height,
                    accuracy: 1.5,
                    "\(device.name): Monthly and lifetime cards should have equal height"
                )
                XCTAssertLessThan(
                    monthlyFrame.height,
                    120,
                    "\(device.name): Monthly card stretched unexpectedly (\(monthlyFrame.height)pt)"
                )
                XCTAssertLessThan(
                    lifetimeFrame.height,
                    120,
                    "\(device.name): Lifetime card stretched unexpectedly (\(lifetimeFrame.height)pt)"
                )
            } else {
                // Fallback sanity check via compressed height when SwiftUI defers AX tree creation
                let compressed = controller.sizeThatFits(
                    in: CGSize(width: device.size.width, height: UIView.layoutFittingCompressedSize.height)
                )
                XCTAssertLessThan(compressed.height, 900, "\(device.name): Paywall compressed height too tall (\(compressed.height)pt)")
            }

            if let scrollFrame = frames["paywall.benefits_scroll"],
               let ctaFrame = frames["paywall.cta"] {
                XCTAssertGreaterThan(scrollFrame.height, 180, "\(device.name): Benefits ScrollView collapsed")
                XCTAssertLessThanOrEqual(ctaFrame.maxY, device.size.height + 1, "\(device.name): CTA clipped off screen")
            }

            window.isHidden = true
        }
    }

    func testPaywallSignInGateFitsSEAndProMaxAcrossDynamicTypeSizes() {
        let sessionStore = SessionStore(defaults: UserDefaults(suiteName: "PaywallSignInGateTest")!)
        for width in [CGFloat(375), CGFloat(440)] {
            for typeSize in [DynamicTypeSize.large, .accessibility2, .accessibility4] {
                let view = SignInView(
                    isPresented: true,
                    isFromPaywall: true,
                    paywallReason: .podcast
                )
                .environmentObject(sessionStore)
                .environment(\.dynamicTypeSize, typeSize)

                let controller = UIHostingController(rootView: view)
                let size = controller.sizeThatFits(
                    in: CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
                )
                XCTAssertGreaterThan(size.height, 0)
                XCTAssertLessThanOrEqual(size.width, width + 0.5, "SignInView paywall gate overflowed at width \(width), \(typeSize)")
            }
        }
    }

    // MARK: - Helpers

    private func samplePlans() -> [PaywallPlan] {
        [
            PaywallPlan(
                id: "annual",
                kind: .annual,
                price: Decimal(string: "39.99")!,
                localizedPriceString: "$39.99",
                localizedPricePerMonth: "$3.33",
                trialDays: 7,
                periodUnit: .year
            ),
            PaywallPlan(
                id: "monthly",
                kind: .monthly,
                price: Decimal(string: "5.99")!,
                localizedPriceString: "$5.99",
                periodUnit: .month
            ),
            PaywallPlan(
                id: "lifetime",
                kind: .lifetime,
                price: Decimal(string: "79.99")!,
                localizedPriceString: "$79.99"
            )
        ]
    }

    private func collectAccessibilityFrames(in rootView: UIView) -> [String: CGRect] {
        var result: [String: CGRect] = [:]

        func visitElement(_ element: Any) {
            if let identifiable = element as? UIAccessibilityIdentification,
               let id = identifiable.accessibilityIdentifier,
               !id.isEmpty,
               let axElement = element as? NSObject {
                let frame = axElement.accessibilityFrame
                if !frame.isEmpty {
                    result[id] = frame
                }
            }
            if let view = element as? UIView {
                if let id = view.accessibilityIdentifier, !id.isEmpty, !view.frame.isEmpty {
                    result[id] = view.convert(view.bounds, to: nil)
                }
                if let elements = view.accessibilityElements {
                    for child in elements {
                        visitElement(child)
                    }
                }
                for subview in view.subviews {
                    visitElement(subview)
                }
            } else if let container = element as? NSObject,
                      let elements = container.accessibilityElements {
                for child in elements {
                    visitElement(child)
                }
            }
        }

        visitElement(rootView)
        return result
    }
}
