import Foundation

// MARK: - Durable deletion outbox

struct PendingDeletion: Codable, Equatable, Identifiable {
    enum EntityKind: String, Codable {
        case bookmark
        case category
    }

    let resourceID: UUID
    let entityKind: EntityKind
    let ownerID: UUID?
    let enqueuedAt: Date
    var attemptCount: Int
    var lastAttemptAt: Date?

    var id: String {
        "\(ownerID?.uuidString ?? "unowned"):\(entityKind.rawValue):\(resourceID.uuidString)"
    }
}

/// A small, synchronous and process-safe-enough outbox for deletion tombstones.
/// Payloads are tiny UUID records, so App Group UserDefaults is preferable to a
/// SwiftData schema change and is available to both the app and extensions.
final class PendingDeletionStore: @unchecked Sendable {
    static let shared = PendingDeletionStore()

    private let defaults: UserDefaults
    private let storageKey: String
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        defaults: UserDefaults = UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard,
        storageKey: String = "api_pending_deletions_v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
    }

    @discardableResult
    func enqueue(
        _ entityKind: PendingDeletion.EntityKind,
        resourceID: UUID,
        ownerID: UUID? = nil,
        at date: Date = Date()
    ) -> PendingDeletion {
        lock.lock()
        defer { lock.unlock() }

        let resolvedOwnerID = ownerID ?? cachedOwnerID
        var operations = readUnlocked()

        if let index = operations.firstIndex(where: {
            $0.entityKind == entityKind &&
            $0.resourceID == resourceID &&
            ($0.ownerID == resolvedOwnerID || $0.ownerID == nil)
        }) {
            if operations[index].ownerID == nil, resolvedOwnerID != nil {
                let existing = operations[index]
                operations[index] = PendingDeletion(
                    resourceID: existing.resourceID,
                    entityKind: existing.entityKind,
                    ownerID: resolvedOwnerID,
                    enqueuedAt: existing.enqueuedAt,
                    attemptCount: existing.attemptCount,
                    lastAttemptAt: existing.lastAttemptAt
                )
                writeUnlocked(operations)
            }
            return operations[index]
        }

        let operation = PendingDeletion(
            resourceID: resourceID,
            entityKind: entityKind,
            ownerID: resolvedOwnerID,
            enqueuedAt: date,
            attemptCount: 0,
            lastAttemptAt: nil
        )
        operations.append(operation)
        writeUnlocked(operations)
        return operation
    }

    func operations(ownerID: UUID) -> [PendingDeletion] {
        lock.lock()
        defer { lock.unlock() }
        return readUnlocked()
            .filter { $0.ownerID == ownerID || $0.ownerID == nil }
            .sorted { $0.enqueuedAt < $1.enqueuedAt }
    }

    func markAttempt(_ operation: PendingDeletion, at date: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        var operations = readUnlocked()
        guard let index = operations.firstIndex(where: { $0.id == operation.id }) else { return }
        operations[index].attemptCount += 1
        operations[index].lastAttemptAt = date
        writeUnlocked(operations)
    }

    func remove(_ operation: PendingDeletion) {
        lock.lock()
        defer { lock.unlock() }
        var operations = readUnlocked()
        operations.removeAll { $0.id == operation.id }
        writeUnlocked(operations)
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return readUnlocked().count
    }

    private var cachedOwnerID: UUID? {
        defaults.string(forKey: APIConstants.Keys.sessionLastUserId).flatMap(UUID.init(uuidString:))
    }

    private func readUnlocked() -> [PendingDeletion] {
        guard let data = defaults.data(forKey: storageKey),
              let operations = try? decoder.decode([PendingDeletion].self, from: data) else {
            return []
        }
        return operations
    }

    private func writeUnlocked(_ operations: [PendingDeletion]) {
        guard !operations.isEmpty else {
            defaults.removeObject(forKey: storageKey)
            return
        }
        guard let data = try? encoder.encode(operations) else { return }
        defaults.set(data, forKey: storageKey)
    }
}

