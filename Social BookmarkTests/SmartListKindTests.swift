import XCTest
@testable import Social_Bookmark

final class SmartListKindTests: XCTestCase {
    private let referenceDate = Date(timeIntervalSince1970: 2_000_000_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testInboxOnlyContainsUncategorizedBookmarks() {
        let inboxBookmark = Bookmark(title: "Inbox")
        let categorizedBookmark = Bookmark(title: "Categorized", categoryId: UUID())

        XCTAssertTrue(SmartListKind.inbox.matches(inboxBookmark))
        XCTAssertFalse(SmartListKind.inbox.matches(categorizedBookmark))
    }

    func testUnreadAndFavoritesUseIndependentFlags() {
        let bookmark = Bookmark(title: "Test", isRead: false, isFavorite: true)

        XCTAssertTrue(SmartListKind.unread.matches(bookmark))
        XCTAssertTrue(SmartListKind.favorites.matches(bookmark))

        bookmark.isRead = true
        bookmark.isFavorite = false

        XCTAssertFalse(SmartListKind.unread.matches(bookmark))
        XCTAssertFalse(SmartListKind.favorites.matches(bookmark))
    }

    func testRecentIncludesSevenDayBoundaryAndRejectsFutureBookmarks() throws {
        let boundary = Bookmark(title: "Boundary")
        boundary.createdAt = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -7, to: referenceDate)
        )

        let future = Bookmark(title: "Future")
        future.createdAt = try XCTUnwrap(
            calendar.date(byAdding: .second, value: 1, to: referenceDate)
        )

        XCTAssertTrue(
            SmartListKind.recent.matches(
                boundary,
                referenceDate: referenceDate,
                calendar: calendar
            )
        )
        XCTAssertFalse(
            SmartListKind.recent.matches(
                future,
                referenceDate: referenceDate,
                calendar: calendar
            )
        )
    }

    func testNeglectedRequiresUnreadAndOlderThanThirtyDays() throws {
        let olderUnread = Bookmark(title: "Older unread")
        olderUnread.createdAt = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -31, to: referenceDate)
        )

        let boundaryUnread = Bookmark(title: "Boundary unread")
        boundaryUnread.createdAt = try XCTUnwrap(
            calendar.date(byAdding: .day, value: -30, to: referenceDate)
        )

        let olderRead = Bookmark(title: "Older read", isRead: true)
        olderRead.createdAt = olderUnread.createdAt

        XCTAssertTrue(
            SmartListKind.neglected.matches(
                olderUnread,
                referenceDate: referenceDate,
                calendar: calendar
            )
        )
        XCTAssertFalse(
            SmartListKind.neglected.matches(
                boundaryUnread,
                referenceDate: referenceDate,
                calendar: calendar
            )
        )
        XCTAssertFalse(
            SmartListKind.neglected.matches(
                olderRead,
                referenceDate: referenceDate,
                calendar: calendar
            )
        )
    }
}
