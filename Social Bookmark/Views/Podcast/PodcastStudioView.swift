import SwiftUI

struct PodcastStudioView: View {
    let bookmarks: [Bookmark]

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared

    @State private var selectedIDs: Set<UUID> = []
    @State private var style: PodcastStyle = .deepDive
    @State private var duration: PodcastDuration = .medium
    @State private var language = Locale.current.language.languageCode?.identifier == "tr" ? "tr" : "en"
    @State private var searchText = ""
    @State private var isGenerating = false
    @State private var generatedEpisode: PodcastEpisode?
    @State private var errorMessage: String?
    @State private var showingPaywall = false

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
                    previousEpisodesSection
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
                        if isGenerating {
                            ProgressView()
                        } else {
                            Text("podcast.generate")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(selectedIDs.isEmpty || selectedIDs.count > 5 || isGenerating)
                }
            }
            .sheet(item: $generatedEpisode) { episode in
                PodcastEpisodeView(episode: episode)
            }
            .sheet(isPresented: $showingPaywall) {
                PaywallView(reason: String(localized: "podcast.pro_required"))
            }
            .alert("common.error", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("common.ok", role: .cancel) { }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    private var previousEpisodesSection: some View {
        Section("podcast.episodes") {
            ForEach(store.episodes.prefix(5)) { episode in
                Button {
                    generatedEpisode = episode
                } label: {
                    HStack {
                        Image(systemName: "text.bubble.fill")
                            .font(.title2)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(episode.title)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(episode.createdAt, style: .date)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .swipeActions {
                    Button(role: .destructive) { store.delete(episode) } label: {
                        Label("common.delete", systemImage: "trash")
                    }
                }
            }
        }
    }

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

    private func toggle(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else if selectedIDs.count < 5 {
            selectedIDs.insert(id)
        }
    }

    private func generate() {
        guard subscriptionManager.isPro else {
            showingPaywall = true
            return
        }

        let selected = bookmarks.filter { selectedIDs.contains($0.id) }
        isGenerating = true
        Task {
            do {
                let episode = try await CloudPodcastScriptGenerator().generate(
                    from: selected,
                    style: style,
                    duration: duration,
                    language: language
                )
                store.save(episode)
                generatedEpisode = episode
            } catch {
                errorMessage = error.localizedDescription
            }
            isGenerating = false
        }
    }
}