/// Common response for list endpoints
struct CloudListResponse<T: Codable>: Codable {
    let data: [T]
}

/// Response from /sync/delta
struct DeltaSyncResponse: Codable {
    let updatedCategories: [CloudCategory]
    let updatedBookmarks: [CloudBookmark]
    let deletedIds: [String: [String]] // categories, bookmarks
    let currentServerTime: String
    
    enum CodingKeys: String, CodingKey {
        case updatedCategories = "updated_categories"
        case updatedBookmarks = "updated_bookmarks"
        case deletedIds = "deleted_ids"
        case currentServerTime = "current_server_time"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        updatedCategories = try Self.decodeList(CloudCategory.self, forKey: .updatedCategories, in: container)
        updatedBookmarks = try Self.decodeList(CloudBookmark.self, forKey: .updatedBookmarks, in: container)
        
        deletedIds = try container.decode([String: [String]].self, forKey: .deletedIds)
        currentServerTime = try container.decode(String.self, forKey: .currentServerTime)
    }

    /// Missing or null means "nothing changed". A list (or a PHP-style keyed object) is decoded;
    /// anything that fails to decode throws, so a sync never silently treats real changes as none
    /// and advances its timestamp past them.
    private static func decodeList<T: Decodable>(
        _ type: T.Type,
        forKey key: CodingKeys,
        in container: KeyedDecodingContainer<CodingKeys>
    ) throws -> [T] {
        guard container.contains(key), try !container.decodeNil(forKey: key) else { return [] }
        do {
            return try container.decode([T].self, forKey: key)
        } catch let arrayError {
            if let dict = try? container.decode([String: T].self, forKey: key) {
                return Array(dict.values)
            }
            throw arrayError
        }
    }
}

struct DeltaSyncRequest: Codable {
    let lastSyncTimestamp: String?
    let bookmarks: [CloudBookmark]?
    let categories: [CloudCategory]?
    
    enum CodingKeys: String, CodingKey {
        case lastSyncTimestamp = "last_sync_timestamp"
        case bookmarks, categories
    }
}

struct CloudCategory: Codable, Identifiable {
    let id: UUID
    var localId: UUID?
    var name: String
    var icon: String
    var color: String
    var order: Int
    var isEncrypted: Bool?
    var bookmarksCount: Int?
    var createdAt: String?
    var updatedAt: String?
    
    enum CodingKeys: String, CodingKey {
        case id, name, icon, color, order
        case localId = "local_id"
        case isEncrypted = "is_encrypted"
        case bookmarksCount = "bookmarks_count"
        case bookmarkCount = "bookmark_count"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        localId = try container.decodeIfPresent(UUID.self, forKey: .localId)
        name = try container.decode(String.self, forKey: .name)
        icon = try container.decode(String.self, forKey: .icon)
        color = try container.decode(String.self, forKey: .color)
        order = try container.decode(Int.self, forKey: .order)
        
        // Safe decoding for is_encrypted
        if let boolVal = try? container.decode(Bool.self, forKey: .isEncrypted) {
            isEncrypted = boolVal
        } else if let intVal = try? container.decode(Int.self, forKey: .isEncrypted) {
            isEncrypted = intVal == 1
        } else if let stringVal = try? container.decode(String.self, forKey: .isEncrypted) {
            isEncrypted = stringVal.lowercased() == "true" || stringVal == "1"
        } else {
            isEncrypted = false
        }
        
