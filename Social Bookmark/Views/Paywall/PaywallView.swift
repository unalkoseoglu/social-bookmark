import OSLog
import RevenueCat
import SwiftUI

struct PaywallView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.dismiss) private var dismiss

    var reason: PaywallReason = .general
    var customSubtitle: String? = nil

    var body: some View {
        if sessionStore.isAuthenticated && !sessionStore.isAnonymous {
            PaywallContentView(
                reason: reason,
                customSubtitle: customSubtitle,
                onDismiss: { dismiss() }
            )
        } else {
            SignInView(
                isPresented: true,
                isFromPaywall: true,
                paywallReason: reason,
                customSubtitle: customSubtitle
            )
        }
    }
}

// MARK: - Shared Paywall Components (monochrome brand: black & white)

struct PaywallCloseButton: View {
    let isDisabled: Bool
    let action: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Color(.tertiarySystemFill), in: Circle())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isDisabled)
        .accessibilityLabel(languageManager.localized("common.close"))
    }
}

/// App mark: black rounded square with white layers (inverted in dark mode).
struct PaywallHeroHeader: View {
    let reason: PaywallReason

    var body: some View {
        Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: 28, weight: .semibold))
            .foregroundStyle(Color(.systemBackground))
            .frame(width: 64, height: 64)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct PaywallHeadlineSection: View {
    let reason: PaywallReason
    let customSubtitle: String?

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 6) {
            Text("Link Bookmark Pro")
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)

            Text(customSubtitle ?? languageManager.localized(reason.subtitleKey))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 24)
    }
}

struct PaywallBenefitsSection: View {
    let benefits: [PaywallBenefit]

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(benefits) { benefit in
                PaywallBenefitRow(title: languageManager.localized(benefit.titleKey))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 40)
        .padding(.top, 8)
    }
}

// MARK: - Paywall Content

struct PaywallContentView: View {
    @StateObject private var viewModel: PaywallViewModel
    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onDismiss: () -> Void

    init(
        reason: PaywallReason = .general,
        customSubtitle: String? = nil,
        onDismiss: @escaping () -> Void = {}
    ) {
        _viewModel = StateObject(wrappedValue: PaywallViewModel(reason: reason, customSubtitle: customSubtitle))
        self.onDismiss = onDismiss
    }

