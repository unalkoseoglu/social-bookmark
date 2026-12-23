import Foundation

// MARK: - Home Podcast Card State

enum PodcastHomeCardDestination: Equatable, Sendable {
    case studio
    case episodesList
}

enum PodcastHomeCardContent: Equatable, Sendable {
    /// No episodes exist yet (with at least one bookmark available).
    case create
    /// At least one episode is currently being generated (queued / scripting / voicing).
    case preparing(totalCount: Int, pendingCount: Int)
    /// One or more episodes exist and none are pending.
    case episodes(totalCount: Int, latestTitle: String?)
}

struct PodcastCardStrings: Equatable, Sendable {
    let title: String
    let subtitle: String
    let accessibilityLabel: String
    let accessibilityHint: String
}

/// Pure presentation state for the Home screen podcast suggestion card.
struct PodcastHomeCardState: Equatable, Sendable {
    let content: PodcastHomeCardContent
    let destination: PodcastHomeCardDestination

    /// Returns `nil` when the card should not be shown (no bookmarks and no episodes).
    static func resolve(
        bookmarkCount: Int,
        episodes: [PodcastEpisode]
    ) -> PodcastHomeCardState? {
        guard bookmarkCount > 0 || !episodes.isEmpty else {
            return nil
        }

        guard !episodes.isEmpty else {
            return PodcastHomeCardState(content: .create, destination: .studio)
        }

        let pendingCount = episodes.filter { $0.status.isPending }.count
        if pendingCount > 0 {
            return PodcastHomeCardState(
                content: .preparing(totalCount: episodes.count, pendingCount: pendingCount),
                destination: .episodesList
            )
        }

        let sortedNewestFirst = episodes.sorted { $0.createdAt > $1.createdAt }
        let latestReady = sortedNewestFirst.first { episode in
            episode.status == .ready && !episode.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let latestAny = sortedNewestFirst.first { episode in
            !episode.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let latestTitle = (latestReady ?? latestAny)?
            .title
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return PodcastHomeCardState(
            content: .episodes(totalCount: episodes.count, latestTitle: latestTitle),
            destination: .episodesList
        )
    }

    func strings(
        localized: (String) -> String = { LanguageManager.shared.localized($0) },
        localizedCount: (String, Int64) -> String = { LanguageManager.shared.localized($0, $1) },
        localizedCountAndTitle: (String, Int64, String) -> String = { LanguageManager.shared.localized($0, $1, $2) }
    ) -> PodcastCardStrings {
        switch content {
        case .create:
            let title = localized("podcast.card.title")
            let subtitle = localized("podcast.card.subtitle")
            return PodcastCardStrings(
                title: title,
                subtitle: subtitle,
                accessibilityLabel: "\(title), \(subtitle)",
                accessibilityHint: localized("podcast.card.hint")
            )

        case let .preparing(totalCount, pendingCount):
            let title = localized("podcast.library.title")
            let subtitle = localizedCount("podcast.card.preparing %lld", Int64(pendingCount))
            let accessibilityLabel: String
            if totalCount > pendingCount {
                let countText = localizedCount("podcast.episode_count %lld", Int64(totalCount))
                accessibilityLabel = "\(title), \(countText), \(subtitle)"
            } else {
                accessibilityLabel = "\(title), \(subtitle)"
            }
            return PodcastCardStrings(
                title: title,
                subtitle: subtitle,
                accessibilityLabel: accessibilityLabel,
                accessibilityHint: localized("podcast.library.hint")
            )

        case let .episodes(totalCount, latestTitle):
            let title = localized("podcast.library.title")
            let subtitle: String
            if let latestTitle, !latestTitle.isEmpty {
                subtitle = localizedCountAndTitle(
                    "podcast.card.episodes_with_latest %lld %@",
                    Int64(totalCount),
                    latestTitle
                )
            } else {
                subtitle = localizedCount("podcast.episode_count %lld", Int64(totalCount))
            }
            return PodcastCardStrings(
                title: title,
                subtitle: subtitle,
                accessibilityLabel: "\(title), \(subtitle)",
                accessibilityHint: localized("podcast.library.hint")
            )
        }
    }
}

// MARK: - Library Smart-Lists Podcast Card State

/// Pure presentation state for the full-width "My Podcasts" card in Library > Smart.
struct PodcastLibraryCardState: Equatable, Sendable {
    let totalCount: Int
    let pendingCount: Int

    static func resolve(episodes: [PodcastEpisode]) -> PodcastLibraryCardState {
        PodcastLibraryCardState(
            totalCount: episodes.count,
            pendingCount: episodes.filter { $0.status.isPending }.count
        )
    }

    func strings(
        localized: (String) -> String = { LanguageManager.shared.localized($0) },
        localizedCount: (String, Int64) -> String = { LanguageManager.shared.localized($0, $1) }
    ) -> PodcastCardStrings {
        let title = localized("podcast.library.title")
        let hint = localized("podcast.library.hint")

        if pendingCount > 0 {
            let subtitle = localizedCount("podcast.card.preparing %lld", Int64(pendingCount))
            let accessibilityLabel: String
            if totalCount > pendingCount {
                let countText = localizedCount("podcast.episode_count %lld", Int64(totalCount))
                accessibilityLabel = "\(title), \(countText), \(subtitle)"
            } else {
                accessibilityLabel = "\(title), \(subtitle)"
            }
            return PodcastCardStrings(
                title: title,
                subtitle: subtitle,
                accessibilityLabel: accessibilityLabel,
                accessibilityHint: hint
            )
        }

        if totalCount == 0 {
            let subtitle = localized("podcast.library.empty_subtitle")
            return PodcastCardStrings(
                title: title,
                subtitle: subtitle,
                accessibilityLabel: "\(title), \(subtitle)",
                accessibilityHint: hint
            )
        }

        let subtitle = localizedCount("podcast.episode_count %lld", Int64(totalCount))
        return PodcastCardStrings(
            title: title,
            subtitle: subtitle,
            accessibilityLabel: "\(title), \(subtitle)",
            accessibilityHint: hint
        )
    }
}

// MARK: - Home Hero Podcast Card State

enum PodcastHeroCardContent: Equatable, Sendable {
    case empty
    case preparing(totalCount: Int, pendingCount: Int, stage: PodcastEpisodeStatus)
    case episodes(totalCount: Int)
}

struct PodcastHeroCardStrings: Equatable, Sendable {
    let title: String
    let subtitle: String
    let createButtonTitle: String
    let episodesLinkTitle: String?
    let freeTrialBadgeTitle: String?
}

/// Pure presentation state for the prominent Home screen AI Podcast hero card.
struct PodcastHeroCardState: Equatable, Sendable {
    let content: PodcastHeroCardContent
    let showFreeTrialBadge: Bool

    var episodesCount: Int? {
        switch content {
        case .empty:
            return nil
        case let .preparing(totalCount, _, _), let .episodes(totalCount):
            return totalCount > 0 ? totalCount : nil
        }
    }

    var preparingStage: PodcastEpisodeStatus? {
        if case let .preparing(_, _, stage) = content {
            return stage
        }
        return nil
    }

    var isPreparing: Bool {
        preparingStage != nil
    }

    var progressFraction: Double? {
        switch preparingStage {
        case .queued: return 0.25
        case .scripting: return 0.55
        case .voicing: return 0.85
        case .ready, .failed, .none: return nil
        }
    }

    static func resolve(
        bookmarkCount: Int,
        episodes: [PodcastEpisode],
        isHidden: Bool,
        isPro: Bool,
        trialAvailable: Bool
    ) -> PodcastHeroCardState? {
        guard !isHidden else { return nil }
        guard let base = PodcastHomeCardState.resolve(bookmarkCount: bookmarkCount, episodes: episodes) else {
            return nil
        }

        let showTrial = !isPro && trialAvailable

        switch base.content {
        case .create:
            return PodcastHeroCardState(content: .empty, showFreeTrialBadge: showTrial)
        case let .preparing(totalCount, pendingCount):
            let activeStage = episodes
                .filter { $0.status.isPending }
                .sorted { $0.createdAt > $1.createdAt }
                .first?.status ?? .queued
            return PodcastHeroCardState(
                content: .preparing(totalCount: totalCount, pendingCount: pendingCount, stage: activeStage),
                showFreeTrialBadge: showTrial
            )
        case let .episodes(totalCount, _):
            return PodcastHeroCardState(
                content: .episodes(totalCount: totalCount),
                showFreeTrialBadge: showTrial
            )
        }
    }

    func strings(
        localized: (String) -> String = { LanguageManager.shared.localized($0) },
        localizedCount: (String, Int64) -> String = { LanguageManager.shared.localized($0, $1) },
        localizedStringArg: (String, String) -> String = { LanguageManager.shared.localized($0, $1) }
    ) -> PodcastHeroCardStrings {
        let title = localized("podcast.hero.title")
        let createButtonTitle = localized("podcast.hero.create")
        let freeTrialBadgeTitle = showFreeTrialBadge ? localized("podcast.hero.free_trial_badge") : nil
        let episodesLinkTitle = episodesCount.map {
            localizedCount("podcast.hero.my_podcasts_count %lld", Int64($0))
        }

        let subtitle: String
        if let stage = preparingStage {
            let stageName = localized(stage.stageTitleKey)
            subtitle = localizedStringArg("podcast.hero.stage_preparing %@", stageName)
        } else {
            subtitle = localized("podcast.hero.subtitle")
        }

        return PodcastHeroCardStrings(
            title: title,
            subtitle: subtitle,
            createButtonTitle: createButtonTitle,
            episodesLinkTitle: episodesLinkTitle,
            freeTrialBadgeTitle: freeTrialBadgeTitle
        )
    }
}

// MARK: - Studio Primary CTA & Entitlement State

enum PodcastStudioPrimaryAction: Equatable, Sendable {
    case generate
    case openPaywall
}

struct PodcastStudioActionState: Equatable, Sendable {
    let action: PodcastStudioPrimaryAction
    let isButtonDisabled: Bool
    let buttonTitleKey: String
    let aboveButtonTrialMinutes: Int?
    let disabledReasonKey: String?

    static func resolve(
        selectionCount: Int,
        entitlement: PodcastEntitlement,
        isSubmitting: Bool
    ) -> PodcastStudioActionState {
        if !entitlement.canGenerate {
            return PodcastStudioActionState(
                action: .openPaywall,
                isButtonDisabled: isSubmitting,
                buttonTitleKey: "podcast.studio.create_with_pro",
                aboveButtonTrialMinutes: nil,
                disabledReasonKey: nil
            )
        }

        let trialMinutes: Int? = (!entitlement.isPro && entitlement.trialAvailable)
            ? entitlement.effectiveTrialMaxDurationMinutes
            : nil

        let reasonKey: String?
        if selectionCount < 1 {
            reasonKey = "podcast.studio.reason.min_one"
        } else if selectionCount > 5 {
            reasonKey = "podcast.studio.reason.max_five"
        } else {
            reasonKey = nil
        }

        return PodcastStudioActionState(
            action: .generate,
            isButtonDisabled: reasonKey != nil || isSubmitting,
            buttonTitleKey: "podcast.empty.action",
            aboveButtonTrialMinutes: trialMinutes,
            disabledReasonKey: reasonKey
        )
    }

    static func isDurationOptionDisabled(
        _ duration: PodcastDuration,
        entitlement: PodcastEntitlement
    ) -> Bool {
        !entitlement.isPro && entitlement.trialAvailable && !entitlement.isDurationAllowed(duration)
    }

    static func sanitizedDuration(
        _ current: PodcastDuration,
        entitlement: PodcastEntitlement
    ) -> PodcastDuration {
        guard isDurationOptionDisabled(current, entitlement: entitlement) else {
            return current
        }
        return PodcastDuration.allCases.last { entitlement.isDurationAllowed($0) } ?? .medium
    }
}
