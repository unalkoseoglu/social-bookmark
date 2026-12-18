import SwiftUI

struct PodcastStudioView: View {
    let bookmarks: [Bookmark]
    let initialSelection: Set<UUID>
    var onGoToEpisodes: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var podcastPlayer: PodcastPlayer
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @ObservedObject private var languageManager = LanguageManager.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared

    @State private var selectedIDs: Set<UUID>
    @State private var style: PodcastStyle = .deepDive
    @State private var duration: PodcastDuration = .medium
    @State private var language = Locale.current.language.languageCode?.identifier == "tr" ? "tr" : "en"
    @State private var searchText = ""
    @State private var isSubmitting = false
    @State private var submittedEpisode: PodcastEpisode?
    @State private var errorMessage: String?
    @State private var isPaywallError = false
    @State private var showingPaywall = false
    @State private var paywallReason: String = LanguageManager.shared.localized("podcast.pro_required")

    init(
        bookmarks: [Bookmark],
        initialSelection: Set<UUID> = [],
        onGoToEpisodes: (() -> Void)? = nil
    ) {
        self.bookmarks = bookmarks
        self.initialSelection = initialSelection
        self.onGoToEpisodes = onGoToEpisodes
        let validIDs = Set(bookmarks.map(\.id))
        _selectedIDs = State(initialValue: initialSelection.intersection(validIDs))
    }

