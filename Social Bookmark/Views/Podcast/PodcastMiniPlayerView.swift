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

// MARK: - Mini Player Bar

struct PodcastMiniPlayerBar: View {
    let episodeTitle: String
    let isPlaying: Bool
    let progress: Double
    let onOpenPlayer: () -> Void
    let onTogglePlayPause: () -> Void
    let onSkipForward: () -> Void
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var languageManager = LanguageManager.shared

    private var clampedProgress: Double {
        guard progress.isFinite else { return 0 }
        return min(max(progress, 0), 1)
    }

    var body: some View {
        let rowContent = HStack(spacing: 10) {
            Button(action: onOpenPlayer) {
                HStack(spacing: 10) {
                    PodcastArtworkView(size: 38, cornerRadius: 9)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(episodeTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        progressBar
                    }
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
                Button(action: onTogglePlayPause) {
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

                Button(action: onSkipForward) {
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

        Group {
            if #available(iOS 26.0, *) {
                rowContent
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            } else {
                rowContent
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.10), radius: 8, y: 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private var progressBar: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))

                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [.purple, .pink],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(0, geometry.size.width * clampedProgress))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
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
                        progress: player.progressFraction,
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
