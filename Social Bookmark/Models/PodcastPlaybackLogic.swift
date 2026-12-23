import Foundation

// MARK: - Playback Resume, Progress & Queue Rules (Pure Functions)

struct PodcastProgressEvaluation: Equatable, Sendable {
    let savedPosition: Double
    let isFinished: Bool
}

enum PodcastEpisodeProgressState: Equatable, Sendable {
    case unstarted
    case inProgress(remainingMinutes: Int, fraction: Double)
    case finished

    static func resolve(for episode: PodcastEpisode) -> PodcastEpisodeProgressState {
        guard episode.status == .ready, episode.hasAudio else { return .unstarted }
        if episode.isFinished {
            return .finished
        }
        guard let position = episode.lastPositionSeconds,
              position.isFinite,
              position > 0,
              let duration = episode.durationSeconds,
              duration.isFinite,
              duration > 0 else {
            return .unstarted
        }

        let remaining = max(0, duration - position)
        if duration > PodcastPlaybackRules.finishThresholdSeconds &&
            remaining < PodcastPlaybackRules.finishThresholdSeconds {
            return .finished
        }

        let fraction = min(max(position / duration, 0), 1)
        let remainingMinutes = max(1, Int(ceil(remaining / 60.0)))
        return .inProgress(remainingMinutes: remainingMinutes, fraction: fraction)
    }
}

enum PodcastPlaybackRules {
    /// Episodes with less than 5 seconds remaining are considered finished and restart from 0 when reopened.
    static let finishThresholdSeconds: Double = 5.0

    /// Interval for persisting playback position during active playback.
    static let progressSaveIntervalSeconds: TimeInterval = 5.0

    /// Computes where playback should begin when loading an episode.
    /// Restarts from 0 if the episode is marked finished or has less than `finishThresholdSeconds` remaining.
    static func initialPlaybackPosition(
        lastPositionSeconds: Double?,
        durationSeconds: Double?,
        isFinished: Bool
    ) -> Double {
        guard !isFinished,
              let position = lastPositionSeconds,
              position.isFinite,
              position > 0 else {
            return 0
        }

        if let duration = durationSeconds, duration.isFinite, duration > 0 {
            let remaining = duration - position
            if remaining < finishThresholdSeconds {
                return 0
            }
            return min(position, duration)
        }

        return position
    }

    /// Evaluates what `(savedPosition, isFinished)` values should be persisted for a given playback point.
    static func evaluateProgress(
        position: Double,
        duration: Double?,
        reachedEnd: Bool = false
    ) -> PodcastProgressEvaluation {
        let safePosition = (position.isFinite && position > 0) ? position : 0
        let validDuration: Double? = {
            guard let duration, duration.isFinite, duration > 0 else { return nil }
            return duration
        }()

        if reachedEnd {
            return PodcastProgressEvaluation(
                savedPosition: validDuration ?? safePosition,
                isFinished: true
            )
        }

        if let dur = validDuration {
            let clamped = min(safePosition, dur)
            let remaining = dur - clamped
            if dur > finishThresholdSeconds && remaining < finishThresholdSeconds {
                return PodcastProgressEvaluation(savedPosition: dur, isFinished: true)
            }
            return PodcastProgressEvaluation(savedPosition: clamped, isFinished: false)
        }

        return PodcastProgressEvaluation(savedPosition: safePosition, isFinished: false)
    }

    /// Determines whether a periodic progress save should be written.
    static func shouldSavePeriodicProgress(
        currentPosition: Double,
        lastSavedPosition: Double?,
        elapsedSinceLastSave: TimeInterval,
        interval: TimeInterval = progressSaveIntervalSeconds
    ) -> Bool {
        guard currentPosition.isFinite, currentPosition >= 0 else { return false }
        guard elapsedSinceLastSave >= interval else { return false }
        if let lastSavedPosition, lastSavedPosition.isFinite {
            return abs(currentPosition - lastSavedPosition) >= 0.5
        }
        return currentPosition >= 0.5
    }

    // MARK: - Queue Selection (My Podcasts list order)

    static func playableEpisodes(from episodes: [PodcastEpisode]) -> [PodcastEpisode] {
        episodes.filter { $0.status == .ready && $0.hasAudio }
    }

