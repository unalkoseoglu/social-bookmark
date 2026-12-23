import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Full-screen podcast player sheet with large artwork, interactive scrubber,
/// centered large transport controls, bottom utility bar (speed, sleep timer, transcript sheet,
/// sources sheet, AirPlay), and clean black-and-white Apple Podcasts / Spotify styling.
/// Legacy text-only episodes keep the transcript inline directly.
struct PodcastEpisodeView: View {
    let episode: PodcastEpisode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var player: PodcastPlayer
    @ObservedObject private var languageManager = LanguageManager.shared

    @State private var didBindToPlayer = false
    @State private var showingTranscriptSheet = false
    @State private var showingSourcesSheet = false

    /// For audio episodes, follow `player.currentEpisode` so next/previous track and auto-advance
    /// update the screen live. Legacy text-only episodes render independently without touching audio.
    private var displayedEpisode: PodcastEpisode {
        if episode.hasAudio, let active = player.currentEpisode {
            return active
        }
        return episode
    }

    private var localAudioURL: URL? {
        PodcastEpisodeStore.shared.audioFileURL(for: displayedEpisode)
    }

    private var hasPlayableAudio: Bool {
        displayedEpisode.hasAudio && localAudioURL != nil
    }

    private var isPlayerBoundToDisplayedEpisode: Bool {
        player.currentEpisode?.id == displayedEpisode.id && player.isLoaded
    }

    private var shareText: String {
        let hostLabel = { (speaker: Int) in
            languageManager.localized("podcast.host %lld", speaker)
        }
        let body = displayedEpisode.segments
            .map { "\(hostLabel($0.speaker)): \($0.text)" }
            .joined(separator: "\n\n")
        return "\(displayedEpisode.title)\n\n\(body)"
    }

