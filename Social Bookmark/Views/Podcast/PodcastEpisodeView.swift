import AVFoundation
import Combine
import SwiftUI

/// Shows a generated podcast episode with its audio, script and sources.
struct PodcastEpisodeView: View {
    let episode: PodcastEpisode

    @Environment(\.dismiss) private var dismiss
    @StateObject private var audio = PodcastAudioController()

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
                    audioCard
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
                    Menu {
                        if let fileURL = audio.fileURL {
                            ShareLink(item: fileURL) {
                                Label(LanguageManager.shared.localized("podcast.audio.share"), systemImage: "waveform")
                            }
                        }
                        ShareLink(item: shareText) {
                            Label(LanguageManager.shared.localized("podcast.share_transcript"), systemImage: "doc.text")
                        }
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LanguageManager.shared.localized("common.done")) { dismiss() }
                }
            }
            .task { audio.load(episode) }
            .onDisappear { audio.stop() }
            .alert(LanguageManager.shared.localized("common.error"), isPresented: Binding(
                get: { audio.errorMessage != nil },
                set: { if !$0 { audio.errorMessage = nil } }
            )) {
                Button(LanguageManager.shared.localized("common.ok"), role: .cancel) { }
            } message: {
                Text(audio.errorMessage ?? "")
            }
        }
    }

    private var audioCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(LanguageManager.shared.localized("podcast.audio.title"), systemImage: "headphones")
                .font(.headline)

            if let fileURL = audio.fileURL {
                HStack(spacing: 14) {
                    Button {
                        audio.togglePlayback()
                    } label: {
                        Image(systemName: audio.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 44))
                            .foregroundStyle(.indigo)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LanguageManager.shared.localized(
                        audio.isPlaying ? "podcast.audio.pause" : "podcast.audio.play"
                    ))

                    VStack(alignment: .leading, spacing: 4) {
                        ProgressView(value: audio.playbackProgress)
                            .tint(.indigo)
                        Text("\(Self.format(audio.currentTime)) / \(Self.format(audio.duration))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                ShareLink(item: fileURL) {
                    Label(LanguageManager.shared.localized("podcast.audio.share"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)

                Text(LanguageManager.shared.localized("podcast.audio.share_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if audio.isRendering {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: audio.renderProgress)
                        .tint(.indigo)
                    Text(LanguageManager.shared.localized("podcast.audio.rendering"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button {
                    audio.render(episode)
                } label: {
                    Label(LanguageManager.shared.localized("podcast.audio.create"), systemImage: "waveform")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.indigo)

                Text(LanguageManager.shared.localized("podcast.audio.create_hint"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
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

/// Renders an episode to audio on demand and plays it back.
@MainActor
final class PodcastAudioController: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var fileURL: URL?
    @Published private(set) var isRendering = false
    @Published private(set) var renderProgress: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var duration: TimeInterval = 0
    @Published var errorMessage: String?

    private var player: AVAudioPlayer?
    private var renderTask: Task<Void, Never>?
    private var timer: Timer?

    var playbackProgress: Double {
        duration > 0 ? min(currentTime / duration, 1) : 0
    }

    func load(_ episode: PodcastEpisode) {
        guard fileURL == nil, let url = PodcastAudioRenderer.shared.existingAudioURL(for: episode) else { return }
        prepare(url)
    }

    func render(_ episode: PodcastEpisode) {
        guard !isRendering else { return }
        isRendering = true
        renderProgress = 0
        renderTask = Task { [weak self] in
            do {
                let url = try await PodcastAudioRenderer.shared.render(episode) { value in
                    Task { @MainActor in self?.renderProgress = value }
                }
                self?.prepare(url)
            } catch is CancellationError {
                // Sheet closed mid-render; nothing to report.
            } catch {
                self?.errorMessage = error.localizedDescription
            }
            self?.isRendering = false
        }
    }

    func togglePlayback() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPlaying = false
            stopTimer()
        } else {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.play()
            isPlaying = true
            startTimer()
        }
    }

    func stop() {
        renderTask?.cancel()
        player?.stop()
        isPlaying = false
        stopTimer()
    }

    private func prepare(_ url: URL) {
        do {
            let newPlayer = try AVAudioPlayer(contentsOf: url)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            player = newPlayer
            duration = newPlayer.duration
            currentTime = 0
            fileURL = url
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let player = self.player else { return }
                self.currentTime = player.currentTime
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.currentTime = 0
            self.stopTimer()
        }
    }
}
