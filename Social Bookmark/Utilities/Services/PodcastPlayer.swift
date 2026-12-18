import AVFoundation
import Combine
import Foundation
import MediaPlayer
import OSLog

@MainActor
final class PodcastPlayer: ObservableObject {
    static let supportedRates: [Float] = [1.0, 1.25, 1.5, 2.0]
    static let skipBackwardInterval: Double = 15
    static let skipForwardInterval: Double = 30

    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var playbackRate: Float = 1.0
    @Published private(set) var isLoaded: Bool = false
    @Published private(set) var loadError: String?

    private var player: AVPlayer?
    private var timeObserverToken: Any?
    private var notificationObservers: [NSObjectProtocol] = []
    private var remoteCommandTokens: [(MPRemoteCommand, Any)] = []
    private var currentTitle: String = ""
    private var isScrubbing: Bool = false
    private var wasPlayingBeforeInterruption: Bool = false
    private var durationLoadTask: Task<Void, Never>?

    deinit {
        // Explicit cleanup should be called from the view's onDisappear on MainActor.
        // Cancel any detached duration load task safely.
        durationLoadTask?.cancel()
    }

    // MARK: - Setup & Teardown

    func load(episode: PodcastEpisode, audioURL: URL) {
        cleanup()

        currentTitle = episode.title
        duration = max(0, episode.durationSeconds ?? 0)
        currentTime = 0
        loadError = nil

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
        self.player = avPlayer
        self.isLoaded = true

        durationLoadTask = Task { [weak self] in
            do {
                let loadedDuration = try await asset.load(.duration)
                let seconds = CMTimeGetSeconds(loadedDuration)
                guard !Task.isCancelled, seconds.isFinite, seconds > 0 else { return }
                self?.duration = seconds
                self?.updateNowPlayingInfo()
            } catch {
                Logger.app.logWarning("Failed to load podcast audio duration: \(error.localizedDescription)")
            }
        }

        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserverToken = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isScrubbing else { return }
                let seconds = CMTimeGetSeconds(time)
                if seconds.isFinite && seconds >= 0 {
                    self.currentTime = seconds
                }
                if let itemDuration = self.player?.currentItem?.duration {
                    let durationSec = CMTimeGetSeconds(itemDuration)
                    if durationSec.isFinite && durationSec > 0 {
                        self.duration = durationSec
                    }
                }
                self.updateNowPlayingInfo()
            }
        }

        observeNotifications(for: item)
        configureRemoteCommands()
        updateNowPlayingInfo()
    }

    func cleanup() {
        durationLoadTask?.cancel()
        durationLoadTask = nil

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
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
        }

        player.playImmediately(atRate: playbackRate)
        isPlaying = true
        updateNowPlayingInfo()
    }

    func pause() {
        guard let player else { return }
        player.pause()
        isPlaying = false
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

    var remainingTime: Double {
        max(0, duration - currentTime)
    }

    var formattedRate: String {
        if playbackRate == floor(playbackRate) {
            return "\(Int(playbackRate))×"
        }
        let formatter = NumberFormatter()
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let numberString = formatter.string(from: NSNumber(value: playbackRate)) ?? "\(playbackRate)"
        return "\(numberString)×"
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
                guard let self else { return }
                self.isPlaying = false
                if self.duration > 0 {
                    self.currentTime = self.duration
                }
                self.updateNowPlayingInfo()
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
    }

    private func removeRemoteCommands() {
        for (command, token) in remoteCommandTokens {
            command.removeTarget(token)
        }
        remoteCommandTokens.removeAll()
    }

    private func updateNowPlayingInfo() {
        guard isLoaded else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentTitle,
            MPMediaItemPropertyArtist: "Link Bookmark",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackRate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]
        if let appIcon = UIImage(named: "logo_dark_app_icon") ?? UIImage(named: "logo_light_app_icon") {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: appIcon.size) { _ in appIcon }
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
