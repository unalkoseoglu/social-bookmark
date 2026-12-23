import Combine
import Foundation
import OSLog
import UIKit

// MARK: - Errors

enum PodcastGenerationError: LocalizedError, Equatable, Sendable {
    case noSources
    case tooManySources
    case unavailable
    case invalidResponse
    case proRequired
    case quotaExceeded
    case trialUsed(String)
    case notFound
    case timedOut
    case audioDownloadFailed
    case generationFailed(String)

    var isPaywallError: Bool {
        switch self {
        case .proRequired, .quotaExceeded, .trialUsed:
            return true
        default:
            return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .noSources:
            return LanguageManager.shared.localized("podcast.error.no_sources")
        case .tooManySources:
            return LanguageManager.shared.localized("podcast.error.too_many_sources")
        case .unavailable:
            return LanguageManager.shared.localized("podcast.error.unavailable")
        case .invalidResponse:
            return LanguageManager.shared.localized("podcast.error.invalid_response")
        case .proRequired:
            return LanguageManager.shared.localized("podcast.pro_required")
        case .quotaExceeded:
            return LanguageManager.shared.localized("podcast.error.quota")
        case .trialUsed(let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? LanguageManager.shared.localized("podcast.error.trial_used")
                : trimmed
        case .notFound:
            return LanguageManager.shared.localized("podcast.error.not_found")
        case .timedOut:
            return LanguageManager.shared.localized("podcast.error.timeout")
        case .audioDownloadFailed:
            return LanguageManager.shared.localized("podcast.error.audio_download")
        case .generationFailed(let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty
                ? LanguageManager.shared.localized("podcast.error.failed")
                : trimmed
        }
    }
}

// MARK: - API DTOs

struct PodcastCreateRequest: Encodable, Equatable, Sendable {
    struct Source: Encodable, Equatable, Sendable {
        let id: UUID
        let title: String
        let text: String?
        let url: String?
    }

    let sources: [Source]
    let style: String
    let durationMinutes: Int
    let language: String

    enum CodingKeys: String, CodingKey {
        case sources, style, language
        case durationMinutes = "duration_minutes"
    }
}

struct PodcastCreateResponse: Decodable, Equatable, Sendable {
    let id: UUID
    let status: PodcastEpisodeStatus
}

struct PodcastStatusResponse: Decodable, Equatable, Sendable {
    struct Segment: Decodable, Equatable, Sendable {
        let speaker: Int
        let text: String
        let sourceIDs: [UUID]
        let startSeconds: Double?

        private enum CodingKeys: String, CodingKey {
            case speaker
            case text
            case sourceIDs = "source_ids"
            case startSeconds = "start_seconds"
        }

        init(speaker: Int, text: String, sourceIDs: [UUID] = [], startSeconds: Double? = nil) {
            self.speaker = speaker
            self.text = text
            self.sourceIDs = sourceIDs
            self.startSeconds = startSeconds
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.speaker = try container.decode(Int.self, forKey: .speaker)
            self.text = try container.decode(String.self, forKey: .text)
            let rawSourceIDs = try container.decodeIfPresent([String].self, forKey: .sourceIDs) ?? []
            self.sourceIDs = rawSourceIDs.compactMap(UUID.init(uuidString:))
            self.startSeconds = try container.decodeIfPresent(Double.self, forKey: .startSeconds)
        }
    }

    let id: UUID
    let status: PodcastEpisodeStatus
    let title: String?
    let summary: String?
    let segments: [Segment]?
    let durationSeconds: Double?
    let audioURLString: String?
    let audioURLExpiresAtRaw: String?
    let error: String?
    let createdAtRaw: String?
    let updatedAtRaw: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case status
        case title
        case summary
        case segments
        case durationSeconds = "duration_seconds"
        case audioURLString = "audio_url"
        case audioURLExpiresAtRaw = "audio_url_expires_at"
        case error
        case createdAtRaw = "created_at"
        case updatedAtRaw = "updated_at"
    }

    init(
        id: UUID,
        status: PodcastEpisodeStatus,
        title: String? = nil,
        summary: String? = nil,
        segments: [Segment]? = nil,
        durationSeconds: Double? = nil,
        audioURLString: String? = nil,
        audioURLExpiresAtRaw: String? = nil,
        error: String? = nil,
        createdAtRaw: String? = nil,
        updatedAtRaw: String? = nil
    ) {
        self.id = id
        self.status = status
        self.title = title
        self.summary = summary
        self.segments = segments
        self.durationSeconds = durationSeconds
        self.audioURLString = audioURLString
        self.audioURLExpiresAtRaw = audioURLExpiresAtRaw
        self.error = error
        self.createdAtRaw = createdAtRaw
        self.updatedAtRaw = updatedAtRaw
    }

    var audioURL: URL? {
        audioURLString.flatMap(URL.init(string:))
    }

    var audioURLExpiresAt: Date? {
        Self.parseISO8601(audioURLExpiresAtRaw)
    }

    var createdAt: Date? {
        Self.parseISO8601(createdAtRaw)
    }

    var updatedAt: Date? {
        Self.parseISO8601(updatedAtRaw)
    }

    func toSegments() -> [PodcastSegment] {
        (segments ?? []).compactMap { segment in
            let trimmed = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return PodcastSegment(
                speaker: segment.speaker,
                text: trimmed,
                sourceIDs: segment.sourceIDs,
                startSeconds: segment.startSeconds
            )
        }
    }

    static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: raw) {
            return date
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: raw)
    }
}