        // Try plural first, then singular
        bookmarksCount = try container.decodeIfPresent(Int.self, forKey: .bookmarksCount) ?? 
                         container.decodeIfPresent(Int.self, forKey: .bookmarkCount)
                         
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(localId, forKey: .localId)
        try container.encode(name, forKey: .name)
        try container.encode(icon, forKey: .icon)
        try container.encode(color, forKey: .color)
        try container.encode(order, forKey: .order)
        try container.encodeIfPresent(isEncrypted, forKey: .isEncrypted)
        try container.encodeIfPresent(bookmarksCount, forKey: .bookmarksCount)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

struct CloudBookmark: Codable, Identifiable {
    let id: UUID
    var localId: UUID?
    var categoryId: UUID?
    /// True when the server response carried a `category_id` key (even if null).
    /// A null value then means "uncategorized" and must clear the local category;
    /// a missing key means the server did not say anything about the category.
    var includesCategoryId: Bool = false
    var title: String
    var url: String?
    var note: String?
    var source: String
    var isRead: Bool
    var isFavorite: Bool
    var tags: [String]?
    var imageUrls: [String]?
    var fileUrl: String?
    var syncVersion: Int
    var isEncrypted: Bool?
    var linkedBookmarkIds: [String]?
    var createdAt: String?
    var updatedAt: String?
    
    enum CodingKeys: String, CodingKey {
        case id, title, url, note, source, tags
        case localId = "local_id"
        case categoryId = "category_id"
        case isRead = "is_read"
        case isFavorite = "is_favorite"
        case imageUrls = "image_urls"
        case fileUrl = "file_url"
        case syncVersion = "sync_version"
        case isEncrypted = "is_encrypted"
        case linkedBookmarkIds = "linked_bookmarks"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        localId = try container.decodeIfPresent(UUID.self, forKey: .localId)
        categoryId = try container.decodeIfPresent(UUID.self, forKey: .categoryId)
        includesCategoryId = container.contains(.categoryId)
        title = try container.decode(String.self, forKey: .title)
        url = try container.decodeIfPresent(String.self, forKey: .url)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        source = try container.decode(String.self, forKey: .source)
        
        // Safe decoding for isRead
        if let boolVal = try? container.decode(Bool.self, forKey: .isRead) {
            isRead = boolVal
        } else if let intVal = try? container.decode(Int.self, forKey: .isRead) {
            isRead = intVal == 1
        } else if let stringVal = try? container.decode(String.self, forKey: .isRead) {
            isRead = stringVal.lowercased() == "true" || stringVal == "1"
        } else {
            isRead = false
        }
        
        // Safe decoding for isFavorite
        if let boolVal = try? container.decode(Bool.self, forKey: .isFavorite) {
            isFavorite = boolVal
        } else if let intVal = try? container.decode(Int.self, forKey: .isFavorite) {
            isFavorite = intVal == 1
        } else if let stringVal = try? container.decode(String.self, forKey: .isFavorite) {
            isFavorite = stringVal.lowercased() == "true" || stringVal == "1"
        } else {
            isFavorite = false
        }
        
        tags = try container.decodeIfPresent([String].self, forKey: .tags)
        imageUrls = try container.decodeIfPresent([String].self, forKey: .imageUrls)
        fileUrl = try container.decodeIfPresent(String.self, forKey: .fileUrl)
        linkedBookmarkIds = try container.decodeIfPresent([String].self, forKey: .linkedBookmarkIds)
        syncVersion = try container.decode(Int.self, forKey: .syncVersion)
        
        // Safe decoding for isEncrypted
        if let boolVal = try? container.decode(Bool.self, forKey: .isEncrypted) {
            isEncrypted = boolVal
        } else if let intVal = try? container.decode(Int.self, forKey: .isEncrypted) {
            isEncrypted = intVal == 1
        } else if let stringVal = try? container.decode(String.self, forKey: .isEncrypted) {
            isEncrypted = stringVal.lowercased() == "true" || stringVal == "1"
        } else {
            isEncrypted = false
        }
        
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try container.decodeIfPresent(String.self, forKey: .updatedAt)
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(localId, forKey: .localId)
        try container.encodeIfPresent(categoryId, forKey: .categoryId)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encodeIfPresent(note, forKey: .note)
        try container.encode(source, forKey: .source)
        try container.encode(isRead, forKey: .isRead)
        try container.encode(isFavorite, forKey: .isFavorite)
        try container.encodeIfPresent(tags, forKey: .tags)
        try container.encodeIfPresent(imageUrls, forKey: .imageUrls)
        try container.encodeIfPresent(fileUrl, forKey: .fileUrl)
        try container.encodeIfPresent(linkedBookmarkIds, forKey: .linkedBookmarkIds)
        try container.encode(syncVersion, forKey: .syncVersion)
        try container.encodeIfPresent(isEncrypted, forKey: .isEncrypted)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(updatedAt, forKey: .updatedAt)
    }
}

// MARK: - Sync merge policy

/// Pure decision rules used by `SyncService`, kept free of SwiftData so they can be unit tested.
enum SyncMergePolicy {
    /// Upserts are sent in chunks so a large library never becomes one huge request.
    static let uploadBatchSize = 100

