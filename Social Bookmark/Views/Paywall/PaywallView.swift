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

// MARK: - Shared Paywall Brand & Header Components

enum PaywallBrandStyle {
    static let purple = Color(hex: "#7C3AED") ?? .purple
    static let pink = Color(hex: "#DB2777") ?? .pink

    static var gradient: LinearGradient {
        LinearGradient(
            colors: [purple, pink],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

struct PaywallCloseButton: View {
    let isDisabled: Bool
    let action: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Color.black.opacity(0.28), in: Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isDisabled)
        .accessibilityLabel(languageManager.localized("common.close"))
    }
}

struct PaywallHeroHeader: View {
    let reason: PaywallReason

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ZStack {
            PaywallBrandStyle.gradient
            RadialGradient(
                colors: [Color.white.opacity(0.24), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 220
            )

            heroSymbolComposition
                .padding(.top, 8)
        }
        .frame(height: dynamicTypeSize.isAccessibilitySize ? 88 : 104)
        .frame(maxWidth: .infinity)
        .clipped()
        .accessibilityHidden(true)
    }

    private var heroSymbolComposition: some View {
        HStack(spacing: -8) {
            floatingBadge(
                symbol: "bookmark.fill",
                size: 38,
                symbolFont: .subheadline.weight(.semibold),
                rotation: -10,
                opacity: 0.18
            )
            .offset(y: 6)

            floatingBadge(
                symbol: reason.heroCenterSymbol,
                size: 54,
                symbolFont: .title2.weight(.bold),
                rotation: 0,
                opacity: 0.26
            )
            .zIndex(1)

            floatingBadge(
                symbol: reason == .podcast ? "sparkles" : "headphones",
                size: 38,
                symbolFont: .subheadline.weight(.semibold),
                rotation: 10,
                opacity: 0.18
            )
            .offset(y: 6)
        }
    }

    private func floatingBadge(
        symbol: String,
        size: CGFloat,
        symbolFont: Font,
        rotation: Double,
        opacity: Double
    ) -> some View {
        Image(systemName: symbol)
            .font(symbolFont)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(
                Color.white.opacity(opacity),
                in: RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.30, style: .continuous)
                    .stroke(Color.white.opacity(0.32), lineWidth: 1)
            )
            .rotationEffect(.degrees(rotation))
            .shadow(color: Color.black.opacity(0.14), radius: 8, x: 0, y: 4)
    }
}

struct PaywallHeadlineSection: View {
    let reason: PaywallReason
    let customSubtitle: String?

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 4) {
            Text(languageManager.localized(reason.headlineKey))
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(customSubtitle ?? languageManager.localized(reason.subtitleKey))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
    }
}