struct PodcastListResponse: Decodable, Sendable {
    let data: [PodcastStatusResponse]
}

struct PodcastDownloadedAudio: Equatable, Sendable {
    let data: Data
    let contentType: String?
}

// MARK: - API Client Protocol & Implementation

protocol PodcastAPIClient: Sendable {
    var isAvailable: Bool { get }
    func entitlement() async throws -> PodcastEntitlement
    func create(_ request: PodcastCreateRequest) async throws -> PodcastCreateResponse
    func status(id: UUID) async throws -> PodcastStatusResponse
    /// The account's episodes, newest first, without script and audio.
    func list() async throws -> [PodcastStatusResponse]
    func delete(id: UUID) async throws
    func downloadAudio(from url: URL) async throws -> PodcastDownloadedAudio
}

struct CloudPodcastService: PodcastAPIClient {
    private let audioSession: URLSession

    init(audioSession: URLSession? = nil) {
        if let audioSession {
            self.audioSession = audioSession
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.timeoutIntervalForRequest = 60
            configuration.timeoutIntervalForResource = 180
            self.audioSession = URLSession(configuration: configuration)
        }
    }

    var isAvailable: Bool { AuthTokenStore.hasToken }

    func entitlement() async throws -> PodcastEntitlement {
        guard isAvailable else { throw PodcastGenerationError.unavailable }

        do {
            return try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiPodcastEntitlement,
                method: "GET"
            )
        } catch {
            throw Self.mapError(error)
        }
    }

    func create(_ request: PodcastCreateRequest) async throws -> PodcastCreateResponse {
        guard !request.sources.isEmpty else { throw PodcastGenerationError.noSources }
        guard request.sources.count <= 5 else { throw PodcastGenerationError.tooManySources }
        guard isAvailable else { throw PodcastGenerationError.unavailable }

        do {
            let body = try JSONEncoder().encode(request)
            return try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiPodcast,
                method: "POST",
                body: body
            )
        } catch {
            throw Self.mapError(error)
        }
    }

    func status(id: UUID) async throws -> PodcastStatusResponse {
        guard isAvailable else { throw PodcastGenerationError.unavailable }

        do {
            return try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiPodcast(id: id),
                method: "GET"
            )
        } catch {
            throw Self.mapError(error)
        }
    }

    func list() async throws -> [PodcastStatusResponse] {
        guard isAvailable else { throw PodcastGenerationError.unavailable }

        do {
            let response: PodcastListResponse = try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiPodcast,
                method: "GET"
            )
            return response.data
        } catch {
            throw Self.mapError(error)
        }
    }

    func delete(id: UUID) async throws {
        guard isAvailable else { throw PodcastGenerationError.unavailable }

        do {
            let _: EmptyResponse = try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiPodcast(id: id),
                method: "DELETE"
            )
        } catch {
            throw Self.mapError(error)
        }
    }

    /// Downloads audio from the temporary signed URL (no Bearer token required).
    func downloadAudio(from url: URL) async throws -> PodcastDownloadedAudio {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("audio/*", forHTTPHeaderField: "Accept")

        let (data, response) = try await audioSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode),
              !data.isEmpty else {
            throw PodcastGenerationError.audioDownloadFailed
        }

        return PodcastDownloadedAudio(
            data: data,
            contentType: httpResponse.value(forHTTPHeaderField: "Content-Type")
        )
    }

    // MARK: - Source Building

    static func makeSources(from bookmarks: [Bookmark]) -> [PodcastCreateRequest.Source] {
        bookmarks.compactMap { bookmark in
            let text = sourceText(for: bookmark)
            let url = trimmedNonEmpty(bookmark.url)
            guard text != nil || url != nil else { return nil }
            let title = trimmedNonEmpty(bookmark.title) ?? url ?? ""
            return PodcastCreateRequest.Source(
                id: bookmark.id,
                title: title,
                text: text,
                url: url
            )
        }
    }

    static func makeSources(
        from episodeSources: [PodcastSource],
        bookmarks: [Bookmark]
    ) -> [PodcastCreateRequest.Source] {
        let bookmarksByID = Dictionary(uniqueKeysWithValues: bookmarks.map { ($0.id, $0) })
        return episodeSources.compactMap { source in
            if let bookmark = bookmarksByID[source.id] {
                let text = sourceText(for: bookmark)
                let url = trimmedNonEmpty(bookmark.url) ?? trimmedNonEmpty(source.url)
                guard text != nil || url != nil else { return nil }
                let title = trimmedNonEmpty(bookmark.title) ?? source.title
                return PodcastCreateRequest.Source(
                    id: source.id,
                    title: title,
                    text: text,
                    url: url
                )
            } else {
                let url = trimmedNonEmpty(source.url)
                let fallbackText = url == nil ? trimmedNonEmpty(source.title) : nil
                guard fallbackText != nil || url != nil else { return nil }
                return PodcastCreateRequest.Source(
                    id: source.id,
                    title: source.title,
                    text: fallbackText,
                    url: url
                )
            }
        }
    }

    static func sourceText(for bookmark: Bookmark) -> String? {
        let combined = [bookmark.aiSummary, bookmark.contentForSummary]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        guard !combined.isEmpty else { return nil }
        return String(combined.prefix(20_000))
    }

    private static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    // MARK: - Error Mapping

    static func mapError(_ error: Error, isProUser: Bool? = nil) -> Error {
        if error is CancellationError {
            return error
        }
        if let podcastError = error as? PodcastGenerationError {
            return podcastError
        }
        if let limitError = error as? UsageLimitError {
            switch limitError {
            case .proFeatureRequired:
                return PodcastGenerationError.proRequired
            case .bookmarkLimitReached, .categoryLimitReached:
                return PodcastGenerationError.quotaExceeded
            }
        }
        if let codedForbidden = error as? ServerForbiddenError, codedForbidden.code == "trial_used" {
            return PodcastGenerationError.trialUsed(codedForbidden.message)
        }
        if let networkError = error as? NetworkError {
            switch networkError {
            case .unauthorized:
                return PodcastGenerationError.unavailable
            case .forbidden:
                let pro = isProUser ?? cachedIsProUser()
                return pro ? PodcastGenerationError.quotaExceeded : PodcastGenerationError.proRequired
            case .decodingError:
                return PodcastGenerationError.invalidResponse
            case .unexpectedStatusCode(404):
                return PodcastGenerationError.notFound
            case .unexpectedStatusCode(503):
                return PodcastGenerationError.unavailable
            case .serverError(let message):
                if message.localizedCaseInsensitiveContains("not configured") {
                    return PodcastGenerationError.unavailable
                }
                return PodcastGenerationError.generationFailed(message)
            default:
                return PodcastGenerationError.generationFailed(networkError.localizedDescription)
            }
        }
        return PodcastGenerationError.generationFailed(error.localizedDescription)
    }

    private static func cachedIsProUser() -> Bool {
        let defaults = UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
        return defaults.bool(forKey: "isProUser")
    }
}

