import Foundation
import SwiftData
import OSLog

/// Recovers missing/404 remote bookmark images by re-extracting metadata from `bookmark.url`.
/// - Attempts at most once per bookmark (tracked across launches).
/// - Limits concurrency to at most 2 simultaneous extractions so scrolling lists never flood the network.
@MainActor
final class MissingImageRecoveryService {
    static let shared = MissingImageRecoveryService()

    private let maxConcurrent = 2
    private let attemptedKey = "missing_image_recovery_attempted_ids_v1"

    private var attemptedIds: Set<String>
    private var inFlightIds: Set<String> = []
    private var queue: [RecoveryJob] = []
    private var activeCount = 0
    private var modelContext: ModelContext?

    private struct RecoveryJob {
        let bookmarkId: UUID
        let failedURL: String
        let bookmark: Bookmark
    }

    private var defaults: UserDefaults {
        UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
    }

    private init() {
        let saved = UserDefaults(suiteName: APIConstants.appGroupId)?.stringArray(forKey: "missing_image_recovery_attempted_ids_v1") ?? []
        self.attemptedIds = Set(saved)
    }

    func configure(modelContext: ModelContext) {
        self.modelContext = modelContext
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

    /// Schedules a single best-effort recovery attempt for a bookmark whose remote image failed to load.
    func scheduleRecoveryIfNeeded(for bookmark: Bookmark, failedURL: String) {
        let key = bookmark.id.uuidString.lowercased()

        guard bookmark.imageData == nil else { return }
        guard let pageURL = bookmark.url, !pageURL.isEmpty else { return }
        guard !attemptedIds.contains(key), !inFlightIds.contains(key) else { return }

        attemptedIds.insert(key)
        inFlightIds.insert(key)
        persistAttemptedIds()

        queue.append(RecoveryJob(bookmarkId: bookmark.id, failedURL: failedURL, bookmark: bookmark))
        drainQueue()
    }

    /// Testing / direct helper: strips a dead own-storage URL from a bookmark's `imageUrls`.
    func removeDeadOwnStorageURL(_ failedURL: String, from bookmark: Bookmark) {
        guard Self.isOwnStorageURL(failedURL), let current = bookmark.imageUrls else { return }
        let filtered = current.filter { $0 != failedURL }
        if filtered.count != current.count {
            bookmark.imageUrls = filtered.isEmpty ? nil : filtered
            bookmark.updatedAt = Date()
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
        let bookmark = job.bookmark
        guard bookmark.imageData == nil, let pageURL = bookmark.url, !pageURL.isEmpty else {
            return
        }

        // Remove dead 404 URL pointing to our own storage so sync won't keep serving it.
        removeDeadOwnStorageURL(job.failedURL, from: bookmark)

        do {
            let extracted = try await Task.detached(priority: .utility) {
                try await BookmarkExtractionService.shared.extract(from: pageURL)
            }.value

            guard let firstImageURL = extracted.imageURLs.first else {
                Logger.app.info("🖼️ [ImageRecovery] No image found for \(pageURL)")
                return
            }

            let data = try await Task.detached(priority: .utility) {
                try await ImageProcessingService.shared.downloadAndProcessImage(from: firstImageURL.absoluteString)
            }.value

            bookmark.imageData = data
            if let existing = bookmark.imageUrls, !existing.isEmpty {
                // Keep non-dead URLs; if empty after stripping dead URL, leave nil so sync re-uploads imageData.
                let cleaned = existing.filter { !Self.isOwnStorageURL($0) }
                bookmark.imageUrls = cleaned.isEmpty ? nil : cleaned
            }
            bookmark.updatedAt = Date()
            try? bookmark.modelContext?.save()

            Logger.app.info("✅ [ImageRecovery] Recovered image for bookmark \(job.bookmarkId)")
        } catch {
            Logger.app.warning("⚠️ [ImageRecovery] Failed for \(job.bookmarkId): \(error.localizedDescription)")
        }
    }

    private func persistAttemptedIds() {
        let capped = Array(attemptedIds.suffix(500))
        defaults.set(capped, forKey: attemptedKey)
    }
}