struct PaywallBenefitsSection: View {
    let benefits: [PaywallBenefit]

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 6) {
            ForEach(benefits) { benefit in
                PaywallBenefitRow(
                    benefit: benefit,
                    title: languageManager.localized(benefit.titleKey),
                    subtitle: languageManager.localized(benefit.subtitleKey),
                    brandPurple: PaywallBrandStyle.purple,
                    brandPink: PaywallBrandStyle.pink
                )
            }
        }
        .padding(.horizontal, 16)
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

    private static let brandPurple = PaywallBrandStyle.purple
    private static let brandPink = PaywallBrandStyle.pink

    private var brandGradient: LinearGradient {
        PaywallBrandStyle.gradient
    }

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
            ScrollView {
                VStack(spacing: dynamicTypeSize.isAccessibilitySize ? 16 : 12) {
                    PaywallHeroHeader(reason: viewModel.reason)
                    PaywallHeadlineSection(
                        reason: viewModel.reason,
                        customSubtitle: viewModel.customSubtitle
                    )
                    PaywallBenefitsSection(benefits: viewModel.orderedBenefits)
                }
                .padding(.bottom, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("paywall.benefits_scroll")

            bottomPinnedSection
                .accessibilityIdentifier("paywall.bottom_pinned")
        }
        .background(Color(.systemGroupedBackground))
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
        VStack(spacing: 10) {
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
                        chargeSummary: trialChargeSummary(for: viewModel.selectedPlan),
                        brandPurple: Self.brandPurple,
                        brandPink: Self.brandPink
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
        .overlay(alignment: .top) {
            Divider()
        }
    }

    // MARK: - Plan Selector

    @ViewBuilder
    private var plansSelectorSection: some View {
        let annualPlan = viewModel.plans.first(where: { $0.kind == .annual })
        let monthlyPlan = viewModel.plans.first(where: { $0.kind == .monthly })
        let lifetimePlan = viewModel.plans.first(where: { $0.kind == .lifetime })
        let otherPlans = viewModel.plans.filter {
            $0.kind != .annual && $0.kind != .monthly && $0.kind != .lifetime
        }

        VStack(spacing: 8) {
            if let annualPlan {
                annualPlanCard(plan: annualPlan)
            }

            if let monthlyPlan, let lifetimePlan {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: 8) {
                        monthlyPlanCard(plan: monthlyPlan, fillHeight: false)
                        lifetimePlanCard(plan: lifetimePlan, fillHeight: false)
                    }
                } else {
                    HStack(spacing: 8) {
                        monthlyPlanCard(plan: monthlyPlan, fillHeight: true)
                        lifetimePlanCard(plan: lifetimePlan, fillHeight: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                if let monthlyPlan {
                    monthlyPlanCard(plan: monthlyPlan, fillHeight: false)
                }
                if let lifetimePlan {
                    lifetimePlanCard(plan: lifetimePlan, fillHeight: false)
                }
            }

            ForEach(otherPlans) { plan in
                genericPlanCard(plan: plan)
            }
        }
        .disabled(viewModel.isProcessingPurchase)
    }

    private func annualPlanCard(plan: PaywallPlan) -> some View {
        let isSelected = viewModel.selectedPlan?.id == plan.id
        return Button {
            viewModel.selectPlan(plan.id)
        } label: {
            HStack(spacing: 10) {
                selectionIndicator(isSelected: isSelected)

                VStack(alignment: .leading, spacing: 2) {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            annualTitleText
                            annualBadgesRow(for: plan)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            annualTitleText
                            annualBadgesRow(for: plan)
                        }
                    }

                    if let perMonth = plan.localizedPricePerMonth {
                        Text(languageManager.localized("paywall.plan.per_month %@", perMonth))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(plan.localizedPriceString)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("/\(languageManager.localized("paywall.period.year_short"))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(planCardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("paywall.plan.annual")
    }

    private var annualTitleText: some View {
        Text(languageManager.localized("paywall.plan.annual"))
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.primary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func annualBadgesRow(for plan: PaywallPlan) -> some View {
        if viewModel.annualBadge != nil || plan.trialDays != nil {
            HStack(spacing: 5) {
                if let badge = viewModel.annualBadge {
                    annualBadgePill(badge)
                }
                if let trialDays = plan.trialDays {
                    trialBadgePill(days: trialDays)
                }
            }
        }
    }

    private func monthlyPlanCard(plan: PaywallPlan, fillHeight: Bool) -> some View {
        let isSelected = viewModel.selectedPlan?.id == plan.id
        return Button {
            viewModel.selectPlan(plan.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    selectionIndicator(isSelected: isSelected)
                    Text(languageManager.localized("paywall.plan.monthly"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                if let trialDays = plan.trialDays {
                    trialBadgePill(days: trialDays)
                }

                if fillHeight {
                    Spacer(minLength: 0)
                }

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(plan.localizedPriceString)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Text("/\(languageManager.localized("paywall.period.month_short"))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(planCardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("paywall.plan.monthly")
    }

    private func lifetimePlanCard(plan: PaywallPlan, fillHeight: Bool) -> some View {
        let isSelected = viewModel.selectedPlan?.id == plan.id
        return Button {
            viewModel.selectPlan(plan.id)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    selectionIndicator(isSelected: isSelected)
                    Text(languageManager.localized("paywall.plan.lifetime"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                Text(languageManager.localized("paywall.plan.lifetime_subtitle"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)

                if fillHeight {
                    Spacer(minLength: 0)
                }

                Text(plan.localizedPriceString)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(planCardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("paywall.plan.lifetime")
    }

    private func genericPlanCard(plan: PaywallPlan) -> some View {
        let isSelected = viewModel.selectedPlan?.id == plan.id
        return Button {
            viewModel.selectPlan(plan.id)
        } label: {
            HStack(spacing: 10) {
                selectionIndicator(isSelected: isSelected)
                Text(languageManager.localized("paywall.plan.pro"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                if let trialDays = plan.trialDays {
                    trialBadgePill(days: trialDays)
                }
                Spacer(minLength: 6)
                Text(plan.localizedPriceString)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(planCardBackground(isSelected: isSelected))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectionIndicator(isSelected: Bool) -> some View {
        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
            .font(.body.weight(.semibold))
            .foregroundStyle(isSelected ? AnyShapeStyle(brandGradient) : AnyShapeStyle(Color.secondary.opacity(0.6)))
            .accessibilityHidden(true)
    }

    private func annualBadgePill(_ badge: PaywallAnnualBadge) -> some View {
        let text: String
        switch badge {
        case .savingsPercent(let percent):
            text = languageManager.localized("paywall.badge.save_percent %lld", percent)
        case .bestValue:
            text = languageManager.localized("paywall.badge.best_value")
        }

        return Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(brandGradient, in: Capsule())
    }

    private func trialBadgePill(days: Int) -> some View {
        Text(languageManager.localized("paywall.badge.trial_days %lld", days))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Color.green)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.green.opacity(colorScheme == .dark ? 0.22 : 0.14), in: Capsule())
    }

    private func planCardBackground(isSelected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .fill(
                isSelected
                    ? Self.brandPurple.opacity(colorScheme == .dark ? 0.18 : 0.08)
                    : Color(.secondarySystemGroupedBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(
                        isSelected ? AnyShapeStyle(brandGradient) : AnyShapeStyle(Color(.separator).opacity(0.55)),
                        lineWidth: isSelected ? 1.8 : 0.8
                    )
            )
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
                        .tint(.white)
                } else {
                    Text(languageManager.localized(viewModel.ctaTitleKey))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .padding(.horizontal, 12)
            .background(
                brandGradient,
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .shadow(color: Self.brandPurple.opacity(0.28), radius: 10, x: 0, y: 4)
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

            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: 58)
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                    .frame(height: 58)
            }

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
                    .foregroundStyle(.orange)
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
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(brandGradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(brandGradient, in: Circle())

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
    let benefit: PaywallBenefit
    let title: String
    let subtitle: String
    let brandPurple: Color
    let brandPink: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: benefit.iconName)
                .font(.caption.weight(.bold))
                .foregroundStyle(benefit.isHighlighted ? .white : brandPurple)
                .frame(width: 28, height: 28)
                .background(iconBackgroundStyle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(rowBackground)
        .accessibilityElement(children: .combine)
    }

    private var iconBackgroundStyle: AnyShapeStyle {
        if benefit.isHighlighted {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [brandPurple, brandPink],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        } else {
            return AnyShapeStyle(brandPurple.opacity(colorScheme == .dark ? 0.22 : 0.12))
        }
    }

    @ViewBuilder
    private var rowBackground: some View {
        if benefit.isHighlighted {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(brandPurple.opacity(colorScheme == .dark ? 0.16 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(brandPurple.opacity(0.35), lineWidth: 0.8)
                )
        } else {
            Color.clear
        }
    }
}

// MARK: - Trial Timeline

struct PaywallTrialTimelineView: View {
    let trialDays: Int
    let chargeSummary: String
    let brandPurple: Color
    let brandPink: Color

    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    stepRow(
                        icon: "lock.open.fill",
                        title: languageManager.localized("paywall.timeline.today"),
                        detail: languageManager.localized("paywall.timeline.full_access")
                    )
                    stepRow(
                        icon: "bell.fill",
                        title: reminderDayText,
                        detail: languageManager.localized("paywall.timeline.reminder")
                    )
                    stepRow(
                        icon: "creditcard.fill",
                        title: languageManager.localized("paywall.timeline.day_n %lld", trialDays),
                        detail: chargeSummary
                    )
                }
            } else {
                HStack(spacing: 4) {
                    stepColumn(
                        icon: "lock.open.fill",
                        title: languageManager.localized("paywall.timeline.today"),
                        detail: languageManager.localized("paywall.timeline.full_access"),
                        isFirst: true,
                        isLast: false
                    )
                    stepColumn(
                        icon: "bell.fill",
                        title: reminderDayText,
                        detail: languageManager.localized("paywall.timeline.reminder"),
                        isFirst: false,
                        isLast: false
                    )
                    stepColumn(
                        icon: "creditcard.fill",
                        title: languageManager.localized("paywall.timeline.day_n %lld", trialDays),
                        detail: chargeSummary,
                        isFirst: false,
                        isLast: true
                    )
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var reminderDayText: String {
        languageManager.localized("paywall.timeline.two_days_before")
    }

    private func stepColumn(
        icon: String,
        title: String,
        detail: String,
        isFirst: Bool,
        isLast: Bool
    ) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 0) {
                Rectangle()
                    .fill(isFirst ? Color.clear : brandPurple.opacity(0.35))
                    .frame(height: 1.5)

                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(
                        LinearGradient(colors: [brandPurple, brandPink], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: Circle()
                    )

                Rectangle()
                    .fill(isLast ? Color.clear : brandPurple.opacity(0.35))
                    .frame(height: 1.5)
            }
            .accessibilityHidden(true)

            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func stepRow(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(
                    LinearGradient(colors: [brandPurple, brandPink], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
                .accessibilityHidden(true)

            Text("\(title): \(detail)")
                .font(.caption2)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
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