    /// A local record has unsent changes when it was modified after it was last in sync
    /// with the server. A record never confirmed in sync is treated as unsent.
    static func hasUnsentChanges(localUpdatedAt: Date, lastSyncedAt: Date?) -> Bool {
        guard let lastSyncedAt else { return true }
        return localUpdatedAt > lastSyncedAt
    }

    /// Decides whether a downloaded record may overwrite the local copy.
    /// The server wins unless the local copy has unsent changes that are at least as recent.
    static func shouldApplyCloud(
        localUpdatedAt: Date,
        cloudUpdatedAt: Date?,
        lastSyncedAt: Date?
    ) -> Bool {
        guard hasUnsentChanges(localUpdatedAt: localUpdatedAt, lastSyncedAt: lastSyncedAt) else {
            return true
        }
        guard let cloudUpdatedAt else { return false }
        return cloudUpdatedAt > localUpdatedAt
    }

    /// Server timestamps are clamped to the local clock. Otherwise a server clock running
    /// ahead would make every downloaded record look locally modified and upload it again.
    static func clampedCloudDate(_ date: Date?, now: Date = Date()) -> Date? {
        date.map { min($0, now) }
    }

    static func batches<T>(_ items: [T], size: Int = uploadBatchSize) -> [[T]] {
        guard size > 0, !items.isEmpty else { return items.isEmpty ? [] : [items] }
        return stride(from: 0, to: items.count, by: size).map {
            Array(items[$0..<min($0 + size, items.count)])
        }
    }
}

struct MediaUploadResponse: Codable {
    let url: String
    let diskPath: String
    
    enum CodingKeys: String, CodingKey {
        case url
        case diskPath = "disk_path"
    }
}

struct EmptyResponse: Codable {}

struct UserProfile: Codable, Identifiable {
    let id: UUID
    var email: String?
    var displayName: String
    var isAnonymous: Bool
    var isPro: Bool
    var lastSyncAt: Date?
    
    enum CodingKeys: String, CodingKey {
        case id, email
        case displayName = "display_name"
        case isAnonymous = "is_anonymous"
        case isPro = "is_pro"
        case lastSyncAt = "last_sync_at"
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        email = try container.decodeIfPresent(String.self, forKey: .email)
        displayName = try container.decode(String.self, forKey: .displayName)
        isAnonymous = try container.decodeIfPresent(Bool.self, forKey: .isAnonymous) ?? false
        isPro = try container.decodeIfPresent(Bool.self, forKey: .isPro) ?? false
        
        if let date = try? container.decodeIfPresent(Date.self, forKey: .lastSyncAt) {
            lastSyncAt = date
        } else if let dateString = try? container.decodeIfPresent(String.self, forKey: .lastSyncAt),
                  !dateString.isEmpty {
            let formatter = ISO8601DateFormatter()
            lastSyncAt = formatter.date(from: dateString)
        } else {
            lastSyncAt = nil
        }
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(email, forKey: .email)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(isAnonymous, forKey: .isAnonymous)
        try container.encode(isPro, forKey: .isPro)
        try container.encodeIfPresent(lastSyncAt, forKey: .lastSyncAt)
    }
}

extension UserProfile {
    var nameForDisplay: String { displayName }
    var initials: String {
        if displayName.hasPrefix("user_") {
            let suffix = displayName.dropFirst(5)
            if let firstChar = suffix.first {
                return "U\(firstChar)"
            }
        }
        return String(displayName.prefix(1)).uppercased()
    }
}
