import SwiftUI

// MARK: - Shared pieces

/// Title and one line under it, the same on every step, with the mascot beside them.
private struct OnboardingHeader: View {
    let step: OnboardingStep
    let title: String
    let subtitle: String
    /// The room stays when the mascot has moved to another place on the same step.
    var hasMascot = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                mascot
                text
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                text
                Spacer(minLength: 0)
                mascot
            }
        }
    }

    @ViewBuilder
    private var mascot: some View {
        if hasMascot {
            AyracSlotView(slot: .header(step), side: 108, bleed: 16)
        } else {
            Color.clear.frame(width: 76, height: 76)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.body)
                .foregroundStyle(PaywallPalette.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A choice: dark until picked, then white.
private struct OnboardingOption<Label: View>: View {
    let isSelected: Bool
    let id: String
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(isSelected ? .black : .white)
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(
                    isSelected ? Color.white : PaywallPalette.surfaceRaised,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .sensoryFeedback(.selection, trigger: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

private struct OnboardingAppMark: View {
    var side: CGFloat = 48

    var body: some View {
        Image("logo_light_app_icon")
            .resizable()
            .scaledToFit()
            .padding(side * 0.2)
            .frame(width: side, height: side)
            .background(.black, in: RoundedRectangle(cornerRadius: side * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

// MARK: - 1. Welcome

struct OnboardingWelcomeStep: View {
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            illustration
            VStack(alignment: .leading, spacing: 12) {
                Text(languageManager.localized("onboarding.v3.welcome.title"))
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                Text(languageManager.localized("onboarding.v3.welcome.subtitle"))
                    .font(.body)
                    .foregroundStyle(PaywallPalette.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var illustration: some View {
        VStack(spacing: -34) {
            ZStack(alignment: .topLeading) {
                forgotten(.ai, "onboarding.v3.welcome.old_1", shade: 0.11)
                    .rotationEffect(.degrees(-8))
                    .padding(.top, 28)
                forgotten(.finance, "onboarding.v3.welcome.old_2", shade: 0.16)
                    .rotationEffect(.degrees(5))
                    .padding(.top, 104)
                    .padding(.leading, 6)
                AyracSlotView(slot: .welcome, side: 236)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: 14) {
                OnboardingAppMark()
                VStack(alignment: .leading, spacing: 3) {
                    Text(languageManager.localized(OnboardingStarter.growth.titleKey))
                        .font(.system(size: 17, weight: .bold))
                    Text(languageManager.localized(
                        "onboarding.v3.welcome.today %@",
                        OnboardingHour.night.formatted(locale: languageManager.currentLanguage.locale)
                    ))
                    .font(.system(size: 14))
                    .foregroundStyle(Color(white: 0.33))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.black)
            .padding(16)
            .background(.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: 380)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func forgotten(_ starter: OnboardingStarter, _ metaKey: String, shade: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(languageManager.localized(starter.titleKey))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.6))
            Text(languageManager.localized(metaKey))
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.48))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
        .padding(16)
        // The mascot stands in front of the trailing edge.
        .padding(.trailing, 16)
        .frame(width: 210, alignment: .leading)
        .background(Color(white: shade), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - 2. Sources

struct OnboardingSourcesStep: View {
    let flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            OnboardingHeader(
                step: .sources,
                title: languageManager.localized("onboarding.v3.sources.title"),
                subtitle: languageManager.localized("onboarding.v3.sources.subtitle")
            )
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(OnboardingSource.allCases, id: \.self) { source in
                    OnboardingOption(
                        isSelected: flow.draft.sources.contains(source),
                        id: "onboarding.source.\(source.rawValue)",
                        action: { flow.toggle(source) }
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            OnboardingSourceIcon(source: source)
                            Text(source.brandName ?? languageManager.localized("onboarding.v3.sources.web"))
                                .font(.headline)
                                .multilineTextAlignment(.leading)
                        }
                    }
                }
            }
        }
    }
}

private struct OnboardingSourceIcon: View {
    let source: OnboardingSource

    var body: some View {
        Group {
            if let logo = source.logoAsset {
                Image(logo).resizable().scaledToFit()
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(white: 0.07), in: Circle())
            }
        }
        .frame(width: 36, height: 36)
        .accessibilityHidden(true)
    }
}

// MARK: - 3. Problem

struct OnboardingProblemStep: View {
    let flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            OnboardingHeader(
                step: .problem,
                title: languageManager.localized("onboarding.v3.problem.title"),
                subtitle: languageManager.localized("onboarding.v3.problem.subtitle")
            )
            VStack(spacing: 10) {
                ForEach(OnboardingProblem.allCases, id: \.self) { problem in
                    OnboardingOption(
                        isSelected: flow.draft.problem == problem,
                        id: "onboarding.problem.\(problem.rawValue)",
                        action: { flow.choose(problem) }
                    ) {
                        Text(languageManager.localized(problem.titleKey))
                            .font(.headline)
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 4)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 4. Mode

struct OnboardingModeStep: View {
    let flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            OnboardingHeader(
                step: .mode,
                title: languageManager.localized("onboarding.v3.mode.title"),
                subtitle: languageManager.localized((flow.draft.problem ?? .forget).replyKey)
            )
            VStack(spacing: 10) {
                ForEach(OnboardingMode.allCases, id: \.self) { mode in
                    let isSelected = flow.draft.mode == mode
                    OnboardingOption(
                        isSelected: isSelected,
                        id: "onboarding.mode.\(mode.rawValue)",
                        action: { flow.choose(mode) }
                    ) {
                        HStack(spacing: 16) {
                            Image(systemName: mode.symbol)
                                .font(.title3.weight(.semibold))
                                .frame(width: 32)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(languageManager.localized(mode.titleKey))
                                    .font(.headline)
                                Text(languageManager.localized(mode.detailKey))
                                    .font(.subheadline)
                                    .foregroundStyle(isSelected ? Color(white: 0.27) : PaywallPalette.secondaryText)
                            }
                            .multilineTextAlignment(.leading)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 5. First save

struct OnboardingFirstSaveStep: View {
    @Bindable var flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var isLinkFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            OnboardingHeader(
                step: .firstSave,
                title: languageManager.localized("onboarding.v3.save.title"),
                subtitle: languageManager.localized("onboarding.v3.save.subtitle"),
                hasMascot: !flow.hasFirstSave
            )
            .padding(.bottom, 8)

            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(OnboardingStarter.allCases, id: \.self) { starter in
                    OnboardingOption(
                        isSelected: flow.draft.starter == starter,
                        id: "onboarding.starter.\(starter.rawValue)",
                        action: {
                            isLinkFocused = false
                            withAnimation(.smooth(duration: 0.5)) { flow.choose(starter) }
                        }
                    ) {
                        VStack(alignment: .leading, spacing: 14) {
                            Image(systemName: starter.symbol)
                                .font(.title3.weight(.semibold))
                                .frame(height: 24)
                                .accessibilityHidden(true)
                            Text(languageManager.localized(starter.topicKey))
                                .font(.subheadline.weight(.semibold))
                                .multilineTextAlignment(.leading)
                                .lineLimit(2, reservesSpace: true)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            linkField

            if flow.isLinkInvalid {
                Label(languageManager.localized("onboarding.v3.save.invalid"), systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(.white)
            }

            if flow.hasFirstSave {
                savedCard
                    .transition(.scale(scale: 0.97, anchor: .top).combined(with: .opacity))
            }
        }
        .onChange(of: flow.draft.link) { _, link in
            if link != nil { isLinkFocused = false }
        }
        .sensoryFeedback(.success, trigger: flow.draft.link) { _, link in link != nil }
    }

    private var linkField: some View {
        TextField(
            "",
            text: $flow.linkInput,
            prompt: Text(languageManager.localized("onboarding.v3.save.placeholder"))
                .foregroundStyle(Color.white.opacity(0.55))
        )
        .keyboardType(.URL)
        .textContentType(.URL)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.done)
        .focused($isLinkFocused)
        .onSubmit {
            guard flow.hasUnsavedLink else { return }
            Task { _ = await flow.goForward() }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .background(PaywallPalette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(isLinkFocused ? 0.6 : 0.2), lineWidth: 1)
        )
        .accessibilityLabel(languageManager.localized("onboarding.v3.save.placeholder"))
        .accessibilityIdentifier("onboarding.link")
    }

    private var savedCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(languageManager.localized("onboarding.v3.save.saved"), systemImage: "checkmark")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(white: 0.27))
                    Text(flow.firstSaveTitle(languageManager))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.black)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                AyracSlotView(slot: .saved, side: 116, bleed: 16)
            }
            if let starter = flow.draft.starter {
                ForEach(starter.pointKeys, id: \.self) { key in
                    line(languageManager.localized(key))
                }
            } else {
                line(languageManager.localized("onboarding.v3.save.link_note"))
            }
        }
        .padding(18)
        .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("onboarding.saved")
    }

    private func line(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(Color.black.opacity(0.13)).frame(height: 1)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.black)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension OnboardingFlow {
    /// Title of what was saved first, or of the example when nothing was.
    func firstSaveTitle(_ languageManager: LanguageManager) -> String {
        linkTitle ?? languageManager.localized((draft.starter ?? .growth).titleKey)
    }
}

// MARK: - 6. Share sheet

struct OnboardingShareStep: View {
    let flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared

    private var source: OnboardingSource { flow.draft.sources.first ?? .web }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            OnboardingHeader(
                step: .share,
                title: languageManager.localized("onboarding.v3.share.title"),
                subtitle: languageManager.localized("onboarding.v3.share.subtitle %@", source.appName)
            )

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    OnboardingSourceIcon(source: source)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(flow.firstSaveTitle(languageManager))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(source.appName)
                            .font(.caption)
                            .foregroundStyle(PaywallPalette.secondaryText)
                    }
                }
                .accessibilityElement(children: .combine)

                Rectangle().fill(PaywallPalette.stroke).frame(height: 0.5)

                HStack(alignment: .top, spacing: 8) {
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { flow.tryShare() }
                    } label: {
                        target("Link Bookmark", highlighted: true) { OnboardingAppMark(side: 56) }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("onboarding.share_target")

                    Group {
                        target(languageManager.localized("onboarding.v3.share.messages")) { otherApp("message.fill") }
                        target(languageManager.localized("onboarding.v3.share.mail")) { otherApp("envelope.fill") }
                        target(languageManager.localized("onboarding.v3.share.notes")) { otherApp("note.text") }
                    }
                    .accessibilityHidden(true)
                }
            }
            .padding(16)
            .background(PaywallPalette.surfaceRaised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            if flow.hasTriedSharing {
                Label(languageManager.localized("onboarding.v3.share.done"), systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(.white, in: Capsule())
                    .frame(maxWidth: .infinity)
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            Text(languageManager.localized("onboarding.v3.share.tip"))
                .font(.subheadline)
                .foregroundStyle(PaywallPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sensoryFeedback(.success, trigger: flow.hasTriedSharing)
    }

    private func otherApp(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.4))
            .frame(width: 56, height: 56)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func target(_ name: String, highlighted: Bool = false, @ViewBuilder icon: () -> some View) -> some View {
        VStack(spacing: 7) {
            icon()
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(highlighted ? .white : .clear, lineWidth: 2)
                )
            Text(name)
                .font(.caption2.weight(highlighted ? .semibold : .regular))
                .foregroundStyle(highlighted ? .white : PaywallPalette.secondaryText)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 7. Reading time

struct OnboardingHourStep: View {
    let flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared

    private var locale: Locale { languageManager.currentLanguage.locale }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            OnboardingHeader(
                step: .hour,
                title: languageManager.localized("onboarding.v3.hour.title"),
                subtitle: languageManager.localized("onboarding.v3.hour.subtitle")
            )

            HStack(spacing: 12) {
                OnboardingAppMark(side: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(languageManager.localized("review.notification.title"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer(minLength: 8)
                        Text(flow.draft.hour.formatted(locale: locale))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(PaywallPalette.secondaryText)
                    }
                    Text(languageManager.localized("notifications.daily.body_one"))
                        .font(.subheadline)
                        .foregroundStyle(PaywallPalette.secondaryText)
                }
            }
            .padding(14)
            .background(Color(white: 0.17), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .accessibilityHidden(true)

            VStack(spacing: 10) {
                ForEach(OnboardingHour.allCases, id: \.self) { hour in
                    OnboardingOption(
                        isSelected: flow.draft.hour == hour,
                        id: "onboarding.hour.\(hour.rawValue)",
                        action: { flow.choose(hour) }
                    ) {
                        HStack {
                            Text(languageManager.localized(hour.titleKey))
                                .font(.headline)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 12)
                            Text(hour.formatted(locale: locale))
                                .font(.headline.monospacedDigit())
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 8. Plan

struct OnboardingPlanStep: View {
    let flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            OnboardingHeader(
                step: .plan,
                title: languageManager.localized("onboarding.v3.plan.title"),
                subtitle: languageManager.localized((flow.draft.problem ?? .forget).promiseKey)
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(flow.draft.isReminderOn
                    ? flow.draft.hour.formatted(locale: languageManager.currentLanguage.locale)
                    : languageManager.localized("onboarding.v3.plan.every_day"))
                    .font(.system(size: 84, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                Text(languageManager.localized(
                    flow.draft.isReminderOn ? "onboarding.v3.plan.reminder_on" : "onboarding.v3.plan.reminder_off"
                ))
                .font(.body)
                .foregroundStyle(PaywallPalette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: 0) {
                row("onboarding.v3.plan.sources", sourceNames)
                row("onboarding.v3.plan.mode", languageManager.localized((flow.draft.mode ?? .read).titleKey))
                if flow.hasFirstSave {
                    row("onboarding.v3.plan.first_save", flow.firstSaveTitle(languageManager))
                }
            }
        }
    }

    private var sourceNames: String {
        flow.draft.sources
            .map { $0.brandName ?? languageManager.localized("onboarding.v3.sources.web") }
            .joined(separator: ", ")
    }

    private func row(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(languageManager.localized(key))
                .font(.subheadline)
                .foregroundStyle(PaywallPalette.secondaryText)
            Text(value)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.2)).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 9. Promise

struct OnboardingPromiseStep: View {
    @Bindable var flow: OnboardingFlow

    @ObservedObject private var languageManager = LanguageManager.shared
    @FocusState private var isNameFocused: Bool

    private var locale: Locale { languageManager.currentLanguage.locale }

    private var promise: String {
        flow.draft.isReminderOn
            ? languageManager.localized("onboarding.v3.promise.text_time %@", flow.draft.hour.formatted(locale: locale))
            : languageManager.localized("onboarding.v3.promise.text")
    }

    var body: some View {
        VStack(spacing: 12) {
            paper
            Text(languageManager.localized("onboarding.v3.promise.footnote"))
                .font(.footnote)
                .foregroundStyle(PaywallPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: flow.isSigned) { _, isSigned in
            if isSigned { isNameFocused = false }
        }
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                Text(languageManager.localized("onboarding.v3.promise.title"))
                    .font(.title2.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 18)
                Spacer(minLength: 8)
                AyracSlotView(slot: .promise, side: 112, bleed: 4)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(languageManager.localized("onboarding.v3.promise.name"))
                    .font(.subheadline)
                    .foregroundStyle(Color(white: 0.33))
                TextField(
                    "",
                    text: $flow.name,
                    prompt: Text(languageManager.localized("onboarding.v3.promise.name_placeholder"))
                        .foregroundStyle(Color(white: 0.45))
                )
                .font(.title3.weight(.semibold))
                .textContentType(.givenName)
                .submitLabel(.done)
                .focused($isNameFocused)
                .disabled(flow.isSigned)
                .frame(minHeight: 40)
                .overlay(alignment: .bottom) { Rectangle().fill(.black).frame(height: 1.5) }
                .accessibilityLabel(languageManager.localized("onboarding.v3.promise.name"))
                .accessibilityIdentifier("onboarding.name")
            }

            Text(promise)
                .font(.title3)
                .fixedSize(horizontal: false, vertical: true)

            OnboardingSignaturePad(
                strokes: $flow.signature,
                isLocked: flow.isSigned,
                onStart: { isNameFocused = false }
            )
            .overlay(alignment: .topTrailing) {
                if flow.isSigned { stamp }
            }

            HStack {
                Text(Date().formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale)))
                Spacer()
                Text(verbatim: "Link Bookmark")
            }
            .font(.footnote)
            .foregroundStyle(Color(white: 0.33))
        }
        .foregroundStyle(.black)
        .tint(.black)
        .padding(.horizontal, 22)
        .padding(.top, 6)
        .padding(.bottom, 18)
        .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .environment(\.colorScheme, .light)
    }

    private var stamp: some View {
        Text(languageManager.localized("onboarding.v3.promise.stamp"))
            .font(.headline.weight(.heavy))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.black, lineWidth: 3))
            .rotationEffect(.degrees(-8))
            .offset(x: -4, y: -24)
            .transition(.scale(scale: 1.6).combined(with: .opacity))
            .accessibilityIdentifier("onboarding.stamp")
    }
}

/// Draws with a finger or Apple Pencil. Nothing drawn here is stored.
private struct OnboardingSignaturePad: View {
    @Binding var strokes: [[CGPoint]]
    let isLocked: Bool
    let onStart: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared
    @State private var isDrawing = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 4).fill(Color(white: 0.945))
            VStack(alignment: .leading, spacing: 8) {
                Text(languageManager.localized("onboarding.v3.promise.draw_here"))
                    .font(.callout)
                    .foregroundStyle(Color(white: 0.38))
                    .opacity(strokes.isEmpty && !isLocked ? 1 : 0)
                Rectangle().fill(Color(white: 0.47)).frame(height: 1)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 36)

            Path { path in
                for stroke in strokes {
                    guard let first = stroke.first else { continue }
                    path.move(to: first)
                    // A single tap leaves a dot.
                    if stroke.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.5, y: first.y)) }
                    for (from, to) in zip(stroke, stroke.dropFirst()) {
                        path.addQuadCurve(to: CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2), control: from)
                    }
                    if let last = stroke.last { path.addLine(to: last) }
                }
            }
            .stroke(.black, style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
            // Touches are measured from the left in every language; shapes would be mirrored in Arabic.
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    if isDrawing, !strokes.isEmpty {
                        strokes[strokes.count - 1].append(value.location)
                    } else {
                        isDrawing = true
                        onStart()
                        strokes.append([value.location])
                    }
                }
                .onEnded { _ in isDrawing = false },
            including: isLocked ? .none : .all
        )
        .accessibilityElement()
        .accessibilityLabel(languageManager.localized("onboarding.v3.promise.draw_here"))
        .accessibilityIdentifier("onboarding.signature")
        .overlay(alignment: .topTrailing) {
            if !strokes.isEmpty && !isLocked {
                Button(languageManager.localized("onboarding.v3.promise.clear")) { strokes = [] }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(white: 0.2))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("onboarding.clear")
            }
        }
    }
}
