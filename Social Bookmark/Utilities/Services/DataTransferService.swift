import Foundation
import SwiftData

struct BookmarkBackup: Codable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let exportedAt: Date
    let appVersion: String
    let categories: [CategoryRecord]
    let bookmarks: [BookmarkRecord]

    struct CategoryRecord: Codable {
        let id: UUID
        let name: String
        let icon: String
        let colorHex: String
        let order: Int
        let createdAt: Date
        let updatedAt: Date?
    }

    struct BookmarkRecord: Codable {
        let id: UUID
        let title: String
        let url: String?
        let note: String
        let source: BookmarkSource
        let createdAt: Date
        let updatedAt: Date?
        let isRead: Bool
        let isFavorite: Bool
        let categoryId: UUID?
        let tags: [String]
        let extractedText: String?
        let imageUrls: [String]?
        let fileURL: String?
        let fileName: String?
        let fileExtension: String?
        let fileSize: Int64?
        let linkedBookmarkIds: [UUID]?
        let aiSummary: String?
        let aiKeyPoints: [String]?
        let aiSuggestedTags: [String]?
        let aiSummaryGeneratedAt: Date?
    }
}

struct DataImportPreview: Identifiable {
    let id = UUID()
    let data: Data
    let totalBookmarks: Int
    let newBookmarks: Int
    let duplicateBookmarks: Int
    let totalCategories: Int
    let newCategories: Int
    let mergedCategories: Int
    let inboxFallbacks: Int
}

struct DataImportResult {
    let importedBookmarks: Int
    let importedCategories: Int
    let skippedBookmarks: Int
}

enum DataTransferError: LocalizedError, Equatable {
    case fileTooLarge
    case unsupportedVersion
    case invalidBackup
    case tooManyRecords
    case invalidRecord
    case unreadableFile

    var errorDescription: String? {
        switch self {
        case .fileTooLarge:
            return String(localized: "data_transfer.error.file_too_large")
        case .unsupportedVersion:
            return String(localized: "data_transfer.error.unsupported_version")
        case .invalidBackup:
            return String(localized: "data_transfer.error.invalid_backup")
        case .tooManyRecords:
            return String(localized: "data_transfer.error.too_many_records")
        case .invalidRecord:
            return String(localized: "data_transfer.error.invalid_record")
        case .unreadableFile:
            return String(localized: "data_transfer.error.unreadable_file")
        }
    }
}

@MainActor
final class DataTransferService {
    nonisolated static let maximumImportBytes = 100 * 1_024 * 1_024
    nonisolated static let maximumRecordCount = 50_000

    private let modelContext: ModelContext

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func makeJSONBackup(appVersion: String) throws -> Data {
        let categories = try modelContext.fetch(
            FetchDescriptor<Category>(sortBy: [SortDescriptor(\.order)])
        )
        let bookmarks = try modelContext.fetch(
            FetchDescriptor<Bookmark>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )

        let backup = BookmarkBackup(
            schemaVersion: BookmarkBackup.currentSchemaVersion,
            exportedAt: Date(),
            appVersion: appVersion,
            categories: categories.map {
                BookmarkBackup.CategoryRecord(
                    id: $0.id,
                    name: $0.name,
                    icon: $0.icon,
                    colorHex: $0.colorHex,
                    order: $0.order,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt
                )
            },
            bookmarks: bookmarks.map {
                BookmarkBackup.BookmarkRecord(
                    id: $0.id,
                    title: $0.title,
                    url: $0.url,
                    note: $0.note,
                    source: $0.source,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    isRead: $0.isRead,
                    isFavorite: $0.isFavorite,
                    categoryId: $0.categoryId,
                    tags: $0.tags,
                    extractedText: $0.extractedText,
                    imageUrls: $0.imageUrls,
                    fileURL: $0.fileURL,
                    fileName: $0.fileName,
                    fileExtension: $0.fileExtension,
                    fileSize: $0.fileSize,
                    linkedBookmarkIds: $0.linkedBookmarkIds,
                    aiSummary: $0.aiSummary,
                    aiKeyPoints: $0.aiKeyPoints,
                    aiSuggestedTags: $0.aiSuggestedTags,
                    aiSummaryGeneratedAt: $0.aiSummaryGeneratedAt
                )
            }
        )

        return try Self.encoder.encode(backup)
    }

