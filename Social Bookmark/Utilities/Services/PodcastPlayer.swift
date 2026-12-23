import AVFoundation
import Combine
import Foundation
import MediaPlayer
import OSLog
import UIKit

nonisolated final class PodcastPlaybackProgress: ObservableObject {
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    var progressFraction: Double {
        guard duration > 0, currentTime.isFinite else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var remainingTime: Double {
        max(0, duration - currentTime)
    }
}

@MainActor
final class PodcastPlayer: ObservableObject {
    static let shared = PodcastPlayer()

    nonisolated static let supportedRates: [Float] = [1.0, 1.25, 1.5, 2.0, 0.75]
    nonisolated static let skipBackwardInterval: Double = 15
    nonisolated static let skipForwardInterval: Double = 30
    nonisolated static let nowPlayingArtist = "Link Bookmark · AI Podcast"

    private static let autoPlayNextDefaultsKey = "podcast.player.auto_play_next"

    private static let rateFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    private static var nowPlayingDateFormatters: [String: DateFormatter] = [:]

    private static func cachedNowPlayingDateFormatter(for locale: Locale) -> DateFormatter {
        let key = locale.identifier
        if let existing = nowPlayingDateFormatters[key] {
            return existing
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        nowPlayingDateFormatters[key] = formatter
        return formatter
    }

    /// Lightweight time-only observable so 4 Hz ticks never invalidate views observing `PodcastPlayer`.
    let progress = PodcastPlaybackProgress()

    @Published private(set) var currentEpisode: PodcastEpisode?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var playbackRate: Float = 1.0
    @Published private(set) var isLoaded: Bool = false
    @Published private(set) var loadError: String?
    @Published private(set) var sleepTimerState: PodcastSleepTimerState = .off
    @Published private(set) var sleepTimerRemainingSeconds: TimeInterval?
    @Published var autoPlayNextEnabled: Bool {
        didSet {
            userDefaults.set(autoPlayNextEnabled, forKey: Self.autoPlayNextDefaultsKey)
        }
    }

    var currentTime: Double {
        get { progress.currentTime }
        set { progress.currentTime = newValue }
    }

    var duration: Double {
        get { progress.duration }
        set { progress.duration = newValue }
    }

    private var cachedNowPlayingArtwork: MPMediaItemArtwork?
    private var lastPublishedNowPlayingDuration: Double = -1

    private let store: PodcastEpisodeStore
    private let userDefaults: UserDefaults

    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var notificationObservers: [NSObjectProtocol] = []
    private var storeDeletionObserver: NSObjectProtocol?
    private var storeEpisodesCancellable: AnyCancellable?
    private var remoteCommandTokens: [(MPRemoteCommand, Any)] = []
    private var isScrubbing: Bool = false
    private var wasPlayingBeforeInterruption: Bool = false
    private var durationLoadTask: Task<Void, Never>?
    private var sleepTimerTask: Task<Void, Never>?
    private var lastSavedPosition: Double?
    private var lastSaveDate: Date = .distantPast

    init(
        store: PodcastEpisodeStore? = nil,
        userDefaults: UserDefaults = .standard
    ) {
        let resolvedStore = store ?? .shared
        self.store = resolvedStore
        self.userDefaults = userDefaults
        if userDefaults.object(forKey: Self.autoPlayNextDefaultsKey) == nil {
            self.autoPlayNextEnabled = true
        } else {
            self.autoPlayNextEnabled = userDefaults.bool(forKey: Self.autoPlayNextDefaultsKey)
        }

        storeDeletionObserver = NotificationCenter.default.addObserver(
            forName: PodcastEpisodeStore.episodeDeletedNotification,
            object: resolvedStore,
            queue: nil
        ) { [weak self] notification in
            let deletedID = notification.userInfo?[PodcastEpisodeStore.deletedEpisodeIDUserInfoKey] as? UUID
            guard let deletedID else { return }
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleEpisodeDeleted(id: deletedID)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleEpisodeDeleted(id: deletedID)
                }
            }
        }

        storeEpisodesCancellable = resolvedStore.$episodes.sink { [weak self] _ in
            self?.updateTrackCommandAvailability()
        }
    }

    deinit {
        durationLoadTask?.cancel()
        sleepTimerTask?.cancel()
        if let storeDeletionObserver {
            NotificationCenter.default.removeObserver(storeDeletionObserver)
        }
    }

    // MARK: - Computed State

    var hasActiveEpisode: Bool {
        currentEpisode != nil
    }

    var progressFraction: Double {
        guard duration > 0, currentTime.isFinite else { return 0 }
        return min(max(currentTime / duration, 0), 1)
    }

    var remainingTime: Double {
        max(0, duration - currentTime)
    }

    var hasNextEpisode: Bool {
        guard let id = currentEpisode?.id else { return false }
        return PodcastPlaybackRules.nextPlayableEpisode(after: id, in: store.episodes) != nil
    }

    var hasPreviousEpisode: Bool {
        guard let id = currentEpisode?.id else { return false }
        return PodcastPlaybackRules.previousPlayableEpisode(before: id, in: store.episodes) != nil
    }

    var formattedRate: String {
        if playbackRate == floor(playbackRate) {
            return "\(Int(playbackRate))×"
        }
        let numberString = Self.rateFormatter.string(from: NSNumber(value: playbackRate)) ?? "\(playbackRate)"
        return "\(numberString)×"
    }

    // MARK: - Episode Opening & Loading

    /// Opens an episode in the shared player. If the same episode is already loaded,
    /// playback state and position are preserved; otherwise the previous episode is saved and replaced.
    func open(episode: PodcastEpisode, autoPlay: Bool = false) {
        let latest = store.episode(withID: episode.id) ?? episode
        guard latest.hasAudio else { return }

        if currentEpisode?.id == latest.id && isLoaded {
            currentEpisode = latest
            if autoPlay && !isPlaying {
                play()
            }
            return
        }

        guard let audioURL = store.audioFileURL(for: latest) else {
            if currentEpisode != nil {
                saveProgressNow()
            }
            cleanup(preserveSleepTimer: false)
            currentEpisode = latest
            duration = max(0, latest.durationSeconds ?? 0)
            currentTime = 0
            loadError = LanguageManager.shared.localized("podcast.player.file_missing")
            return
        }

        load(episode: latest, audioURL: audioURL, autoPlay: autoPlay)
    }

    func load(episode: PodcastEpisode, audioURL: URL, autoPlay: Bool = false, preserveSleepTimer: Bool = false) {
        if let existing = currentEpisode, existing.id != episode.id, isLoaded {
            saveProgressNow()
        }

        cleanup(preserveSleepTimer: preserveSleepTimer)

        let fresh = store.episode(withID: episode.id) ?? episode
        let initialPosition = PodcastPlaybackRules.initialPlaybackPosition(
            lastPositionSeconds: fresh.lastPositionSeconds,
            durationSeconds: fresh.durationSeconds,
            isFinished: fresh.isFinished
        )

        currentEpisode = fresh
        duration = max(0, fresh.durationSeconds ?? 0)
        currentTime = initialPosition
        loadError = nil
        lastSavedPosition = initialPosition
        lastSaveDate = Date()

        guard FileManager.default.fileExists(atPath: audioURL.path) else {
            isLoaded = false
            loadError = LanguageManager.shared.localized("podcast.player.file_missing")
            return
        }

        configureAudioSession()

        let asset = AVURLAsset(url: audioURL)
        let item = AVPlayerItem(asset: asset)
        let avPlayer = AVPlayer(playerItem: item)
        avPlayer.automaticallyWaitsToMinimizeStalling = false
        avPlayer.volume = 1.0
        self.player = avPlayer
        self.isLoaded = true

        if initialPosition > 0 {
            let startTime = CMTime(seconds: initialPosition, preferredTimescale: 600)
            avPlayer.seek(to: startTime, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        let episodeID = fresh.id
        durationLoadTask = Task { [weak self] in
            do {
                let loadedDuration = try await asset.load(.duration)
                let seconds = CMTimeGetSeconds(loadedDuration)
                guard !Task.isCancelled, let self, self.currentEpisode?.id == episodeID,
                      seconds.isFinite, seconds > 0 else { return }
                self.duration = seconds

                // If duration wasn't known earlier and saved position is within 5s of end, reset to 0.
                if !self.isPlaying,
                   self.currentTime > 0,
                   PodcastPlaybackRules.initialPlaybackPosition(
                       lastPositionSeconds: self.currentTime,
                       durationSeconds: seconds,
                       isFinished: false
                   ) == 0 {
                    self.currentTime = 0
                    _ = await self.player?.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
                }

                self.updateNowPlayingInfo()
            } catch {
                Logger.app.logWarning("Failed to load podcast audio duration: \(error.localizedDescription)")
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isScrubbing else { return }
                let seconds = CMTimeGetSeconds(time)
                if seconds.isFinite && seconds >= 0 && abs(seconds - self.progress.currentTime) > 0.01 {
                    self.progress.currentTime = seconds
                }
                if let itemDuration = self.player?.currentItem?.duration {
                    let durationSec = CMTimeGetSeconds(itemDuration)
                    if durationSec.isFinite && durationSec > 0 && abs(durationSec - self.progress.duration) > 0.05 {
                        self.progress.duration = durationSec
                        if abs(durationSec - self.lastPublishedNowPlayingDuration) > 0.5 {
                            self.updateNowPlayingInfo()
                        }
                    }
                }
                self.persistProgressPeriodicallyIfNeeded()
            }
        }

        observeNotifications(for: item)
        configureRemoteCommands()
        updateNowPlayingInfo()

        if autoPlay {
            play()
        }
    }

    /// Stops playback, hides the mini player, and clears lock screen state.
    func stopAndDismiss(saveProgress: Bool = true) {
        if saveProgress {
            saveProgressNow()
        }
        cleanup(preserveSleepTimer: false)
        currentEpisode = nil
        currentTime = 0
        duration = 0
        loadError = nil
        lastSavedPosition = nil
    }

    func handleEpisodeDeleted(id: UUID) {
        if currentEpisode?.id == id {
            stopAndDismiss(saveProgress: false)
        } else {
            updateTrackCommandAvailability()
        }
    }

    func cleanup(preserveSleepTimer: Bool = false) {
        durationLoadTask?.cancel()
        durationLoadTask = nil

        if !preserveSleepTimer {
            cancelSleepTimer()
        }

        if let token = timeObserverToken, let player {
            player.removeTimeObserver(token)
        }
        timeObserverToken = nil

        player?.pause()
        player = nil

        for observer in notificationObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        notificationObservers.removeAll()

        removeRemoteCommands()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        lastPublishedNowPlayingDuration = -1

        isPlaying = false
        isLoaded = false
        isScrubbing = false
        wasPlayingBeforeInterruption = false

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Playback Controls

    func play() {
        guard let player, isLoaded else { return }
        configureAudioSession()

        if duration > 0 && currentTime >= duration - 0.5 {
            currentTime = 0
            currentEpisode?.isFinished = false
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        if !sleepTimerState.isActive {
            player.volume = 1.0
        }

        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updateNowPlayingInfo()
    }

    func pause() {
        guard let player else { return }
        player.pause()
        isPlaying = false
        saveProgressNow()
        updateNowPlayingInfo()
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func skipBackward(seconds: Double = PodcastPlayer.skipBackwardInterval) {
        seek(to: currentTime - seconds)
    }

    func skipForward(seconds: Double = PodcastPlayer.skipForwardInterval) {
        seek(to: currentTime + seconds)
    }

    func seek(to seconds: Double) {
        guard seconds.isFinite else { return }
        let clamped: Double
        if duration > 0 {
            clamped = min(max(0, seconds), duration)
        } else {
            clamped = max(0, seconds)
        }

        currentTime = clamped
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        saveProgressNow()
        updateNowPlayingInfo()
    }

    func beginScrubbing() {
        isScrubbing = true
    }

    func scrub(to seconds: Double) {
        guard seconds.isFinite else { return }
        currentTime = duration > 0 ? min(max(0, seconds), duration) : max(0, seconds)
    }

    func endScrubbing(at seconds: Double) {
        isScrubbing = false
        seek(to: seconds)
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player?.rate = rate
        }
        updateNowPlayingInfo()
    }

    func cycleRate() {
        let rates = Self.supportedRates
        if let index = rates.firstIndex(of: playbackRate) {
            let nextIndex = (index + 1) % rates.count
            setRate(rates[nextIndex])
        } else {
            setRate(1.0)
        }
    }

    // MARK: - Queue Navigation

    @discardableResult
    func playNextEpisode() -> Bool {
        guard let currentID = currentEpisode?.id,
              let next = PodcastPlaybackRules.nextPlayableEpisode(after: currentID, in: store.episodes),
              let url = store.audioFileURL(for: next) else {
            return false
        }
        let preserveCountdown: Bool = {
            if case .countdown = sleepTimerState { return true }
            return false
        }()
        load(episode: next, audioURL: url, autoPlay: true, preserveSleepTimer: preserveCountdown)
        return true
    }

    @discardableResult
    func playPreviousEpisode() -> Bool {
        guard let currentID = currentEpisode?.id else { return false }
        if let previous = PodcastPlaybackRules.previousPlayableEpisode(before: currentID, in: store.episodes),
           let url = store.audioFileURL(for: previous) {
            let preserveCountdown: Bool = {
                if case .countdown = sleepTimerState { return true }
                return false
            }()
            load(episode: previous, audioURL: url, autoPlay: true, preserveSleepTimer: preserveCountdown)
            return true
        }
        seek(to: 0)
        return false
    }

    // MARK: - Sleep Timer

    func setSleepTimer(_ option: PodcastSleepTimerOption?) {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        player?.volume = 1.0

        let newState = PodcastSleepTimerLogic.makeState(for: option, now: Date())
        sleepTimerState = newState
        sleepTimerRemainingSeconds = PodcastSleepTimerLogic.remainingSeconds(for: newState, now: Date())

        guard case .countdown = newState else { return }

        sleepTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let now = Date()
                let remaining = PodcastSleepTimerLogic.remainingSeconds(for: self.sleepTimerState, now: now) ?? 0
                let currentDisplayed = self.sleepTimerRemainingSeconds.map { Int($0.rounded(.up)) }
                let nextDisplayed = Int(remaining.rounded(.up))
                if currentDisplayed != nextDisplayed {
                    self.sleepTimerRemainingSeconds = remaining
                }

                if self.isPlaying {
                    self.player?.volume = PodcastSleepTimerLogic.fadeVolume(remainingSeconds: remaining)
                }

                if PodcastSleepTimerLogic.isExpired(self.sleepTimerState, now: now) {
                    if self.isPlaying {
                        self.pause()
                    }
                    self.player?.volume = 1.0
                    self.sleepTimerState = .off
                    self.sleepTimerRemainingSeconds = nil
                    self.sleepTimerTask = nil
                    return
                }

                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    private func cancelSleepTimer() {
        sleepTimerTask?.cancel()
        sleepTimerTask = nil
        sleepTimerState = .off
        sleepTimerRemainingSeconds = nil
        player?.volume = 1.0
    }

    // MARK: - Progress Persistence

    func saveProgressNow(reachedEnd: Bool = false) {
        guard let episode = currentEpisode, isLoaded else { return }
        let effectiveDuration = duration > 0 ? duration : episode.durationSeconds
        let evaluated = PodcastPlaybackRules.evaluateProgress(
            position: currentTime,
            duration: effectiveDuration,
            reachedEnd: reachedEnd
        )

        store.updatePlaybackProgress(
            episodeID: episode.id,
            position: evaluated.savedPosition,
            duration: duration > 0 ? duration : nil,
            isFinished: evaluated.isFinished
        )

        currentEpisode?.lastPositionSeconds = evaluated.savedPosition
        currentEpisode?.isFinished = evaluated.isFinished
        if duration > 0 && (currentEpisode?.durationSeconds ?? 0) <= 0 {
            currentEpisode?.durationSeconds = duration
        }

        lastSavedPosition = evaluated.savedPosition
        lastSaveDate = Date()
    }

    private func persistProgressPeriodicallyIfNeeded() {
        guard isPlaying, isLoaded else { return }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastSaveDate)
        if PodcastPlaybackRules.shouldSavePeriodicProgress(
            currentPosition: currentTime,
            lastSavedPosition: lastSavedPosition,
            elapsedSinceLastSave: elapsed
        ) {
            saveProgressNow(reachedEnd: false)
        }
    }

    // MARK: - Audio Session & Interruptions

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
        } catch {
            Logger.app.logError("Failed to configure AVAudioSession for podcast playback: \(error.localizedDescription)")
        }
    }

    private func observeNotifications(for item: AVPlayerItem) {
        let center = NotificationCenter.default

        let endObserver = center.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.handlePlaybackEnded()
            }
        }
        notificationObservers.append(endObserver)

        let interruptionObserver = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let userInfo = notification.userInfo
            let typeValue = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsValue = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleInterruption(typeValue: typeValue, optionsValue: optionsValue)
            }
        }
        notificationObservers.append(interruptionObserver)

        let routeObserver = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let reasonValue = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                self?.handleRouteChange(reasonValue: reasonValue)
            }
        }
        notificationObservers.append(routeObserver)
    }

    private func handlePlaybackEnded() {
        isPlaying = false
        if duration > 0 {
            currentTime = duration
        }
        saveProgressNow(reachedEnd: true)

        if sleepTimerState == .endOfEpisode {
            cancelSleepTimer()
            updateNowPlayingInfo()
            return
        }

        if autoPlayNextEnabled,
           let currentID = currentEpisode?.id,
           let next = PodcastPlaybackRules.nextUnfinishedEpisode(after: currentID, in: store.episodes),
           let nextURL = store.audioFileURL(for: next) {
            let preserveCountdown: Bool = {
                if case .countdown = sleepTimerState { return true }
                return false
            }()
            load(episode: next, audioURL: nextURL, autoPlay: true, preserveSleepTimer: preserveCountdown)
            return
        }

        updateNowPlayingInfo()
        // Listened to the end with nothing queued: the podcast did its job.
        ReviewManager.shared.record(.podcastFinished)
    }

    private func handleInterruption(typeValue: UInt?, optionsValue: UInt?) {
        guard let typeValue, let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            if isPlaying {
                pause()
            }
        case .ended:
            let shouldResume: Bool
            if let optionsValue {
                shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsValue).contains(.shouldResume)
            } else {
                shouldResume = false
            }
            let resume = wasPlayingBeforeInterruption && shouldResume
            wasPlayingBeforeInterruption = false
            if resume {
                play()
            }
        @unknown default:
            break
        }
    }

    private func handleRouteChange(reasonValue: UInt?) {
        guard let reasonValue, let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }
        if reason == .oldDeviceUnavailable && isPlaying {
            pause()
        }
    }

    // MARK: - Now Playing & Remote Commands

    private func configureRemoteCommands() {
        removeRemoteCommands()
        let commandCenter = MPRemoteCommandCenter.shared()

        commandCenter.playCommand.isEnabled = true
        let playToken = commandCenter.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.play() }
            return .success
        }
        remoteCommandTokens.append((commandCenter.playCommand, playToken))

        commandCenter.pauseCommand.isEnabled = true
        let pauseToken = commandCenter.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }
        remoteCommandTokens.append((commandCenter.pauseCommand, pauseToken))

        commandCenter.togglePlayPauseCommand.isEnabled = true
        let toggleToken = commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayPause() }
            return .success
        }
        remoteCommandTokens.append((commandCenter.togglePlayPauseCommand, toggleToken))

        commandCenter.skipBackwardCommand.isEnabled = true
        commandCenter.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipBackwardInterval)]
        let backToken = commandCenter.skipBackwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? Self.skipBackwardInterval
            Task { @MainActor [weak self] in self?.skipBackward(seconds: interval) }
            return .success
        }
        remoteCommandTokens.append((commandCenter.skipBackwardCommand, backToken))

        commandCenter.skipForwardCommand.isEnabled = true
        commandCenter.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipForwardInterval)]
        let forwardToken = commandCenter.skipForwardCommand.addTarget { [weak self] event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? Self.skipForwardInterval
            Task { @MainActor [weak self] in self?.skipForward(seconds: interval) }
            return .success
        }
        remoteCommandTokens.append((commandCenter.skipForwardCommand, forwardToken))

        commandCenter.changePlaybackPositionCommand.isEnabled = true
        let positionToken = commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let position = positionEvent.positionTime
            Task { @MainActor [weak self] in self?.seek(to: position) }
            return .success
        }
        remoteCommandTokens.append((commandCenter.changePlaybackPositionCommand, positionToken))

        commandCenter.nextTrackCommand.isEnabled = hasNextEpisode
        let nextToken = commandCenter.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in _ = self?.playNextEpisode() }
            return .success
        }
        remoteCommandTokens.append((commandCenter.nextTrackCommand, nextToken))

        commandCenter.previousTrackCommand.isEnabled = hasPreviousEpisode
        let prevToken = commandCenter.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in _ = self?.playPreviousEpisode() }
            return .success
        }
        remoteCommandTokens.append((commandCenter.previousTrackCommand, prevToken))
    }

    private func updateTrackCommandAvailability() {
        guard isLoaded else { return }
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.nextTrackCommand.isEnabled = hasNextEpisode
        commandCenter.previousTrackCommand.isEnabled = hasPreviousEpisode
    }

    private func removeRemoteCommands() {
        for (command, token) in remoteCommandTokens {
            command.removeTarget(token)
        }
        remoteCommandTokens.removeAll()
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.nextTrackCommand.isEnabled = false
        commandCenter.previousTrackCommand.isEnabled = false
    }

    private func updateNowPlayingInfo() {
        guard isLoaded, let episode = currentEpisode else { return }
        let locale = LanguageManager.shared.currentLanguage.locale
        let albumTitle = Self.cachedNowPlayingDateFormatter(for: locale).string(from: episode.createdAt)
        let currentDuration = progress.duration
        lastPublishedNowPlayingDuration = currentDuration

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: episode.title,
            MPMediaItemPropertyArtist: Self.nowPlayingArtist,
            MPMediaItemPropertyAlbumTitle: albumTitle,
            MPMediaItemPropertyPlaybackDuration: currentDuration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: progress.currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if cachedNowPlayingArtwork == nil, let artwork = PodcastArtworkRenderer.lockScreenImage() {
            cachedNowPlayingArtwork = MPMediaItemArtwork(boundsSize: artwork.size) { _ in artwork }
        }
        if let cachedNowPlayingArtwork {
            info[MPMediaItemPropertyArtwork] = cachedNowPlayingArtwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Time Formatting

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let totalSeconds = Int(seconds.rounded(.down))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    static func formatAccessibleDuration(_ seconds: Double, locale: Locale = LanguageManager.shared.currentLanguage.locale) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute, .second] : [.minute, .second]
        formatter.unitsStyle = .full
        formatter.zeroFormattingBehavior = .dropLeading
        var calendar = Calendar.current
        calendar.locale = locale
        formatter.calendar = calendar
        return formatter.string(from: seconds) ?? formatTime(seconds)
    }
}
