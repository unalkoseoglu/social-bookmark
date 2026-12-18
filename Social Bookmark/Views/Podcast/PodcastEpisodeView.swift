import SwiftUI

/// Full-screen podcast player sheet with large branded artwork, scrubber, playback controls
/// (speed, 15s back, play/pause, 30s forward, sleep timer), AirPlay output picker,
/// auto-play next toggle, synchronized clickable transcript, and source links.
/// Uses the app-wide shared `PodcastPlayer` so playback continues after the sheet is dismissed.
struct PodcastEpisodeView: View {
    let episode: PodcastEpisode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @EnvironmentObject private var player: PodcastPlayer
    @ObservedObject private var languageManager = LanguageManager.shared

    @State private var didBindToPlayer = false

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

    private var activeSegmentIndex: Int? {
        guard hasPlayableAudio, isPlayerBoundToDisplayedEpisode else { return nil }
        return displayedEpisode.activeSegmentIndex(at: player.currentTime)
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
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        if displayedEpisode.hasAudio {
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
                          displayedEpisode.segments.indices.contains(newIndex) else { return }
                    withAnimation(.easeInOut(duration: 0.25)) {
                        proxy.scrollTo(displayedEpisode.segments[newIndex].id, anchor: .center)
                    }
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(languageManager.localized("podcast.episode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: shareText)
                        .accessibilityLabel(languageManager.localized("podcast.share"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(languageManager.localized("common.done")) {
                        dismiss()
                    }
                }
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

    // MARK: - Header (Artwork + Title + Metadata)

    private var header: some View {
        let artworkSize: CGFloat = dynamicTypeSize.isAccessibilitySize ? 120 : 180

        return VStack(alignment: displayedEpisode.hasAudio ? .center : .leading, spacing: 14) {
            if displayedEpisode.hasAudio {
                PodcastArtworkView(size: artworkSize, cornerRadius: 24)
                    .shadow(color: Color.black.opacity(0.18), radius: 16, y: 8)
                    .padding(.top, 4)
            }

            VStack(alignment: displayedEpisode.hasAudio ? .center : .leading, spacing: 8) {
                Text(displayedEpisode.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(displayedEpisode.hasAudio ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !displayedEpisode.summary.isEmpty {
                    Text(displayedEpisode.summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(displayedEpisode.hasAudio ? .center : .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack(spacing: 8) {
                    Text(displayedEpisode.createdAt, style: .date)
                    if let duration = displayedEpisode.durationSeconds, duration > 0 {
                        Text("•")
                            .accessibilityHidden(true)
                        Text(PodcastPlayer.formatTime(duration))
                            .monospacedDigit()
                    } else if displayedEpisode.isLegacyTextOnly {
                        Text("•")
                            .accessibilityHidden(true)
                        Text(languageManager.localized("podcast.text_only"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: displayedEpisode.hasAudio ? .center : .leading)
    }

    // MARK: - Audio Player Card

    @ViewBuilder
    private var audioPlayerSection: some View {
        if hasPlayableAudio {
            VStack(spacing: 16) {
                progressSection
                controlsRow
                utilityBar
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            .tint(.primary)
            .accessibilityLabel(languageManager.localized("podcast.player.progress"))
            .accessibilityValue(progressAccessibilityValue)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment:
                    player.skipForward(seconds: PodcastPlayer.skipForwardInterval)
                case .decrement:
                    player.skipBackward(seconds: PodcastPlayer.skipBackwardInterval)
                @unknown default:
                    break
                }
            }

            HStack {
                Text(PodcastPlayer.formatTime(player.currentTime))
                    .accessibilityLabel(
                        languageManager.localized(
                            "podcast.player.elapsed %@",
                            PodcastPlayer.formatAccessibleDuration(player.currentTime)
                        )
                    )
                Spacer()
                Text("-\(PodcastPlayer.formatTime(player.remainingTime))")
                    .accessibilityLabel(
                        languageManager.localized(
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
        return languageManager.localized("podcast.player.progress_value %@ %@", elapsed, total)
    }

    private var controlsRow: some View {
        PodcastPlayerControlsRow(
            formattedRate: player.formattedRate,
            isPlaying: player.isPlaying,
            sleepTimerState: player.sleepTimerState,
            sleepTimerRemainingSeconds: player.sleepTimerRemainingSeconds,
            onCycleRate: { player.cycleRate() },
            onSkipBackward: { player.skipBackward() },
            onTogglePlayPause: { player.togglePlayPause() },
            onSkipForward: { player.skipForward() },
            onSelectSleepTimer: { player.setSleepTimer($0) }
        )
    }

    private var utilityBar: some View {
        VStack(spacing: 10) {
            if let badgeText = activeSleepTimerBadgeText {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.caption)
                    Text(badgeText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.12), in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityLabel(languageManager.localized("podcast.sleep.active %@", badgeText))
            }

            Divider()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    autoPlayNextButton
                    Spacer(minLength: 8)
                    if player.hasPreviousEpisode || player.hasNextEpisode {
                        queueStepButtons
                    }
                    airPlayControl
                }

                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        autoPlayNextButton
                        Spacer(minLength: 8)
                        airPlayControl
                    }
                    if player.hasPreviousEpisode || player.hasNextEpisode {
                        queueStepButtons
                    }
                }
            }
        }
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

    private var autoPlayNextButton: some View {
        Button {
            player.autoPlayNextEnabled.toggle()
        } label: {
            Label(
                languageManager.localized("podcast.player.auto_next"),
                systemImage: player.autoPlayNextEnabled ? "text.line.first.and.arrowtriangle.forward" : "stop.circle"
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(player.autoPlayNextEnabled ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                (player.autoPlayNextEnabled ? Color.primary.opacity(0.12) : Color(.tertiarySystemGroupedBackground)),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(languageManager.localized("podcast.player.auto_next"))
        .accessibilityValue(
            languageManager.localized(
                player.autoPlayNextEnabled ? "podcast.player.auto_next.on" : "podcast.player.auto_next.off"
            )
        )
    }

    private var queueStepButtons: some View {
        HStack(spacing: 12) {
            Button {
                player.playPreviousEpisode()
            } label: {
                Image(systemName: "backward.end.fill")
                    .font(.subheadline)
                    .foregroundStyle(player.hasPreviousEpisode ? .primary : .tertiary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasPreviousEpisode)
            .accessibilityLabel(languageManager.localized("podcast.player.previous_episode"))

            Button {
                player.playNextEpisode()
            } label: {
                Image(systemName: "forward.end.fill")
                    .font(.subheadline)
                    .foregroundStyle(player.hasNextEpisode ? .primary : .tertiary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(!player.hasNextEpisode)
            .accessibilityLabel(languageManager.localized("podcast.player.next_episode"))
        }
    }

    private var airPlayControl: some View {
        PodcastAirPlayButton()
            .frame(width: 36, height: 36)
    }

    // MARK: - Transcript

    private var transcript: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(languageManager.localized("podcast.transcript"))
                .font(.headline)

            ForEach(Array(displayedEpisode.segments.enumerated()), id: \.element.id) { index, segment in
                let isActive = activeSegmentIndex == index
                segmentRow(segment: segment, isActive: isActive)
                    .id(segment.id)
            }
        }
    }

    @ViewBuilder
    private func segmentRow(segment: PodcastSegment, isActive: Bool) -> some View {
        let speakerColor: Color = segment.speaker == 1 ? .primary : .secondary
        let speakerLabel = languageManager.localized("podcast.host %lld", segment.speaker)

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
            .accessibilityHint(languageManager.localized("podcast.segment.jump_hint"))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        } else {
            rowContent
        }
    }

    // MARK: - Sources

    private var sources: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(languageManager.localized("podcast.sources"))
                .font(.headline)
            ForEach(displayedEpisode.sources) { source in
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
            // Mirrors the speed pill width footprint so transport buttons remain centered.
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
                .foregroundStyle(sleepTimerState.isActive ? .primary : .primary)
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
