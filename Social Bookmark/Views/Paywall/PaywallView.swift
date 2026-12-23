import OSLog
import RevenueCat
import SwiftUI

struct PaywallView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @Environment(\.dismiss) private var dismiss

    var reason: PaywallReason = .general
    var customSubtitle: String? = nil

    /// Set by the main app to know a paywall was shown (review requests pause after it).
    static var onAppearHandler: (() -> Void)?

    var body: some View {
        Group {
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
        .onAppear { Self.onAppearHandler?() }
    }
}

// MARK: - Shared Paywall Components (premium monochrome: always black)

enum PaywallPalette {
    static let background = Color.black
    static let surface = Color.white.opacity(0.07)
    static let surfaceRaised = Color(white: 0.12)
    static let stroke = Color.white.opacity(0.12)
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.4)
}

struct PaywallCloseButton: View {
    let isDisabled: Bool
    let action: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.footnote.weight(.bold))
                .foregroundStyle(PaywallPalette.secondaryText)
                .frame(width: 30, height: 30)
                .background(Color.white.opacity(0.1), in: Circle())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isDisabled)
        .accessibilityLabel(languageManager.localized("common.close"))
    }
}

/// Product preview slider: pieces of the app that rotate on their own,
/// starting with the one that matches why the paywall opened.
struct PaywallHeroHeader: View {
    let reason: PaywallReason

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    private enum Slide: Hashable { case podcast, summary, stack }

    private var slides: [Slide] {
        let first: Slide
        switch reason {
        case .podcast: first = .podcast
        case .aiSummary, .document, .ocr: first = .summary
        default: first = .stack
        }
        return [first] + [Slide.stack, .summary, .podcast].filter { $0 != first }
    }

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                RadialGradient(
                    colors: [Color.white.opacity(0.13), Color.white.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: 150
                )
                .frame(width: 340, height: 340)
                .allowsHitTesting(false)

                TabView(selection: $index) {
                    ForEach(Array(slides.enumerated()), id: \.element) { offset, slide in
                        slideView(slide)
                            .frame(maxWidth: 300)
                            .padding(.horizontal, 32)
                            .tag(offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .frame(height: 200)

            HStack(spacing: 6) {
                ForEach(slides.indices, id: \.self) { i in
                    Capsule()
                        .fill(Color.white.opacity(i == index ? 0.95 : 0.25))
                        .frame(width: i == index ? 18 : 6, height: 6)
                }
            }
            .animation(.snappy(duration: 0.25), value: index)
        }
        .accessibilityHidden(true)
        .task(id: index) {
            guard !reduceMotion else { return }
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.45)) {
                index = (index + 1) % slides.count
            }
        }
    }

    @ViewBuilder
    private func slideView(_ slide: Slide) -> some View {
        switch slide {
        case .podcast: PaywallPodcastPreview()
        case .summary: PaywallSummaryPreview()
        case .stack: PaywallStackPreview()
        }
    }
}

/// Bouncing "there is more below" hint shown until the user scrolls.
struct PaywallScrollHint: View {
    let action: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounce = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(languageManager.localized("paywall.scroll_hint"))
                    .font(.footnote.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
                    .offset(y: bounce ? 3 : -1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color(white: 0.16), in: Capsule())
            .overlay(Capsule().stroke(PaywallPalette.stroke, lineWidth: 0.5))
            .offset(y: bounce ? 2 : -2)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("paywall.scroll_hint")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                bounce = true
            }
        }
    }
}

/// Scrollable top part shared by the paywall and its sign-in gate:
/// fades at the bottom edge and shows a scroll hint until the user scrolls.
struct PaywallScrollArea<Content: View>: View {
    @ViewBuilder let content: Content

    @State private var contentFrame: CGRect = .zero
    @State private var viewportHeight: CGFloat = 0
    @State private var hasScrolled = false

