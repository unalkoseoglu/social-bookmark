import SwiftUI

struct PodcastHeroCard: View {
    let state: PodcastHeroCardState
    let onCreateTap: () -> Void
    let onEpisodesTap: () -> Void
    let onHide: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ObservedObject private var languageManager = LanguageManager.shared
    @ScaledMetric(relativeTo: .body) private var iconContainerSize: CGFloat = 38

    private var strings: PodcastHeroCardStrings {
        state.strings(
            localized: { languageManager.localized($0) },
            localizedCount: { languageManager.localized($0, $1) },
            localizedStringArg: { languageManager.localized($0, $1) }
        )
    }

    var body: some View {
        let copy = strings
        let badgeSize = min(iconContainerSize, 48)

        VStack(alignment: .leading, spacing: 14) {
            headerRow(copy: copy, badgeSize: badgeSize)

            statusOrSubtitle(copy: copy)

            actionRow(copy: copy)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.purple.opacity(0.22), radius: 12, x: 0, y: 6)
        .contextMenu {
            Button(action: onHide) {
                Label(languageManager.localized("podcast.hero.hide"), systemImage: "eye.slash")
            }
        }
    }

    private var cardBackground: some View {
        ZStack {
            LinearGradient(
                colors: [.purple, .pink],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.white.opacity(0.22), Color.clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 240
            )
        }
    }

    @ViewBuilder
    private func headerRow(copy: PodcastHeroCardStrings, badgeSize: CGFloat) -> some View {
        if let badgeTitle = copy.freeTrialBadgeTitle {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    iconAndTitle(copy: copy, badgeSize: badgeSize)
                    Spacer(minLength: 8)
                    trialBadge(badgeTitle)
                }

                VStack(alignment: .leading, spacing: 8) {
                    iconAndTitle(copy: copy, badgeSize: badgeSize)
                    trialBadge(badgeTitle)
                }
            }
        } else {
            iconAndTitle(copy: copy, badgeSize: badgeSize)
        }
    }

    private func iconAndTitle(copy: PodcastHeroCardStrings, badgeSize: CGFloat) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: badgeSize, height: badgeSize)
                .background(Color.white.opacity(0.20), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)

            Text(copy.title)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func trialBadge(_ title: String) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.22), in: Capsule())
    }

    @ViewBuilder
    private func statusOrSubtitle(copy: PodcastHeroCardStrings) -> some View {
        if state.isPreparing {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                        .accessibilityHidden(true)

                    Text(copy.subtitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let progress = state.progressFraction {
                    ProgressView(value: progress)
                        .tint(.white)
                        .background(Color.white.opacity(0.25), in: Capsule())
                        .accessibilityHidden(true)
                }
            }
        } else {
            Text(copy.subtitle)
                .font(.subheadline)
                .foregroundStyle(Color.white.opacity(0.92))
                .multilineTextAlignment(.leading)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func actionRow(copy: PodcastHeroCardStrings) -> some View {
        if let episodesLinkTitle = copy.episodesLinkTitle {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    createButton(title: copy.createButtonTitle)
                    Spacer(minLength: 8)
                    episodesLinkButton(title: episodesLinkTitle)
                }

                VStack(alignment: .leading, spacing: 10) {
                    createButton(title: copy.createButtonTitle)
                    episodesLinkButton(title: episodesLinkTitle)
                }
            }
        } else {
            createButton(title: copy.createButtonTitle)
        }
    }

    private func createButton(title: String) -> some View {
        Button(action: onCreateTap) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color(red: 0.42, green: 0.14, blue: 0.62))
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Color.white, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityHint(languageManager.localized("podcast.hero.create_hint"))
    }

    private func episodesLinkButton(title: String) -> some View {
        Button(action: onEpisodesTap) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.white.opacity(0.95))
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(languageManager.localized("podcast.hero.my_podcasts_hint"))
    }
}