// MARK: - Polling State Machine

struct PodcastPoller: Sendable {
    let initialInterval: TimeInterval
    let maxInterval: TimeInterval
    let backoffMultiplier: Double
    let maxDuration: TimeInterval
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let now: @Sendable () -> Date

    init(
        initialInterval: TimeInterval = 2.0,
        maxInterval: TimeInterval = 10.0,
        backoffMultiplier: Double = 1.5,
        maxDuration: TimeInterval = 360.0,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            guard seconds > 0 else { return }
            let nanoseconds = UInt64(seconds * 1_000_000_000)
            try await Task.sleep(nanoseconds: nanoseconds)
        },
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.initialInterval = initialInterval
        self.maxInterval = maxInterval
        self.backoffMultiplier = backoffMultiplier
        self.maxDuration = maxDuration
        self.sleep = sleep
        self.now = now
    }

    func poll(
        id: UUID,
        client: any PodcastAPIClient,
        onUpdate: (@Sendable (PodcastStatusResponse) async -> Void)? = nil
    ) async throws -> PodcastStatusResponse {
        let startedAt = now()
        var currentInterval = initialInterval

        while true {
            try Task.checkCancellation()

            let response = try await client.status(id: id)
            try Task.checkCancellation()

            if let onUpdate {
                await onUpdate(response)
            }

            switch response.status {
            case .ready, .failed:
                return response
            case .queued, .scripting, .voicing:
                let elapsed = now().timeIntervalSince(startedAt)
                guard elapsed < maxDuration else {
                    throw PodcastGenerationError.timedOut
                }
                let remaining = maxDuration - elapsed
                let waitDuration = min(currentInterval, remaining)
                try await sleep(waitDuration)
                currentInterval = min(currentInterval * backoffMultiplier, maxInterval)
            }
        }
    }
}