    private var canScroll: Bool { contentFrame.height - viewportHeight > 40 }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("paywall.top")
                    content
                    Color.clear.frame(height: 0).id("paywall.bottom")
                }
                .background(
                    GeometryReader { geo in
                        Color.clear.onChange(of: geo.frame(in: .named("paywall.scroll")), initial: true) { _, frame in
                            contentFrame = frame
                            if frame.minY < -24, !hasScrolled {
                                withAnimation(.easeOut(duration: 0.2)) { hasScrolled = true }
                            }
                        }
                    }
                )
            }
            .coordinateSpace(name: "paywall.scroll")
            .scrollBounceBehavior(.basedOnSize)
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onChange(of: geo.size.height, initial: true) { _, h in viewportHeight = h }
                }
            )
            .mask(
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 36)
                }
            )
            .overlay(alignment: .bottom) {
                if canScroll && !hasScrolled {
                    PaywallScrollHint {
                        withAnimation(.easeInOut(duration: 0.5)) {
                            proxy.scrollTo("paywall.bottom", anchor: .bottom)
                        }
                    }
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
        }
    }
}

struct PaywallPreviewCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PaywallPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(PaywallPalette.stroke, lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.6), radius: 18, x: 0, y: 10)
    }
}

struct PaywallBar: View {
    let width: CGFloat
    var height: CGFloat = 8
    var opacity: Double = 0.3

    var body: some View {
        Capsule().fill(Color.white.opacity(opacity)).frame(width: width, height: height)
    }
}

struct PaywallPodcastPreview: View {
    @ObservedObject private var languageManager = LanguageManager.shared
    private let bars: [CGFloat] = [8, 14, 22, 12, 26, 18, 10, 20, 28, 16, 9, 19, 24, 13, 7, 17, 23, 11, 15, 21, 10, 18, 25, 12, 8, 14]

    var body: some View {
        PaywallPreviewCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "waveform")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.black)
                        .frame(width: 48, height: 48)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(languageManager.localized("paywall.preview.podcast_title"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(languageManager.localized("paywall.preview.podcast_meta"))
                            .font(.system(size: 12))
                            .foregroundStyle(PaywallPalette.secondaryText)
                            .lineLimit(1)
                    }
                }

                HStack(alignment: .center, spacing: 3) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { index, height in
                        Capsule()
                            .fill(Color.white.opacity(index < 10 ? 0.95 : 0.25))
                            .frame(width: 3, height: height)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 28)

                HStack {
                    Text("1:24")
                    Spacer()
                    Image(systemName: "gobackward.15").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                    Image(systemName: "pause.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 40, height: 40)
                        .background(Color.white, in: Circle())
                        .padding(.horizontal, 18)
                    Image(systemName: "goforward.30").font(.system(size: 17, weight: .medium)).foregroundStyle(.white)
                    Spacer()
                    Text("6:02")
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(PaywallPalette.tertiaryText)
            }
        }
    }
}

struct PaywallSummaryPreview: View {
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        PaywallPreviewCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "doc.text.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(languageManager.localized("onboarding.v3.starter.growth.title"))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("medium.com")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PaywallPalette.tertiaryText)
                    }
                }

                Rectangle().fill(PaywallPalette.stroke).frame(height: 0.5)

                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                    Text(languageManager.localized("paywall.preview.summary_label"))
                }
                .font(.system(size: 11, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(PaywallPalette.secondaryText)

                ForEach(["paywall.preview.summary_1", "paywall.preview.summary_2", "paywall.preview.summary_3"], id: \.self) { key in
                    HStack(spacing: 8) {
                        Circle().fill(Color.white).frame(width: 5, height: 5)
                        Text(languageManager.localized(key))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
            }
        }
    }
}

struct PaywallStackPreview: View {
    @ObservedObject private var languageManager = LanguageManager.shared

    private let items: [(icon: String, titleKey: String, domain: String)] = [
        ("play.rectangle.fill", "onboarding.v3.starter.ai.title", "youtube.com"),
        ("doc.text.fill", "onboarding.v3.starter.growth.title", "medium.com"),
        ("bubble.left.and.bubble.right.fill", "onboarding.v3.starter.finance.title", "reddit.com")
    ]

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                HStack(spacing: 12) {
                    Image(systemName: item.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(languageManager.localized(item.titleKey))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(item.domain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PaywallPalette.tertiaryText)
                    }
                    Spacer(minLength: 0)
                    if index == 0 {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 24, height: 24)
                            .background(Color.white, in: Circle())
                    }
                }
                .padding(11)
                .background(PaywallPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(PaywallPalette.stroke, lineWidth: 0.5)
                )
                .padding(.horizontal, CGFloat(index) * 10)
                .opacity(1 - Double(index) * 0.3)
            }
        }
    }
}

