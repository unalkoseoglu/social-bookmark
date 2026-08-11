import XCTest
@testable import Social_Bookmark

@MainActor
final class ReminderServiceTests: XCTestCase {
    func testDailyReviewSelectsOldestUnreadBookmarks() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let oldest = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let middle = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let newest = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!

        let result = DailyReviewSelector.select(from: [
            .init(id: newest, createdAt: now, isRead: false),
            .init(id: oldest, createdAt: now.addingTimeInterval(-200), isRead: false),
            .init(id: middle, createdAt: now.addingTimeInterval(-100), isRead: false)
        ], limit: 2)

        XCTAssertEqual(result, [oldest, middle])
    }

    func testDailyReviewExcludesReadBookmarks() {
        let readID = UUID()
        let unreadID = UUID()

        let result = DailyReviewSelector.select(from: [
            .init(id: readID, createdAt: .distantPast, isRead: true),
            .init(id: unreadID, createdAt: Date(), isRead: false)
        ])

        XCTAssertEqual(result, [unreadID])
    }

    func testDailyReviewHandlesZeroLimit() {
        let result = DailyReviewSelector.select(from: [
            .init(id: UUID(), createdAt: Date(), isRead: false)
        ], limit: 0)

        XCTAssertTrue(result.isEmpty)
    }

    func testBookmarkReminderRoundTrip() throws {
        let reminder = BookmarkReminder(
            bookmarkID: UUID(),
            fireDate: Date(timeIntervalSince1970: 2_000_000),
            createdAt: Date(timeIntervalSince1970: 1_000_000)
        )

        let data = try JSONEncoder().encode(reminder)
        let decoded = try JSONDecoder().decode(BookmarkReminder.self, from: data)

        XCTAssertEqual(decoded, reminder)
    }

    func testDailyReviewPreferenceRoundTrip() throws {
        let preference = DailyReviewPreference(isEnabled: true, hour: 8, minute: 45)

        let data = try JSONEncoder().encode(preference)
        let decoded = try JSONDecoder().decode(DailyReviewPreference.self, from: data)

        XCTAssertEqual(decoded, preference)
    }
}