// MARK: - Episode Store & Lifecycle Coordinator

@MainActor
final class PodcastEpisodeStore: ObservableObject {
    static let shared = PodcastEpisodeStore()
    nonisolated static let episodeDeletedNotification = Notification.Name("PodcastEpisodeStore.episodeDeleted")
    nonisolated static let deletedEpisodeIDUserInfoKey = "episodeID"

    @Published private(set) var episodes: [PodcastEpisode] = []
    @Published private(set) var entitlement: PodcastEntitlement = .fallback(isPro: false)
    @Published var readyBannerEpisode: PodcastEpisode?
    /// True while episodes missing on this device are being fetched from the account.
    @Published private(set) var isRestoring = false
    @Published var isStudioPresented: Bool = false
    @Published var isEpisodesSheetPresented: Bool = false

    var hasPresentedPodcastSheet: Bool {
        isStudioPresented || isEpisodesSheetPresented
    }

    private let directoryURL: URL
    private let fileURL: URL
    private let deletedRemoteIDsURL: URL
    /// Deleted here; kept so a failed server delete cannot bring an episode back.
    private var deletedRemoteIDs: Set<UUID> = []
    private let fileManager: FileManager
    private let client: any PodcastAPIClient
    private let poller: PodcastPoller

    private var activePollTasks: [UUID: Task<Void, Never>] = [:]
    private var bannerDismissTask: Task<Void, Never>?
    private var backgroundPollTask: Task<Void, Never>?
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid

