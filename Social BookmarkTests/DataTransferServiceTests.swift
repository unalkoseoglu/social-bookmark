import XCTest
@testable import Social_Bookmark

@MainActor
final class DataTransferServiceTests: XCTestCase {
    func testBackupRoundTripPreservesPortableFields() throws {
        let categoryID = UUID()
        let bookmarkID = UUID()
        let backup = makeBackup(
            categories: [makeCategory(id: categoryID)],
            bookmarks: [makeBookmark(id: bookmarkID, categoryID: categoryID)]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(backup)
        let decoded = try DataTransferService.decodeAndValidate(data)

        XCTAssertEqual(decoded.schemaVersion, BookmarkBackup.currentSchemaVersion)
        XCTAssertEqual(decoded.categories.first?.id, categoryID)
        XCTAssertEqual(decoded.bookmarks.first?.id, bookmarkID)
        XCTAssertEqual(decoded.bookmarks.first?.categoryId, categoryID)
        XCTAssertEqual(decoded.bookmarks.first?.tags, ["swift", "ios"])
        XCTAssertEqual(decoded.bookmarks.first?.aiSummary, "Summary")
    }

    func testUnsupportedSchemaVersionIsRejected() throws {
        let backup = BookmarkBackup(
            schemaVersion: BookmarkBackup.currentSchemaVersion + 1,
            exportedAt: Date(),
            appVersion: "1.0",
            categories: [],
            bookmarks: []
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        XCTAssertThrowsError(try DataTransferService.decodeAndValidate(encoder.encode(backup))) { error in
            XCTAssertEqual(error as? DataTransferError, .unsupportedVersion)
        }
    }

    func testDuplicateRecordIDsAreRejected() throws {
        let duplicateID = UUID()
        let backup = makeBackup(
            categories: [],
            bookmarks: [
                makeBookmark(id: duplicateID),
                makeBookmark(id: duplicateID)
            ]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        XCTAssertThrowsError(try DataTransferService.decodeAndValidate(encoder.encode(backup))) { error in
            XCTAssertEqual(error as? DataTransferError, .invalidRecord)
        }
    }

    func testCSVEscapingHandlesCommasQuotesAndNewlines() {
        XCTAssertEqual(DataTransferService.escapeCSV("plain"), "plain")
        XCTAssertEqual(DataTransferService.escapeCSV("a,b"), "\"a,b\"")
        XCTAssertEqual(DataTransferService.escapeCSV("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(DataTransferService.escapeCSV("line\nbreak"), "\"line\nbreak\"")
    }

    func testCategoryResolutionMergesAliasesAndFallsBackToInbox() {
        let importedID = UUID()
        let existingID = UUID()

        XCTAssertEqual(
            DataTransferService.resolveCategoryID(
                importedID,
                aliases: [importedID: existingID],
                availableCategoryIDs: []
            ),
            existingID
        )
        XCTAssertNil(
            DataTransferService.resolveCategoryID(
                UUID(),
                aliases: [:],
                availableCategoryIDs: [existingID]
            )
        )
        XCTAssertNil(
            DataTransferService.resolveCategoryID(
                nil,
                aliases: [:],
                availableCategoryIDs: [existingID]
            )
        )
    }

    private func makeBackup(
        categories: [BookmarkBackup.CategoryRecord],
        bookmarks: [BookmarkBackup.BookmarkRecord]
    ) -> BookmarkBackup {
        BookmarkBackup(
            schemaVersion: BookmarkBackup.currentSchemaVersion,
            exportedAt: Date(timeIntervalSince1970: 2_000_000_000),
            appVersion: "1.0.5",
            categories: categories,
            bookmarks: bookmarks
        )
    }

    private func makeCategory(id: UUID) -> BookmarkBackup.CategoryRecord {
        BookmarkBackup.CategoryRecord(
            id: id,
            name: "Research",
            icon: "folder.fill",
            colorHex: "#007AFF",
            order: 0,
            createdAt: Date(timeIntervalSince1970: 1_900_000_000),
            updatedAt: nil
        )
    }

    private func makeBookmark(
        id: UUID,
        categoryID: UUID? = nil
    ) -> BookmarkBackup.BookmarkRecord {
        BookmarkBackup.BookmarkRecord(
            id: id,
            title: "Swift, CSV & JSON",
            url: "https://example.com/article",
            note: "A note",
            source: .article,
            createdAt: Date(timeIntervalSince1970: 1_900_000_100),
            updatedAt: nil,
            isRead: false,
            isFavorite: true,
            categoryId: categoryID,
            tags: ["swift", "ios"],
            extractedText: "Extracted",
            imageUrls: ["images/example.jpg"],
            fileURL: nil,
            fileName: nil,
            fileExtension: nil,
            fileSize: nil,
            linkedBookmarkIds: [],
            aiSummary: "Summary",
            aiKeyPoints: ["Point"],
            aiSuggestedTags: ["mobile"],
            aiSummaryGeneratedAt: Date(timeIntervalSince1970: 1_900_000_200)
        )
    }
}
