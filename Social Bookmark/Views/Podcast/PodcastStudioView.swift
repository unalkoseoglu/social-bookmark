import SwiftData
import SwiftUI
import UIKit

struct PodcastStudioView: View {
    let bookmarks: [Bookmark]
    let categories: [Category]
    let initialSelection: Set<UUID>
    var onGoToEpisodes: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var podcastPlayer: PodcastPlayer
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @ObservedObject private var languageManager = LanguageManager.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared

    @Query(sort: \Category.order) private var queriedCategories: [Category]

    @State private var sourceViewModel: PodcastStudioViewModel
    @State private var searchInput = ""
    @State private var isSettingsExpanded = false
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?

    @State private var style: PodcastStyle = .deepDive
    @State private var duration: PodcastDuration = .medium
    @State private var language = Locale.current.language.languageCode?.identifier == "tr" ? "tr" : "en"
    @State private var isSubmitting = false
    @State private var submittedEpisode: PodcastEpisode?
    @State private var openedReadyEpisode: PodcastEpisode?
    @State private var errorMessage: String?
    @State private var isPaywallError = false
    @State private var showingPaywall = false
    @State private var paywallReason: PaywallReason = .podcast
    @State private var paywallCustomMessage: String? = nil

    init(
        bookmarks: [Bookmark],
        categories: [Category] = [],
        initialSelection: Set<UUID> = [],
        onGoToEpisodes: (() -> Void)? = nil
    ) {
        self.bookmarks = bookmarks
        self.categories = categories
        self.initialSelection = initialSelection
        self.onGoToEpisodes = onGoToEpisodes
        _sourceViewModel = State(
            initialValue: PodcastStudioViewModel(
                bookmarks: bookmarks,
                categories: categories,
                initialSelection: initialSelection
            )
        )
    }

    private var effectiveCategories: [Category] {
        categories.isEmpty ? queriedCategories : categories
    }

    private var effectiveEntitlement: PodcastEntitlement {
        PodcastEntitlement.resolve(
            fetched: store.entitlement,
            localIsPro: subscriptionManager.isPro
        )
    }

    private var actionState: PodcastStudioActionState {
        PodcastStudioActionState.resolve(
            selectionCount: sourceViewModel.selectedCount,
            entitlement: effectiveEntitlement,
            isSubmitting: isSubmitting
        )
    }

    private var liveSubmittedEpisode: PodcastEpisode? {
        guard let submittedEpisode else { return nil }
        return store.episodes.first(where: { $0.id == submittedEpisode.id }) ?? submittedEpisode
    }

    private var settingsSummaryText: String {
        let styleText = languageManager.localized(style.titleKey)
        let durationText = languageManager.localized("podcast.minutes_short %lld", Int64(duration.rawValue))
        let langText = language == "tr" ? "TR" : "EN"
        return "\(styleText) · \(durationText) · \(langText)"
    }