struct PaywallHeadlineSection: View {
    let reason: PaywallReason
    let customSubtitle: String?

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 10) {
            Text("LINK BOOKMARK PRO")
                .font(.caption.weight(.bold))
                .tracking(1.6)
                .foregroundStyle(PaywallPalette.tertiaryText)

            Text(languageManager.localized(reason.headlineKey))
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            Text(customSubtitle ?? languageManager.localized(reason.subtitleKey))
                .font(.callout)
                .foregroundStyle(PaywallPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 28)
    }
}

struct PaywallBenefitsSection: View {
    let benefits: [PaywallBenefit]

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(benefits) { benefit in
                PaywallBenefitRow(
                    icon: benefit.iconName,
                    title: languageManager.localized(benefit.titleKey),
                    subtitle: languageManager.localized(benefit.subtitleKey)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.top, 12)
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
            PaywallScrollArea {
                VStack(spacing: dynamicTypeSize.isAccessibilitySize ? 20 : 16) {
                    PaywallHeroHeader(reason: viewModel.reason)
                    PaywallHeadlineSection(
                        reason: viewModel.reason,
                        customSubtitle: viewModel.customSubtitle
                    )
                    PaywallBenefitsSection(benefits: viewModel.orderedBenefits)
                    if let trialDays = viewModel.selectedPlan?.trialDays {
                        PaywallTrialTimelineView(
                            trialDays: trialDays,
                            chargeSummary: trialChargeSummary(for: viewModel.selectedPlan)
                        )
                    }
                }
                .padding(.top, 52)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("paywall.benefits_scroll")

            bottomPinnedSection
                .accessibilityIdentifier("paywall.bottom_pinned")
        }
        .background(PaywallPalette.background.ignoresSafeArea())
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
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(viewModel.isProcessingPurchase)
        .sensoryFeedback(.success, trigger: viewModel.successHapticCount)
        .sensoryFeedback(.selection, trigger: viewModel.selectedPlanID)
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
            }

