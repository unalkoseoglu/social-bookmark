import SwiftUI

// MARK: - Reusable Episode Row

struct PodcastEpisodeRow: View {
    let episode: PodcastEpisode
    let onSelect: () -> Void
    let onRetry: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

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
                    .foregroundStyle(.indigo)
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
                Image(systemName: episode.hasAudio ? "waveform.circle.fill" : "text.bubble.fill")
                    .font(.title2)
                    .foregroundStyle(episode.hasAudio ? .indigo : .secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    readyMetadata
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(readyAccessibilityLabel)
    }

    @ViewBuilder
    private var readyMetadata: some View {
        let dateText = Text(episode.createdAt, style: .date)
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

    private var readyAccessibilityLabel: String {
        let dateString = episode.createdAt.formatted(date: .abbreviated, time: .omitted)
        var parts = [episode.title, dateString]
        if let duration = episode.durationSeconds, duration > 0 {
            parts.append(PodcastPlayer.formatAccessibleDuration(duration))
        } else if episode.isLegacyTextOnly {
            parts.append(languageManager.localized("podcast.text_only"))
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
            .tint(.indigo)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Reusable Rows Block (shared with PodcastStudioView)

struct PodcastEpisodeListRows: View {
    let episodes: [PodcastEpisode]
    let onSelect: (PodcastEpisode) -> Void
    let onRetry: (PodcastEpisode) -> Void
    let onDelete: (PodcastEpisode) -> Void

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        ForEach(episodes) { episode in
            PodcastEpisodeRow(
                episode: episode,
                onSelect: { onSelect(episode) },
                onRetry: { onRetry(episode) }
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
    var isPresentedInSheet: Bool = false

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @ObservedObject private var languageManager = LanguageManager.shared

    @State private var selectedEpisode: PodcastEpisode?
    @State private var showingStudio = false
    @State private var showingPaywall = false
    @State private var paywallReason: String = LanguageManager.shared.localized("podcast.pro_required")
    @State private var errorMessage: String?
    @State private var isPaywallError = false

    var body: some View {
        Group {
            if store.episodes.isEmpty {
                emptyState
            } else {
                List {
                    Section {
                        PodcastEpisodeListRows(
                            episodes: store.episodes,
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
        }
        .sheet(isPresented: $showingStudio) {
            PodcastStudioView(bookmarks: bookmarks)
                .environmentObject(sessionStore)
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
        .podcastReadyBanner(scope: isPresentedInSheet ? .whenStudioHidden : .never)
        .onAppear {
            if isPresentedInSheet {
                store.isEpisodesSheetPresented = true
            }
            store.resumePendingEpisodes()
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
            .tint(.indigo)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
    }

    private func retry(_ episode: PodcastEpisode) {
        guard subscriptionManager.isPro else {
            paywallReason = languageManager.localized("podcast.pro_required")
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