    init(
        directoryURL: URL? = nil,
        fileManager: FileManager = .default,
        client: any PodcastAPIClient = CloudPodcastService(),
        poller: PodcastPoller = PodcastPoller()
    ) {
        self.fileManager = fileManager
        self.client = client
        self.poller = poller

        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            self.directoryURL = base.appendingPathComponent("PodcastEpisodes", isDirectory: true)
        }
        try? fileManager.createDirectory(at: self.directoryURL, withIntermediateDirectories: true)
        self.fileURL = self.directoryURL.appendingPathComponent("episodes.json")
        self.deletedRemoteIDsURL = self.directoryURL.appendingPathComponent("deleted.json")
        load()
    }

    // MARK: - Audio File Path

    func audioFileURL(for episode: PodcastEpisode) -> URL? {
        guard let fileName = episode.localAudioFileName, !fileName.isEmpty else { return nil }
        let url = directoryURL.appendingPathComponent(fileName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: - CRUD

    /// Finds an episode by its local id or by the server's id (used by pushes).
    func episode(matching id: UUID) -> PodcastEpisode? {
        episode(withID: id) ?? episodes.first { $0.remoteID == id }
    }

    func episode(withID id: UUID) -> PodcastEpisode? {
        episodes.first { $0.id == id }
    }

    func updatePlaybackProgress(
        episodeID: UUID,
        position: Double,
        duration: Double?,
        isFinished: Bool
    ) {
        guard let index = episodes.firstIndex(where: { $0.id == episodeID }) else { return }
        var current = episodes[index]
        let normalizedPos = (position.isFinite && position >= 0) ? position : 0
        var changed = false

        if let duration, duration.isFinite, duration > 0, (current.durationSeconds ?? 0) <= 0 {
            current.durationSeconds = duration
            changed = true
        }
        if current.lastPositionSeconds == nil || abs((current.lastPositionSeconds ?? 0) - normalizedPos) >= 0.25 {
            current.lastPositionSeconds = normalizedPos
            changed = true
        }
        if current.isFinished != isFinished {
            current.isFinished = isFinished
            changed = true
        }

        if changed {
            episodes[index] = current
            persist()
        }
    }

    func save(_ episode: PodcastEpisode) {
        if let index = episodes.firstIndex(where: { $0.id == episode.id }) {
            episodes[index] = episode
        } else {
            episodes.insert(episode, at: 0)
        }
        episodes.sort { $0.createdAt > $1.createdAt }
        persist()
    }

    func delete(_ episode: PodcastEpisode) {
        activePollTasks[episode.id]?.cancel()
        activePollTasks.removeValue(forKey: episode.id)

        if readyBannerEpisode?.id == episode.id {
            dismissReadyBanner()
        }

        if let fileName = episode.localAudioFileName {
            let audioURL = directoryURL.appendingPathComponent(fileName)
            try? fileManager.removeItem(at: audioURL)
        }

        episodes.removeAll { $0.id == episode.id }
        persist()

        NotificationCenter.default.post(
            name: Self.episodeDeletedNotification,
            object: self,
            userInfo: [Self.deletedEpisodeIDUserInfoKey: episode.id]
        )

        if let remoteID = episode.remoteID {
            deletedRemoteIDs.insert(remoteID)
            persistDeletedRemoteIDs()
            let apiClient = client
            Task {
                do {
                    try await apiClient.delete(id: remoteID)
                } catch {
                    Logger.network.logWarning("Failed to delete remote podcast \(remoteID): \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Generation & Polling

    /// Inserts a placeholder episode immediately so the user sees it in the list right away,
    /// submits `POST /ai/podcast`, persists the `remoteID`, and polls asynchronously in the background.
    @discardableResult
    func startGeneration(
        from bookmarks: [Bookmark],
        style: PodcastStyle,
        duration: PodcastDuration,
        language: String
    ) async throws -> PodcastEpisode {
        guard !bookmarks.isEmpty else { throw PodcastGenerationError.noSources }
        guard bookmarks.count <= 5 else { throw PodcastGenerationError.tooManySources }

        let requestSources = CloudPodcastService.makeSources(from: bookmarks)
        guard !requestSources.isEmpty else { throw PodcastGenerationError.noSources }
        guard client.isAvailable else { throw PodcastGenerationError.unavailable }

        let episodeSources = bookmarks.map {
            PodcastSource(id: $0.id, title: $0.title, url: $0.url)
        }
        let placeholderTitle = bookmarks.first?.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let initialTitle = (placeholderTitle?.isEmpty == false)
            ? placeholderTitle!
            : LanguageManager.shared.localized("podcast.preparing")

        let placeholder = PodcastEpisode(
            id: UUID(),
            remoteID: nil,
            status: .queued,
            title: initialTitle,
            summary: "",
            language: language,
            style: style,
            targetDurationMinutes: duration.rawValue,
            sources: episodeSources,
            segments: [],
            durationSeconds: nil,
            localAudioFileName: nil,
            errorMessage: nil,
            createdAt: Date()
        )
        save(placeholder)

        let request = PodcastCreateRequest(
            sources: requestSources,
            style: style.rawValue,
            durationMinutes: duration.rawValue,
            language: language
        )

        return try await submitAndStartPolling(episodeID: placeholder.id, request: request, removeOnPaywallError: true)
    }

    func retry(_ episode: PodcastEpisode, bookmarks: [Bookmark]) async throws {
        guard client.isAvailable else { throw PodcastGenerationError.unavailable }

        activePollTasks[episode.id]?.cancel()
        activePollTasks.removeValue(forKey: episode.id)

        updateEpisode(id: episode.id) { current in
            current.status = .queued
            current.errorMessage = nil
        }

        // If the episode already has a remote ID (e.g., failed during audio download or timeout),
        // check server status first so we do not spend extra monthly quota unnecessarily.
        if let remoteID = episode.remoteID {
            do {
                let statusResponse = try await client.status(id: remoteID)
                switch statusResponse.status {
                case .ready:
                    await finalizeReadyEpisode(localID: episode.id, remoteID: remoteID, response: statusResponse)
                    return
                case .queued, .scripting, .voicing:
                    applyProgress(response: statusResponse, to: episode.id)
                    startPolling(localID: episode.id, remoteID: remoteID)
                    return
                case .failed:
                    break
                }
            } catch let error as PodcastGenerationError where error == .notFound {
                // Server no longer has this record; create a fresh generation below.
            } catch {
                // Fall through to creating a new request only if needed; otherwise surface failure.
                updateEpisode(id: episode.id) { current in
                    current.status = .failed
                    current.errorMessage = error.localizedDescription
                }
                return
            }
        }

        let requestSources = CloudPodcastService.makeSources(from: episode.sources, bookmarks: bookmarks)
        guard !requestSources.isEmpty else {
            updateEpisode(id: episode.id) { current in
                current.status = .failed
                current.errorMessage = PodcastGenerationError.noSources.localizedDescription
            }
            throw PodcastGenerationError.noSources
        }

        let request = PodcastCreateRequest(
            sources: requestSources,
            style: episode.style.rawValue,
            durationMinutes: episode.targetDurationMinutes,
            language: episode.language
        )

        _ = try await submitAndStartPolling(episodeID: episode.id, request: request, removeOnPaywallError: false)
    }

    func resumePendingEpisodes() {
        endBackgroundPolling()
        guard client.isAvailable else { return }
        for episode in episodes where episode.status.isPending {
            guard let remoteID = episode.remoteID else { continue }
            guard activePollTasks[episode.id] == nil else { continue }
            startPolling(localID: episode.id, remoteID: remoteID)
        }
    }

    /// Brings back episodes that exist in the account but not on this device, e.g. after reinstalling.
    /// Each one appears once its audio is stored; a failed one is tried again next time.
    func restoreFromServer(bookmarks: [Bookmark]) async {
        guard client.isAvailable, !isRestoring, !hasUnsubmittedEpisode else { return }
        isRestoring = true
        defer { isRestoring = false }

        let remoteEpisodes: [PodcastStatusResponse]
        do {
            remoteEpisodes = try await client.list()
        } catch {
            Logger.network.logWarning("Podcast restore: listing failed: \(error.localizedDescription)")
            return
        }
        // An episode being submitted has no remote id yet and would be added twice.
        guard !hasUnsubmittedEpisode else { return }

        let bookmarksByID = Dictionary(bookmarks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for remote in remoteEpisodes where canRestore(remote.id) {
            guard !Task.isCancelled else { return }
            if remote.status.isPending {
                save(restoredEpisode(from: remote, bookmarksByID: bookmarksByID))
                startPolling(localID: remote.id, remoteID: remote.id)
                continue
            }
            guard remote.status == .ready else { continue }
            do {
                let details = try await client.status(id: remote.id)
                guard details.status == .ready else { continue }
                let (fileName, latest) = try await downloadAndStoreAudio(
                    episodeID: remote.id,
                    remoteID: remote.id,
                    initialResponse: details
                )
                guard canRestore(remote.id) else { continue }
                var episode = restoredEpisode(from: latest, bookmarksByID: bookmarksByID)
                episode.localAudioFileName = fileName
                save(episode)
            } catch {
                Logger.network.logWarning("Podcast restore: \(remote.id) failed: \(error.localizedDescription)")
            }
        }
    }

    private var hasUnsubmittedEpisode: Bool {
        episodes.contains { $0.status.isPending && $0.remoteID == nil }
    }

    private func canRestore(_ remoteID: UUID) -> Bool {
        !deletedRemoteIDs.contains(remoteID) && !episodes.contains { $0.remoteID == remoteID }
    }

    /// The server keeps no style, language or source titles; sources are matched to saved bookmarks.
    private func restoredEpisode(
        from response: PodcastStatusResponse,
        bookmarksByID: [UUID: Bookmark]
    ) -> PodcastEpisode {
        let segments = response.toSegments()
        var seen = Set<UUID>()
        let sources = segments.flatMap(\.sourceIDs)
            .filter { seen.insert($0).inserted }
            .compactMap { bookmarksByID[$0] }
            .map { PodcastSource(id: $0.id, title: $0.title, url: $0.url) }
        let title = response.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let minutes = Int(((response.durationSeconds ?? 0) / 60).rounded())
        return PodcastEpisode(
            id: response.id,
            remoteID: response.id,
            status: response.status,
            title: title.isEmpty ? LanguageManager.shared.localized("podcast.preparing") : title,
            summary: response.summary ?? "",
            language: LanguageManager.shared.currentLanguage.rawValue == "tr" ? "tr" : "en",
            style: .deepDive,
            targetDurationMinutes: minutes > 0 ? minutes : PodcastDuration.medium.rawValue,
            sources: sources,
            segments: segments,
            durationSeconds: response.durationSeconds,
            createdAt: response.createdAt ?? Date()
        )
    }

    /// Keeps checking for the short time iOS allows after leaving the app, so an
    /// episode that is almost done can still be announced. Then stops as before.
    func pausePollingForBackground() {
        guard !activePollTasks.isEmpty, backgroundTaskID == .invalid else { return }
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "podcast-poll") { [weak self] in
            self?.stopBackgroundPolling()
        }
        guard backgroundTaskID != .invalid else {
            cancelPolling()
            return
        }
        backgroundPollTask = Task { [weak self] in
            for _ in 0..<25 {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if self?.activePollTasks.isEmpty != false {
                    // Leave a moment for the "ready" notification to be handed over.
                    try? await Task.sleep(for: .seconds(1))
                    break
                }
            }
            self?.stopBackgroundPolling()
        }
    }

    private func stopBackgroundPolling() {
        guard backgroundTaskID != .invalid else { return }
        // Back in the app already: the normal polling goes on.
        if UIApplication.shared.applicationState == .background { cancelPolling() }
        endBackgroundPolling()
    }

    private func endBackgroundPolling() {
        backgroundPollTask?.cancel()
        backgroundPollTask = nil
        guard backgroundTaskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskID)
        backgroundTaskID = .invalid
    }

    private func cancelPolling() {
        for task in activePollTasks.values {
            task.cancel()
        }
        activePollTasks.removeAll()
    }

    func dismissReadyBanner() {
        bannerDismissTask?.cancel()
        bannerDismissTask = nil
        readyBannerEpisode = nil
    }

    @discardableResult
    func refreshEntitlement(localIsPro: Bool) async -> PodcastEntitlement {
        guard client.isAvailable else {
            let fallback = PodcastEntitlement.fallback(isPro: localIsPro)
            entitlement = fallback
            return fallback
        }

        do {
            let fetched = try await client.entitlement()
            let resolved = PodcastEntitlement.resolve(fetched: fetched, localIsPro: localIsPro)
            entitlement = resolved
            return resolved
        } catch {
            Logger.network.logWarning("Failed to fetch podcast entitlement; falling back to isPro=\(localIsPro): \(error.localizedDescription)")
            let fallback = PodcastEntitlement.fallback(isPro: localIsPro)
            entitlement = fallback
            return fallback
        }
    }

    func syncLocalProStatus(_ isPro: Bool) {
        if isPro {
            entitlement = PodcastEntitlement.resolve(fetched: entitlement, localIsPro: true)
        } else if entitlement.isPro && !entitlement.trialAvailable {
            entitlement = .fallback(isPro: false)
        }
    }

    func markTrialUsedLocally(localIsPro: Bool) {
        guard !localIsPro else { return }
        entitlement = PodcastEntitlement(
            isPro: false,
            trialAvailable: false,
            trialResetsAt: entitlement.trialResetsAt,
            maxDurationMinutes: entitlement.maxDurationMinutes
        )
    }

    // MARK: - Internal Helpers

    private func submitAndStartPolling(
        episodeID: UUID,
        request: PodcastCreateRequest,
        removeOnPaywallError: Bool
    ) async throws -> PodcastEpisode {
        do {
            let createResponse = try await client.create(request)
            updateEpisode(id: episodeID) { current in
                current.remoteID = createResponse.id
                current.status = createResponse.status
                current.errorMessage = nil
            }
            startPolling(localID: episodeID, remoteID: createResponse.id)
            if !entitlement.isPro && entitlement.trialAvailable {
                markTrialUsedLocally(localIsPro: false)
            }
            return episodes.first(where: { $0.id == episodeID }) ?? PodcastEpisode(
                id: episodeID,
                remoteID: createResponse.id,
                status: createResponse.status,
                title: "",
                summary: "",
                language: request.language,
                style: PodcastStyle(rawValue: request.style) ?? .deepDive,
                targetDurationMinutes: request.durationMinutes,
                sources: [],
                segments: [],
                createdAt: Date()
            )
        } catch let error as PodcastGenerationError where error.isPaywallError {
            if case .trialUsed = error {
                markTrialUsedLocally(localIsPro: false)
            }
            if removeOnPaywallError {
                episodes.removeAll { $0.id == episodeID }
                persist()
            } else {
                updateEpisode(id: episodeID) { current in
                    current.status = .failed
                    current.errorMessage = error.localizedDescription
                }
            }
            throw error
        } catch {
            updateEpisode(id: episodeID) { current in
                current.status = .failed
                current.errorMessage = error.localizedDescription
            }
            throw error
        }
    }

    private func startPolling(localID: UUID, remoteID: UUID) {
        activePollTasks[localID]?.cancel()

        let apiClient = client
        let pollRunner = poller

        activePollTasks[localID] = Task { [weak self] in
            guard let self else { return }
            defer {
                self.activePollTasks.removeValue(forKey: localID)
            }

            do {
                let finalResponse = try await pollRunner.poll(id: remoteID, client: apiClient) { [weak self] update in
                    await MainActor.run {
                        self?.applyProgress(response: update, to: localID)
                    }
                }

                guard !Task.isCancelled else { return }

                switch finalResponse.status {
                case .ready:
                    await self.finalizeReadyEpisode(localID: localID, remoteID: remoteID, response: finalResponse)
                case .failed:
                    let serverError = finalResponse.error?.trimmingCharacters(in: .whitespacesAndNewlines)
                    let message = (serverError?.isEmpty == false)
                        ? serverError!
                        : LanguageManager.shared.localized("podcast.error.failed")
                    self.updateEpisode(id: localID) { current in
                        current.status = .failed
                        current.errorMessage = message
                    }
                case .queued, .scripting, .voicing:
                    break
                }
            } catch is CancellationError {
                // Keep pending status intact when cancelled (e.g., entering background).
                return
            } catch {
                self.updateEpisode(id: localID) { current in
                    current.status = .failed
                    current.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applyProgress(response: PodcastStatusResponse, to localID: UUID) {
        updateEpisode(id: localID) { current in
            current.status = response.status
            if let title = response.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                current.title = title
            }
            if let summary = response.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                current.summary = summary
            }
        }
    }

    private func finalizeReadyEpisode(
        localID: UUID,
        remoteID: UUID,
        response: PodcastStatusResponse
    ) async {
        do {
            let (fileName, finalResponse) = try await downloadAndStoreAudio(
                episodeID: localID,
                remoteID: remoteID,
                initialResponse: response
            )

            let segments = finalResponse.toSegments()
            updateEpisode(id: localID) { current in
                current.remoteID = remoteID
                current.status = .ready
                if let title = finalResponse.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    current.title = title
                }
                if let summary = finalResponse.summary?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                    current.summary = summary
                }
                if !segments.isEmpty {
                    current.segments = segments
                }
                current.durationSeconds = finalResponse.durationSeconds
                current.localAudioFileName = fileName
                current.errorMessage = nil
            }

            if let completed = episodes.first(where: { $0.id == localID }) {
                presentReadyBannerIfForeground(for: completed)
            }
        } catch is CancellationError {
            return
        } catch {
            updateEpisode(id: localID) { current in
                current.remoteID = remoteID
                current.status = .failed
                current.errorMessage = error.localizedDescription
            }
        }
    }

    /// Downloads the audio file for a ready episode. On failure, re-fetches episode status once
    /// to get a fresh signed `audio_url` and retries the download once.
    func downloadAndStoreAudio(
        episodeID: UUID,
        remoteID: UUID,
        initialResponse: PodcastStatusResponse
    ) async throws -> (fileName: String, response: PodcastStatusResponse) {
        var latestResponse = initialResponse
        let downloaded: PodcastDownloadedAudio

        do {
            guard let firstURL = initialResponse.audioURL else {
                throw PodcastGenerationError.audioDownloadFailed
            }
            downloaded = try await client.downloadAudio(from: firstURL)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Logger.network.logWarning("Initial podcast audio download failed; refreshing signed URL once: \(error.localizedDescription)")
            let refreshed = try await client.status(id: remoteID)
            guard refreshed.status == .ready, let refreshedURL = refreshed.audioURL else {
                throw PodcastGenerationError.audioDownloadFailed
            }
            latestResponse = refreshed
            downloaded = try await client.downloadAudio(from: refreshedURL)
        }

        let ext = Self.fileExtension(contentType: downloaded.contentType, url: latestResponse.audioURL)
        let fileName = "\(episodeID.uuidString.lowercased()).\(ext)"
        let destinationURL = directoryURL.appendingPathComponent(fileName)
        try downloaded.data.write(to: destinationURL, options: .atomic)
        return (fileName, latestResponse)
    }

    static func fileExtension(contentType: String?, url: URL?) -> String {
        if let mime = contentType?.lowercased() {
            if mime.contains("wav") {
                return "wav"
            }
            if mime.contains("mp4") || mime.contains("m4a") || mime.contains("aac") {
                return "m4a"
            }
        }
        if let pathExt = url?.pathExtension.lowercased(), pathExt == "wav" || pathExt == "m4a" {
            return pathExt
        }
        return "m4a"
    }

    private func presentReadyBannerIfForeground(for episode: PodcastEpisode) {
        guard UIApplication.shared.applicationState != .background else {
            Task { await NotificationManager.shared.notifyPodcastReady(episodeID: episode.id, title: episode.title) }
            return
        }
        bannerDismissTask?.cancel()
        readyBannerEpisode = episode
        bannerDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            guard !Task.isCancelled else { return }
            self?.readyBannerEpisode = nil
        }
    }

    private func updateEpisode(id: UUID, mutate: (inout PodcastEpisode) -> Void) {
        guard let index = episodes.firstIndex(where: { $0.id == id }) else { return }
        let previousStatus = episodes[index].status
        mutate(&episodes[index])
        persist()
        if episodes[index].status == .failed, previousStatus != .failed {
            ReviewManager.shared.recordFriction(.error)
        }
    }

    private func persistDeletedRemoteIDs() {
        guard let data = try? JSONEncoder().encode(deletedRemoteIDs) else { return }
        try? data.write(to: deletedRemoteIDsURL, options: .atomic)
    }

    private func load() {
        if let data = try? Data(contentsOf: deletedRemoteIDsURL),
           let stored = try? JSONDecoder().decode(Set<UUID>.self, from: data) {
            deletedRemoteIDs = stored
        }
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([PodcastEpisode].self, from: data) else { return }
        episodes = stored.sorted { $0.createdAt > $1.createdAt }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(episodes) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
