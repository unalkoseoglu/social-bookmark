import SwiftUI

enum PodcastBannerScope: Equatable, Sendable {
    /// Always show when an episode finishes (used inside `PodcastStudioView`).
    case always
    /// Show unless `PodcastStudioView` is presented above this sheet (used inside modal `PodcastEpisodesListView`).
    case whenStudioHidden
    /// Show unless any modal podcast sheet (`PodcastStudioView` or modal `PodcastEpisodesListView`) is presented (used on `RootView`).
    case whenModalPodcastSheetsHidden
    /// Suppress banner overlay (used when pushed inside a host that already owns the banner).
    case never

    func shouldDisplay(isStudioPresented: Bool, isEpisodesSheetPresented: Bool) -> Bool {
        switch self {
        case .always:
            return true
        case .whenStudioHidden:
            return !isStudioPresented
        case .whenModalPodcastSheetsHidden:
            return !isStudioPresented && !isEpisodesSheetPresented
        case .never:
            return false
        }
    }
}

/// Compact foreground toast capsule shown when an async podcast episode finishes generating.
struct PodcastReadyBannerOverlay: ViewModifier {
    let scope: PodcastBannerScope

    @EnvironmentObject private var podcastPlayer: PodcastPlayer
    @ObservedObject private var store = PodcastEpisodeStore.shared
    @State private var openedEpisode: PodcastEpisode?

    private var visibleEpisode: PodcastEpisode? {
        guard scope.shouldDisplay(
            isStudioPresented: store.isStudioPresented,
            isEpisodesSheetPresented: store.isEpisodesSheetPresented
        ) else {
            return nil
        }
        return store.readyBannerEpisode
    }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let episode = visibleEpisode {
                    bannerCapsule(for: episode)
                        .padding(.horizontal)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(100)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: visibleEpisode?.id)
            .sheet(item: $openedEpisode) { episode in
                PodcastEpisodeView(episode: episode)
                    .environmentObject(podcastPlayer)
                    .presentationDragIndicator(.visible)
            }
    }

    private func bannerCapsule(for episode: PodcastEpisode) -> some View {
        HStack(spacing: 12) {
            Button {
                store.dismissReadyBanner()
                openedEpisode = episode
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "waveform.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(LanguageManager.shared.localized("podcast.ready_toast"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(episode.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(LanguageManager.shared.localized("podcast.ready_toast")), \(episode.title)")
            .accessibilityHint(LanguageManager.shared.localized("podcast.ready_toast.hint"))

            Spacer(minLength: 4)

            Button {
                store.dismissReadyBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(LanguageManager.shared.localized("common.dismiss"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.12), radius: 10, y: 4)
    }
}

extension View {
    func podcastReadyBanner(scope: PodcastBannerScope = .always) -> some View {
        modifier(PodcastReadyBannerOverlay(scope: scope))
    }

    func podcastReadyBanner(onlyWhenStudioHidden: Bool) -> some View {
        modifier(
            PodcastReadyBannerOverlay(
                scope: onlyWhenStudioHidden ? .whenModalPodcastSheetsHidden : .always
            )
        )
    }
}