    init(viewModel: PaywallViewModel, onDismiss: @escaping () -> Void = {}) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onDismiss = onDismiss
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: dynamicTypeSize.isAccessibilitySize ? 16 : 12) {
                        PaywallHeroHeader(reason: viewModel.reason)
                        PaywallHeadlineSection(
                            reason: viewModel.reason,
                            customSubtitle: viewModel.customSubtitle
                        )
                        PaywallBenefitsSection(benefits: viewModel.orderedBenefits)
                    }
                    .padding(.top, 44)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .accessibilityIdentifier("paywall.benefits_scroll")

            bottomPinnedSection
                .accessibilityIdentifier("paywall.bottom_pinned")
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .topTrailing) {
            PaywallCloseButton(isDisabled: viewModel.isProcessingPurchase) {
                onDismiss()
            }
            .padding(.top, 12)
            .padding(.trailing, 14)
        }
        .overlay {
            if viewModel.didUnlockPro {
                welcomeSuccessOverlay
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
            }
        }
        .interactiveDismissDisabled(viewModel.isProcessingPurchase)
        .sensoryFeedback(.success, trigger: viewModel.successHapticCount)
        .task {
            viewModel.onAppear()
        }
        .onChange(of: viewModel.didUnlockPro) { _, unlocked in
            guard unlocked else { return }
            Logger.app.logDebug("✅ Pro unlocked via native paywall")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 450 : 900))
                onDismiss()
            }
        }
        .alert(
            languageManager.localized("common.error"),
            isPresented: Binding(
                get: { viewModel.purchaseAlertMessage != nil },
                set: { if !$0 { viewModel.purchaseAlertMessage = nil } }
            )
        ) {
            Button(languageManager.localized("common.ok"), role: .cancel) {
                viewModel.purchaseAlertMessage = nil
            }
        } message: {
            Text(viewModel.purchaseAlertMessage ?? "")
        }
        .alert(
            languageManager.localized("paywall.restore.not_found_title"),
            isPresented: $viewModel.showingNoActiveSubscriptionAlert
        ) {
            Button(languageManager.localized("common.ok"), role: .cancel) {}
        } message: {
            Text(languageManager.localized("paywall.restore.not_found_message"))
        }
    }

    // MARK: - Bottom Pinned Section

    private var bottomPinnedSection: some View {
        VStack(spacing: 8) {
            if viewModel.isLoadingOfferings {
                skeletonPlansSection
            } else if viewModel.plans.isEmpty {
                offeringsErrorSection
            } else {
                plansSelectorSection
                ctaButton
                if let trialDays = viewModel.selectedPlan?.trialDays {
                    PaywallTrialTimelineView(
                        trialDays: trialDays,
                        chargeSummary: trialChargeSummary(for: viewModel.selectedPlan)
                    )
                }
            }

            billingDisclosureText
            footerLinksRow
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 10)
        .background(Color(.systemBackground))

    }

    // MARK: - Plan Selector

    private var plansSelectorSection: some View {
        VStack(spacing: 6) {
            ForEach(viewModel.plans) { plan in
                planRow(plan: plan)
            }
        }
        .disabled(viewModel.isProcessingPurchase)
    }

    private func planRow(plan: PaywallPlan) -> some View {
        let isSelected = viewModel.selectedPlan?.id == plan.id
        return Button {
            viewModel.selectPlan(plan.id)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.primary : Color(.tertiaryLabel))
                    .accessibilityHidden(true)

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        planTitle(plan)
                        planBadges(plan)
                        if let detail = planDetail(plan) {
                            Text(detail).font(.footnote).foregroundStyle(.secondary)
                        }
                        Text(planPrice(plan)).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    }
                    .padding(.vertical, 10)
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                planTitle(plan)
                                planBadges(plan)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                planTitle(plan)
                                planBadges(plan)
                            }
                        }
                        if let detail = planDetail(plan) {
                            Text(detail)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.vertical, 8)

                    Spacer(minLength: 8)

                    Text(planPrice(plan))
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.systemBackground))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(isSelected ? Color.primary : Color(.separator), lineWidth: isSelected ? 2 : 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("paywall.plan.\(plan.kind)")
    }

    private func planTitle(_ plan: PaywallPlan) -> some View {
        Text(languageManager.localized(planTitleKey(plan)))
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func planBadges(_ plan: PaywallPlan) -> some View {
        let badge = plan.kind == .annual ? viewModel.annualBadge : nil
        let texts = [
            badge.map { badgeText($0) },
            plan.trialDays.map { languageManager.localized("paywall.badge.trial_days %lld", $0) }
        ].compactMap { $0 }
        if !texts.isEmpty {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 5) {
                    ForEach(texts, id: \.self) { badgePill($0) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(texts, id: \.self) { badgePill($0) }
                }
            }
        }
    }

    private func planTitleKey(_ plan: PaywallPlan) -> String {
        switch plan.kind {
        case .annual: return "paywall.plan.annual"
        case .monthly: return "paywall.plan.monthly"
        case .lifetime: return "paywall.plan.lifetime"
        case .other: return "paywall.plan.pro"
        }
    }

    private func planDetail(_ plan: PaywallPlan) -> String? {
        switch plan.kind {
        case .annual:
            return plan.localizedPricePerMonth.map { languageManager.localized("paywall.plan.per_month %@", $0) }
        case .lifetime:
            return languageManager.localized("paywall.plan.lifetime_subtitle")
        case .monthly, .other:
            return nil
        }
    }

    private func planPrice(_ plan: PaywallPlan) -> String {
        guard plan.kind != .lifetime, plan.periodUnit != nil else { return plan.localizedPriceString }
        let period = languageManager.localized(PaywallViewModel.periodShortKey(for: plan))
        return "\(plan.localizedPriceString)/\(period)"
    }

    private func badgeText(_ badge: PaywallAnnualBadge) -> String {
        switch badge {
        case .savingsPercent(let percent):
            return languageManager.localized("paywall.badge.save_percent %lld", percent)
        case .bestValue:
            return languageManager.localized("paywall.badge.best_value")
        }
    }

    private func badgePill(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(Color(.systemBackground))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.primary, in: Capsule())
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    // MARK: - CTA Button

    private var ctaButton: some View {
        Button {
            Task {
                await viewModel.purchaseSelected()
            }
        } label: {
            ZStack {
                if viewModel.isProcessingPurchase {
                    ProgressView()
                        .tint(Color(.systemBackground))
                } else {
                    Text(languageManager.localized(viewModel.ctaTitleKey))
                        .font(.headline)
                        .foregroundStyle(Color(.systemBackground))
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .padding(.horizontal, 12)
            .background(Color.primary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .disabled(viewModel.isProcessingPurchase || viewModel.selectedPlan == nil)
        .accessibilityIdentifier("paywall.cta")
    }

    // MARK: - Skeleton & Error States

    private var skeletonPlansSection: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(height: 54)

            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(height: 60)
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(height: 60)

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(height: 50)
        }
        .redacted(reason: .placeholder)
        .accessibilityLabel(languageManager.localized("paywall.loading_plans"))
    }

    private var offeringsErrorSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.secondary)
                Text(viewModel.offeringsErrorMessage ?? languageManager.localized("paywall.error.no_plans"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                viewModel.retryLoadOfferings()
            } label: {
                Text(languageManager.localized("paywall.action.retry"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(.systemBackground))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Color.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(viewModel.isProcessingPurchase)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    // MARK: - Billing Disclosure & Legal Links

    private var billingDisclosureText: some View {
        let note = PaywallViewModel.billingNote(
            for: viewModel.selectedPlan,
            localized: { languageManager.localized($0) },
            localizedFormat: { key, args in
                String(format: languageManager.localized(key), arguments: args)
            }
        )

        return Text(note)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var footerLinksRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                restoreButton
                footerSeparator
                termsLink
                footerSeparator
                privacyLink
            }

            VStack(spacing: 6) {
                restoreButton
                HStack(spacing: 12) {
                    termsLink
                    footerSeparator
                    privacyLink
                }
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
    }

    private var restoreButton: some View {
        Button(languageManager.localized("paywall.action.restore")) {
            Task {
                await viewModel.restorePurchases()
            }
        }
        .disabled(viewModel.isProcessingPurchase)
    }

    private var termsLink: some View {
        Link(languageManager.localized("paywall.legal.terms"), destination: APIConstants.Legal.termsOfUseURL)
    }

    private var privacyLink: some View {
        Link(languageManager.localized("paywall.legal.privacy"), destination: APIConstants.Legal.privacyPolicyURL)
    }

    private var footerSeparator: some View {
        Text("·")
            .accessibilityHidden(true)
    }

    // MARK: - Success Overlay

    private var welcomeSuccessOverlay: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(.primary)

                Text(languageManager.localized("paywall.success.welcome_title"))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 8)
            .padding(24)
        }
    }

    private func trialChargeSummary(for plan: PaywallPlan?) -> String {
        guard let plan else { return "" }
        let periodShort = languageManager.localized(PaywallViewModel.periodShortKey(for: plan))
        return "\(plan.localizedPriceString)/\(periodShort)"
    }
}

