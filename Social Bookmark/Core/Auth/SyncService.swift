import Foundation
import SwiftData
import Combine
import UIKit
import OSLog

/// Sync states
enum SyncState {
    case idle
    case syncing
    case uploading
    case downloading
    case error
    case offline
}

/// Synchronization Service
@MainActor
final class SyncService: ObservableObject {
    
    static let shared = SyncService()
    
    @Published private(set) var syncState: SyncState = .idle
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var pendingChangesCount: Int = 0
    @Published var syncError: String?
    /// True when the last sync stopped because this device lacks the account's encryption key.
    @Published private(set) var isMissingEncryptionKey = false
    
    private var modelContext: ModelContext?
    private let network = NetworkManager.shared
    private let pendingDeletionStore = PendingDeletionStore.shared
    private var cancellables = Set<AnyCancellable>()
    
    private var defaults: UserDefaults {
        UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
    }
    
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    
    private init() {
        pendingChangesCount = pendingDeletionStore.count
        Logger.sync.info("SyncService initialized")
        setupReachability()
        observeSessionExpiry()
    }

    private func observeSessionExpiry() {
        NotificationCenter.default.publisher(for: .authSessionExpired)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.syncError = String(localized: "sync.error.session_expired")
                self.syncState = .error
            }
            .store(in: &cancellables)
    }

    private func setupReachability() {
        NetworkMonitor.shared.$isConnected
            .sink { [weak self] isConnected in
                guard isConnected else { return }
                Task { [weak self] in
                    await self?.syncChanges()
                }
            }
            .store(in: &cancellables)
    }
    
    private func parseDate(_ dateString: String?) -> Date? {
        guard let dateString = dateString, !dateString.isEmpty else { return nil }
        
        // 1. Try ISO8601 with fractional seconds
        let isoFractional = ISO8601DateFormatter()
        isoFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFractional.date(from: dateString) {
            return date
        }
        
        // 2. Try standard ISO8601
        let isoStandard = ISO8601DateFormatter()
        if let date = isoStandard.date(from: dateString) {
            return date
        }
        
        // 3. Fallback for Laravel default: "yyyy-MM-dd HH:mm:ss"
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.date(from: dateString)
    }
    
    func configure(modelContext: ModelContext) {
        self.modelContext = modelContext
        refreshPendingChangesCount()
        Logger.sync.info("ModelContext configured")
    }
    
    // MARK: - Public Sync Methods
    
    func performFullSync() async {
        guard await canSync() else {
            Logger.sync.info("⚠️ [SYNC] Sync already in progress or cannot sync, skipping")
            return
        }

        syncState = .syncing
        syncError = nil
        await performFullSyncWithRetry(retryCount: 0)
    }

    private func performFullSyncWithRetry(retryCount: Int) async {
        do {
            Logger.sync.info("🔄 [SYNC] Starting full sync (Attempt \(retryCount + 1))...")
            syncState = .uploading
            try await flushPendingDeletions()

            syncState = .downloading
            try await downloadFromCloud()
            
            // Data consistency: fix orphaned bookmarks after download
            do {
                try await repairOrphanedBookmarks()
            } catch {
                Logger.sync.warning("⚠️ [SYNC] Orphan repair skipped: \(error.localizedDescription)")
            }
            
            syncState = .uploading
            try await uploadToCloud()
            
            // Temporary: Repair any local records that might be stuck as ciphertext
            Logger.sync.info("🛠️ [SYNC] Running local encryption repair...")
            do {
                try await repairLocalEncryption()
            } catch {
                Logger.sync.warning("⚠️ [SYNC] Local encryption repair skipped: \(error.localizedDescription)")
            }
            
            syncState = .idle
            isMissingEncryptionKey = false
            lastSyncDate = Date()
            Logger.sync.info("✅ [SYNC] Full sync complete - notifying UI")
            NotificationCenter.default.post(name: .syncDidComplete, object: nil)
        } catch {
            if (error as NSError).code == NSURLErrorCancelled {
                Logger.sync.info("⚠️ [SYNC] Sync task was cancelled")
                syncState = .idle
                return
            }
            
            Logger.sync.error("❌ [SYNC] Full sync failed: \(error)")
            
            if isRetryable(error) && retryCount < 3 {
                let delay = pow(2.0, Double(retryCount)) * 5.0 // 5, 10, 20 seconds
                Logger.sync.info("🔄 [SYNC] Retrying in \(delay) seconds...")
                syncState = .syncing // Keep it in syncing state
                
                do {
                    try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                } catch {
                    Logger.sync.info("⚠️ [SYNC] Retry wait was cancelled")
                    syncState = .idle
                    return
                }
                await performFullSyncWithRetry(retryCount: retryCount + 1)
            } else {
                if case EncryptionError.keyNotFound = error {
                    isMissingEncryptionKey = true
                }
                syncError = error.localizedDescription
                syncState = .error
                NotificationCenter.default.post(name: .syncDidFail, object: error)
            }
        }
    }

    /// Clears all local data AND sync progress, then re-downloads everything.
    func resetSync() async throws {
        Logger.sync.error("🚨 [SYNC] RESET SYNC REQUESTED! Clearing everything...")
        guard let context = modelContext else { return }
        
        syncState = .syncing

        do {
            // Prevent a previously deleted cloud record from being downloaded again.
            try await flushPendingDeletions()

            // 1. Clear last sync timestamp
            defaults.removeObject(forKey: APIConstants.Keys.lastSync)

            // 2. Clear local data
            try await clearLocalData(context: context)

            // 3. Perform fresh sync
            try await downloadFromCloud()

            syncState = .idle
            lastSyncDate = Date()
            Logger.sync.info("✅ [SYNC] Reset sync complete.")
            NotificationCenter.default.post(name: .syncDidComplete, object: nil)
        } catch {
            syncError = error.localizedDescription
            syncState = .error
            throw error
        }
    }
    
    func syncChanges() async {
        await performFullSync()
    }
    
    /// Forces a full sync by clearing last sync timestamp
    /// This will cause the server to return ALL bookmarks and categories
    func forceFullSync() async {
        Logger.sync.info("🔄 [SYNC] Force full sync requested - clearing last sync timestamp")
        
        // Clear last sync to force server to return ALL data
        defaults.removeObject(forKey: APIConstants.Keys.lastSync)
        
        // Perform full sync
        await performFullSync()
    }
    
    func downloadFromCloud() async throws {
        let user = await AuthService.shared.getCurrentUser()
        guard let context = modelContext,
              user != nil else {
            throw SyncError.notAuthenticated
        }
        Logger.sync.info("🔄 [SYNC] Downloading from cloud (sync/delta)")

        let since = defaults.string(forKey: APIConstants.Keys.lastSync)
        
        
        // Don't automatically clear local data - only do this via manual "Reset Sync" button
        // If backend returns empty data, we don't want to lose local data
        
        
        let requestBody = DeltaSyncRequest(
            lastSyncTimestamp: since,
            bookmarks: nil, // We'll handle outgoing changes in uploadToCloud for now, or we can integrate here
            categories: nil
        )
        
        let delta: DeltaSyncResponse = try await network.request(
            endpoint: APIConstants.Endpoints.syncDelta,
            method: "POST",
            body: try encoder.encode(requestBody)
        )
        
        Logger.sync.info("📥 [SYNC] Delta received: \(delta.updatedBookmarks.count) bookmarks, \(delta.updatedCategories.count) categories")
        
        do {
            try await processDeltaCategories(delta.updatedCategories, deletedIds: delta.deletedIds["categories"] ?? [], context: context)
            try await processDeltaBookmarks(delta.updatedBookmarks, deletedIds: delta.deletedIds["bookmarks"] ?? [], context: context)
            try context.save()
        } catch {
            // Never leave half of a delta applied (the timestamp is not advanced either).
            context.rollback()
            throw error
        }

        createEncryptionKeyIfSafe(isFullDownload: since == nil, delta: delta)
        
        // Final count verification
        do {
            let finalCount = try context.fetchCount(FetchDescriptor<Bookmark>())
            Logger.sync.info("📊 [SYNC] Local bookmark count after sync: \(finalCount)")
        } catch {
            Logger.sync.warning("⚠️ [SYNC] Final bookmark count could not be read: \(error.localizedDescription)")
        }
        
        // Update sync timestamp
        defaults.set(delta.currentServerTime, forKey: APIConstants.Keys.lastSync)
        
        Logger.sync.info("✅ [SYNC] Delta sync complete. New timestamp: \(delta.currentServerTime)")
    }
    
    /// A brand-new key is only created after a complete download that contained no
    /// encrypted record: then no other device can have a key this user's data depends on.
    /// Otherwise the device waits for the existing key (iCloud Keychain or manual import).
    private func createEncryptionKeyIfSafe(isFullDownload: Bool, delta: DeltaSyncResponse) {
        guard EncryptionService.shared.loadExistingKey() == nil, isFullDownload else { return }

        let serverHasEncryptedData =
            delta.updatedBookmarks.contains { $0.isEncrypted == true } ||
            delta.updatedCategories.contains { $0.isEncrypted == true }
        guard !serverHasEncryptedData else { return }

        do {
            _ = try EncryptionService.shared.getOrCreateKey()
            // Re-send everything once so records stored as plaintext become encrypted.
            markAllUnsent()
            Logger.sync.info("🔐 [SYNC] Created the first encryption key for this account")
        } catch {
            Logger.sync.error("❌ [SYNC] Could not create encryption key: \(error.localizedDescription)")
        }
    }

    /// Belirli bir kategoriye ait bookmarkları sunucudan çeker
    func fetchBookmarks(categoryId: UUID? = nil) async throws {
        var queryParams: [String: String] = [:]
        if let categoryId = categoryId {
            let idString = categoryId.uuidString.lowercased()
            queryParams["category_id"] = idString
            Logger.sync.logDebug("🌐 [SYNC] Fetching bookmarks for category: \(idString)")
        }
        
        Logger.sync.info("🌐 [SYNC] Calling GET \(APIConstants.Endpoints.bookmarks) with params: \(queryParams)")
        
        // Explicitly decode the response to avoid scope issues if CloudListResponse is flaky
        let response: [String: [CloudBookmark]] = try await network.request(
            endpoint: APIConstants.Endpoints.bookmarks,
            method: "GET",
            queryParameters: queryParams
        )
        
        let bookmarkData = response["data"] ?? []
        
        guard let context = modelContext else {
            Logger.sync.error("❌ ModelContext not configured in SyncService")
            return
        }
        
        do {
            try await processDeltaBookmarks(bookmarkData, deletedIds: [], context: context)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        
        // Refresh UI
        NotificationCenter.default.post(name: .syncDidComplete, object: nil)
        
       
    }
    
    func clearLocalData(context: ModelContext) async throws {
        // Delete all local categories
        let categoryDescriptor = FetchDescriptor<Category>()
        let categories = try context.fetch(categoryDescriptor)
        for category in categories {
            context.delete(category)
        }
        Logger.sync.info("🗑️ Cleared \(categories.count) local categories")
        
        // Delete all local bookmarks
        let bookmarkDescriptor = FetchDescriptor<Bookmark>()
        let bookmarks = try context.fetch(bookmarkDescriptor)
        for bookmark in bookmarks {
            context.delete(bookmark)
        }
        Logger.sync.info("🗑️ Cleared \(bookmarks.count) local bookmarks")
        
        try context.save()
    }
    
    /// Repairs local data by attempting to decrypt any ciphertext strings.
    /// Useful if initial sync happened while keychain was locked.
    func repairLocalEncryption() async throws {
        guard let context = modelContext else { return }
        
        // Only an existing key can repair anything; never create one here.
        guard EncryptionService.shared.loadExistingKey() != nil else {
            Logger.sync.info("ℹ️ [SYNC] No encryption key on this device, skipping repair")
            return
        }
        
        Logger.sync.info("🛠️ [SYNC] Starting local encryption repair...")
        
        var totalCategoryChanges = 0
        var totalBookmarkChanges = 0
        var pass = 1
        let maxPasses = 5
        
        while pass <= maxPasses {
            var passCategoryChanges = 0
            var passBookmarkChanges = 0
            
            // Repair Categories
            let categories = try context.fetch(FetchDescriptor<Category>())
        for category in categories {
            let originalName = category.name
            let decryptedName = EncryptionService.shared.decryptOptional(originalName) ?? originalName
            if decryptedName != originalName {
                Logger.sync.info("🔍 [REPAIR][Pass \(pass)] Fixed category: '\(originalName.prefix(10))...' -> '\(decryptedName.prefix(15))...'")
                category.name = decryptedName
                category.updatedAt = Date() // mark unsent so the repair reaches the server
                passCategoryChanges += 1
            }
        }
        
        // Repair Bookmarks
        let bookmarks = try context.fetch(FetchDescriptor<Bookmark>())
        for bookmark in bookmarks {
            var changed = false
            
            let originalTitle = bookmark.title
            let decryptedTitle = EncryptionService.shared.decryptOptional(originalTitle) ?? originalTitle
            if decryptedTitle != originalTitle {
                bookmark.title = decryptedTitle
                changed = true
            }
            
            if let originalUrl = bookmark.url {
                let decryptedUrl = EncryptionService.shared.decryptOptional(originalUrl) ?? originalUrl
                if decryptedUrl != originalUrl {
                    bookmark.url = decryptedUrl
                    changed = true
                }
            }
            
            if !bookmark.note.isEmpty {
                let originalNote = bookmark.note
                let decryptedNote = EncryptionService.shared.decryptOptional(originalNote) ?? originalNote
                if decryptedNote != originalNote {
                    Logger.sync.debug("🔍 [REPAIR][Pass \(pass)] Fixed note for bookmark: \(originalTitle.prefix(15))...")
                    bookmark.note = decryptedNote
                    changed = true
                }
            }
            
            // Repair Tags
            let originalTags = bookmark.tags
            let decryptedTags = originalTags.map { EncryptionService.shared.decryptOptional($0) ?? $0 }
            if decryptedTags != originalTags {
                Logger.sync.debug("🔍 [REPAIR][Pass \(pass)] Fixed tags for bookmark: \(originalTitle.prefix(15))...")
                bookmark.tags = decryptedTags
                changed = true
            }
            
            if decryptedTitle != originalTitle {
                Logger.sync.debug("🔍 [REPAIR][Pass \(pass)] Fixed title: '\(originalTitle.prefix(10))...' -> '\(decryptedTitle.prefix(15))...'")
            }
            
            if changed {
                bookmark.updatedAt = Date() // mark unsent so the repair reaches the server
                passBookmarkChanges += 1
            }
        }
        
        if passCategoryChanges == 0 && passBookmarkChanges == 0 {
            break
        }
        
        totalCategoryChanges += passCategoryChanges
        totalBookmarkChanges += passBookmarkChanges
        
        // Save intermediate pass
        try context.save()
        Logger.sync.info("📦 [REPAIR] Pass \(pass) complete. Fixed \(passCategoryChanges) categories, \(passBookmarkChanges) bookmarks.")
        pass += 1
    }
        
        if totalCategoryChanges > 0 || totalBookmarkChanges > 0 {
            Logger.sync.info("✅ [SYNC] Total repair complete. Fixed \(totalCategoryChanges) categories and \(totalBookmarkChanges) bookmarks in \(pass-1) passes.")
            
            // Fix backend by uploading the repaired data
            Logger.sync.info("📤 [SYNC] Repair complete, syncing fixed data back to cloud...")
            try await uploadToCloud()
            
            // Refresh UI
            await MainActor.run {
                NotificationCenter.default.post(name: .syncDidComplete, object: nil)
            }
        } else {
            Logger.sync.info("ℹ️ [SYNC] No encryption repair needed.")
        }
    }
    
    /// Repairs orphaned bookmarks whose categoryId points to a non-existent category.
    /// Sets their categoryId to nil so they appear in "Uncategorized".
    func repairOrphanedBookmarks() async throws {
        guard let context = modelContext else { return }
        
        let categories = try context.fetch(FetchDescriptor<Category>())
        let validCategoryIds = Set(categories.map { $0.id })
        
        let bookmarks = try context.fetch(FetchDescriptor<Bookmark>())
        var repairedCount = 0
        
        for bookmark in bookmarks {
            if let categoryId = bookmark.categoryId, !validCategoryIds.contains(categoryId) {
                Logger.sync.warning("🔧 [SYNC] Orphaned bookmark '\(bookmark.title)' pointed to missing category \(categoryId). Setting to nil.")
                bookmark.categoryId = nil
                bookmark.updatedAt = Date()
                repairedCount += 1
            }
        }
        
        if repairedCount > 0 {
            try context.save()
            Logger.sync.info("✅ [SYNC] Repaired \(repairedCount) orphaned bookmark(s).")
        } else {
            Logger.sync.info("ℹ️ [SYNC] No orphaned bookmarks found.")
        }
    }
    
    /// Schedules a full re-upload of all local records on the next sync
    /// (e.g. after recovering an expired anonymous session onto a new account).
    func scheduleFullReupload() {
        defaults.set(true, forKey: APIConstants.Keys.pendingFullReupload)
        defaults.removeObject(forKey: APIConstants.Keys.lastSync)
        Logger.sync.info("📤 [SYNC] Scheduled full re-upload for local records")
    }

    func uploadToCloud() async throws {
        let user = await AuthService.shared.getCurrentUser()
        guard let context = modelContext,
              user != nil else {
            throw SyncError.notAuthenticated
        }

        if defaults.bool(forKey: APIConstants.Keys.pendingFullReupload) {
            Logger.sync.info("📤 [SYNC] Pending full re-upload detected; marking all local records unsent")
            markAllUnsent()
            defaults.removeObject(forKey: APIConstants.Keys.pendingFullReupload)
        }

        // Captured before reading records, so edits made while uploading stay unsent.
        let uploadStartedAt = Date()

        let failedCategoryIds = await uploadCategories(context: context, syncedAt: uploadStartedAt)
        try await uploadBookmarks(context: context, syncedAt: uploadStartedAt, failedCategoryIds: failedCategoryIds)
        try context.save()
    }

    /// Every record becomes unsent, so the next upload sends all of them.
    private func markAllUnsent() {
        guard let context = modelContext else { return }
        (try? context.fetch(FetchDescriptor<Category>()))?.forEach { $0.lastSyncedAt = nil }
        (try? context.fetch(FetchDescriptor<Bookmark>()))?.forEach { $0.lastSyncedAt = nil }
        try? context.save()
    }

    /// Records the record behind a snapshot as in sync, unless it changed after `date`
    /// (that edit is then still unsent because `updatedAt > lastSyncedAt`).
    private func markBookmarkSynced(id: UUID, at date: Date) {
        guard let context = modelContext,
              let record = try? context.fetch(FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == id })).first
        else { return }
        record.lastSyncedAt = date
        try? context.save()
    }

    private func markCategorySynced(id: UUID, at date: Date) {
        guard let context = modelContext,
              let record = try? context.fetch(FetchDescriptor<Category>(predicate: #Predicate { $0.id == id })).first
        else { return }
        record.lastSyncedAt = date
        try? context.save()
    }
    
    func syncBookmark(_ bookmark: Bookmark, fileData: Data? = nil) async throws {
        Logger.sync.info("🔄 [SYNC] Attempting to sync bookmark: \(bookmark.title) (\(bookmark.id.uuidString))")
        
        guard await AuthService.shared.getCurrentUser() != nil else {
            Logger.sync.warning("⚠️ [SYNC] Bookmark sync failed: Not authenticated")
            throw SyncError.notAuthenticated
        }

        let startedAt = Date()
        let payload = try createBookmarkPayload(bookmark)
        let jsonPayload = try encoder.encode(["bookmarks": [payload]])
        let jsonString = String(data: jsonPayload, encoding: .utf8) ?? ""

        var filesToUpload: [NetworkManager.FileUpload] = []

        // Add multiple images if present
        if let imagesData = bookmark.imagesData, !imagesData.isEmpty {
            for (index, imageData) in imagesData.enumerated() {
                filesToUpload.append(.init(
                    data: imageData,
                    fileName: "image_\(bookmark.id.uuidString)_\(index).jpg",
                    mimeType: "image/jpeg",
                    fieldName: "images[]" // Array format for multiple images
                ))
            }
        } else if let singleImage = bookmark.imageData {
            filesToUpload.append(.init(
                data: singleImage,
                fileName: "image_\(bookmark.id.uuidString).jpg",
                mimeType: "image/jpeg",
                fieldName: "images[]"
            ))
        }

        // Add document if present
        if let data = fileData ?? bookmark.fileData, let fileName = bookmark.fileName {
            filesToUpload.append(.init(
                data: data,
                fileName: fileName,
                mimeType: "application/octet-stream",
                fieldName: "file"
            ))
        }

        let response: [String: AnyCodable]
        do {
            if !filesToUpload.isEmpty {
                // Multipart sync
                response = try await network.upload(
                    endpoint: APIConstants.Endpoints.bookmarksUpsert,
                    files: filesToUpload,
                    additionalFields: ["payload": jsonString]
                )
            } else {
                // Standard JSON sync
                response = try await network.request(
                    endpoint: APIConstants.Endpoints.bookmarksUpsert,
                    method: "POST",
                    body: jsonPayload
                )
            }
        } catch {
            Logger.sync.error("❌ [SYNC] Sync failed for bookmark \(bookmark.id): \(error.localizedDescription)")
            await MainActor.run {
                self.syncError = String(localized: "sync.error.bookmark_failed")
                NotificationCenter.default.post(name: .syncDidFail, object: error)
            }
            throw error
        }

        if let context = modelContext {
            let rekeyed = try applyBookmarkUpsertResponse(
                response,
                batch: [bookmark],
                syncedAt: startedAt,
                omitCategoryForIds: [],
                in: context
            )
            if let replacement = rekeyed.first {
                let retryPayload = try createBookmarkPayload(replacement)
                let retryJson = try encoder.encode(["bookmarks": [retryPayload]])
                let retryResponse: [String: AnyCodable] = try await network.request(
                    endpoint: APIConstants.Endpoints.bookmarksUpsert,
                    method: "POST",
                    body: retryJson
                )
                _ = try applyBookmarkUpsertResponse(
                    retryResponse,
                    batch: [replacement],
                    syncedAt: Date(),
                    omitCategoryForIds: [],
                    in: context
                )
                Logger.sync.info("✅ [SYNC] Rekeyed and synced bookmark: \(replacement.title) (\(replacement.id))")
                return
            }
        }

        markBookmarkSynced(id: bookmark.id, at: startedAt)
        Logger.sync.info("✅ [SYNC] Successfully synced bookmark: \(bookmark.title)")
    }
    
    func syncCategory(_ category: Category) async throws {
        Logger.sync.info("🔄 [SYNC] Attempting to sync category: \(category.name) (\(category.id.uuidString))")
        
        guard await AuthService.shared.getCurrentUser() != nil else {
            Logger.sync.warning("⚠️ [SYNC] Category sync failed: Not authenticated")
            throw SyncError.notAuthenticated
        }

        let startedAt = Date()
        let payload = try createCategoryPayload(category)
        let jsonContent = try encoder.encode(["categories": [payload]])
        
        do {
            let response: [String: AnyCodable] = try await network.request(
                endpoint: APIConstants.Endpoints.categoriesUpsert,
                method: "POST",
                body: jsonContent
            )
            if let context = modelContext {
                let result = try applyCategoryUpsertResponse(response, batch: [category], syncedAt: startedAt, in: context)
                if let replacement = result.rekeyed.first {
                    let retryPayload = try createCategoryPayload(replacement)
                    let retryJson = try encoder.encode(["categories": [retryPayload]])
                    let retryResponse: [String: AnyCodable] = try await network.request(
                        endpoint: APIConstants.Endpoints.categoriesUpsert,
                        method: "POST",
                        body: retryJson
                    )
                    _ = try applyCategoryUpsertResponse(retryResponse, batch: [replacement], syncedAt: Date(), in: context)
                    Logger.sync.info("✅ [SYNC] Rekeyed and synced category: \(replacement.name) (\(replacement.id))")
                    return
                }
            }
            markCategorySynced(id: category.id, at: startedAt)
            Logger.sync.info("✅ [SYNC] Successfully synced category: \(category.name)")
        } catch {
            Logger.sync.error("❌ [SYNC] Sync failed for category \(category.id): \(error.localizedDescription)")
            await MainActor.run {
                self.syncError = String(localized: "sync.error.category_failed")
                NotificationCenter.default.post(name: .syncDidFail, object: error)
            }
            throw error
        }
    }
    
    func deleteBookmark(id: UUID) async throws {
        Logger.sync.info("🗑️ [SYNC] Attempting to delete bookmark: \(id.uuidString)")

        let user = await AuthService.shared.getCurrentUser()
        let operation = pendingDeletionStore.enqueue(
            .bookmark,
            resourceID: id,
            ownerID: user?.id
        )
        refreshPendingChangesCount()

        guard AuthTokenStore.hasToken else {
            Logger.sync.warning("⚠️ [SYNC] Cannot delete bookmark: Not authenticated")
            throw SyncError.notAuthenticated
        }

        pendingDeletionStore.markAttempt(operation)
        do {
            try await performDeletionRequest(operation)
            pendingDeletionStore.remove(operation)
            refreshPendingChangesCount()
            Logger.sync.info("✅ [SYNC] Successfully deleted bookmark from cloud: \(id.uuidString)")
        } catch {
            if isAlreadyDeleted(error) {
                pendingDeletionStore.remove(operation)
                refreshPendingChangesCount()
                Logger.sync.info("✅ [SYNC] Bookmark was already absent from cloud: \(id.uuidString)")
                return
            }
            Logger.sync.error("❌ [SYNC] Cloud delete failed for bookmark \(id.uuidString): \(error.localizedDescription)")
            throw error
        }
    }
    
    func deleteCategory(id: UUID) async throws {
        Logger.sync.info("🗑️ [SYNC] Attempting to delete category: \(id.uuidString)")

        let user = await AuthService.shared.getCurrentUser()
        let operation = pendingDeletionStore.enqueue(
            .category,
            resourceID: id,
            ownerID: user?.id
        )
        refreshPendingChangesCount()

        guard AuthTokenStore.hasToken else {
            Logger.sync.warning("⚠️ [SYNC] Cannot delete category: Not authenticated")
            throw SyncError.notAuthenticated
        }

        pendingDeletionStore.markAttempt(operation)
        do {
            try await performDeletionRequest(operation)
            pendingDeletionStore.remove(operation)
            refreshPendingChangesCount()
            Logger.sync.info("✅ [SYNC] Successfully deleted category from cloud: \(id.uuidString)")
        } catch {
            if isAlreadyDeleted(error) {
                pendingDeletionStore.remove(operation)
                refreshPendingChangesCount()
                Logger.sync.info("✅ [SYNC] Category was already absent from cloud: \(id.uuidString)")
                return
            }
            Logger.sync.error("❌ [SYNC] Cloud delete failed for category \(id.uuidString): \(error.localizedDescription)")
            throw error
        }
    }

    /// Retries durable deletion tombstones before downloading server changes.
    /// This ordering prevents a failed offline deletion from being resurrected.
    private func flushPendingDeletions() async throws {
        guard pendingDeletionStore.count > 0 else {
            refreshPendingChangesCount()
            return
        }
        guard AuthTokenStore.hasToken,
              let user = await AuthService.shared.getCurrentUser() else {
            throw SyncError.notAuthenticated
        }

        let operations = pendingDeletionStore.operations(ownerID: user.id)
        guard !operations.isEmpty else {
            refreshPendingChangesCount()
            return
        }

        Logger.sync.info("🗑️ [SYNC] Retrying \(operations.count) pending deletion(s)")
        var firstError: Error?

        for operation in operations {
            pendingDeletionStore.markAttempt(operation)
            do {
                try await performDeletionRequest(operation)
                pendingDeletionStore.remove(operation)
            } catch {
                if isAlreadyDeleted(error) {
                    pendingDeletionStore.remove(operation)
                } else {
                    firstError = firstError ?? error
                    Logger.sync.error(
                        "❌ [SYNC] Pending \(operation.entityKind.rawValue) deletion failed: \(operation.resourceID.uuidString) — \(error.localizedDescription)"
                    )
                }
            }
        }

        refreshPendingChangesCount()
        if let firstError { throw firstError }
    }

    private func performDeletionRequest(_ operation: PendingDeletion) async throws {
        let baseEndpoint: String
        switch operation.entityKind {
        case .bookmark:
            baseEndpoint = APIConstants.Endpoints.bookmarks
        case .category:
            baseEndpoint = APIConstants.Endpoints.categories
        }

        let endpoint = "\(baseEndpoint)/\(operation.resourceID.uuidString.lowercased())"
        Logger.sync.debug("🌐 [SYNC] DELETE \(endpoint)")
        let _: EmptyResponse = try await network.request(endpoint: endpoint, method: "DELETE")
    }

    private func isAlreadyDeleted(_ error: Error) -> Bool {
        if let networkError = error as? NetworkError,
           case .unexpectedStatusCode(404) = networkError {
            return true
        }
        let message = error.localizedDescription.lowercased()
        return message.contains("404") ||
               message.contains("no query results") ||
               message.contains("not found")
    }

    private func refreshPendingChangesCount() {
        pendingChangesCount = pendingDeletionStore.count
    }
    
    // MARK: - Delta Processing
    
    private func processDeltaCategories(_ cloudCategories: [CloudCategory], deletedIds: [String], context: ModelContext) async throws {
        for id in deletedIds {
            if let uuid = UUID(uuidString: id) {
                let descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == uuid })
                if let local = try context.fetch(descriptor).first {
                    context.delete(local)
                }
            }
        }
        
        for encryptedCloud in cloudCategories {
            let cloud: CloudCategory
            do {
                cloud = try decrypted(encryptedCloud)
            } catch EncryptionError.decryptionFailed {
                Logger.sync.error("⏭️ [SYNC] Skipping category \(encryptedCloud.id): it does not open with this device's key")
                continue
            }
            let serverID = cloud.id
            let localID = cloud.localId
            
            // 1. Check if record with server ID already exists
            let serverDescriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == serverID })
            if let existing = try context.fetch(serverDescriptor).first {
                if shouldApplyCloud(local: existing.lastUpdated, lastSyncedAt: existing.lastSyncedAt, cloudUpdatedAt: cloud.updatedAt) {
                    updateCategory(existing, with: cloud)
                } else {
                    Logger.sync.info("⏭️ [SYNC] Keeping newer local category \(serverID); it will be uploaded")
                }
                continue
            }
            
            // 2. If not found by server ID, check if it exists by local ID
            if let localID = localID, localID != serverID {
                let localDescriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == localID })
                if let existingLocal = try context.fetch(localDescriptor).first {
                    Logger.sync.info("🆔 [SYNC] Promoting category identity (Delete/Insert): \(localID) -> \(serverID)")
                    
                    // Copy data to new record with Server ID
                    let promoted = Category(
                        id: serverID,
                        name: cloud.name,
                        icon: cloud.icon,
                        colorHex: cloud.color,
                        order: cloud.order
                    )
                    promoted.bookmarksCount = cloud.bookmarksCount
                    if let cloudCreated = parseDate(cloud.createdAt) {
                        promoted.createdAt = cloudCreated
                    } else {
                        promoted.createdAt = existingLocal.createdAt
                    }
                    if let cloudUpdated = SyncMergePolicy.clampedCloudDate(parseDate(cloud.updatedAt)) {
                        promoted.updatedAt = cloudUpdated
                    }
                    
                    // Delete old and insert new
                    context.delete(existingLocal)
                    promoted.lastSyncedAt = Date()
                    context.insert(promoted)
                    
                    // Update all bookmarks that were pointing to the old local ID
                    try updateRelationships(from: localID, to: serverID, in: context)
                    continue
                }
            }
            
            // 3. Fallback: Match by name (safeguard for missing local_id from server)
            let name = cloud.name
            let nameDescriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.name == name })
            if let existingByName = try context.fetch(nameDescriptor).first {
                 Logger.sync.info("🆔 [SYNC] Promoting category identity by name match: '\(name)' (\(existingByName.id) -> \(serverID))")
                 
                 let promoted = Category(
                     id: serverID,
                     name: name,
                     icon: cloud.icon,
                     colorHex: cloud.color,
                     order: cloud.order
                 )
                  promoted.bookmarksCount = cloud.bookmarksCount
                  if let cloudCreated = parseDate(cloud.createdAt) {
                      promoted.createdAt = cloudCreated
                  } else {
                      promoted.createdAt = existingByName.createdAt
                  }
                  if let cloudUpdated = SyncMergePolicy.clampedCloudDate(parseDate(cloud.updatedAt)) {
                      promoted.updatedAt = cloudUpdated
                  }
                 
                 let oldID = existingByName.id
                 context.delete(existingByName)
                 promoted.lastSyncedAt = Date()
                 context.insert(promoted)
                 
                 try updateRelationships(from: oldID, to: serverID, in: context)
                 continue
            }
            
            // 4. Not found by any means, create new
            let newCategory = Category(
                id: serverID,
                name: cloud.name,
                icon: cloud.icon,
                colorHex: cloud.color,
                order: cloud.order
            )
            newCategory.bookmarksCount = cloud.bookmarksCount
            if let cloudCreated = parseDate(cloud.createdAt) {
                newCategory.createdAt = cloudCreated
            }
            if let cloudUpdated = SyncMergePolicy.clampedCloudDate(parseDate(cloud.updatedAt)) {
                newCategory.updatedAt = cloudUpdated
            }
            
            newCategory.lastSyncedAt = Date()
            context.insert(newCategory)
        }
    }
    
    private func updateRelationships(from oldId: UUID, to newId: UUID, in context: ModelContext) throws {
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.categoryId == oldId })
        let bookmarks = try context.fetch(descriptor)
        for b in bookmarks {
            b.categoryId = newId
            b.updatedAt = Date() // Mark for upload to notify server of the link update
        }
        if !bookmarks.isEmpty {
            Logger.sync.info("🔗 [SYNC] Remapped \(bookmarks.count) bookmarks to new category ID: \(newId)")
        }
    }
    
    private func processDeltaBookmarks(_ cloudBookmarks: [CloudBookmark], deletedIds: [String], context: ModelContext) async throws {
        for id in deletedIds {
            if let uuid = UUID(uuidString: id) {
                let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == uuid })
                if let local = try context.fetch(descriptor).first {
                    context.delete(local)
                }
            }
        }
        
        for encryptedCloud in cloudBookmarks {
            let cloud: CloudBookmark
            do {
                cloud = try decrypted(encryptedCloud)
            } catch EncryptionError.decryptionFailed {
                Logger.sync.error("⏭️ [SYNC] Skipping bookmark \(encryptedCloud.id): it does not open with this device's key")
                continue
            }
            let serverID = cloud.id
            let localID = cloud.localId
            
            // 1. Check if record with server ID already exists
            let serverDescriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == serverID })
            if let existing = try context.fetch(serverDescriptor).first {
                if shouldApplyCloud(local: existing.lastUpdated, lastSyncedAt: existing.lastSyncedAt, cloudUpdatedAt: cloud.updatedAt) {
                    updateBookmark(existing, with: cloud)
                } else {
                    Logger.sync.info("⏭️ [SYNC] Keeping newer local bookmark \(serverID); it will be uploaded")
                }
                continue
            }
            
            // 2. If not found by server ID, check if it exists by local ID
            if let localID = localID, localID != serverID {
                let localDescriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == localID })
                if let existingLocal = try context.fetch(localDescriptor).first {
                    Logger.sync.info("🆔 [SYNC] Promoting bookmark identity (Delete/Insert): \(localID) -> \(serverID)")
                    
                    // Copy data to new record with Server ID
                    let promoted = Bookmark(
                        title: existingLocal.title,
                        url: existingLocal.url,
                        note: existingLocal.note,
                        source: existingLocal.source
                    )
                    promoted.id = serverID
                    promoted.createdAt = existingLocal.createdAt
                    copyLocalOnlyFields(from: existingLocal, to: promoted)

                    updateBookmark(promoted, with: cloud)
                    
                    // Delete old and insert new
                    context.delete(existingLocal)
                    context.insert(promoted)
                    continue
                }
            }
            
            // 3. Create new
            let newBookmark = Bookmark(
                title: cloud.title,
                url: cloud.url ?? "",
                note: cloud.note ?? "",
                source: BookmarkSource(rawValue: cloud.source) ?? .manual
            )
            newBookmark.id = serverID
            
            if let catID = cloud.categoryId {
                Logger.sync.debug("📝 [SYNC] Incoming bookmark '\(newBookmark.title)' belongs to category ID: \(catID)")
            }
            
            updateBookmark(newBookmark, with: cloud)
            context.insert(newBookmark)
        }
        
        Logger.sync.info("📝 [SYNC] Processed \(cloudBookmarks.count) cloud bookmarks.")
    }
    
    private func updateBookmark(_ bookmark: Bookmark, with cloud: CloudBookmark) {
        // `cloud` is already decrypted by `decrypted(_:)`.
        bookmark.title = cloud.title
        bookmark.url = cloud.url ?? ""
        bookmark.note = cloud.note ?? ""
        bookmark.isRead = cloud.isRead
        bookmark.isFavorite = cloud.isFavorite
        bookmark.imageUrls = cloud.imageUrls
        bookmark.fileURL = cloud.fileUrl
        
        if let tags = cloud.tags {
            bookmark.tags = tags
        }
        
        if let cloudCreated = parseDate(cloud.createdAt) {
            bookmark.createdAt = cloudCreated
        }
        if let cloudUpdated = SyncMergePolicy.clampedCloudDate(parseDate(cloud.updatedAt)) {
            bookmark.updatedAt = cloudUpdated
        }
        // A null category from the server means "uncategorized"; only a missing key is ignored.
        if cloud.includesCategoryId {
            bookmark.categoryId = cloud.categoryId
        }
        bookmark.lastSyncedAt = Date()

        Logger.sync.debug("📝 [SYNC] Updated bookmark: '\(bookmark.title)' (Favorite: \(cloud.isFavorite))")
    }
    
    // MARK: - Upsert Conflict Self-Heal

    enum UpsertItemOutcome: Equatable {
        case saved(id: UUID?)
        case conflict(id: UUID, code: String?)
        case error(id: UUID?)
    }

    /// Parses per-item outcomes from `/categories/upsert` or `/bookmarks/upsert` responses.
    func parseUpsertOutcomes(from response: [String: AnyCodable], key: String) -> [UpsertItemOutcome] {
        guard let rawItems = response[key]?.value as? [Any] else {
            return []
        }

        return rawItems.compactMap { rawItem -> UpsertItemOutcome? in
            guard let dict = rawItem as? [String: Any] else { return nil }
            let id = (dict["id"] as? String).flatMap { UUID(uuidString: $0) }
            if let status = dict["status"] as? String {
                if status == "conflict", let id {
                    let code = dict["code"] as? String
                    return .conflict(id: id, code: code)
                }
                if status == "error" {
                    return .error(id: id)
                }
            }
            return .saved(id: id)
        }
    }

    /// Replaces a conflicting category's UUID while preserving all linked bookmarks' `categoryId` references.
    @discardableResult
    func rekeyCategory(oldId: UUID, to newId: UUID = UUID(), in context: ModelContext) throws -> Category? {
        let descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == oldId })
        guard let existing = try context.fetch(descriptor).first else { return nil }

        let replacement = Category(
            id: newId,
            name: existing.name,
            icon: existing.icon,
            colorHex: existing.colorHex,
            order: existing.order
        )
        replacement.bookmarksCount = existing.bookmarksCount
        replacement.createdAt = existing.createdAt
        replacement.updatedAt = Date()
        replacement.lastSyncedAt = nil

        context.delete(existing)
        context.insert(replacement)
        try updateRelationships(from: oldId, to: newId, in: context)
        try context.save()

        Logger.sync.info("🆔 [SYNC] Rekeyed conflicting category \(oldId) -> \(newId)")
        return replacement
    }

    /// Replaces a conflicting bookmark's UUID while preserving all local and cloud fields.
    @discardableResult
    func rekeyBookmark(oldId: UUID, to newId: UUID = UUID(), in context: ModelContext) throws -> Bookmark? {
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.id == oldId })
        guard let existing = try context.fetch(descriptor).first else { return nil }

        let replacement = Bookmark(
            title: existing.title,
            url: existing.url,
            note: existing.note,
            source: existing.source,
            isRead: existing.isRead,
            isFavorite: existing.isFavorite,
            categoryId: existing.categoryId,
            tags: existing.tags,
            imageData: existing.imageData,
            imagesData: existing.imagesData,
            extractedText: existing.extractedText,
            imageUrls: existing.imageUrls,
            fileURL: existing.fileURL,
            fileName: existing.fileName,
            fileExtension: existing.fileExtension,
            fileSize: existing.fileSize,
            linkedBookmarkIds: existing.linkedBookmarkIds
        )
        replacement.id = newId
        replacement.createdAt = existing.createdAt
        replacement.updatedAt = Date()
        replacement.lastSyncedAt = nil
        copyLocalOnlyFields(from: existing, to: replacement)

        context.delete(existing)
        context.insert(replacement)
        try context.save()

        Logger.sync.info("🆔 [SYNC] Rekeyed conflicting bookmark \(oldId) -> \(newId)")
        return replacement
    }

    /// Processes a category upsert response: marks saved items synced, rekeys conflicts, and returns
    /// `(rekeyedForRetry, failedCategoryIds)`.
    @discardableResult
    func applyCategoryUpsertResponse(
        _ response: [String: AnyCodable],
        batch: [Category],
        syncedAt: Date,
        in context: ModelContext
    ) throws -> (rekeyed: [Category], failedIds: Set<UUID>) {
        let outcomes = parseUpsertOutcomes(from: response, key: "categories")
        guard !outcomes.isEmpty else {
            batch.forEach { $0.lastSyncedAt = syncedAt }
            return ([], [])
        }

        var batchById: [UUID: Category] = Dictionary(uniqueKeysWithValues: batch.map { ($0.id, $0) })
        var rekeyed: [Category] = []
        var failedIds: Set<UUID> = []

        for (index, outcome) in outcomes.enumerated() {
            switch outcome {
            case .saved(let id):
                if let id, let category = batchById.removeValue(forKey: id) {
                    category.lastSyncedAt = syncedAt
                } else if index < batch.count, batchById.removeValue(forKey: batch[index].id) != nil {
                    batch[index].lastSyncedAt = syncedAt
                }
            case .conflict(let id, _):
                batchById.removeValue(forKey: id)
                if let replacement = try rekeyCategory(oldId: id, in: context) {
                    rekeyed.append(replacement)
                } else {
                    failedIds.insert(id)
                }
            case .error(let id):
                if let id {
                    batchById.removeValue(forKey: id)
                    failedIds.insert(id)
                } else if index < batch.count {
                    let item = batch[index]
                    batchById.removeValue(forKey: item.id)
                    failedIds.insert(item.id)
                }
            }
        }

        return (rekeyed, failedIds)
    }

    /// Processes a bookmark upsert response: marks saved items synced, rekeys conflicts, and returns
    /// rekeyed bookmarks for immediate retry.
    @discardableResult
    func applyBookmarkUpsertResponse(
        _ response: [String: AnyCodable],
        batch: [Bookmark],
        syncedAt: Date,
        omitCategoryForIds: Set<UUID>,
        in context: ModelContext
    ) throws -> [Bookmark] {
        let outcomes = parseUpsertOutcomes(from: response, key: "bookmarks")
        guard !outcomes.isEmpty else {
            for bookmark in batch where !omitCategoryForIds.contains(bookmark.id) {
                bookmark.lastSyncedAt = syncedAt
            }
            return []
        }

        var rekeyed: [Bookmark] = []

        for (index, outcome) in outcomes.enumerated() {
            switch outcome {
            case .saved(let id):
                let target: Bookmark? = id.flatMap { targetId in batch.first(where: { $0.id == targetId }) }
                    ?? (index < batch.count ? batch[index] : nil)
                if let target, !omitCategoryForIds.contains(target.id) {
                    target.lastSyncedAt = syncedAt
                }
            case .conflict(let id, _):
                if let replacement = try rekeyBookmark(oldId: id, in: context) {
                    rekeyed.append(replacement)
                }
            case .error(let id):
                Logger.sync.warning("⚠️ [SYNC] Server reported per-item error for bookmark \(id?.uuidString ?? "unknown")")
            }
        }

        return rekeyed
    }

    // MARK: - Upload Helpers
    
    @discardableResult
    private func uploadCategories(context: ModelContext, syncedAt: Date) async -> Set<UUID> {
        let unsent: [Category]
        do {
            unsent = try context.fetch(FetchDescriptor<Category>()).filter {
                SyncMergePolicy.hasUnsentChanges(localUpdatedAt: $0.lastUpdated, lastSyncedAt: $0.lastSyncedAt)
            }
        } catch {
            Logger.sync.error("❌ [SYNC] Failed to fetch unsent categories: \(error.localizedDescription)")
            return []
        }
        guard !unsent.isEmpty else { return [] }
        Logger.sync.info("📤 [SYNC] Uploading \(unsent.count) changed categor(ies)")

        var failedIds: Set<UUID> = []

        for batch in SyncMergePolicy.batches(unsent) {
            let rekeyed = await sendCategoryBatch(batch, syncedAt: syncedAt, context: context, failedIds: &failedIds)
            if !rekeyed.isEmpty {
                var retryFailed: Set<UUID> = []
                let stillConflicting = await sendCategoryBatch(rekeyed, syncedAt: syncedAt, context: context, failedIds: &retryFailed)
                failedIds.formUnion(retryFailed)
                for cat in stillConflicting {
                    failedIds.insert(cat.id)
                }
            }
        }

        return failedIds
    }

    private func sendCategoryBatch(
        _ batch: [Category],
        syncedAt: Date,
        context: ModelContext,
        failedIds: inout Set<UUID>
    ) async -> [Category] {
        do {
            let payloads = try batch.map { try createCategoryPayload($0) }
            let response: [String: AnyCodable] = try await network.request(
                endpoint: APIConstants.Endpoints.categoriesUpsert,
                method: "POST",
                body: try encoder.encode(["categories": payloads])
            )
            let result = try applyCategoryUpsertResponse(response, batch: batch, syncedAt: syncedAt, in: context)
            failedIds.formUnion(result.failedIds)
            return result.rekeyed
        } catch {
            Logger.sync.error("❌ [SYNC] Categories upsert failed (continuing with bookmarks): \(error.localizedDescription)")
            batch.forEach { failedIds.insert($0.id) }
            return []
        }
    }

    private func uploadBookmarks(context: ModelContext, syncedAt: Date, failedCategoryIds: Set<UUID> = []) async throws {
        let unsent = try context.fetch(FetchDescriptor<Bookmark>()).filter {
            SyncMergePolicy.hasUnsentChanges(localUpdatedAt: $0.lastUpdated, lastSyncedAt: $0.lastSyncedAt)
        }
        guard !unsent.isEmpty else { return }
        Logger.sync.info("📤 [SYNC] Uploading \(unsent.count) changed bookmark(s)")

        for batch in SyncMergePolicy.batches(unsent) {
            let rekeyed = try await uploadBookmarkBatch(batch, syncedAt: syncedAt, failedCategoryIds: failedCategoryIds, context: context)
            if !rekeyed.isEmpty {
                _ = try await uploadBookmarkBatch(rekeyed, syncedAt: syncedAt, failedCategoryIds: failedCategoryIds, context: context)
            }
        }
    }

    @discardableResult
    private func uploadBookmarkBatch(
        _ bookmarks: [Bookmark],
        syncedAt: Date,
        failedCategoryIds: Set<UUID>,
        context: ModelContext
    ) async throws -> [Bookmark] {
        var payloads: [[String: AnyEncodable]] = []
        var omitCategoryForIds: Set<UUID> = []

        for bookmark in bookmarks {
            let shouldOmitCategory = bookmark.categoryId.map { failedCategoryIds.contains($0) } ?? false
            if shouldOmitCategory {
                omitCategoryForIds.insert(bookmark.id)
            }
            var payload = try createBookmarkPayload(bookmark, omitCategoryId: shouldOmitCategory)
            
            // Only try to upload if we have local image data and NO valid cloud URLs
            let hasValidCloudImages = bookmark.imageUrls?.contains { $0.starts(with: "http") } ?? false
            
            if let imageData = bookmark.imageData, !hasValidCloudImages {
                do {
                    let url = try await ImageUploadService.shared.uploadImage(UIImage(data: imageData) ?? UIImage(), for: bookmark.id)
                    payload["image_urls"] = AnyEncodable([url])
                    bookmark.imageUrls = [url]
                } catch {
                    Logger.sync.error("❌ [SYNC] Image upload failed for bookmark \(bookmark.id): \(error)")
                    // Continue without images rather than failing the whole batch, but keep the
                    // record unsent (newer than this upload) so the image is retried next sync.
                    bookmark.updatedAt = Date()
                }
            }
            payloads.append(payload)
        }

        do {
            let response: [String: AnyCodable] = try await network.request(
                endpoint: APIConstants.Endpoints.bookmarksUpsert,
                method: "POST",
                body: try encoder.encode(["bookmarks": payloads])
            )
            return try applyBookmarkUpsertResponse(
                response,
                batch: bookmarks,
                syncedAt: syncedAt,
                omitCategoryForIds: omitCategoryForIds,
                in: context
            )
        } catch {
            Logger.sync.error("❌ [SYNC] Bookmarks upsert failed: \(error)")
            return []
        }
    }

    // MARK: - Private Helpers
    
    private func canSync() async -> Bool {
        guard modelContext != nil else { return false }
        guard await AuthService.shared.getCurrentUser() != nil else { return false }
        guard NetworkMonitor.shared.isConnected else { return false }
        switch syncState {
        case .syncing, .uploading, .downloading:
            return false
        case .idle, .error, .offline:
            return true
        }
    }

    private func isRetryable(_ error: Error) -> Bool {
        if let networkError = error as? NetworkError {
            switch networkError {
            case .serverError, .unexpectedStatusCode:
                return true
            case .unauthorized, .forbidden, .invalidURL, .noData, .decodingError:
                return false
            }
        }
        
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            return true
        }
        
        return false
    }

    /// Decrypts one field.
    /// - Encrypted values need this device's key: without it `keyNotFound` is thrown so the
    ///   download stops instead of storing ciphertext as if it were the user's text.
    /// - A value that does not open with the key throws `decryptionFailed` (that record is skipped).
    /// - Values flagged as plaintext are still tried, to recover older records mislabelled
    ///   as unencrypted; on failure they are kept as they are.
    private func decryptIfNeeded(_ value: String, isEncrypted: Bool) throws -> String {
        guard !value.isEmpty else { return value }

        guard isEncrypted else {
            guard EncryptionService.shared.loadExistingKey() != nil else { return value }
            return EncryptionService.shared.decryptOptional(value) ?? value
        }

        guard EncryptionService.shared.loadExistingKey() != nil else {
            throw EncryptionError.keyNotFound
        }
        let result = EncryptionService.shared.decryptOptional(value) ?? value
        guard result != value else {
            Logger.sync.error("🔍 [SYNC] ❌ Expected encrypted value but decryption failed: '\(value.prefix(15))...'")
            throw EncryptionError.decryptionFailed
        }
        return result
    }

    /// Returns a plaintext copy of a downloaded bookmark (see `decryptIfNeeded`).
    private func decrypted(_ cloud: CloudBookmark) throws -> CloudBookmark {
        let isEncrypted = cloud.isEncrypted ?? false
        var copy = cloud
        copy.title = try decryptIfNeeded(cloud.title, isEncrypted: isEncrypted)
        copy.url = try cloud.url.map { try decryptIfNeeded($0, isEncrypted: isEncrypted) }
        copy.note = try cloud.note.map { try decryptIfNeeded($0, isEncrypted: isEncrypted) }
        copy.tags = try cloud.tags?.map { try decryptIfNeeded($0, isEncrypted: isEncrypted) }
        copy.isEncrypted = false
        return copy
    }

    /// Returns a plaintext copy of a downloaded category (see `decryptIfNeeded`).
    private func decrypted(_ cloud: CloudCategory) throws -> CloudCategory {
        var copy = cloud
        copy.name = try decryptIfNeeded(cloud.name, isEncrypted: cloud.isEncrypted ?? false)
        copy.isEncrypted = false
        return copy
    }

    private func updateCategory(_ category: Category, with cloud: CloudCategory) {
        category.name = cloud.name
        category.icon = cloud.icon
        category.colorHex = cloud.color
        category.order = cloud.order
        category.bookmarksCount = cloud.bookmarksCount
        if let cloudUpdated = SyncMergePolicy.clampedCloudDate(parseDate(cloud.updatedAt)) {
            category.updatedAt = cloudUpdated
        }
        category.lastSyncedAt = Date()
    }

    private func shouldApplyCloud(local: Date, lastSyncedAt: Date?, cloudUpdatedAt: String?) -> Bool {
        SyncMergePolicy.shouldApplyCloud(
            localUpdatedAt: local,
            cloudUpdatedAt: SyncMergePolicy.clampedCloudDate(parseDate(cloudUpdatedAt)),
            lastSyncedAt: lastSyncedAt
        )
    }

    /// Fields the server does not send back; they must survive an identity promotion.
    private func copyLocalOnlyFields(from source: Bookmark, to target: Bookmark) {
        target.imageData = source.imageData
        target.imagesData = source.imagesData
        target.extractedText = source.extractedText
        target.fileName = source.fileName
        target.fileExtension = source.fileExtension
        target.fileSize = source.fileSize
        target.linkedBookmarkIds = source.linkedBookmarkIds
        target.categoryId = source.categoryId
        target.tags = source.tags
        target.aiSummary = source.aiSummary
        target.aiKeyPoints = source.aiKeyPoints
        target.aiSuggestedTags = source.aiSuggestedTags
        target.aiSummaryGeneratedAt = source.aiSummaryGeneratedAt
    }
    
    private func encryptIfNeeded(_ value: String) throws -> String {
        // Only encrypt if encryption key is available
        guard EncryptionService.shared.loadExistingKey() != nil else { return value }
        guard !value.isEmpty else { return value }
        guard let encrypted = try EncryptionService.shared.encryptOptional(value) else {
            throw EncryptionError.encryptionFailed
        }
        return encrypted
    }

    func createBookmarkPayload(_ bookmark: Bookmark, omitCategoryId: Bool = false) throws -> [String: AnyEncodable] {
        // Check if encryption is enabled
        // Reads the Keychain if needed: the in-memory flag is false until something loads the key,
        // and uploads can run before that (e.g. the share inbox at launch).
        let shouldEncrypt = EncryptionService.shared.loadExistingKey() != nil
        
        var payload: [String: AnyEncodable] = [
            "id": AnyEncodable(bookmark.id.uuidString.lowercased()),
            "local_id": AnyEncodable(bookmark.id.uuidString.lowercased()),
            "title": AnyEncodable(try encryptIfNeeded(bookmark.title)),
            "source": AnyEncodable(bookmark.source.rawValue),
            "is_read": AnyEncodable(bookmark.isRead),
            "is_favorite": AnyEncodable(bookmark.isFavorite),
            "sync_version": AnyEncodable(0), // Default for new/updated
            "is_encrypted": AnyEncodable(shouldEncrypt),
            "created_at": AnyEncodable(bookmark.createdAt),
            "updated_at": AnyEncodable(bookmark.lastUpdated)
        ]

        if let url = bookmark.url, !url.isEmpty {
            payload["url"] = AnyEncodable(try encryptIfNeeded(url))
        }
        
        if !bookmark.note.isEmpty {
            payload["note"] = AnyEncodable(try encryptIfNeeded(bookmark.note))
        }
        
        if !bookmark.tags.isEmpty {
            let encryptedTags = try bookmark.tags.map { try encryptIfNeeded($0) }
            payload["tags"] = AnyEncodable(encryptedTags)
        }
        
        if let linkedIds = bookmark.linkedBookmarkIds, !linkedIds.isEmpty {
            payload["linked_bookmarks"] = AnyEncodable(linkedIds.map { $0.uuidString.lowercased() })
        }

        if !omitCategoryId, let categoryId = bookmark.categoryId {
            payload["category_id"] = AnyEncodable(categoryId.uuidString.lowercased())
        }
        
        if let imageUrls = bookmark.imageUrls, !imageUrls.isEmpty {
            payload["image_urls"] = AnyEncodable(imageUrls)
        }
        
        if let fileUrl = bookmark.fileURL {
            payload["file_url"] = AnyEncodable(fileUrl)
        }

        return payload
    }

    private func createCategoryPayload(_ category: Category) throws -> [String: AnyEncodable] {
        // Check if encryption is enabled
        // Reads the Keychain if needed: the in-memory flag is false until something loads the key,
        // and uploads can run before that (e.g. the share inbox at launch).
        let shouldEncrypt = EncryptionService.shared.loadExistingKey() != nil
        
        let payload: [String: AnyEncodable] = [
            "id": AnyEncodable(category.id.uuidString.lowercased()),
            "local_id": AnyEncodable(category.id.uuidString.lowercased()),
            "name": AnyEncodable(try encryptIfNeeded(category.name)),
            "icon": AnyEncodable(category.icon),
            "color": AnyEncodable(category.colorHex),
            "order": AnyEncodable(category.order),
            "is_encrypted": AnyEncodable(shouldEncrypt),
            "created_at": AnyEncodable(category.createdAt),
            "updated_at": AnyEncodable(category.lastUpdated)
        ]

        return payload
    }
}

// MARK: - Sync Errors
enum SyncError: LocalizedError {
    case notAuthenticated
    case networkError(String)
    
    var errorDescription: String? {
        switch self {
        case .notAuthenticated: return String(localized: "sync.error.not_authenticated")
        case .networkError(let msg): return msg
        }
    }
}

// MARK: - Notification Names
extension Notification.Name {
    static let syncDidComplete = Notification.Name("syncDidComplete")
    static let syncDidFail = Notification.Name("syncDidFail")
    static let bookmarksDidSync = Notification.Name("bookmarksDidSync")
    static let categoriesDidSync = Notification.Name("categoriesDidSync")
    static let localDataCleared = Notification.Name("localDataCleared")
    static let bookmarkDidUpdate = Notification.Name("bookmarkDidUpdate")
}
