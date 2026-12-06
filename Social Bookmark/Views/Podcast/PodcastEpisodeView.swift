import SwiftUI

/// Shows a generated podcast episode as a readable script with its sources.
struct PodcastEpisodeView: View {
    let episode: PodcastEpisode

    @Environment(\.dismiss) private var dismiss

    private var shareText: String {
        let hostLabel = { (speaker: Int) in
            LanguageManager.shared.localized("podcast.host %lld", speaker)
        }
        let body = episode.segments
            .map { "\(hostLabel($0.speaker)): \($0.text)" }
            .joined(separator: "\n\n")
        return "\(episode.title)\n\n\(body)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    transcript
                    sources
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(LanguageManager.shared.localized("podcast.episode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: shareText)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LanguageManager.shared.localized("common.done")) { dismiss() }
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(episode.title)
                .font(.title2.bold())
            Text(episode.summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(episode.createdAt, style: .date)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(LanguageManager.shared.localized("podcast.transcript"))
                .font(.headline)
            ForEach(episode.segments) { segment in
                VStack(alignment: .leading, spacing: 4) {
                    Text(LanguageManager.shared.localized("podcast.host %lld", segment.speaker))
                        .font(.caption.bold())
                        .foregroundStyle(segment.speaker == 1 ? .indigo : .purple)
                    Text(segment.text)
                        .font(.body)
                        .textSelection(.enabled)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(LanguageManager.shared.localized("podcast.sources"))
                .font(.headline)
            ForEach(episode.sources) { source in
                if let urlString = source.url, let url = URL(string: urlString) {
                    Link(destination: url) {
                        Label(source.title, systemImage: "link")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Label(source.title, systemImage: "doc.text")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
