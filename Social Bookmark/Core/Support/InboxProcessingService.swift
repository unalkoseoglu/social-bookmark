import Foundation
import SwiftData
import OSLog

extension Notification.Name {
    static let inboxDidProcessBookmarks = Notification.Name("inboxDidProcessBookmarks")
    static let inboxPendingCountDidChange = Notification.Name("inboxPendingCountDidChange")
}

/// Service to process data saved in the App Group inbox by the Share Extension
final class InboxProcessingService {
    
    // MARK: - Constants
    
    private let appGroupId: String
    private let imageDirectory = "SharedImages"
    
    // Simple lock to prevent concurrent inbox processing across onAppear/scenePhase/Pro triggers
    private static let lock = NSLock()
    private static var isProcessing = false
    
    // MARK: - Properties
    
    private var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupId) ?? .standard
    }
    
    private let modelContext: ModelContext
    private let inboxStore: SharedInboxStore?
    private let usageLimitService: UsageLimitService
    private let isProOverride: Bool?
    private let shouldSync: Bool
    
    // MARK: - Initialization
    
    init(
        modelContext: ModelContext,
        appGroupId: String = APIConstants.appGroupId,
        inboxStore: SharedInboxStore? = nil,
        usageLimitService: UsageLimitService = .shared,
        isProOverride: Bool? = nil,
        shouldSync: Bool = true
    ) {
        self.modelContext = modelContext
        self.appGroupId = appGroupId
        self.inboxStore = inboxStore ?? SharedInboxStore(appGroupId: appGroupId)
        self.usageLimitService = usageLimitService
        self.isProOverride = isProOverride
        self.shouldSync = shouldSync
    }
    
    // MARK: - Public Methods

    static func pendingCount(appGroupId: String = APIConstants.appGroupId) -> Int {
        guard let inbox = SharedInboxStore(appGroupId: appGroupId) else { return 0 }
        return inbox.pending().count
    }
    
    /// Processes all pending payloads in the App Group inbox.
    /// Each payload is removed only after its bookmark was saved; a failed or limit-blocked one is kept.
    func processPendingPayloads() async {
        Self.lock.lock()
        guard !Self.isProcessing else {
            Self.lock.unlock()
            Logger.app.info("⏳ [Inbox] Skipping overlapping inbox run")
            return
        }
        Self.isProcessing = true
        Self.lock.unlock()

        defer {
            Self.lock.lock()
            Self.isProcessing = false
            Self.lock.unlock()
        }

        migrateLegacyInbox()

        guard let inbox = inboxStore else { return }
        let payloads = inbox.pending()
        guard !payloads.isEmpty else {
            NotificationCenter.default.post(name: .inboxPendingCountDidChange, object: nil)
            return
        }

        Logger.app.info("📥 [Inbox] Found \(payloads.count) pending inbox payload(s)")

        var savedAny = false
        for payload in payloads {
            if await processPayload(payload) {
                inbox.remove(payload)
                savedAny = true
            }
        }

        if savedAny {
            NotificationCenter.default.post(name: .inboxDidProcessBookmarks, object: nil)
        }
        NotificationCenter.default.post(name: .inboxPendingCountDidChange, object: nil)
        Logger.app.info("✅ [Inbox] Finished processing payloads")
    }

    // MARK: - Private Helpers

    /// Older builds kept the inbox as one array in App Group UserDefaults. Move those
    /// payloads into the file inbox once, so none is lost across the update.
    private func migrateLegacyInbox() {
        let key = SharedInboxStore.legacyDefaultsKey
        guard let data = defaults.data(forKey: key),
              let inbox = inboxStore else { return }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payloads = try? decoder.decode([SharedInboxPayload].self, from: data) else {
            Logger.app.error("❌ [Inbox] Legacy inbox could not be decoded; leaving it in place")
            return
        }

        do {
            for payload in payloads {
                try inbox.write(payload)
            }
            defaults.removeObject(forKey: key)
        } catch {
            Logger.app.error("❌ [Inbox] Legacy inbox migration failed: \(error.localizedDescription)")
        }
    }

    private func canAddBookmark() -> Bool {
        if let isProOverride {
            if isProOverride { return true }
            let count = (try? modelContext.fetchCount(FetchDescriptor<Bookmark>())) ?? 0
            return count < UsageLimitService.Limits.freeBookmarkLimit
        }
        return usageLimitService.canAddBookmark(context: modelContext)
    }

    /// Returns true when the payload is handled (saved, or empty and safe to drop).
    /// Returns false when the user is at the free limit or save fails, leaving the payload in the inbox.
    private func processPayload(_ payload: SharedInboxPayload) async -> Bool {
        let urlString = payload.urls.first ?? payload.texts.first ?? ""
        guard !urlString.isEmpty else { return true }

        guard canAddBookmark() else {
            Logger.app.info("🔒 [Inbox] Bookmark limit reached for free user; keeping payload in inbox: \(urlString)")
            return false
        }

        let resolvedTitle = {
            let trimmed = payload.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? urlString : trimmed
        }()

        let resolvedNote = {
            if let note = payload.note {
                return note.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return payload.texts.joined(separator: "\n")
        }()

        let resolvedTags = payload.tags?
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty } ?? []

        let resolvedSource: BookmarkSource = {
            if let raw = payload.source, let parsed = BookmarkSource(rawValue: raw) {
                return parsed
            }
            return .other
        }()
        
        let bookmark = Bookmark(
            title: resolvedTitle,
            url: urlString,
            note: resolvedNote,
            source: resolvedSource,
            categoryId: payload.categoryId,
            tags: resolvedTags
        )
        
        // Handle images if any
        if !payload.imageFileNames.isEmpty {
            var imagesData: [Data] = []
            for fileName in payload.imageFileNames {
                if let data = loadImageData(fileName: fileName) {
                    imagesData.append(data)
                }
            }
            
            if !imagesData.isEmpty {
                bookmark.imagesData = imagesData
                bookmark.imageData = imagesData.first
            }
        }
        
        // Insert and sync
        modelContext.insert(bookmark)
        
        do {
            try modelContext.save()
            Logger.app.info("✅ [Inbox] Saved bookmark from inbox: \(urlString)")
            
            // Trigger sync in background
            if shouldSync {
                Task {
                    do {
                        try await SyncService.shared.syncBookmark(bookmark)
                        Logger.app.info("✅ [Inbox] Synced inbox bookmark to cloud")
                    } catch {
                        Logger.app.error("❌ [Inbox] Cloud sync failed for inbox bookmark: \(error.localizedDescription)")
                    }
                }
            }
            return true
        } catch {
            modelContext.delete(bookmark)
            Logger.app.error("❌ [Inbox] Failed to save inbox bookmark: \(error.localizedDescription)")
            return false
        }
    }
    
    private func loadImageData(fileName: String) -> Data? {
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId) else {
            return nil
        }
        
        let fileURL = containerURL.appendingPathComponent(imageDirectory).appendingPathComponent(fileName)
        return try? Data(contentsOf: fileURL)
    }
}