            billingDisclosureText
            footerLinksRow
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background(PaywallPalette.background)
    }

    // MARK: - Plan Selector

    private var plansSelectorSection: some View {
        VStack(spacing: 8) {
            ForEach(viewModel.plans) { plan in
                planRow(plan: plan)
            }
        }
        .padding(.top, viewModel.annualBadge != nil ? 8 : 0)
        .disabled(viewModel.isProcessingPurchase)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: viewModel.selectedPlanID)
    }

    private func planRow(plan: PaywallPlan) -> some View {
        let isSelected = viewModel.selectedPlan?.id == plan.id
        let ribbon = plan.kind == .annual ? viewModel.annualBadge.map { badgeText($0) } : nil
        return Button {
            viewModel.selectPlan(plan.id)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(isSelected ? Color.white : Color.white.opacity(0.3), lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    if isSelected {
                        Circle().fill(Color.white).frame(width: 22, height: 22)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .heavy))
                            .foregroundStyle(.black)
                    }
                }
                .accessibilityHidden(true)

                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        planTitle(plan)
                        planDetailText(plan)
                        Text(plan.localizedPriceString).font(.body.weight(.bold)).foregroundStyle(.white)
                        Text(planPeriodLabel(plan)).font(.footnote).foregroundStyle(PaywallPalette.secondaryText)
                    }
                    .padding(.vertical, 12)
                    Spacer(minLength: 0)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        planTitle(plan)
                        planDetailText(plan)
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(plan.localizedPriceString)
                            .font(.body.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(planPeriodLabel(plan))
                            .font(.caption)
                            .foregroundStyle(PaywallPalette.secondaryText)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(isSelected ? Color.white.opacity(0.1) : PaywallPalette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? Color.white : PaywallPalette.stroke, lineWidth: isSelected ? 1.5 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if let ribbon {
                    Text(ribbon.uppercased(with: languageManager.currentLanguage.locale))
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(0.6)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.white, in: Capsule())
                        .offset(x: -14, y: -10)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("paywall.plan.\(plan.kind)")
    }

    private func planTitle(_ plan: PaywallPlan) -> some View {
        Text(languageManager.localized(planTitleKey(plan)))
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
    }

    private func planDetailText(_ plan: PaywallPlan) -> some View {
        Text(planDetail(plan))
            .font(.footnote)
            .foregroundStyle(PaywallPalette.secondaryText)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.85)
    }

    private func planTitleKey(_ plan: PaywallPlan) -> String {
        switch plan.kind {
        case .annual: return "paywall.plan.annual"
        case .monthly: return "paywall.plan.monthly"
        case .lifetime: return "paywall.plan.lifetime"
        case .other: return "paywall.plan.pro"
        }
    }

    private func planDetail(_ plan: PaywallPlan) -> String {
        if let trialDays = plan.trialDays {
            let trial = languageManager.localized("paywall.badge.trial_days %lld", trialDays)
            if plan.kind == .annual, let perMonth = plan.localizedPricePerMonth {
                return "\(trial) · \(languageManager.localized("paywall.plan.per_month %@", perMonth))"
            }
            return trial
        }
        switch plan.kind {
        case .annual:
            return plan.localizedPricePerMonth.map { languageManager.localized("paywall.plan.per_month %@", $0) }
                ?? languageManager.localized("paywall.plan.monthly_subtitle")
        case .lifetime:
            return languageManager.localized("paywall.plan.lifetime_subtitle")
        case .monthly, .other:
            return languageManager.localized("paywall.plan.monthly_subtitle")
        }
    }

    private func planPeriodLabel(_ plan: PaywallPlan) -> String {
        switch plan.kind {
        case .annual: return languageManager.localized("paywall.plan.period_label.year")
        case .monthly: return languageManager.localized("paywall.plan.period_label.month")
        case .lifetime: return languageManager.localized("paywall.plan.period_label.once")
        case .other:
            guard plan.periodUnit != nil else { return languageManager.localized("paywall.plan.period_label.once") }
            return languageManager.localized(PaywallViewModel.periodShortKey(for: plan))
        }
    }

    private func badgeText(_ badge: PaywallAnnualBadge) -> String {
        switch badge {
        case .savingsPercent(let percent):
            return languageManager.localized("paywall.badge.save_percent %lld", percent)
        case .bestValue:
            return languageManager.localized("paywall.badge.best_value")
        }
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
                        .tint(.black)
                } else {
                    Text(languageManager.localized(viewModel.ctaTitleKey))
                        .font(.headline)
                        .foregroundStyle(.black)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 56)
            .padding(.horizontal, 12)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .disabled(viewModel.isProcessingPurchase || viewModel.selectedPlan == nil)
        .accessibilityIdentifier("paywall.cta")
    }

    // MARK: - Skeleton & Error States

    private var skeletonPlansSection: some View {
        VStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(PaywallPalette.surface)
                .frame(height: 54)

            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(PaywallPalette.surface)
                .frame(height: 60)
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(PaywallPalette.surface)
                .frame(height: 60)

            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(PaywallPalette.surface)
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
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 46)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .disabled(viewModel.isProcessingPurchase)
        }
        .padding(12)
        .background(PaywallPalette.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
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
            .foregroundStyle(PaywallPalette.tertiaryText)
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
        .font(.caption.weight(.medium))
        .foregroundStyle(PaywallPalette.secondaryText)
        .tint(PaywallPalette.secondaryText)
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
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(PaywallPalette.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(PaywallPalette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
        VStack(alignment: .leading, spacing: 0) {
            Text(languageManager.localized("paywall.timeline.title"))
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.bottom, 14)

            step(icon: "lock.open.fill", title: languageManager.localized("paywall.timeline.today"), detail: languageManager.localized("paywall.timeline.full_access"), isLast: false)
            step(icon: "bell.fill", title: languageManager.localized("paywall.timeline.two_days_before"), detail: languageManager.localized("paywall.timeline.reminder"), isLast: false)
            step(icon: "creditcard.fill", title: languageManager.localized("paywall.timeline.day_n %lld", trialDays), detail: chargeSummary, isLast: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 28)
        .padding(.top, 20)
    }

    private func step(icon: String, title: String, detail: String, isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 30, height: 30)
                    .background(Color.white, in: Circle())
                if !isLast {
                    Rectangle().fill(Color.white.opacity(0.2)).frame(width: 2, height: 22)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(detail).font(.footnote).foregroundStyle(PaywallPalette.secondaryText)
            }
            .padding(.top, 5)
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
