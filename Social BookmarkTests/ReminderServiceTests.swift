import UserNotifications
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

    // MARK: - Scheduling

    private final class FakeScheduler: NotificationScheduling {
        var status: UNAuthorizationStatus = .authorized
        var grants = true
        var requests: [String: UNNotificationRequest] = [:]

        func authorizationStatus() async -> UNAuthorizationStatus { status }
        func requestPermission() async throws -> Bool {
            status = grants ? .authorized : .denied
            return grants
        }
        func schedule(_ request: UNNotificationRequest) async throws { requests[request.identifier] = request }
        func pendingIdentifiers() async -> [String] { Array(requests.keys) }
        func removePending(_ identifiers: [String]) { identifiers.forEach { requests[$0] = nil } }
        func removeAll() { requests = [:] }

        var daily: [UNNotificationRequest] { requests.values.filter { $0.identifier.hasPrefix("daily-review") } }
    }

    private func makeService(_ scheduler: FakeScheduler, name: String = #function) -> ReminderService {
        let suite = "ReminderServiceTests.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        return ReminderService(scheduler: scheduler, defaults: UserDefaults(suiteName: suite)!)
    }

    private func item(_ title: String, isRead: Bool = false) -> NotificationPlanner.Item {
        .init(id: UUID(), title: title, createdAt: Date().addingTimeInterval(-86_400), isRead: isRead)
    }

    func testDailyReviewFollowsContentAndReplacesOldRepeatingRequest() async throws {
        let scheduler = FakeScheduler()
        scheduler.requests["daily-review"] = UNNotificationRequest(identifier: "daily-review", content: .init(), trigger: nil)
        let service = makeService(scheduler)
        try await service.updateDailyReview(isEnabled: true, time: Date())
        XCTAssertNotNil(scheduler.requests["daily-review"], "Nothing is touched before the bookmarks are known")

        service.updateContent([item("Secret title")])
        await service.applyPlan()
        XCTAssertNil(scheduler.requests["daily-review"])
        XCTAssertGreaterThanOrEqual(scheduler.daily.count, 7)
        XCTAssertTrue(scheduler.daily.allSatisfy { !$0.content.body.contains("Secret") && $0.trigger?.repeats == false })

        var preferences = service.preferences
        preferences.showsTitles = true
        try await service.updatePreferences(preferences)
        XCTAssertTrue(scheduler.daily.allSatisfy { $0.content.body.contains("Secret title") })

        service.updateContent([item("Secret title", isRead: true)])
        await service.applyPlan()
        XCTAssertTrue(scheduler.daily.isEmpty)
    }

    func testDeniedPermissionLeavesChoicesUnchanged() async {
        let scheduler = FakeScheduler()
        scheduler.status = .notDetermined
        scheduler.grants = false
        let service = makeService(scheduler)
        var preferences = service.preferences
        preferences.productNewsEnabled = true
        do {
            try await service.updatePreferences(preferences)
            XCTFail("Expected a permission error")
        } catch {}
        XCTAssertFalse(service.preferences.productNewsEnabled)
        do {
            try await service.updateDailyReview(isEnabled: true, time: Date())
            XCTFail("Expected a permission error")
        } catch {}
        XCTAssertFalse(service.dailyReviewPreference.isEnabled)
    }

    func testReminderCategoryAndTitlesApplyToScheduledReminders() async throws {
        let scheduler = FakeScheduler()
        let service = makeService(scheduler)
        let bookmark = item("Private title")
        let identifier = ReminderService.bookmarkIdentifierPrefix + bookmark.id.uuidString
        service.updateContent([bookmark])
        try await service.scheduleBookmarkReminder(bookmarkID: bookmark.id, at: Date().addingTimeInterval(7_200))
        XCTAssertFalse(try XCTUnwrap(scheduler.requests[identifier]).content.body.contains("Private"))
        XCTAssertEqual(NotificationPayload.route(from: scheduler.requests[identifier]!.content.userInfo), .bookmark(bookmark.id))

        var preferences = service.preferences
        preferences.showsTitles = true
        try await service.updatePreferences(preferences)
        XCTAssertEqual(scheduler.requests[identifier]?.content.body, "Private title")

        preferences.remindersEnabled = false
        try await service.updatePreferences(preferences)
        XCTAssertNil(scheduler.requests[identifier])
        XCTAssertNotNil(service.reminderDate(for: bookmark.id))

        preferences.remindersEnabled = true
        try await service.updatePreferences(preferences)
        XCTAssertNotNil(scheduler.requests[identifier])
    }

    func testSignOutRemovesEverythingScheduled() async throws {
        let scheduler = FakeScheduler()
        let service = makeService(scheduler)
        let bookmark = item("a")
        service.updateContent([bookmark])
        try await service.updateDailyReview(isEnabled: true, time: Date())
        try await service.scheduleBookmarkReminder(bookmarkID: bookmark.id, at: Date().addingTimeInterval(7_200))
        service.handleSignOut()
        await service.applyPlan()
        XCTAssertTrue(scheduler.requests.isEmpty)
        XCTAssertTrue(service.reminders.isEmpty)
        XCTAssertTrue(service.dailyReviewPreference.isEnabled)
    }

    func testPreferencesSurviveRelaunch() async throws {
        let suite = "ReminderServiceTests.relaunch"
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        let service = ReminderService(scheduler: FakeScheduler(), defaults: defaults)
        var preferences = service.preferences
        preferences.weeklyDigestEnabled = true
        preferences.quietHours.startMinute = 21 * 60
        try await service.updatePreferences(preferences)
        XCTAssertEqual(ReminderService(scheduler: FakeScheduler(), defaults: defaults).preferences, preferences)
    }
}