    /// Returns the next ready, unfinished episode after `currentID` in list order (for auto-advance).
    static func nextUnfinishedEpisode(
        after currentID: UUID,
        in episodes: [PodcastEpisode]
    ) -> PodcastEpisode? {
        let playable = playableEpisodes(from: episodes)
        guard let currentIndex = playable.firstIndex(where: { $0.id == currentID }) else {
            return nil
        }
        let nextIndex = playable.index(after: currentIndex)
        guard nextIndex < playable.endIndex else { return nil }
        return playable[nextIndex...].first { !$0.isFinished }
    }

    /// Returns the immediately following playable episode in list order (for `nextTrackCommand`).
    static func nextPlayableEpisode(
        after currentID: UUID,
        in episodes: [PodcastEpisode]
    ) -> PodcastEpisode? {
        let playable = playableEpisodes(from: episodes)
        guard let currentIndex = playable.firstIndex(where: { $0.id == currentID }) else {
            return nil
        }
        let nextIndex = playable.index(after: currentIndex)
        guard nextIndex < playable.endIndex else { return nil }
        return playable[nextIndex]
    }

    /// Returns the immediately preceding playable episode in list order (for `previousTrackCommand`).
    static func previousPlayableEpisode(
        before currentID: UUID,
        in episodes: [PodcastEpisode]
    ) -> PodcastEpisode? {
        let playable = playableEpisodes(from: episodes)
        guard let currentIndex = playable.firstIndex(where: { $0.id == currentID }),
              currentIndex > playable.startIndex else {
            return nil
        }
        return playable[playable.index(before: currentIndex)]
    }
}

// MARK: - Sleep Timer Logic (Pure Functions)

enum PodcastSleepTimerOption: Equatable, Hashable, Sendable {
    case minutes(Int)
    case endOfEpisode

    static let presetMinutes: [Int] = [5, 15, 30, 45]
}

enum PodcastSleepTimerState: Equatable, Sendable {
    case off
    case countdown(endDate: Date, durationMinutes: Int)
    case endOfEpisode

    var isActive: Bool {
        switch self {
        case .off: return false
        case .countdown, .endOfEpisode: return true
        }
    }
}

enum PodcastSleepTimerLogic {
    /// Duration over which volume gently fades out before pausing.
    static let fadeOutDuration: TimeInterval = 5.0

    static func makeState(
        for option: PodcastSleepTimerOption?,
        now: Date = Date()
    ) -> PodcastSleepTimerState {
        guard let option else { return .off }
        switch option {
        case .minutes(let minutes):
            guard minutes > 0 else { return .off }
            return .countdown(
                endDate: now.addingTimeInterval(TimeInterval(minutes) * 60.0),
                durationMinutes: minutes
            )
        case .endOfEpisode:
            return .endOfEpisode
        }
    }

    static func remainingSeconds(
        for state: PodcastSleepTimerState,
        now: Date = Date()
    ) -> TimeInterval? {
        switch state {
        case .off, .endOfEpisode:
            return nil
        case .countdown(let endDate, _):
            return max(0, endDate.timeIntervalSince(now))
        }
    }

    static func isExpired(
        _ state: PodcastSleepTimerState,
        now: Date = Date()
    ) -> Bool {
        switch state {
        case .off, .endOfEpisode:
            return false
        case .countdown(let endDate, _):
            return now >= endDate
        }
    }

    /// Computes linear fade-out volume in `[0, 1]` during the last `fadeDuration` seconds.
    static func fadeVolume(
        remainingSeconds: TimeInterval,
        fadeDuration: TimeInterval = fadeOutDuration
    ) -> Float {
        guard remainingSeconds.isFinite else { return 1.0 }
        if remainingSeconds <= 0 {
            return 0.0
        }
        guard fadeDuration > 0 else { return 1.0 }
        if remainingSeconds >= fadeDuration {
            return 1.0
        }
        return Float(min(max(remainingSeconds / fadeDuration, 0), 1))
    }

    static func formattedRemaining(_ remainingSeconds: TimeInterval) -> String {
        guard remainingSeconds.isFinite, remainingSeconds > 0 else { return "0:00" }
        let roundedUp = Int(ceil(remainingSeconds))
        let hours = roundedUp / 3600
        let minutes = (roundedUp % 3600) / 60
        let secs = roundedUp % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
