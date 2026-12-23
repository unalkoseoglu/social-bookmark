import Foundation
import SwiftData
import OSLog

/// Recovers missing/404 remote bookmark images by re-extracting metadata from `bookmark.url`.
/// - Only treats a URL as dead after verifying HTTP 404 or 410 via HEAD (falling back to GET Range: bytes=0-0).
/// - Skips completely when offline (`NetworkMonitor.shared.isConnected == false`).
/// - Removes only the verified-dead URL; other URLs on the bookmark are left untouched.
/// - Marks a bookmark as attempted only after recovery actually completes (image found or page has no image).
/// - Applies a 10-minute in-session backoff per bookmark for transient failures (offline, timeout, 5xx, 401/403).
/// - Limits concurrency to at most 2 simultaneous extractions so scrolling lists never flood the network.
@MainActor
final class MissingImageRecoveryService {
    static let shared = MissingImageRecoveryService()

    private let maxConcurrent = 2
    private let attemptedKey = "missing_image_recovery_attempted_ids_v1"
    private let retryCooldown: TimeInterval = 600 // 10 minutes

    private let defaults: UserDefaults
    private let isConnected: () -> Bool
    private let statusChecker: (URL) async -> Int?
    private let extractor: (String) async throws -> [URL]
    private let imageDownloader: (URL) async throws -> Data
    private let now: () -> Date

    private var attemptedIds: Set<String>
    private var inFlightIds: Set<String> = []
    private var lastDeferredAt: [String: Date] = [:]
    private var queue: [RecoveryJob] = []
    private var activeCount = 0
    private var modelContext: ModelContext?

    private struct RecoveryJob {
        let bookmarkId: UUID
        let failedURL: String
        let bookmark: Bookmark
    }

    init(
        defaults: UserDefaults = UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard,
        isConnected: @escaping () -> Bool = { NetworkMonitor.shared.isConnected },
        statusChecker: @escaping (URL) async -> Int? = MissingImageRecoveryService.defaultStatusChecker,
        extractor: @escaping (String) async throws -> [URL] = { pageURL in
            let extracted = try await Task.detached(priority: .utility) {
                try await BookmarkExtractionService.shared.extract(from: pageURL)
            }.value
            return extracted.imageURLs
        },
        imageDownloader: @escaping (URL) async throws -> Data = { imageURL in
            try await Task.detached(priority: .utility) {
                try await ImageProcessingService.shared.downloadAndProcessImage(from: imageURL.absoluteString)
            }.value
        },
        now: @escaping () -> Date = { Date() }
    ) {
        self.defaults = defaults
        self.isConnected = isConnected
        self.statusChecker = statusChecker
        self.extractor = extractor
        self.imageDownloader = imageDownloader
        self.now = now

        let saved = defaults.stringArray(forKey: attemptedKey) ?? []
        self.attemptedIds = Set(saved)
    }