    func makeCSVExport() throws -> Data {
        let categories = try modelContext.fetch(FetchDescriptor<Category>())
        let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let bookmarks = try modelContext.fetch(
            FetchDescriptor<Bookmark>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        )

        var rows = [[
            "id", "title", "url", "note", "source", "created_at", "updated_at",
            "is_read", "is_favorite", "category", "tags"
        ]]

        rows.append(contentsOf: bookmarks.map { bookmark in
            [
                bookmark.id.uuidString.lowercased(),
                bookmark.title,
                bookmark.url ?? "",
                bookmark.note,
                bookmark.source.rawValue,
                Self.iso8601.string(from: bookmark.createdAt),
                bookmark.updatedAt.map(Self.iso8601.string(from:)) ?? "",
                bookmark.isRead ? "true" : "false",
                bookmark.isFavorite ? "true" : "false",
                bookmark.categoryId.flatMap { categoryNames[$0] } ?? "",
                bookmark.tags.joined(separator: ",")
            ]
        })

        let csv = rows
            .map { $0.map(Self.escapeCSV).joined(separator: ",") }
            .joined(separator: "\r\n") + "\r\n"

        guard let data = csv.data(using: .utf8) else {
            throw DataTransferError.invalidRecord
        }
        return data
    }

    nonisolated static func loadImportData(from url: URL) throws -> Data {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }

        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true else { throw DataTransferError.unreadableFile }
            guard (values.fileSize ?? 0) <= maximumImportBytes else {
                throw DataTransferError.fileTooLarge
            }
            return try Data(contentsOf: url, options: [.mappedIfSafe])
        } catch let error as DataTransferError {
            throw error
        } catch {
            throw DataTransferError.unreadableFile
        }
    }

    func previewImport(data: Data) throws -> DataImportPreview {
        let backup = try Self.decodeAndValidate(data)
        let existingBookmarks = try modelContext.fetch(FetchDescriptor<Bookmark>())
        let existingCategories = try modelContext.fetch(FetchDescriptor<Category>())

        let existingBookmarkIDs = Set(existingBookmarks.map(\.id))
        let existingCategoryIDs = Set(existingCategories.map(\.id))
        let existingCategoryNames = Set(existingCategories.map { Self.normalizedName($0.name) })
        let incomingCategoryIDs = Set(backup.categories.map(\.id))

        let duplicateBookmarks = backup.bookmarks.lazy.filter {
            existingBookmarkIDs.contains($0.id)
        }.count
        var knownCategoryIDs = existingCategoryIDs
        var knownCategoryNames = existingCategoryNames
        var newCategories = 0
        var mergedCategories = 0
        for record in backup.categories {
            let normalizedName = Self.normalizedName(record.name)
            if knownCategoryIDs.contains(record.id) || knownCategoryNames.contains(normalizedName) {
                mergedCategories += 1
            } else {
                newCategories += 1
                knownCategoryIDs.insert(record.id)
                knownCategoryNames.insert(normalizedName)
            }
        }
        let inboxFallbacks = backup.bookmarks.lazy.filter { record in
            guard let categoryID = record.categoryId else { return false }
            return !existingCategoryIDs.contains(categoryID) && !incomingCategoryIDs.contains(categoryID)
        }.count

        return DataImportPreview(
            data: data,
            totalBookmarks: backup.bookmarks.count,
            newBookmarks: backup.bookmarks.count - duplicateBookmarks,
            duplicateBookmarks: duplicateBookmarks,
            totalCategories: backup.categories.count,
            newCategories: newCategories,
            mergedCategories: mergedCategories,
            inboxFallbacks: inboxFallbacks
        )
    }

    func importBackup(data: Data) throws -> DataImportResult {
        let backup = try Self.decodeAndValidate(data)
        let existingBookmarks = try modelContext.fetch(FetchDescriptor<Bookmark>())
        let existingCategories = try modelContext.fetch(FetchDescriptor<Category>())

        let existingBookmarkIDs = Set(existingBookmarks.map(\.id))
        var categoryIDs = Set(existingCategories.map(\.id))
        var categoryIDByName: [String: UUID] = [:]
        for category in existingCategories {
            categoryIDByName[Self.normalizedName(category.name), default: category.id] = category.id
        }
        var categoryAliases: [UUID: UUID] = [:]
        var plannedCategoryIDs = categoryIDs
        var plannedCategoryNames = Set(categoryIDByName.keys)
        var categoriesToInsertCount = 0
        for record in backup.categories {
            let normalizedName = Self.normalizedName(record.name)
            guard !plannedCategoryIDs.contains(record.id),
                  !plannedCategoryNames.contains(normalizedName) else { continue }
            plannedCategoryIDs.insert(record.id)
            plannedCategoryNames.insert(normalizedName)
            categoriesToInsertCount += 1
        }
        let bookmarksToInsert = backup.bookmarks.filter { !existingBookmarkIDs.contains($0.id) }

        try UsageLimitService.shared.validateImport(
            additionalBookmarks: bookmarksToInsert.count,
            additionalCategories: categoriesToInsertCount,
            context: modelContext
        )

        var importedCategoryCount = 0

        for record in backup.categories.sorted(by: { $0.order < $1.order }) {
            if categoryIDs.contains(record.id) {
                categoryAliases[record.id] = record.id
                continue
            }

            let normalizedName = Self.normalizedName(record.name)
            if let existingID = categoryIDByName[normalizedName] {
                categoryAliases[record.id] = existingID
                continue
            }

            let category = Category(
                id: record.id,
                name: record.name.trimmingCharacters(in: .whitespacesAndNewlines),
                icon: record.icon,
                colorHex: record.colorHex,
                order: record.order
            )
            category.createdAt = record.createdAt
            category.updatedAt = record.updatedAt
            modelContext.insert(category)
            categoryIDs.insert(record.id)
            categoryIDByName[normalizedName] = record.id
            categoryAliases[record.id] = record.id
            importedCategoryCount += 1
        }

        var importedBookmarkCount = 0
        var skippedBookmarkCount = 0

        for record in backup.bookmarks {
            guard !existingBookmarkIDs.contains(record.id) else {
                skippedBookmarkCount += 1
                continue
            }

            let resolvedCategoryID = Self.resolveCategoryID(
                record.categoryId,
                aliases: categoryAliases,
                availableCategoryIDs: categoryIDs
            )

            let bookmark = Bookmark(
                title: record.title.trimmingCharacters(in: .whitespacesAndNewlines),
                url: record.url,
                note: record.note,
                source: record.source,
                isRead: record.isRead,
                isFavorite: record.isFavorite,
                categoryId: resolvedCategoryID,
                tags: record.tags,
                extractedText: record.extractedText,
                imageUrls: record.imageUrls,
                fileURL: record.fileURL,
                fileName: record.fileName,
                fileExtension: record.fileExtension,
                fileSize: record.fileSize,
                linkedBookmarkIds: record.linkedBookmarkIds
            )
            bookmark.id = record.id
            bookmark.createdAt = record.createdAt
            bookmark.updatedAt = record.updatedAt
            bookmark.aiSummary = record.aiSummary
            bookmark.aiKeyPoints = record.aiKeyPoints
            bookmark.aiSuggestedTags = record.aiSuggestedTags
            bookmark.aiSummaryGeneratedAt = record.aiSummaryGeneratedAt
            modelContext.insert(bookmark)
            importedBookmarkCount += 1
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            throw error
        }

        return DataImportResult(
            importedBookmarks: importedBookmarkCount,
            importedCategories: importedCategoryCount,
            skippedBookmarks: skippedBookmarkCount
        )
    }

    static func decodeAndValidate(_ data: Data) throws -> BookmarkBackup {
        guard data.count <= maximumImportBytes else { throw DataTransferError.fileTooLarge }

        let backup: BookmarkBackup
        do {
            backup = try decoder.decode(BookmarkBackup.self, from: data)
        } catch {
            throw DataTransferError.invalidBackup
        }

        guard backup.schemaVersion == BookmarkBackup.currentSchemaVersion else {
            throw DataTransferError.unsupportedVersion
        }
        guard backup.bookmarks.count <= maximumRecordCount,
              backup.categories.count <= maximumRecordCount else {
            throw DataTransferError.tooManyRecords
        }

        let categoryIDs = backup.categories.map(\.id)
        let bookmarkIDs = backup.bookmarks.map(\.id)
        guard Set(categoryIDs).count == categoryIDs.count,
              Set(bookmarkIDs).count == bookmarkIDs.count,
              backup.categories.allSatisfy(Self.isValidCategory),
              backup.bookmarks.allSatisfy(Self.isValidBookmark) else {
            throw DataTransferError.invalidRecord
        }

        return backup
    }

    static func escapeCSV(_ value: String) -> String {
        guard value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") else {
            return value
        }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    static func resolveCategoryID(
        _ importedID: UUID?,
        aliases: [UUID: UUID],
        availableCategoryIDs: Set<UUID>
    ) -> UUID? {
        guard let importedID else { return nil }
        if let alias = aliases[importedID] { return alias }
        return availableCategoryIDs.contains(importedID) ? importedID : nil
    }

    private static func normalizedName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func isValidCategory(_ record: BookmarkBackup.CategoryRecord) -> Bool {
        let name = record.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 200 && record.icon.count <= 100 && record.colorHex.count <= 20
    }

    private static func isValidBookmark(_ record: BookmarkBackup.BookmarkRecord) -> Bool {
        let title = record.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && title.count <= 10_000 && record.note.count <= 1_000_000 && record.tags.count <= 1_000
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