    private var filteredBookmarks: [Bookmark] {
        guard !searchText.isEmpty else { return bookmarks }
        return bookmarks.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.note.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var effectiveEntitlement: PodcastEntitlement {
        PodcastEntitlement.resolve(
            fetched: store.entitlement,
            localIsPro: subscriptionManager.isPro
        )
    }

    private var actionState: PodcastStudioActionState {
        PodcastStudioActionState.resolve(
            selectionCount: selectedIDs.count,
            entitlement: effectiveEntitlement,
            isSubmitting: isSubmitting
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if submittedEpisode != nil {
                    confirmationView
                } else {
                    studioForm
                }
            }
            .navigationTitle(languageManager.localized("podcast.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if submittedEpisode == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(languageManager.localized("common.cancel")) {
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView(reason: paywallReason)
                    .environmentObject(sessionStore)
            }
            .alert(languageManager.localized("common.error"), isPresented: Binding(
                get: { errorMessage != nil },
                set: {
                    if !$0 {
                        errorMessage = nil
                        isPaywallError = false
                    }
                }
            )) {
                if isPaywallError {
                    Button(languageManager.localized("podcast.upgrade_pro")) {
                        paywallReason = errorMessage ?? languageManager.localized("podcast.pro_required")
                        showingPaywall = true
                    }
                }
                Button(languageManager.localized("common.ok"), role: .cancel) { }
            } message: {
                Text(errorMessage ?? "")
            }
            .podcastReadyBanner()
            .onAppear {
                store.isStudioPresented = true
                store.syncLocalProStatus(subscriptionManager.isPro)
                duration = PodcastStudioActionState.sanitizedDuration(duration, entitlement: effectiveEntitlement)
                store.resumePendingEpisodes()
            }
            .task {
                let resolved = await store.refreshEntitlement(localIsPro: subscriptionManager.isPro)
                duration = PodcastStudioActionState.sanitizedDuration(duration, entitlement: resolved)
            }
            .onChange(of: subscriptionManager.isPro) { _, isPro in
                store.syncLocalProStatus(isPro)
                duration = PodcastStudioActionState.sanitizedDuration(duration, entitlement: effectiveEntitlement)
            }
            .onChange(of: showingPaywall) { _, isShowing in
                guard !isShowing else { return }
                Task {
                    let resolved = await store.refreshEntitlement(localIsPro: subscriptionManager.isPro)
                    duration = PodcastStudioActionState.sanitizedDuration(duration, entitlement: resolved)
                }
            }
            .onDisappear {
                store.isStudioPresented = false
            }
        }
    }

    // MARK: - Studio Form

    private var studioForm: some View {
        Form {
            settingsSection
            sourcesSection
            disclosureSection
        }
        .searchable(text: $searchText, prompt: Text(languageManager.localized("podcast.search")))
        .safeAreaInset(edge: .bottom) {
            bottomActionBar
        }
    }

    private var settingsSection: some View {
        Section(languageManager.localized("podcast.settings")) {
            Picker(languageManager.localized("podcast.style"), selection: $style) {
                ForEach(PodcastStyle.allCases) { style in
                    Text(languageManager.localized(style.titleKey)).tag(style)
                }
            }

            durationRow

            Picker(languageManager.localized("podcast.language"), selection: $language) {
                Text("Türkçe").tag("tr")
                Text("English").tag("en")
            }
        }
    }

    @ViewBuilder
    private var durationRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                Text(languageManager.localized("podcast.duration"))
                durationButtons
            }
            .padding(.vertical, 2)
        } else {
            HStack(spacing: 12) {
                Text(languageManager.localized("podcast.duration"))
                Spacer(minLength: 8)
                durationButtons
            }
        }
    }

    private var durationButtons: some View {
        FlowLayout(spacing: 6) {
            ForEach(PodcastDuration.allCases) { option in
                let isSelected = duration == option
                let isOptionDisabled = PodcastStudioActionState.isDurationOptionDisabled(
                    option,
                    entitlement: effectiveEntitlement
                )
                Button {
                    guard !isOptionDisabled else { return }
                    duration = PodcastStudioActionState.sanitizedDuration(option, entitlement: effectiveEntitlement)
                } label: {
                    HStack(spacing: 4) {
                        Text(languageManager.localized("podcast.minutes_short %lld", Int64(option.rawValue)))
                            .font(.subheadline.weight(isSelected ? .semibold : .medium))
                        if isOptionDisabled {
                            Image(systemName: "lock.fill")
                                .font(.caption2)
                                .accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(
                        isSelected
                            ? Color.white
                            : (isOptionDisabled ? Color.secondary : Color.primary)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isSelected
                            ? Color.indigo
                            : Color(.tertiarySystemGroupedBackground),
                        in: Capsule()
                    )
                    .opacity(isOptionDisabled ? 0.48 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(isOptionDisabled)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityLabel(languageManager.localized("podcast.minutes %lld", Int64(option.rawValue)))
                .accessibilityHint(
                    isOptionDisabled
                        ? languageManager.localized("podcast.studio.duration_pro_only")
                        : ""
                )
            }
        }
    }

    private var sourcesSection: some View {
        Section {
            ForEach(filteredBookmarks) { bookmark in
                Button {
                    toggle(bookmark.id)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: selectedIDs.contains(bookmark.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selectedIDs.contains(bookmark.id) ? .indigo : .secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bookmark.title)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Text(bookmark.source.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selectedIDs.contains(bookmark.id) ? .isSelected : [])
            }
        } header: {
            HStack {
                Text(languageManager.localized("podcast.sources"))
                Spacer()
                Text("\(selectedIDs.count)/5")
            }
        } footer: {
            Text(languageManager.localized("podcast.sources.help"))
        }
    }

    private var disclosureSection: some View {
        Section {
            Label(languageManager.localized("podcast.ai_disclosure"), systemImage: "sparkles")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var bottomActionBar: some View {
        VStack(spacing: 6) {
            if let trialMinutes = actionState.aboveButtonTrialMinutes {
                Text(languageManager.localized("podcast.studio.trial_note %lld", Int64(trialMinutes)))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            Button {
                handlePrimaryAction()
            } label: {
                HStack(spacing: 8) {
                    if isSubmitting {
                        ProgressView()
                            .tint(.white)
                    }
                    Text(languageManager.localized(actionState.buttonTitleKey))
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(.indigo)
            .disabled(actionState.isButtonDisabled)

            if let reasonKey = actionState.disabledReasonKey {
                Text(languageManager.localized(reasonKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .background(.bar)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    // MARK: - Post-Submit Confirmation View

    private var confirmationView: some View {
        ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 28)

                ZStack(alignment: .bottomTrailing) {
                    PodcastArtworkView(size: 88, cornerRadius: 24)

                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white, .green)
                        .background(Circle().fill(Color(.systemBackground)).padding(2))
                        .offset(x: 6, y: 6)
                        .accessibilityHidden(true)
                }

                VStack(spacing: 8) {
                    Text(languageManager.localized("podcast.confirmation.title"))
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(languageManager.localized("podcast.confirmation.subtitle"))
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)

                VStack(spacing: 12) {
                    Button {
                        onGoToEpisodes?()
                        dismiss()
                    } label: {
                        Text(languageManager.localized("podcast.confirmation.go_to_episodes"))
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.indigo)

                    Button {
                        dismiss()
                    } label: {
                        Text(languageManager.localized("podcast.confirmation.done"))
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(.top, 8)

                Spacer(minLength: 16)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            NotificationManager.shared.requestPodcastNotificationPermissionOnFirstSubmit()
        }
    }

    // MARK: - Actions

    private func toggle(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else if selectedIDs.count < 5 {
            selectedIDs.insert(id)
        }
    }

    private func handlePrimaryAction() {
        switch actionState.action {
        case .openPaywall:
            paywallReason = languageManager.localized("podcast.pro_required")
            showingPaywall = true
        case .generate:
            generate()
        }
    }

    private func generate() {
        let effectiveDuration = PodcastStudioActionState.sanitizedDuration(
            duration,
            entitlement: effectiveEntitlement
        )
        duration = effectiveDuration

        let selected = bookmarks.filter { selectedIDs.contains($0.id) }
        isSubmitting = true

        Task {
            do {
                let episode = try await store.startGeneration(
                    from: selected,
                    style: style,
                    duration: effectiveDuration,
                    language: language
                )
                selectedIDs.removeAll()
                submittedEpisode = episode
            } catch PodcastGenerationError.trialUsed(let message) {
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                paywallReason = trimmed.isEmpty
                    ? languageManager.localized("podcast.error.trial_used")
                    : trimmed
                showingPaywall = true
            } catch let error as PodcastGenerationError where error.isPaywallError {
                isPaywallError = true
                errorMessage = error.localizedDescription
            } catch {
                errorMessage = error.localizedDescription
            }
            isSubmitting = false
        }
    }
}
