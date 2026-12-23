import Combine
import SwiftUI
import UIKit

// MARK: - Keyboard Visibility Observer

@MainActor
final class KeyboardVisibilityObserver: ObservableObject {
    @Published private(set) var isVisible: Bool = false

    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let showObserver = center.addObserver(
            forName: UIResponder.keyboardWillShowNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isVisible = true
            }
        }
        let hideObserver = center.addObserver(
            forName: UIResponder.keyboardWillHideNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.isVisible = false
            }
        }
        observers = [showObserver, hideObserver]
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

// MARK: - Mini Player Progress Line (Isolated 4 Hz Observer)

struct PodcastMiniPlayerProgressLine: View {
    @ObservedObject var progress: PodcastPlaybackProgress

    var body: some View {
        let fraction = progress.progressFraction
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.10))

                Rectangle()
                    .fill(Color.primary)
                    .frame(width: max(0, geometry.size.width * fraction))
            }
        }
        .frame(height: 2.5)
        .accessibilityHidden(true)
    }
}

// MARK: - Mini Player Bar

struct PodcastMiniPlayerBar: View {
    let episodeTitle: String
    let isPlaying: Bool
    var progress: PodcastPlaybackProgress? = nil
    var staticProgress: Double = 0
    let onOpenPlayer: () -> Void
    let onTogglePlayPause: () -> Void
    let onSkipForward: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var languageManager = LanguageManager.shared

    init(
        episodeTitle: String,
        isPlaying: Bool,
        progress: PodcastPlaybackProgress?,
        onOpenPlayer: @escaping () -> Void,
        onTogglePlayPause: @escaping () -> Void,
        onSkipForward: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.episodeTitle = episodeTitle
        self.isPlaying = isPlaying
        self.progress = progress
        self.staticProgress = 0
        self.onOpenPlayer = onOpenPlayer
        self.onTogglePlayPause = onTogglePlayPause
        self.onSkipForward = onSkipForward
        self.onClose = onClose
    }

    init(
        episodeTitle: String,
        isPlaying: Bool,
        progress: Double,
        onOpenPlayer: @escaping () -> Void,
        onTogglePlayPause: @escaping () -> Void,
        onSkipForward: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.episodeTitle = episodeTitle
        self.isPlaying = isPlaying
        self.progress = nil
        self.staticProgress = progress
        self.onOpenPlayer = onOpenPlayer
        self.onTogglePlayPause = onTogglePlayPause
        self.onSkipForward = onSkipForward
        self.onClose = onClose
    }

    private var clampedStaticProgress: Double {
        guard staticProgress.isFinite else { return 0 }
        return min(max(staticProgress, 0), 1)
    }

    var body: some View {
        let content = VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button(action: onOpenPlayer) {
                    HStack(spacing: 10) {
                        PodcastArtworkView(size: 40, cornerRadius: 8)

                        Text(episodeTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .accessibilityLabel(
                    languageManager.localized("podcast.mini_player.now_playing %@", episodeTitle)
                )
                .accessibilityHint(languageManager.localized("podcast.mini_player.open_hint"))

                HStack(spacing: dynamicTypeSize.isAccessibilitySize ? 2 : 4) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onTogglePlayPause()
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        languageManager.localized(
                            isPlaying ? "podcast.player.pause" : "podcast.player.play"
                        )
                    )

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onSkipForward()
                    } label: {
                        Image(systemName: "goforward.30")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(languageManager.localized("podcast.player.skip_forward"))

                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(languageManager.localized("podcast.mini_player.close"))
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // Thin progress line along the bottom edge, observing progress independently.
            if let progress {
                PodcastMiniPlayerProgressLine(progress: progress)
            } else {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.10))
                        Rectangle()
                            .fill(Color.primary)
                            .frame(width: max(0, geometry.size.width * clampedStaticProgress))
                    }
                }
                .frame(height: 2.5)
                .accessibilityHidden(true)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: containerCornerRadius, style: .continuous))

        Group {
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: containerCornerRadius, style: .continuous))
            } else {
                content
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: containerCornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: containerCornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.10), radius: 8, y: 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var containerCornerRadius: CGFloat {
        if #available(iOS 26.0, *) {
            return 22
        }
        return 14
    }
}

// MARK: - SafeAreaInset Modifier (Persistent Above Tab Bar Across All Tabs)

struct PodcastMiniPlayerSafeAreaInset: ViewModifier {
    @ObservedObject var player: PodcastPlayer
    let isKeyboardVisible: Bool
    let onOpenPlayer: () -> Void

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !isKeyboardVisible, let episode = player.currentEpisode {
                    PodcastMiniPlayerBar(
                        episodeTitle: episode.title,
                        isPlaying: player.isPlaying,
                        progress: player.progress,
                        onOpenPlayer: onOpenPlayer,
                        onTogglePlayPause: { player.togglePlayPause() },
                        onSkipForward: { player.skipForward() },
                        onClose: { player.stopAndDismiss() }
                    )
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: player.currentEpisode?.id)
            .animation(.easeInOut(duration: 0.2), value: isKeyboardVisible)
    }
}

extension View {
    func podcastMiniPlayerInset(
        player: PodcastPlayer,
        isKeyboardVisible: Bool,
        onOpenPlayer: @escaping () -> Void
    ) -> some View {
        modifier(
            PodcastMiniPlayerSafeAreaInset(
                player: player,
                isKeyboardVisible: isKeyboardVisible,
                onOpenPlayer: onOpenPlayer
            )
        )
    }
}
