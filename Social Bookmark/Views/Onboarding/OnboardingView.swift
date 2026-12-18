import SwiftUI

/// First-run walkthrough: four short pages in the same black style as the paywall.
/// Notification permission is not asked here (see NotificationPrimer).
struct OnboardingView: View {
    @Binding var isPresented: Bool

    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var currentPage = 0
    @State private var showingSignIn = false

    private let pages = OnboardingPage.allCases

    private var isLastPage: Bool { currentPage == pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            TabView(selection: $currentPage) {
                ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                    OnboardingPageView(page: page, isActive: currentPage == index)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            bottomBar
        }
        .background(PaywallPalette.background.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .sensoryFeedback(.selection, trigger: currentPage)
        .sheet(isPresented: $showingSignIn) {
            SignInView(isPresented: true)
                .environmentObject(sessionStore)
        }
        .onChange(of: sessionStore.isAnonymous) { _, isAnonymous in
            guard !isAnonymous, sessionStore.isAuthenticated else { return }
            showingSignIn = false
            isPresented = false
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                ForEach(pages.indices, id: \.self) { index in
                    Capsule()
                        .fill(Color.white.opacity(index <= currentPage ? 0.95 : 0.2))
                        .frame(height: 4)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: currentPage)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(languageManager.localized("onboarding.progress %lld %lld", currentPage + 1, pages.count))

            Button(languageManager.localized("common.skip")) {
                isPresented = false
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(PaywallPalette.secondaryText)
            .opacity(isLastPage ? 0 : 1)
            .disabled(isLastPage)
            .accessibilityIdentifier("onboarding.skip")
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .frame(minHeight: 44)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 6) {
            Button {
                if isLastPage {
                    isPresented = false
                } else {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
                        currentPage += 1
                    }
                }
            } label: {
                Text(languageManager.localized(isLastPage ? "common.getStarted" : "common.continue"))
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .accessibilityIdentifier("onboarding.next")

            Button {
                showingSignIn = true
            } label: {
                Text(languageManager.localized("onboarding.action.login"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PaywallPalette.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .opacity(isLastPage ? 1 : 0)
            .disabled(!isLastPage)
            .accessibilityHidden(!isLastPage)
            .accessibilityIdentifier("onboarding.login")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }
}

// MARK: - Pages

enum OnboardingPage: CaseIterable, Hashable {
    case welcome, share, summary, podcast

    var titleKey: String {
        switch self {
        case .welcome: return "onboarding.v2.welcome.title"
        case .share: return "onboarding.v2.share.title"
        case .summary: return "onboarding.v2.summary.title"
        case .podcast: return "onboarding.v2.podcast.title"
        }
    }

    var subtitleKey: String {
        switch self {
        case .welcome: return "onboarding.v2.welcome.subtitle"
        case .share: return "onboarding.v2.share.subtitle"
        case .summary: return "onboarding.v2.summary.subtitle"
        case .podcast: return "onboarding.v2.podcast.subtitle"
        }
    }
}

private struct OnboardingPageView: View {
    let page: OnboardingPage
    let isActive: Bool

    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 12)

            ZStack {
                RadialGradient(
                    colors: [Color.white.opacity(0.13), Color.white.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: 170
                )
                .frame(width: 380, height: 380)
                .allowsHitTesting(false)

                visual
                    .frame(maxWidth: 320)
                    .padding(.horizontal, 28)
                    .scaleEffect(appeared ? 1 : 0.94)
                    .opacity(appeared ? 1 : 0)
            }
            .frame(height: 300)
            .accessibilityHidden(true)

            Spacer(minLength: 20)

            VStack(spacing: 12) {
                Text(languageManager.localized(page.titleKey))
                    .font(.system(.title, design: .default).weight(.bold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                Text(languageManager.localized(page.subtitleKey))
                    .font(.body)
                    .foregroundStyle(PaywallPalette.secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if page == .share {
                    Label(languageManager.localized("onboarding.v2.share.tip"), systemImage: "info.circle")
                        .font(.footnote)
                        .foregroundStyle(PaywallPalette.tertiaryText)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 32)
            .offset(y: appeared ? 0 : 12)
            .opacity(appeared ? 1 : 0)
            .frame(minHeight: 170, alignment: .top)

            Spacer(minLength: 8)
        }
        .onAppear { animateIn(isActive) }
        .onChange(of: isActive) { _, active in animateIn(active) }
    }

    @ViewBuilder
    private var visual: some View {
        switch page {
        case .welcome: PaywallStackPreview()
        case .share: OnboardingShareSheetPreview(isActive: isActive)
        case .summary: PaywallSummaryPreview()
        case .podcast: PaywallPodcastPreview()
        }
    }

    private func animateIn(_ active: Bool) {
        guard active else { return }
        if reduceMotion {
            appeared = true
            return
        }
        appeared = false
        withAnimation(.spring(response: 0.55, dampingFraction: 0.85).delay(0.05)) {
            appeared = true
        }
    }
}

/// A simplified share sheet: the link being shared, a row of share targets
/// with Link Bookmark highlighted, then a "Saved" confirmation.
private struct OnboardingShareSheetPreview: View {
    let isActive: Bool

    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var saved = false

    private let otherTargets = ["message.fill", "envelope.fill", "note.text"]

    var body: some View {
        VStack(spacing: 14) {
            PaywallPreviewCard {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(languageManager.localized("paywall.preview.item_1"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("youtube.com")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PaywallPalette.tertiaryText)
                        }
                    }

                    Rectangle().fill(PaywallPalette.stroke).frame(height: 0.5)

                    HStack(alignment: .top, spacing: 0) {
                        target(
                            icon: AnyView(
                                Image("logo_light_app_icon")
                                    .resizable()
                                    .scaledToFit()
                                    .padding(11)
                            ),
                            label: "Link Bookmark",
                            highlighted: true
                        )
                        ForEach(otherTargets, id: \.self) { symbol in
                            target(
                                icon: AnyView(
                                    Image(systemName: symbol)
                                        .font(.system(size: 18, weight: .semibold))
                                        .foregroundStyle(PaywallPalette.secondaryText)
                                ),
                                label: nil,
                                highlighted: false
                            )
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                Text(languageManager.localized("onboarding.v2.share.saved"))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.white, in: Capsule())
            .scaleEffect(saved ? 1 : 0.8)
            .opacity(saved ? 1 : 0)
        }
        .onAppear { play(isActive) }
        .onChange(of: isActive) { _, active in play(active) }
    }

    private func target(icon: AnyView, label: String?, highlighted: Bool) -> some View {
        VStack(spacing: 6) {
            icon
                .frame(width: 52, height: 52)
                .background(
                    highlighted ? Color.black : Color.white.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(highlighted ? Color.white : Color.clear, lineWidth: 2)
                )
            Text(label ?? " ")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    private func play(_ active: Bool) {
        guard active else {
            saved = false
            return
        }
        if reduceMotion {
            saved = true
            return
        }
        saved = false
        withAnimation(.spring(response: 0.45, dampingFraction: 0.7).delay(0.9)) {
            saved = true
        }
    }
}

#Preview {
    OnboardingView(isPresented: .constant(true))
        .environmentObject(SessionStore.shared)
}
