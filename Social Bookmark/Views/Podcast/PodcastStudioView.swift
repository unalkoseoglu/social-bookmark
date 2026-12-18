import SwiftUI

struct PodcastStudioView: View {
    let bookmarks: [Bookmark]

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared

    @State private var selectedIDs: Set<UUID> = []
    @State private var style: PodcastStyle = .deepDive
    @State private var duration: PodcastDuration = .medium
    @State private var language = Locale.current.language.languageCode?.identifier == "tr" ? "tr" : "en"
    @State private var searchText = ""
    @State private var isSubmitting = false
    @State private var selectedEpisode: PodcastEpisode?
    @State private var errorMessage: String?
    @State private var isPaywallError = false
    @State private var showingPaywall = false
    @State private var paywallReason: String = LanguageManager.shared.localized("podcast.pro_required")

    private var filteredBookmarks: [Bookmark] {
        guard !searchText.isEmpty else { return bookmarks }
        return bookmarks.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.note.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !store.episodes.isEmpty {
                    episodesSection
                }

                settingsSection
                sourcesSection
                disclosureSection
            }
            .navigationTitle("podcast.title")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "podcast.search")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("common.cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        generate()
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("podcast.generate")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(selectedIDs.isEmpty || selectedIDs.count > 5 || isSubmitting)
                }
            }
            .sheet(item: $selectedEpisode) { episode in
                PodcastEpisodeView(episode: episode)
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView(reason: paywallReason)
                    .environmentObject(sessionStore)
            }
            .alert("common.error", isPresented: Binding(
                get: { errorMessage != nil },
                set: {
                    if !$0 {
                        errorMessage = nil
                        isPaywallError = false
                    }
                }
            )) {
                if isPaywallError {
                    Button("podcast.upgrade_pro") {
                        paywallReason = errorMessage ?? LanguageManager.shared.localized("podcast.pro_required")
                        showingPaywall = true
                    }
                }
                Button("common.ok", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "")
            }
            .podcastReadyBanner()
            .onAppear {
                store.isStudioPresented = true
                store.resumePendingEpisodes()
            }
            .onDisappear {
                store.isStudioPresented = false
            }
        }
    }

    // MARK: - Episodes Section

    private var episodesSection: some View {
        Section("podcast.episodes") {
            ForEach(store.episodes) { episode in
                episodeRow(for: episode)
                    .swipeActions {
                        Button(role: .destructive) {
                            store.delete(episode)
                        } label: {
                            Label("common.delete", systemImage: "trash")
                        }
                    }
            }
        }
    }

    @ViewBuilder
    private func episodeRow(for episode: PodcastEpisode) -> some View {
        switch episode.status {
        case .queued, .scripting, .voicing:
            HStack(spacing: 12) {
                ProgressView()
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title.isEmpty ? LanguageManager.shared.localized("podcast.preparing") : episode.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(LanguageManager.shared.localized(episode.status.stageTitleKey))
                        .font(.caption)
                        .foregroundStyle(.indigo)
                }
            }
            .accessibilityElement(children: .combine)

        case .ready:
            Button {
                selectedEpisode = episode
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: episode.hasAudio ? "waveform.circle.fill" : "text.bubble.fill")
                        .font(.title2)
                        .foregroundStyle(episode.hasAudio ? .indigo : .secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(episode.title)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 6) {
                            Text(episode.createdAt, style: .date)
                            if let duration = episode.durationSeconds, duration > 0 {
                                Text("•")
                                    .accessibilityHidden(true)
                                Text(PodcastPlayer.formatTime(duration))
                                    .monospacedDigit()
                            } else if episode.isLegacyTextOnly {
                                Text("•")
                                    .accessibilityHidden(true)
                                Text(LanguageManager.shared.localized("podcast.text_only"))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            }

        case .failed:
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title3)
                        .foregroundStyle(.red)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(episode.title)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(episode.errorMessage ?? LanguageManager.shared.localized("podcast.error.failed"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Button {
                    retry(episode)
                } label: {
                    Label("podcast.retry", systemImage: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.indigo)
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: - Settings & Sources

    private var settingsSection: some View {
        Section("podcast.settings") {
            Picker("podcast.style", selection: $style) {
                ForEach(PodcastStyle.allCases) { style in
                    Text(LocalizedStringKey(style.titleKey)).tag(style)
                }
            }
            Picker("podcast.duration", selection: $duration) {
                ForEach(PodcastDuration.allCases) { duration in
                    Text("podcast.minutes \(duration.rawValue)").tag(duration)
                }
            }
            Picker("podcast.language", selection: $language) {
                Text("Türkçe").tag("tr")
                Text("English").tag("en")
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
                Text("podcast.sources")
                Spacer()
                Text("\(selectedIDs.count)/5")
            }
        } footer: {
            Text("podcast.sources.help")
        }
    }

    private var disclosureSection: some View {
        Section {
            Label("podcast.ai_disclosure", systemImage: "sparkles")
                .font(.footnote)
                .foregroundStyle(.secondary)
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

    private func generate() {
        guard subscriptionManager.isPro else {
            paywallReason = LanguageManager.shared.localized("podcast.pro_required")
            showingPaywall = true
            return
        }

        let selected = bookmarks.filter { selectedIDs.contains($0.id) }
        selectedIDs.removeAll()
        isSubmitting = true

        Task {
            do {
                _ = try await store.startGeneration(
                    from: selected,
                    style: style,
                    duration: duration,
                    language: language
                )
            } catch let error as PodcastGenerationError where error.isPaywallError {
                isPaywallError = true
                errorMessage = error.localizedDescription
            } catch {
                // Non-paywall failures are already persisted on the episode row with a retry button.
                if let podcastError = error as? PodcastGenerationError,
                   podcastError == .noSources || podcastError == .tooManySources {
                    errorMessage = podcastError.localizedDescription
                }
            }
            isSubmitting = false
        }
    }

    private func retry(_ episode: PodcastEpisode) {
        guard subscriptionManager.isPro else {
            paywallReason = LanguageManager.shared.localized("podcast.pro_required")
            showingPaywall = true
            return
        }

        Task {
            do {
                try await store.retry(episode, bookmarks: bookmarks)
            } catch let error as PodcastGenerationError where error.isPaywallError {
                isPaywallError = true
                errorMessage = error.localizedDescription
            } catch {
                // Error is reflected directly on the episode row.
            }
        }
    }
}
