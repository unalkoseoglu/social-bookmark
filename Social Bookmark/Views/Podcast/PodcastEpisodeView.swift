import SwiftUI

/// Displays a generated podcast episode with an AVPlayer audio player (when audio is available),
/// synchronized clickable transcript, and source links. Legacy text-only episodes remain readable.
struct PodcastEpisodeView: View {
    let episode: PodcastEpisode

    @Environment(\.dismiss) private var dismiss
    @StateObject private var player = PodcastPlayer()

    private var localAudioURL: URL? {
        PodcastEpisodeStore.shared.audioFileURL(for: episode)
    }

    private var hasPlayableAudio: Bool {
        episode.hasAudio && localAudioURL != nil
    }

    private var activeSegmentIndex: Int? {
        guard hasPlayableAudio else { return nil }
        return episode.activeSegmentIndex(at: player.currentTime)
    }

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
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        if episode.hasAudio {
                            audioPlayerSection
                        }
                        transcript
                        sources
                    }
                    .padding()
                }
                .onChange(of: activeSegmentIndex) { _, newIndex in
                    guard player.isPlaying,
                          let newIndex,
                          episode.segments.indices.contains(newIndex) else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(episode.segments[newIndex].id, anchor: .center)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(LanguageManager.shared.localized("podcast.episode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: shareText)
                        .accessibilityLabel(LanguageManager.shared.localized("podcast.share"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(LanguageManager.shared.localized("common.done")) {
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let url = localAudioURL {
                    player.load(episode: episode, audioURL: url)
                }
            }
            .onDisappear {
                player.cleanup()
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(episode.title)
                .font(.title2.bold())
            if !episode.summary.isEmpty {
                Text(episode.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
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
            .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Audio Player Card

    @ViewBuilder
    private var audioPlayerSection: some View {
        if hasPlayableAudio {
            VStack(spacing: 16) {
                progressSection
                controlsRow
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            Label(
                player.loadError ?? LanguageManager.shared.localized("podcast.player.file_missing"),
                systemImage: "exclamationmark.triangle"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var progressSection: some View {
        let effectiveDuration = max(player.duration, 1)
        let sliderBinding = Binding<Double>(
            get: { min(player.currentTime, effectiveDuration) },
            set: { player.scrub(to: $0) }
        )

        return VStack(spacing: 6) {
            Slider(
                value: sliderBinding,
                in: 0...effectiveDuration,
                onEditingChanged: { editing in
                    if editing {
                        player.beginScrubbing()
                    } else {
                        player.endScrubbing(at: player.currentTime)
                    }
                }
            )
            .tint(.indigo)
            .accessibilityLabel(LanguageManager.shared.localized("podcast.player.progress"))
            .accessibilityValue(progressAccessibilityValue)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    player.skipForward(seconds: PodcastPlayer.skipBackwardInterval)
                case .decrement:
                    player.skipBackward(seconds: PodcastPlayer.skipBackwardInterval)
                @unknown default:
                    break
                }
            }

            HStack {
                Text(PodcastPlayer.formatTime(player.currentTime))
                    .accessibilityLabel(
                        LanguageManager.shared.localized(
                            "podcast.player.elapsed %@",
                            PodcastPlayer.formatAccessibleDuration(player.currentTime)
                        )
                    )
                Spacer()
                Text("-\(PodcastPlayer.formatTime(player.remainingTime))")
                    .accessibilityLabel(
                        LanguageManager.shared.localized(
                            "podcast.player.remaining %@",
                            PodcastPlayer.formatAccessibleDuration(player.remainingTime)
                        )
                    )
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private var progressAccessibilityValue: String {
        let elapsed = PodcastPlayer.formatAccessibleDuration(player.currentTime)
        let total = PodcastPlayer.formatAccessibleDuration(player.duration)
        return LanguageManager.shared.localized("podcast.player.progress_value %@ %@", elapsed, total)
    }

    private var controlsRow: some View {
        PodcastPlayerControlsRow(
            formattedRate: player.formattedRate,
            isPlaying: player.isPlaying,
            onCycleRate: { player.cycleRate() },
            onSkipBackward: { player.skipBackward() },
            onTogglePlayPause: { player.togglePlayPause() },
            onSkipForward: { player.skipForward() }
        )
    }

    // MARK: - Transcript

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LanguageManager.shared.localized("podcast.transcript"))
                .font(.headline)

            ForEach(Array(episode.segments.enumerated()), id: \.element.id) { index, segment in
                let isActive = activeSegmentIndex == index
                segmentRow(segment: segment, isActive: isActive)
                    .id(segment.id)
            }
        }
    }

    @ViewBuilder
    private func segmentRow(segment: PodcastSegment, isActive: Bool) -> some View {
        let speakerColor: Color = segment.speaker == 1 ? .indigo : .teal
        let speakerLabel = LanguageManager.shared.localized("podcast.host %lld", segment.speaker)

        let rowContent = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(speakerLabel)
                    .font(.caption.bold())
                    .foregroundStyle(speakerColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(speakerColor.opacity(isActive ? 0.2 : 0.12), in: Capsule())

                if let start = segment.startSeconds, hasPlayableAudio {
                    Text(PodcastPlayer.formatTime(start))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if hasPlayableAudio && segment.startSeconds != nil {
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            } else {
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isActive ? speakerColor.opacity(0.12) : Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isActive ? speakerColor.opacity(0.6) : .clear, lineWidth: 1.5)
        )

        if hasPlayableAudio, let start = segment.startSeconds {
            Button {
                player.seek(to: start)
                if !player.isPlaying {
                    player.play()
                }
            } label: {
                rowContent
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(speakerLabel), \(PodcastPlayer.formatAccessibleDuration(start)). \(segment.text)")
            .accessibilityHint(LanguageManager.shared.localized("podcast.segment.jump_hint"))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        } else {
            rowContent
        }
    }

    // MARK: - Sources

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

// MARK: - Player Controls

struct PodcastSpeedPill: View {
    static let widestRateLabel = "1.25×"
    let formattedRate: String

    var body: some View {
        ZStack {
            // Reserves the widest rate ("1.25×") width so cycling rates never shifts the layout.
            Text(Self.widestRateLabel)
                .lineLimit(1)
                .fixedSize()
                .hidden()
                .accessibilityHidden(true)

            Text(formattedRate)
                .lineLimit(1)
                .fixedSize()
        }
        .font(.subheadline.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
    }
}

struct PodcastPlayerControlsRow: View {
    let formattedRate: String
    let isPlaying: Bool
    let onCycleRate: () -> Void
    let onSkipBackward: () -> Void
    let onTogglePlayPause: () -> Void
    let onSkipForward: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                speedButton
                Spacer(minLength: 8)
                transportButtons
                Spacer(minLength: 8)
                // Mirrors the speed pill width visually so transport buttons stay centered.
                PodcastSpeedPill(formattedRate: formattedRate)
                    .hidden()
                    .accessibilityHidden(true)
            }

            HStack(spacing: 0) {
                speedButton
                Spacer(minLength: 12)
                transportButtons
            }

            VStack(spacing: 12) {
                transportButtons
                speedButton
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var speedButton: some View {
        Button(action: onCycleRate) {
            PodcastSpeedPill(formattedRate: formattedRate)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(LanguageManager.shared.localized("podcast.player.speed"))
        .accessibilityValue(formattedRate)
    }

    private var transportButtons: some View {
        HStack(spacing: 20) {
            Button(action: onSkipBackward) {
                Image(systemName: "gobackward.15")
                    .font(.title2)
                    .padding(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LanguageManager.shared.localized("podcast.player.skip_backward"))

            Button(action: onTogglePlayPause) {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.indigo)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                LanguageManager.shared.localized(
                    isPlaying ? "podcast.player.pause" : "podcast.player.play"
                )
            )

            Button(action: onSkipForward) {
                Image(systemName: "goforward.30")
                    .font(.title2)
                    .padding(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LanguageManager.shared.localized("podcast.player.skip_forward"))
        }
    }
}
