import SwiftUI

// MARK: - Reusable Episode Row

struct PodcastEpisodeRow: View {
    let episode: PodcastEpisode
    let onSelect: () -> Void
    let onRetry: () -> Void
    var isCurrentEpisode: Bool = false
    var isPlaying: Bool = false

    @ObservedObject private var languageManager = LanguageManager.shared

    private var progressState: PodcastEpisodeProgressState {
        PodcastEpisodeProgressState.resolve(for: episode)
    }

    var body: some View {
        switch episode.status {
        case .queued, .scripting, .voicing:
            pendingRow

        case .ready:
            readyRow

        case .failed:
            failedRow
        }
    }

    private var pendingRow: some View {
        let displayTitle = episode.title.isEmpty
            ? languageManager.localized("podcast.preparing")
            : episode.title
        let stageTitle = languageManager.localized(episode.status.stageTitleKey)

        return HStack(alignment: .center, spacing: 12) {
            ProgressView()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(stageTitle)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayTitle), \(stageTitle)")
    }

    private var readyRow: some View {
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 12) {
                rowArtwork

                VStack(alignment: .leading, spacing: 4) {
                    Text(episode.title)
                        .foregroundStyle(isCurrentEpisode ? .primary : .primary)
                        .fontWeight(isCurrentEpisode ? .semibold : .regular)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    readyMetadata
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if case .inProgress(_, let fraction) = progressState {
                        rowProgressBar(fraction: fraction)
                    }
                }

                Spacer(minLength: 0)

                if isCurrentEpisode {
                    Image(systemName: isPlaying ? "waveform" : "pause.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(readyAccessibilityLabel)
    }

    @ViewBuilder
    private var rowArtwork: some View {
        if episode.hasAudio {
            PodcastArtworkView(size: 44, cornerRadius: 10)
        } else {
            Image(systemName: "text.bubble.fill")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
        }
    }

    private func rowProgressBar(fraction: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(Color.primary)
                    .frame(width: max(0, geometry.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: 3)
        .padding(.top, 2)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var readyMetadata: some View {
        let dateText = Text(episode.createdAt, style: .date)
        switch progressState {
        case .finished:
            let finishedLabel = Text(languageManager.localized("podcast.progress.finished"))
                .foregroundStyle(.green)
                .fontWeight(.medium)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    dateText.fixedSize(horizontal: true, vertical: false)
                    Text("•").accessibilityHidden(true)
                    finishedLabel.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 2) {
                    dateText
                    finishedLabel
                }
            }

        case .inProgress(let remainingMinutes, _):
            let remainingLabel = Text(
                languageManager.localized("podcast.progress.remaining_minutes %lld", Int64(remainingMinutes))
            )
            .foregroundStyle(.primary)
            .fontWeight(.medium)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    dateText.fixedSize(horizontal: true, vertical: false)
                    Text("•").accessibilityHidden(true)
                    remainingLabel.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 2) {
                    dateText
                    remainingLabel
                }
            }

        case .unstarted:
            if let duration = episode.durationSeconds, duration > 0 {
                let durationText = Text(PodcastPlayer.formatTime(duration))
                    .monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        dateText.fixedSize(horizontal: true, vertical: false)
                        Text("•").accessibilityHidden(true)
                        durationText.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        dateText
                        durationText
                    }
                }
            } else if episode.isLegacyTextOnly {
                let textOnly = Text(languageManager.localized("podcast.text_only"))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        dateText.fixedSize(horizontal: true, vertical: false)
                        Text("•").accessibilityHidden(true)
                        textOnly.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        dateText
                        textOnly
                    }
                }
            } else {
                dateText
            }
        }
    }

    private var readyAccessibilityLabel: String {
        let dateString = episode.createdAt.formatted(date: .abbreviated, time: .omitted)
        var parts = [episode.title, dateString]
        switch progressState {
        case .finished:
            parts.append(languageManager.localized("podcast.progress.finished"))
        case .inProgress(let remainingMinutes, _):
            parts.append(
                languageManager.localized("podcast.progress.remaining_minutes %lld", Int64(remainingMinutes))
            )
        case .unstarted:
            if let duration = episode.durationSeconds, duration > 0 {
                parts.append(PodcastPlayer.formatAccessibleDuration(duration))
            } else if episode.isLegacyTextOnly {
                parts.append(languageManager.localized("podcast.text_only"))
            }
        }
        return parts.joined(separator: ", ")
    }

    private var failedRow: some View {
        let errorText = episode.errorMessage ?? languageManager.localized("podcast.error.failed")

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Button(action: onRetry) {
                Label(languageManager.localized("podcast.retry"), systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.primary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Reusable Rows Block (shared with PodcastStudioView)

struct PodcastEpisodeListRows: View {
    let episodes: [PodcastEpisode]
    var currentEpisodeID: UUID? = nil
    var isPlaying: Bool = false
    let onSelect: (PodcastEpisode) -> Void
    let onRetry: (PodcastEpisode) -> Void
    let onDelete: (PodcastEpisode) -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        ForEach(episodes) { episode in
            PodcastEpisodeRow(
                episode: episode,
                onSelect: { onSelect(episode) },
                onRetry: { onRetry(episode) },
                isCurrentEpisode: currentEpisodeID == episode.id,
                isPlaying: currentEpisodeID == episode.id && isPlaying
            )
            .swipeActions {
                Button(role: .destructive) {
                    onDelete(episode)
                } label: {
                    Label(languageManager.localized("common.delete"), systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - Episodes List Screen ("My Podcasts")

struct PodcastEpisodesListView: View {
    let bookmarks: [Bookmark]
    var categories: [Category] = []
    var isPresentedInSheet: Bool = false

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionStore: SessionStore
    @EnvironmentObject private var podcastPlayer: PodcastPlayer
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @ObservedObject private var languageManager = LanguageManager.shared

    @State private var selectedEpisode: PodcastEpisode?
    @State private var showingStudio = false
    @State private var showingPaywall = false
    @State private var paywallReason: PaywallReason = .podcast
    @State private var paywallCustomMessage: String? = nil
    @State private var errorMessage: String?
    @State private var isPaywallError = false

    var body: some View {
        Group {
            if store.episodes.isEmpty && store.isRestoring {
                ProgressView(languageManager.localized("common.loading"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemGroupedBackground))
            } else if store.episodes.isEmpty {
                emptyState
            } else {
                List {
                    Section {
                        PodcastEpisodeListRows(
                            episodes: store.episodes,
                            currentEpisodeID: podcastPlayer.currentEpisode?.id,
                            isPlaying: podcastPlayer.isPlaying,
                            onSelect: { selectedEpisode = $0 },
                            onRetry: { retry($0) },
                            onDelete: { store.delete($0) }
                        )
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(Color(.systemGroupedBackground))
            }
        }
        .navigationTitle(languageManager.localized("podcast.library.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isPresentedInSheet {
                ToolbarItem(placement: .topBarLeading) {
                    Button(languageManager.localized("common.done")) {
                        dismiss()
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingStudio = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel(languageManager.localized("podcast.new_episode"))
            }
        }
        .sheet(item: $selectedEpisode) { episode in
            PodcastEpisodeView(episode: episode)
                .environmentObject(podcastPlayer)
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingStudio) {
            PodcastStudioView(bookmarks: bookmarks, categories: categories)
                .environmentObject(sessionStore)
                .environmentObject(podcastPlayer)
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: paywallReason, customSubtitle: paywallCustomMessage)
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
                    paywallReason = .podcast
                    paywallCustomMessage = errorMessage
                    showingPaywall = true
                }
            }
            Button(languageManager.localized("common.ok"), role: .cancel) { }
        } message: {
            Text(errorMessage ?? "")
        }
        .podcastReadyBanner(scope: isPresentedInSheet ? .whenStudioHidden : .never)
        .onAppear {
            if isPresentedInSheet {
                store.isEpisodesSheetPresented = true
            }
            store.resumePendingEpisodes()
            // Not tied to the view: leaving the list must not stop the downloads.
            Task { await store.restoreFromServer(bookmarks: bookmarks) }
        }
        .onDisappear {
            if isPresentedInSheet {
                store.isEpisodesSheetPresented = false
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label(
                languageManager.localized("podcast.empty.title"),
                systemImage: "waveform"
            )
        } description: {
            Text(languageManager.localized("podcast.empty.subtitle"))
        } actions: {
            Button {
                showingStudio = true
            } label: {
                Text(languageManager.localized("podcast.empty.action"))
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color(.systemBackground))
            .tint(.primary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func retry(_ episode: PodcastEpisode) {
        let entitlement = PodcastEntitlement.resolve(
            fetched: store.entitlement,
            localIsPro: subscriptionManager.isPro
        )
        guard entitlement.canGenerate || episode.remoteID != nil else {
            paywallReason = .podcast
            paywallCustomMessage = nil
            showingPaywall = true
            return
        }

        Task {
            do {
                try await store.retry(episode, bookmarks: bookmarks)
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
                // Error is reflected directly on the episode row.
            }
        }
    }
}