    func configure(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Returns true only for HTTP 404 (Not Found) or 410 (Gone).
    nonisolated static func isDeadHTTPStatus(_ statusCode: Int?) -> Bool {
        guard let statusCode else { return false }
        return statusCode == 404 || statusCode == 410
    }

    /// Probes a URL with HEAD, falling back to GET with `Range: bytes=0-0` if HEAD is unsupported (405/501) or fails.
    nonisolated static func defaultStatusChecker(for url: URL) async -> Int? {
        var headRequest = URLRequest(url: url)
        headRequest.httpMethod = "HEAD"
        headRequest.timeoutInterval = 10

        do {
            let (_, response) = try await URLSession.shared.data(for: headRequest)
            if let http = response as? HTTPURLResponse {
                if http.statusCode == 405 || http.statusCode == 501 {
                    return await rangeGetStatusCode(for: url)
                }
                return http.statusCode
            }
        } catch {
            return await rangeGetStatusCode(for: url)
        }

        return nil
    }

    nonisolated private static func rangeGetStatusCode(for url: URL) async -> Int? {
        var getRequest = URLRequest(url: url)
        getRequest.httpMethod = "GET"
        getRequest.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        getRequest.timeoutInterval = 10

        do {
            let (_, response) = try await URLSession.shared.data(for: getRequest)
            return (response as? HTTPURLResponse)?.statusCode
        } catch {
            return nil
        }
    }

    /// Schedules a single best-effort recovery attempt using a bookmark ID (e.g. from list rows using `BookmarkDisplayModel`).
    func scheduleRecoveryIfNeeded(bookmarkId: UUID, failedURL: String) {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == bookmarkId })
        guard let bookmark = try? context.fetch(descriptor).first else { return }
        scheduleRecoveryIfNeeded(for: bookmark, failedURL: failedURL)
    }

    /// Returns true if the URL points to our own server's `/storage/` directory.
    nonisolated static func isOwnStorageURL(_ urlString: String) -> Bool {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased() else {
            return false
        }
        let ownHost = URL(string: APIConstants.baseURLString)?.host?.lowercased()
        let matchesHost = host == "linkbookmark.tarikmaden.com" || (ownHost != nil && host == ownHost)
        return matchesHost && url.path.lowercased().contains("/storage/")
    }

    /// Returns true if the bookmark has already completed a recovery attempt.
    func hasAttempted(_ bookmarkId: UUID) -> Bool {
        attemptedIds.contains(bookmarkId.uuidString.lowercased())
    }

    /// Schedules a single best-effort recovery attempt for a bookmark whose remote image failed to load.
    func scheduleRecoveryIfNeeded(for bookmark: Bookmark, failedURL: String) {
        guard isConnected() else { return }
        let key = bookmark.id.uuidString.lowercased()

        guard bookmark.imageData == nil else { return }
        guard let pageURL = bookmark.url, !pageURL.isEmpty else { return }
        guard !attemptedIds.contains(key), !inFlightIds.contains(key) else { return }

        if let lastDeferred = lastDeferredAt[key], now().timeIntervalSince(lastDeferred) < retryCooldown {
            return
        }

        inFlightIds.insert(key)
        queue.append(RecoveryJob(bookmarkId: bookmark.id, failedURL: failedURL, bookmark: bookmark))
        drainQueue()
    }

    /// Runs recovery directly (used by unit tests for deterministic execution).
    func performRecoveryNow(for bookmark: Bookmark, failedURL: String) async {
        guard isConnected() else { return }
        let key = bookmark.id.uuidString.lowercased()
        guard bookmark.imageData == nil else { return }
        guard let pageURL = bookmark.url, !pageURL.isEmpty else { return }
        guard !attemptedIds.contains(key), !inFlightIds.contains(key) else { return }

        if let lastDeferred = lastDeferredAt[key], now().timeIntervalSince(lastDeferred) < retryCooldown {
            return
        }

        inFlightIds.insert(key)
        defer { inFlightIds.remove(key) }
        await performRecovery(RecoveryJob(bookmarkId: bookmark.id, failedURL: failedURL, bookmark: bookmark))
    }

    /// Strips a single verified-dead own-storage URL from a bookmark's `imageUrls`, leaving all other URLs untouched.
    func removeDeadOwnStorageURL(_ failedURL: String, from bookmark: Bookmark) {
        guard Self.isOwnStorageURL(failedURL), let current = bookmark.imageUrls else { return }
        let filtered = current.filter { $0 != failedURL }
        if filtered.count != current.count {
            bookmark.imageUrls = filtered.isEmpty ? nil : filtered
            bookmark.updatedAt = now()
        }
    }

    private func drainQueue() {
        while activeCount < maxConcurrent, !queue.isEmpty {
            let job = queue.removeFirst()
            activeCount += 1
            Task { [weak self] in
                guard let self else { return }
                await self.performRecovery(job)
                self.activeCount -= 1
                self.inFlightIds.remove(job.bookmarkId.uuidString.lowercased())
                self.drainQueue()
            }
        }
    }

    private func performRecovery(_ job: RecoveryJob) async {
        let key = job.bookmarkId.uuidString.lowercased()
        let bookmark = job.bookmark

        guard isConnected() else { return }
        guard bookmark.imageData == nil, let pageURL = bookmark.url, !pageURL.isEmpty else {
            return
        }

        guard let targetURL = URL(string: job.failedURL) else {
            lastDeferredAt[key] = now()
            return
        }

        // Only treat the URL as dead if the server explicitly returns 404 or 410.
        let statusCode = await statusChecker(targetURL)
        guard Self.isDeadHTTPStatus(statusCode) else {
            lastDeferredAt[key] = now()
            Logger.app.info("🖼️ [ImageRecovery] Skipping \(job.bookmarkId) (HTTP status: \(String(describing: statusCode)))")
            return
        }

        // Remove ONLY the verified-dead URL; leave all other URLs intact.
        let hadURLsBefore = bookmark.imageUrls
        removeDeadOwnStorageURL(job.failedURL, from: bookmark)
        let strippedDeadURL = bookmark.imageUrls != hadURLsBefore

        do {
            let imageURLs = try await extractor(pageURL)

            guard let firstImageURL = imageURLs.first else {
                if strippedDeadURL {
                    try? bookmark.modelContext?.save()
                }
                markAttempted(key)
                Logger.app.info("🖼️ [ImageRecovery] No image found for \(pageURL)")
                return
            }

            let data = try await imageDownloader(firstImageURL)

            bookmark.imageData = data
            bookmark.updatedAt = now()
            try? bookmark.modelContext?.save()
            markAttempted(key)

            Logger.app.info("✅ [ImageRecovery] Recovered image for bookmark \(job.bookmarkId)")
        } catch {
            if strippedDeadURL {
                try? bookmark.modelContext?.save()
            }
            lastDeferredAt[key] = now()
            Logger.app.warning("⚠️ [ImageRecovery] Failed for \(job.bookmarkId): \(error.localizedDescription)")
        }
    }

    private func markAttempted(_ key: String) {
        lastDeferredAt.removeValue(forKey: key)
        attemptedIds.insert(key)
        persistAttemptedIds()
    }

    private func persistAttemptedIds() {
        let capped = Array(attemptedIds.suffix(500))
        defaults.set(capped, forKey: attemptedKey)
    }
}