// MARK: - Benefit Row

struct PaywallBenefitRow: View {
    let title: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "checkmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .accessibilityHidden(true)
            Text(title)
                .font(.body)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Trial Timeline

struct PaywallTrialTimelineView: View {
    let trialDays: Int
    let chargeSummary: String

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            row(languageManager.localized("paywall.timeline.today"), languageManager.localized("paywall.timeline.full_access"))
            row(languageManager.localized("paywall.timeline.two_days_before"), languageManager.localized("paywall.timeline.reminder"))
            row(languageManager.localized("paywall.timeline.day_n %lld", trialDays), chargeSummary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func row(_ title: String, _ detail: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(Color.primary).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
            Text(detail).font(.footnote).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview("Paywall - Plans") {
    let samplePlans = [
        PaywallPlan(
            id: "$rc_annual",
            kind: .annual,
            price: Decimal(string: "39.99")!,
            localizedPriceString: "$39.99",
            localizedPricePerMonth: "$3.33",
            trialDays: 7,
            periodUnit: .year
        ),
        PaywallPlan(
            id: "$rc_monthly",
            kind: .monthly,
            price: Decimal(string: "5.99")!,
            localizedPriceString: "$5.99",
            periodUnit: .month
        ),
        PaywallPlan(
            id: "$rc_lifetime",
            kind: .lifetime,
            price: Decimal(string: "79.99")!,
            localizedPriceString: "$79.99"
        )
    ]
    PaywallContentView(
        viewModel: PaywallViewModel(reason: .podcast, initialPlans: samplePlans)
    )
}
