import SwiftUI

/// First run: nine short steps that end with a first save, a reading time and a promise.
struct OnboardingView: View {
    @Bindable var flow: OnboardingFlow
    /// Called once, when the person finishes or skips.
    let onFinish: () -> Void

    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showingSignIn = false
    @State private var stage = AyracStage()

    var body: some View {
        VStack(spacing: 0) {
            topBar
            ZStack {
                GeometryReader { viewport in
                    ScrollView {
                        stepContent
                            .padding(.horizontal, 24)
                            .padding(.vertical, 16)
                            .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: contentAlignment)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .scrollDismissesKeyboard(.interactively)
                }
                .id(flow.step)
                // The old screen melts away first, the new one settles in under the travelling mascot.
                .transition(.melt(rise: reduceMotion ? 0 : 10))
                AyracStageView(stage: stage, cue: mascotCue)
            }
            .coordinateSpace(.named(AyracStageView.space))
            .environment(stage)
            bottomBar
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(PaywallPalette.background.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .animation(.smooth(duration: 0.5), value: flow.step)
        .sensoryFeedback(.selection, trigger: flow.step)
        .sensoryFeedback(.success, trigger: flow.isSigned) { _, isSigned in isSigned }
        .sheet(isPresented: $showingSignIn) {
            SignInView(isPresented: true)
                .environmentObject(sessionStore)
        }
    }

    private var mascotCue: AyracCue {
        switch flow.step {
        case .welcome:
            return AyracCue(slot: .welcome, mood: .wave)
        case .sources, .problem, .mode:
            return AyracCue(slot: .header(flow.step))
        case .firstSave:
            guard flow.hasFirstSave else { return AyracCue(slot: .header(.firstSave)) }
            return AyracCue(slot: .saved, mood: .saved, replay: flow.draft.starter?.rawValue ?? flow.draft.link ?? "")
        case .share:
            return AyracCue(slot: .header(.share), mood: flow.hasTriedSharing ? .cheer : .idle)
        case .hour:
            return AyracCue(slot: .header(.hour), mood: flow.draft.hour == .night ? .sleep : .wave, replay: "\(flow.draft.hour)")
        case .plan:
            return AyracCue(slot: .header(.plan), mood: .cheer)
        case .promise:
            return AyracCue(slot: .promise, mood: flow.isSigned ? .cheer : .sign)
        }
    }

    private var contentAlignment: Alignment {
        flow.step == .welcome ? .bottomLeading : .topLeading
    }

    @ViewBuilder
    private var stepContent: some View {
        switch flow.step {
        case .welcome: OnboardingWelcomeStep()
        case .sources: OnboardingSourcesStep(flow: flow)
        case .problem: OnboardingProblemStep(flow: flow)
        case .mode: OnboardingModeStep(flow: flow)
        case .firstSave: OnboardingFirstSaveStep(flow: flow)
        case .share: OnboardingShareStep(flow: flow)
        case .hour: OnboardingHourStep(flow: flow)
        case .plan: OnboardingPlanStep(flow: flow)
        case .promise: OnboardingPromiseStep(flow: flow)
        }
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                flow.goBack()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .opacity(flow.step == .welcome ? 0 : 1)
            .disabled(flow.step == .welcome)
            .accessibilityHidden(flow.step == .welcome)
            .accessibilityLabel(languageManager.localized("onboarding.v3.back"))
            .accessibilityIdentifier("onboarding.back")

            HStack(spacing: 5) {
                ForEach(OnboardingStep.allCases, id: \.self) { step in
                    Capsule()
                        .fill(Color.white.opacity(step.rawValue <= flow.step.rawValue ? 0.95 : 0.22))
                        .frame(height: 4)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(languageManager.localized(
                "onboarding.v3.progress %lld %lld", flow.step.rawValue + 1, OnboardingStep.allCases.count
            ))

            Button(languageManager.localized("common.skip"), action: onFinish)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PaywallPalette.secondaryText)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(flow.isAskingPermission)
                .accessibilityIdentifier("onboarding.skip")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.leading, 12)
        .padding(.trailing, 20)
        .padding(.top, 4)
    }

    // MARK: - Bottom bar

    private var bottomBar: some View {
        VStack(spacing: 4) {
            Button {
                Task {
                    if await flow.goForward() { onFinish() }
                }
            } label: {
                // The stack keeps the fade on the words: the button itself stays lit.
                ZStack {
                    Text(primaryTitle)
                        .id(primaryTitle)
                        .transition(.melt())
                }
                    .font(.headline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(flow.canContinue ? .black : Color.white.opacity(0.62))
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(
                        flow.canContinue ? Color.white : Color(white: 0.17),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .disabled(!flow.canContinue)
            .accessibilityIdentifier("onboarding.next")

            switch flow.step {
            case .welcome:
                secondaryButton("onboarding.action.login", id: "onboarding.login") {
                    flow.isSigningIn = true
                    showingSignIn = true
                }
            case .hour:
                secondaryButton("onboarding.v3.hour.decline", id: "onboarding.no_reminder") {
                    Task { await flow.declineReminder() }
                }
                .disabled(flow.isAskingPermission)
            case .promise where !flow.isSigned:
                OnboardingHoldButton(title: languageManager.localized("onboarding.v3.promise.hold")) {
                    flow.signByHolding()
                }
            default:
                // Keeps the main button in the same place on every step.
                Color.clear.frame(height: 44).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var primaryTitle: String {
        switch flow.step {
        case .welcome:
            return languageManager.localized("onboarding.v3.welcome.start")
        case .firstSave where flow.hasUnsavedLink:
            return languageManager.localized("onboarding.v3.save.link")
        case .hour:
            return languageManager.localized(
                "onboarding.v3.hour.accept %@",
                flow.draft.hour.formatted(locale: languageManager.currentLanguage.locale)
            )
        case .plan:
            return languageManager.localized("onboarding.v3.plan.accept")
        case .promise where !flow.isSigned:
            return languageManager.localized("onboarding.v3.promise.sign")
        default:
            return languageManager.localized("common.continue")
        }
    }

    private func secondaryButton(_ key: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(languageManager.localized(key))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PaywallPalette.secondaryText)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier(id)
    }
}

private extension AnyTransition {
    /// The old content leaves quickly while the new one is still held back by its curve,
    /// so two texts hardly overlap. A delayed animation flickers here; the curve does not.
    static func melt(rise: Double = 0) -> AnyTransition {
        .asymmetric(
            insertion: .opacity.combined(with: .offset(y: rise)).animation(.timingCurve(0.85, 0, 0.35, 1, duration: 0.65)),
            removal: .opacity.animation(.timingCurve(0.2, 0.7, 0.4, 1, duration: 0.26))
        )
    }
}

/// Sinks a little instead of dimming, so the button does not flash between steps.
private struct OnboardingPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.smooth(duration: 0.25), value: configuration.isPressed)
    }
}

/// Signs after a one second press. VoiceOver and Switch Control sign with a normal tap.
private struct OnboardingHoldButton: View {
    let title: String
    let action: () -> Void

    @State private var isPressing = false

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(PaywallPalette.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(alignment: .leading) {
                GeometryReader { proxy in
                    Color.white.opacity(0.16)
                        .frame(width: isPressing ? proxy.size.width : 0)
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: 1, maximumDistance: 40, perform: action) { pressing in
                withAnimation(pressing ? .linear(duration: 1) : .easeOut(duration: 0.15)) { isPressing = pressing }
            }
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
            .accessibilityIdentifier("onboarding.hold")
    }
}

#if DEBUG
#Preview {
    OnboardingView(
        flow: OnboardingFlow(
            bookmarkRepository: PreviewMockRepository.shared,
            categoryRepository: PreviewMockCategoryRepository.shared
        ),
        onFinish: {}
    )
    .environmentObject(SessionStore.shared)
}
#endif