    var body: some View {
        NavigationStack {
            Group {
                if submittedEpisode != nil {
                    confirmationView
                } else {
                    studioContent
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
                PaywallView(reason: paywallReason, customSubtitle: paywallCustomMessage)
                    .environmentObject(sessionStore)
            }
            .sheet(item: $openedReadyEpisode) { episode in
                PodcastEpisodeView(episode: episode)
                    .environmentObject(podcastPlayer)
                    .presentationDragIndicator(.visible)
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
                        paywallReason = .podcast
                        paywallCustomMessage = errorMessage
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
                syncSourceViewModel()
            }
            .task {
                let resolved = await store.refreshEntitlement(localIsPro: subscriptionManager.isPro)
                duration = PodcastStudioActionState.sanitizedDuration(duration, entitlement: resolved)
            }
            .onChange(of: queriedCategories.map(\.id)) { _, _ in
                syncSourceViewModel()
            }
            .onChange(of: bookmarks.map(\.id)) { _, _ in
                syncSourceViewModel()
            }
            .onChange(of: languageManager.refreshID) { _, _ in
                syncSourceViewModel()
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
                toastTask?.cancel()
            }
        }
    }

    // MARK: - Main Studio Layout (1: Sources, 2: Compact Settings + Fixed CTA)

    private var studioContent: some View {
        VStack(spacing: 0) {
            sourcesHeaderBar

            Divider()

            sourcesScrollList
        }
        .background(Color(.systemGroupedBackground))
        .overlay(alignment: .bottom) {
            if let toastMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text(toastMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toastMessage)
        .safeAreaInset(edge: .bottom) {
            bottomSettingsAndActionDock
        }
    }

    private var sourcesHeaderBar: some View {
        VStack(spacing: 10) {
            PodcastSelectedSourcesStrip(
                selectedItems: sourceViewModel.selectedItems,
                maxCount: PodcastStudioViewModel.maxSelectionCount
            ) { id in
                triggerSelectionHaptic()
                sourceViewModel.removeSelection(id)
            }
            .padding(.horizontal, 16)

            PodcastSourceSearchBar(text: $searchInput)
                .padding(.horizontal, 16)
                .onChange(of: searchInput) { _, newValue in
                    sourceViewModel.setSearchText(newValue)
                }

            PodcastSourceFilterBar(
                selectedFilter: sourceViewModel.selectedFilter,
                categories: sourceViewModel.availableCategories,
                sources: sourceViewModel.availableSources,
                onSelectFilter: { filter in
                    sourceViewModel.setFilter(filter)
                },
                onAddLatestFiveFromCategory: { categoryID in
                    handleQuickSelectCategory(categoryID)
                }
            )
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color(.systemGroupedBackground))
    }

    private var sourcesScrollList: some View {
        ScrollView {
            if sourceViewModel.totalBookmarkCount == 0 {
                emptyLibraryView
                    .padding(.horizontal, 24)
                    .padding(.top, 48)
            } else if sourceViewModel.isGroupedMode {
                LazyVStack(spacing: 18) {
                    ForEach(sourceViewModel.cachedSections) { section in
                        PodcastSourceSectionCard(
                            section: section,
                            visibleItems: sourceViewModel.visibleItems(for: section),
                            isExpanded: sourceViewModel.isSectionExpanded(section.id),
                            selectedIDs: sourceViewModel.selectedIDs,
                            isAtSelectionLimit: sourceViewModel.isAtSelectionLimit,
                            onToggleItem: { id in
                                handleToggleItem(id)
                            },
                            onSelectLatestFive: {
                                handleQuickSelectSection(section)
                            },
                            onToggleExpand: {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    sourceViewModel.toggleSectionExpanded(section.id)
                                }
                            }
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else if sourceViewModel.cachedFlatItems.isEmpty {
                emptyFilteredResultsView
                    .padding(.horizontal, 24)
                    .padding(.top, 48)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(sourceViewModel.cachedFlatItems.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 72)
                        }

                        PodcastSourceRow(
                            item: item,
                            isSelected: sourceViewModel.selectedIDs.contains(item.id),
                            isDimmed: sourceViewModel.isAtSelectionLimit && !sourceViewModel.selectedIDs.contains(item.id)
                        ) {
                            handleToggleItem(item.id)
                        }
                    }
                }
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 10) {
            Image(systemName: "bookmark.slash")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(languageManager.localized("podcast.sources.empty_library_title"))
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(languageManager.localized("podcast.sources.empty_library_subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private var emptyFilteredResultsView: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            Text(languageManager.localized("podcast.sources.empty_results_title"))
                .font(.headline)
                .multilineTextAlignment(.center)

            Text(languageManager.localized("podcast.sources.empty_results_subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button {
                searchInput = ""
                sourceViewModel.resetFilters()
            } label: {
                Text(languageManager.localized("podcast.sources.clear_filter"))
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.primary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Section 2: Episode Settings + Bottom Primary Action

    private var bottomSettingsAndActionDock: some View {
        VStack(spacing: 0) {
            Divider()

            episodeSettingsPanel

            Divider()

            bottomActionBar
        }
        .background(.bar)
    }

    private var episodeSettingsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isSettingsExpanded.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)

                        Text(languageManager.localized("podcast.settings"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)

                        if !dynamicTypeSize.isAccessibilitySize {
                            Spacer(minLength: 6)

                            Text(settingsSummaryText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if dynamicTypeSize.isAccessibilitySize {
                            Spacer(minLength: 6)
                        }

                        Image(systemName: isSettingsExpanded ? "chevron.down" : "chevron.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }

                    if dynamicTypeSize.isAccessibilitySize {
                        Text(settingsSummaryText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(languageManager.localized("podcast.settings.expand_hint"))

            if isSettingsExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    styleSelectorRow
                    durationRow
                    languageSelectorRow

                    Label(languageManager.localized("podcast.ai_disclosure"), systemImage: "sparkles")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 12)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }

    @ViewBuilder
    private var styleSelectorRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text(languageManager.localized("podcast.style"))
                    .font(.subheadline)
                styleButtons
            }
        } else {
            HStack(spacing: 12) {
                Text(languageManager.localized("podcast.style"))
                    .font(.subheadline)
                Spacer(minLength: 8)
                styleButtons
            }
        }
    }

    private var styleButtons: some View {
        FlowLayout(spacing: 6) {
            ForEach(PodcastStyle.allCases) { option in
                let isSelected = style == option
                Button {
                    style = option
                } label: {
                    Text(languageManager.localized(option.titleKey))
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            isSelected
                                ? Color.primary
                                : Color(.tertiarySystemGroupedBackground),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    @ViewBuilder
    private var durationRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text(languageManager.localized("podcast.duration"))
                    .font(.subheadline)
                durationButtons
            }
        } else {
            HStack(spacing: 12) {
                Text(languageManager.localized("podcast.duration"))
                    .font(.subheadline)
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
                            ? Color(.systemBackground)
                            : (isOptionDisabled ? Color.secondary : Color.primary)
                    )
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        isSelected
                            ? Color.primary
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

    @ViewBuilder
    private var languageSelectorRow: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                Text(languageManager.localized("podcast.language"))
                    .font(.subheadline)
                languageButtons
            }
        } else {
            HStack(spacing: 12) {
                Text(languageManager.localized("podcast.language"))
                    .font(.subheadline)
                Spacer(minLength: 8)
                languageButtons
            }
        }
    }

    private var languageButtons: some View {
        FlowLayout(spacing: 6) {
            ForEach([("tr", "Türkçe"), ("en", "English")], id: \.0) { code, title in
                let isSelected = language == code
                Button {
                    language = code
                } label: {
                    Text(title)
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color(.systemBackground) : Color.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            isSelected
                                ? Color.primary
                                : Color(.tertiarySystemGroupedBackground),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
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
                            .tint(Color(.systemBackground))
                    }
                    Text(languageManager.localized(actionState.buttonTitleKey))
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color(.systemBackground))
            .controlSize(.large)
            .tint(.primary)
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
    }

    // MARK: - Post-Submit Confirmation View

    private var confirmationView: some View {
        let episode = liveSubmittedEpisode
        let isReady = episode?.status == .ready

        return ScrollView {
            VStack(spacing: 24) {
                Spacer(minLength: 28)

                ZStack(alignment: .bottomTrailing) {
                    PodcastArtworkView(size: 88, cornerRadius: 24)

                    Image(systemName: isReady ? "checkmark.circle.fill" : "clock.fill")
                        .font(.title2)
                        .foregroundStyle(Color(.systemBackground), Color.primary)
                        .background(Circle().fill(Color(.systemBackground)).padding(2))
                        .offset(x: 6, y: 6)
                        .accessibilityHidden(true)
                }

                VStack(spacing: 8) {
                    Text(
                        languageManager.localized(
                            isReady
                                ? "podcast.confirmation.ready_title"
                                : "podcast.confirmation.title"
                        )
                    )
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                    Text(
                        languageManager.localized(
                            isReady
                                ? "podcast.confirmation.ready_subtitle"
                                : "podcast.confirmation.subtitle"
                        )
                    )
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)

                VStack(spacing: 12) {
                    if isReady, let episode {
                        Button {
                            store.dismissReadyBanner()
                            openedReadyEpisode = episode
                        } label: {
                            Label(
                                languageManager.localized("podcast.confirmation.listen"),
                                systemImage: "play.fill"
                            )
                            .fontWeight(.semibold)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color(.systemBackground))
                        .controlSize(.large)
                        .tint(.primary)

                        Button {
                            if let onGoToEpisodes {
                                onGoToEpisodes()
                            }
                            dismiss()
                        } label: {
                            Text(
                                languageManager.localized(
                                    onGoToEpisodes != nil
                                        ? "podcast.confirmation.go_to_episodes"
                                        : "podcast.confirmation.done"
                                )
                            )
                            .fontWeight(.medium)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.primary)
                        .controlSize(.large)
                    } else {
                        Button {
                            onGoToEpisodes?()
                            dismiss()
                        } label: {
                            Text(languageManager.localized("podcast.confirmation.go_to_episodes"))
                                .fontWeight(.semibold)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color(.systemBackground))
                        .controlSize(.large)
                        .tint(.primary)

                        Button {
                            dismiss()
                        } label: {
                            Text(languageManager.localized("podcast.confirmation.done"))
                                .fontWeight(.medium)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.primary)
                        .controlSize(.large)
                    }
                }
                .padding(.top, 8)

                if !isReady {
                    NotificationRecoveryCard()
                }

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

    private func syncSourceViewModel() {
        sourceViewModel.configure(
            bookmarks: bookmarks,
            categories: effectiveCategories,
            locale: languageManager.currentLanguage.locale
        )
    }

    private func handleToggleItem(_ id: UUID) {
        let feedback = sourceViewModel.toggleSelection(for: id)
        applySelectionFeedback(feedback)
    }

    private func handleQuickSelectSection(_ section: PodcastSourceSection) {
        let feedback = sourceViewModel.selectLatest(inSection: section)
        applySelectionFeedback(feedback)
    }

    private func handleQuickSelectCategory(_ categoryID: UUID) {
        let feedback = sourceViewModel.selectLatest(inCategory: categoryID)
        applySelectionFeedback(feedback)
    }

    private func applySelectionFeedback(_ feedback: PodcastSelectionFeedback) {
        switch feedback {
        case .selected, .deselected:
            triggerSelectionHaptic()
        case .limitReached:
            triggerWarningHaptic()
            showToast(languageManager.localized("podcast.sources.max_limit_toast"))
        case .batchAdded(let count, let truncatedByLimit):
            if truncatedByLimit {
                triggerWarningHaptic()
                showToast(
                    languageManager.localized(
                        "podcast.sources.limit_partial_added %lld",
                        Int64(count)
                    )
                )
            } else {
                triggerSelectionHaptic()
            }
        case .batchAlreadySelected:
            triggerSelectionHaptic()
            showToast(languageManager.localized("podcast.sources.already_selected_toast"))
        }
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            guard !Task.isCancelled else { return }
            toastMessage = nil
        }
    }

    private func triggerSelectionHaptic() {
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
    }

    private func triggerWarningHaptic() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
    }

    private func handlePrimaryAction() {
        switch actionState.action {
        case .openPaywall:
            paywallReason = .podcast
            paywallCustomMessage = nil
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

        let selected = sourceViewModel.selectedBookmarks
        isSubmitting = true

        Task {
            do {
                let episode = try await store.startGeneration(
                    from: selected,
                    style: style,
                    duration: effectiveDuration,
                    language: language
                )
                sourceViewModel.clearSelection()
                submittedEpisode = episode
            } catch PodcastGenerationError.trialUsed(let message) {
                let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
                paywallReason = .podcast
                paywallCustomMessage = trimmed.isEmpty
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