    var body: some View {
        NavigationStack {
            Group {
                if displayedEpisode.hasAudio {
                    audioPlayerLayout
                } else {
                    textOnlyLayout
                }
            }
            .background(Color(.systemBackground).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(languageManager.localized("common.done"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if let localAudioURL {
                            ShareLink(
                                item: PodcastAudioFile(url: localAudioURL, title: displayedEpisode.title),
                                preview: SharePreview(displayedEpisode.title)
                            ) {
                                Label(languageManager.localized("podcast.audio.share"), systemImage: "waveform")
                            }
                        }
                        ShareLink(item: shareText) {
                            Label(languageManager.localized("podcast.share_transcript"), systemImage: "doc.text")
                        }

                        if displayedEpisode.hasAudio {
                            Divider()
                            Toggle(isOn: $player.autoPlayNextEnabled) {
                                Label(
                                    languageManager.localized("podcast.player.auto_next"),
                                    systemImage: "text.line.first.and.arrowtriangle.forward"
                                )
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(languageManager.localized("podcast.share"))
                }
            }
            .sheet(isPresented: $showingTranscriptSheet) {
                PodcastTranscriptSheet(
                    episode: displayedEpisode,
                    hasPlayableAudio: hasPlayableAudio,
                    player: player,
                    progress: player.progress
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showingSourcesSheet) {
                PodcastSourcesSheet(sources: displayedEpisode.sources)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .onAppear {
                if episode.hasAudio {
                    player.open(episode: episode)
                    didBindToPlayer = true
                }
            }
            .onDisappear {
                // Keep audio playing in the shared player; only persist current position.
                if isPlayerBoundToDisplayedEpisode {
                    player.saveProgressNow()
                }
            }
            .onChange(of: player.currentEpisode?.id) { _, newID in
                // Dismiss if the currently playing episode was stopped or deleted.
                if didBindToPlayer && episode.hasAudio && newID == nil {
                    dismiss()
                }
            }
        }
    }

    // MARK: - Audio Player Layout

    private var audioPlayerLayout: some View {
        ScrollView {
            VStack(spacing: 24) {
                artworkHeader
                titleAndMetadata

                if hasPlayableAudio {
                    PodcastInteractiveProgressBar(
                        progress: player.progress,
                        onScrubComplete: { target in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            player.endScrubbing(at: target)
                        },
                        onScrubBegin: {
                            player.beginScrubbing()
                        },
                        onSkipBackward: { player.skipBackward() },
                        onSkipForward: { player.skipForward() }
                    )
                    .padding(.top, 4)

                    mainTransportControls
                        .padding(.vertical, 6)

                    bottomUtilityBar
                        .padding(.top, 8)
                } else {
                    Label(
                        player.loadError ?? languageManager.localized("podcast.player.file_missing"),
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Text-Only Episode Layout (Transcript Inline)

    private var textOnlyLayout: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(displayedEpisode.title)
                        .font(.title2.bold())
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if !displayedEpisode.summary.isEmpty {
                        Text(displayedEpisode.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    HStack(spacing: 8) {
                        Text(displayedEpisode.createdAt, style: .date)
                        Text("•")
                            .accessibilityHidden(true)
                        Text(languageManager.localized("podcast.text_only"))
                    }
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(languageManager.localized("podcast.transcript"))
                        .font(.headline)

                    ForEach(displayedEpisode.segments) { segment in
                        PodcastSegmentRow(
                            segment: segment,
                            isActive: false,
                            showTimestamp: false,
                            onJump: nil
                        )
                    }
                }

                if !displayedEpisode.sources.isEmpty {
                    PodcastSourcesListContent(sources: displayedEpisode.sources)
                }
            }
            .padding()
        }
    }

    // MARK: - Artwork

    private var artworkHeader: some View {
        let baseWidth = UIScreen.main.bounds.width
        let targetSize: CGFloat = dynamicTypeSize.isAccessibilitySize
            ? min(baseWidth * 0.42, 160)
            : min(baseWidth * 0.78, 340)

        return PodcastArtworkView(size: targetSize, cornerRadius: 20)
            .shadow(
                color: Color.black.opacity(player.isPlaying ? 0.24 : 0.12),
                radius: player.isPlaying ? 24 : 12,
                y: player.isPlaying ? 12 : 6
            )
            .scaleEffect(player.isPlaying ? 1.0 : 0.90)
            .animation(.spring(response: 0.42, dampingFraction: 0.78), value: player.isPlaying)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .frame(maxWidth: .infinity)
    }

    // MARK: - Title & Metadata

    private var titleAndMetadata: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(displayedEpisode.title)
                .font(.title3.bold())
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Text(displayedEpisode.createdAt, style: .date)
                if !displayedEpisode.sources.isEmpty {
                    Text("·")
                        .accessibilityHidden(true)
                    Text(
                        languageManager.localized(
                            "podcast.player.source_count %lld",
                            displayedEpisode.sources.count
                        )
                    )
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Main Transport Controls

    private var mainTransportControls: some View {
        let showQueueControls = player.hasPreviousEpisode || player.hasNextEpisode
        let playButtonSize: CGFloat = dynamicTypeSize.isAccessibilitySize ? 64 : 76

        return HStack(spacing: 0) {
            if showQueueControls {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    player.playPreviousEpisode()
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title3)
                        .foregroundStyle(player.hasPreviousEpisode ? .primary : .tertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!player.hasPreviousEpisode)
                .accessibilityLabel(languageManager.localized("podcast.player.previous_episode"))
            }

            Spacer(minLength: 4)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                player.skipBackward()
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 26 : 30, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(languageManager.localized("podcast.player.skip_backward"))

            Spacer(minLength: 8)

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Color.primary)
                        .frame(width: playButtonSize, height: playButtonSize)

                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: playButtonSize * 0.38, weight: .bold))
                        .foregroundStyle(Color(.systemBackground))
                        .offset(x: player.isPlaying ? 0 : 2)
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                languageManager.localized(
                    player.isPlaying ? "podcast.player.pause" : "podcast.player.play"
                )
            )

            Spacer(minLength: 8)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                player.skipForward()
            } label: {
                Image(systemName: "goforward.30")
                    .font(.system(size: dynamicTypeSize.isAccessibilitySize ? 26 : 30, weight: .regular))
                    .foregroundStyle(.primary)
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(languageManager.localized("podcast.player.skip_forward"))

            Spacer(minLength: 4)

            if showQueueControls {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    player.playNextEpisode()
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title3)
                        .foregroundStyle(player.hasNextEpisode ? .primary : .tertiary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!player.hasNextEpisode)
                .accessibilityLabel(languageManager.localized("podcast.player.next_episode"))
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Bottom Utility Bar

    private var bottomUtilityBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 0) {
                speedControl
                    .frame(maxWidth: .infinity)

                sleepTimerControl
                    .frame(maxWidth: .infinity)

                transcriptControl
                    .frame(maxWidth: .infinity)

                sourcesControl
                    .frame(maxWidth: .infinity)

                airPlayControl
                    .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var speedControl: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            player.cycleRate()
        } label: {
            Text(player.formattedRate)
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(PodcastPlayer.supportedRates, id: \.self) { rate in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    player.setRate(rate)
                } label: {
                    let label = rate == floor(rate) ? "\(Int(rate))×" : "\(rate)×"
                    if abs(player.playbackRate - rate) < 0.01 {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }
        }
        .accessibilityLabel(languageManager.localized("podcast.player.speed"))
        .accessibilityValue(player.formattedRate)
    }

    private var sleepTimerControl: some View {
        Menu {
            ForEach(PodcastSleepTimerOption.presetMinutes, id: \.self) { minutes in
                Button {
                    player.setSleepTimer(.minutes(minutes))
                } label: {
                    let label = languageManager.localized("podcast.sleep.minutes %lld", minutes)
                    if case .countdown(_, let selectedMinutes) = player.sleepTimerState, selectedMinutes == minutes {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }

            Button {
                player.setSleepTimer(.endOfEpisode)
            } label: {
                let label = languageManager.localized("podcast.sleep.end_of_episode")
                if player.sleepTimerState == .endOfEpisode {
                    Label(label, systemImage: "checkmark")
                } else {
                    Text(label)
                }
            }

            if player.sleepTimerState.isActive {
                Divider()
                Button(role: .destructive) {
                    player.setSleepTimer(nil)
                } label: {
                    Label(languageManager.localized("podcast.sleep.off"), systemImage: "xmark.circle")
                }
            }
        } label: {
            VStack(spacing: 2) {
                Image(systemName: player.sleepTimerState.isActive ? "moon.zzz.fill" : "moon.zzz")
                    .font(.title3)
                    .foregroundStyle(.primary)

                if let badge = activeSleepTimerBadgeText {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(languageManager.localized("podcast.sleep.title"))
        .accessibilityValue(sleepTimerAccessibilityValue)
    }

    private var activeSleepTimerBadgeText: String? {
        switch player.sleepTimerState {
        case .off:
            return nil
        case .endOfEpisode:
            return languageManager.localized("podcast.sleep.end_of_episode")
        case .countdown:
            let remaining = player.sleepTimerRemainingSeconds ?? 0
            return PodcastSleepTimerLogic.formattedRemaining(remaining)
        }
    }

    private var sleepTimerAccessibilityValue: String {
        switch player.sleepTimerState {
        case .off:
            return languageManager.localized("podcast.sleep.off")
        case .endOfEpisode:
            return languageManager.localized("podcast.sleep.end_of_episode")
        case .countdown:
            let remaining = player.sleepTimerRemainingSeconds ?? 0
            return PodcastPlayer.formatAccessibleDuration(remaining)
        }
    }

    private var transcriptControl: some View {
        Button {
            showingTranscriptSheet = true
        } label: {
            Image(systemName: "text.quote")
                .font(.title3)
                .foregroundStyle(.primary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(languageManager.localized("podcast.transcript"))
    }

    private var sourcesControl: some View {
        Button {
            showingSourcesSheet = true
        } label: {
            Image(systemName: "doc.text")
                .font(.title3)
                .foregroundStyle(displayedEpisode.sources.isEmpty ? .tertiary : .primary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(displayedEpisode.sources.isEmpty)
        .accessibilityLabel(languageManager.localized("podcast.sources"))
    }

    private var airPlayControl: some View {
        PodcastAirPlayButton(tintColor: .label, activeTintColor: .label)
            .frame(width: 44, height: 44)
    }
}

// MARK: - Interactive Progress Bar (Isolated 4 Hz Observer)

struct PodcastInteractiveProgressBar: View {
    @ObservedObject var progress: PodcastPlaybackProgress
    let onScrubComplete: (Double) -> Void
    let onScrubBegin: () -> Void
    let onSkipBackward: () -> Void
    let onSkipForward: () -> Void

    @ObservedObject private var languageManager = LanguageManager.shared
    @State private var isDragging = false
    @State private var dragTime: Double = 0

    private var effectiveDuration: Double {
        max(progress.duration, 1)
    }

    private var displayedTime: Double {
        let raw = isDragging ? dragTime : progress.currentTime
        return min(max(raw, 0), effectiveDuration)
    }

    private var displayedRemaining: Double {
        max(0, effectiveDuration - displayedTime)
    }

    private var displayedFraction: Double {
        guard effectiveDuration > 0 else { return 0 }
        return min(max(displayedTime / effectiveDuration, 0), 1)
    }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let trackHeight: CGFloat = isDragging ? 10 : 5
                let fillWidth = max(0, width * displayedFraction)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.16))
                        .frame(height: trackHeight)

                    Capsule()
                        .fill(Color.primary)
                        .frame(width: fillWidth, height: trackHeight)
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                                onScrubBegin()
                            }
                            let fraction = min(max(value.location.x / width, 0), 1)
                            dragTime = fraction * effectiveDuration
                        }
                        .onEnded { value in
                            let fraction = min(max(value.location.x / width, 0), 1)
                            let target = fraction * effectiveDuration
                            isDragging = false
                            dragTime = target
                            onScrubComplete(target)
                        }
                )
            }
            .frame(height: 28)
            .animation(.easeOut(duration: 0.14), value: isDragging)
            .accessibilityElement()
            .accessibilityLabel(languageManager.localized("podcast.player.progress"))
            .accessibilityValue(
                languageManager.localized(
                    "podcast.player.progress_value %@ %@",
                    PodcastPlayer.formatAccessibleDuration(displayedTime),
                    PodcastPlayer.formatAccessibleDuration(progress.duration)
                )
            )
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    onSkipForward()
                case .decrement:
                    onSkipBackward()
                @unknown default:
                    break
                }
            }

            HStack {
                Text(PodcastPlayer.formatTime(displayedTime))
                    .accessibilityLabel(
                        languageManager.localized(
                            "podcast.player.elapsed %@",
                            PodcastPlayer.formatAccessibleDuration(displayedTime)
                        )
                    )
                Spacer()
                Text("-\(PodcastPlayer.formatTime(displayedRemaining))")
                    .accessibilityLabel(
                        languageManager.localized(
                            "podcast.player.remaining %@",
                            PodcastPlayer.formatAccessibleDuration(displayedRemaining)
                        )
                    )
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Transcript Sheet (No Auto-Scroll)

struct PodcastTranscriptSheet: View {
    let episode: PodcastEpisode
    let hasPlayableAudio: Bool
    @ObservedObject var player: PodcastPlayer
    @ObservedObject var progress: PodcastPlaybackProgress

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var languageManager = LanguageManager.shared

    private var activeSegmentIndex: Int? {
        guard hasPlayableAudio, player.currentEpisode?.id == episode.id, player.isLoaded else {
            return nil
        }
        return episode.activeSegmentIndex(at: progress.currentTime)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(episode.segments.enumerated()), id: \.element.id) { index, segment in
                            let isActive = activeSegmentIndex == index
                            PodcastSegmentRow(
                                segment: segment,
                                isActive: isActive,
                                showTimestamp: hasPlayableAudio && segment.startSeconds != nil,
                                onJump: hasPlayableAudio ? { start in
                                    player.seek(to: start)
                                    if !player.isPlaying {
                                        player.play()
                                    }
                                } : nil
                            )
                            .id(segment.id)
                        }
                    }
                    .padding()
                }
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        if let activeIndex = activeSegmentIndex,
                           episode.segments.indices.contains(activeIndex) {
                            Button {
                                let targetID = episode.segments[activeIndex].id
                                withAnimation(.easeInOut(duration: 0.25)) {
                                    proxy.scrollTo(targetID, anchor: .center)
                                }
                            } label: {
                                Label(
                                    languageManager.localized("podcast.transcript.jump_to_current"),
                                    systemImage: "location"
                                )
                                .font(.subheadline)
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(languageManager.localized("common.done")) {
                            dismiss()
                        }
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(languageManager.localized("podcast.transcript"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct PodcastSegmentRow: View {
    let segment: PodcastSegment
    let isActive: Bool
    let showTimestamp: Bool
    let onJump: ((Double) -> Void)?

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        let speakerLabel = languageManager.localized("podcast.host %lld", segment.speaker)
        let isPrimarySpeaker = segment.speaker == 1

        let content = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(speakerLabel)
                    .font(.caption.bold())
                    .foregroundStyle(isPrimarySpeaker ? .primary : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(isActive ? 0.16 : 0.08), in: Capsule())

                if showTimestamp, let start = segment.startSeconds {
                    Text(PodcastPlayer.formatTime(start))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if onJump == nil {
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
            } else {
                Text(segment.text)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isActive ? Color.primary.opacity(0.08) : Color(.secondarySystemGroupedBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isActive ? Color.primary.opacity(0.35) : .clear, lineWidth: 1.5)
        )

        if let onJump, let start = segment.startSeconds {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onJump(start)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(speakerLabel), \(PodcastPlayer.formatAccessibleDuration(start)). \(segment.text)")
            .accessibilityHint(languageManager.localized("podcast.segment.jump_hint"))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        } else {
            content
        }
    }
}

// MARK: - Sources Sheet

struct PodcastSourcesSheet: View {
    let sources: [PodcastSource]

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        NavigationStack {
            List {
                ForEach(sources) { source in
                    if let urlString = source.url, let url = URL(string: urlString) {
                        Link(destination: url) {
                            HStack(spacing: 12) {
                                Image(systemName: "link")
                                    .foregroundStyle(.secondary)
                                Text(source.title)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                    } else {
                        HStack(spacing: 12) {
                            Image(systemName: "doc.text")
                                .foregroundStyle(.secondary)
                            Text(source.title)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(languageManager.localized("podcast.sources"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(languageManager.localized("common.done")) {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct PodcastSourcesListContent: View {
    let sources: [PodcastSource]
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(languageManager.localized("podcast.sources"))
                .font(.headline)
            ForEach(sources) { source in
                if let urlString = source.url, let url = URL(string: urlString) {
                    Link(destination: url) {
                        Label(source.title, systemImage: "link")
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Label(source.title, systemImage: "doc.text")
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

// MARK: - Legacy Reusable Player Controls (Preserved for Unit Tests)

struct PodcastSpeedPill: View {
    static let widestRateLabel = "1.25×"
    let formattedRate: String

    var body: some View {
        ZStack {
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
    var sleepTimerState: PodcastSleepTimerState = .off
    var sleepTimerRemainingSeconds: TimeInterval? = nil
    let onCycleRate: () -> Void
    let onSkipBackward: () -> Void
    let onTogglePlayPause: () -> Void
    let onSkipForward: () -> Void
    var onSelectSleepTimer: ((PodcastSleepTimerOption?) -> Void)? = nil

    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                speedButton
                Spacer(minLength: 8)
                transportButtons
                Spacer(minLength: 8)
                trailingAccessorySlot
            }

            HStack(spacing: 0) {
                speedButton
                Spacer(minLength: 10)
                transportButtons
                if onSelectSleepTimer != nil {
                    Spacer(minLength: 10)
                    sleepTimerMenu
                }
            }

            VStack(spacing: 12) {
                transportButtons
                HStack(spacing: 16) {
                    speedButton
                    if onSelectSleepTimer != nil {
                        sleepTimerMenu
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var trailingAccessorySlot: some View {
        if onSelectSleepTimer != nil {
            ZStack(alignment: .trailing) {
                PodcastSpeedPill(formattedRate: formattedRate)
                    .hidden()
                    .accessibilityHidden(true)
                sleepTimerMenu
            }
        } else {
            PodcastSpeedPill(formattedRate: formattedRate)
                .hidden()
                .accessibilityHidden(true)
        }
    }

    private var speedButton: some View {
        Button(action: onCycleRate) {
            PodcastSpeedPill(formattedRate: formattedRate)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(languageManager.localized("podcast.player.speed"))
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
            .accessibilityLabel(languageManager.localized("podcast.player.skip_backward"))

            Button(action: onTogglePlayPause) {
                Image(systemName: isPlaying ? "pause.circle.fill" : "play.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                languageManager.localized(
                    isPlaying ? "podcast.player.pause" : "podcast.player.play"
                )
            )

            Button(action: onSkipForward) {
                Image(systemName: "goforward.30")
                    .font(.title2)
                    .padding(8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(languageManager.localized("podcast.player.skip_forward"))
        }
    }

    private var sleepTimerMenu: some View {
        Menu {
            ForEach(PodcastSleepTimerOption.presetMinutes, id: \.self) { minutes in
                Button {
                    onSelectSleepTimer?(.minutes(minutes))
                } label: {
                    let label = languageManager.localized("podcast.sleep.minutes %lld", minutes)
                    if case .countdown(_, let selectedMinutes) = sleepTimerState, selectedMinutes == minutes {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
            }

            Button {
                onSelectSleepTimer?(.endOfEpisode)
            } label: {
                let label = languageManager.localized("podcast.sleep.end_of_episode")
                if sleepTimerState == .endOfEpisode {
                    Label(label, systemImage: "checkmark")
                } else {
                    Text(label)
                }
            }

            if sleepTimerState.isActive {
                Divider()
                Button(role: .destructive) {
                    onSelectSleepTimer?(nil)
                } label: {
                    Label(languageManager.localized("podcast.sleep.off"), systemImage: "xmark.circle")
                }
            }
        } label: {
            Image(systemName: sleepTimerState.isActive ? "moon.zzz.fill" : "moon.zzz")
                .font(.title3)
                .foregroundStyle(.primary)
                .padding(8)
                .background(
                    sleepTimerState.isActive
                        ? Color.primary.opacity(0.12)
                        : Color.clear,
                    in: Circle()
                )
        }
        .accessibilityLabel(languageManager.localized("podcast.sleep.title"))
        .accessibilityValue(sleepTimerAccessibilityValue)
    }

    private var sleepTimerAccessibilityValue: String {
        switch sleepTimerState {
        case .off:
            return languageManager.localized("podcast.sleep.off")
        case .endOfEpisode:
            return languageManager.localized("podcast.sleep.end_of_episode")
        case .countdown:
            let remaining = sleepTimerRemainingSeconds ?? 0
            return PodcastPlayer.formatAccessibleDuration(remaining)
        }
    }
}

/// The downloaded audio of an episode, shared under the episode's title
/// instead of its internal file name.
struct PodcastAudioFile: Transferable {
    let url: URL
    let title: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .audio) { file in
            SentTransferredFile(try file.makeNamedCopy())
        }
    }

    func makeNamedCopy(in directory: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:").union(.newlines)
        let cleaned = title
            .components(separatedBy: invalid)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        let name = cleaned.isEmpty ? "Podcast" : String(cleaned.prefix(60))
        let folder = directory.appendingPathComponent("PodcastShare", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(name).appendingPathExtension(url.pathExtension)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.copyItem(at: url, to: destination)
        return destination
    }
}
