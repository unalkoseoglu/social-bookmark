import UserNotifications
import XCTest
@testable import Social_Bookmark

final class NotificationPlannerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 6, day: day, hour: hour, minute: minute))!
    }

    private func item(_ title: String, day: Int, isRead: Bool = false) -> NotificationPlanner.Item {
        .init(id: UUID(), title: title, createdAt: date(day, 9), isRead: isRead)
    }

    /// Wednesday 10 June 2026, 12:00. The next Sunday is the 14th.
    private func input(
        items: [NotificationPlanner.Item],
        daily: Bool = true,
        configure: (inout NotificationPlanner.Input) -> Void = { _ in }
    ) -> NotificationPlanner.Input {
        var input = NotificationPlanner.Input(
            now: date(10, 12),
            lastOpened: date(10, 12),
            items: items,
            dailyReview: DailyReviewPreference(isEnabled: daily, hour: 19, minute: 30),
            preferences: NotificationPreferences(),
            calendar: calendar
        )
        configure(&input)
        return input
    }

    // MARK: - Daily review

    func testNothingIsPlannedWithoutUnreadItems() {
        XCTAssertTrue(NotificationPlanner.plan(input(items: [])).isEmpty)
        XCTAssertTrue(NotificationPlanner.plan(input(items: [item("a", day: 1, isRead: true)])).isEmpty)
    }

    func testNothingIsPlannedWhenDailyReviewIsOff() {
        XCTAssertTrue(NotificationPlanner.plan(input(items: [item("a", day: 1)], daily: false)).isEmpty)
    }

    func testDailyReviewThinsOutAndStops() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 1)]))
        let days = plan.map { calendar.component(.day, from: $0.fireDate) + (calendar.component(.month, from: $0.fireDate) - 6) * 30 }
        XCTAssertEqual(days, [10, 11, 12, 13, 15, 18, 24, 31])
        XCTAssertTrue(plan.allSatisfy { calendar.dateComponents([.hour, .minute], from: $0.fireDate) == DateComponents(hour: 19, minute: 30) })
    }

    func testThinningCountsFromLastOpenNotFromReplanning() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 1)]) { $0.now = self.date(14, 12) })
        XCTAssertEqual(plan.first?.fireDate, date(15, 19, 30))
        XCTAssertEqual(plan.count, 4)
    }

    func testTodayIsSkippedWhenTheTimeHasPassed() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 1)]) { $0.now = self.date(10, 20) })
        XCTAssertEqual(plan.first?.fireDate, date(11, 19, 30))
    }

    func testDailyContentCountsUnreadAndRotatesTitlesFromTheOldest() {
        let items = [item("new", day: 5), item("old", day: 1), item("read", day: 1, isRead: true)]
        let plan = NotificationPlanner.plan(input(items: items))
        XCTAssertEqual(plan[0].content, .dailyReview(unread: 2, featuredTitle: "old"))
        XCTAssertEqual(plan[1].content, .dailyReview(unread: 2, featuredTitle: "new"))
        XCTAssertEqual(plan[2].content, .dailyReview(unread: 2, featuredTitle: "old"))
    }

    func testChosenReadingTimeIsKeptInsideQuietHours() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 1)]) { $0.dailyReview.hour = 23 })
        XCTAssertEqual(plan.first?.fireDate, date(10, 23, 30))
    }

    // MARK: - Daily limit

    func testRemindersUseUpTheDailyLimit() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 1)]) {
            $0.preferences.maxPerDay = 1
            $0.reminderDates = [self.date(11, 9)]
        })
        XCTAssertFalse(plan.contains { calendar.isDate($0.fireDate, inSameDayAs: date(11, 9)) })
        XCTAssertTrue(plan.contains { calendar.isDate($0.fireDate, inSameDayAs: date(12, 9)) })
    }

    func testDigestComesBeforeDailyReviewWhenOnlyOneFits() {
        func sunday(limit: Int) -> [NotificationPlanner.Planned] {
            NotificationPlanner.plan(input(items: [item("a", day: 9)]) {
                $0.preferences.weeklyDigestEnabled = true
                $0.preferences.maxPerDay = limit
                $0.lastOpened = self.date(14, 10)
                $0.now = self.date(14, 10)
            }).filter { calendar.isDate($0.fireDate, inSameDayAs: date(14, 9)) }
        }
        XCTAssertEqual(sunday(limit: 1).map(\.identifier), ["weekly-digest"])
        XCTAssertEqual(sunday(limit: 2).count, 2)
    }

    // MARK: - Weekly digest

    func testWeeklyDigestIsNextSundayEveningWithCounts() {
        let items = [item("old", day: 1), item("new", day: 9), item("read", day: 9, isRead: true)]
        let plan = NotificationPlanner.plan(input(items: items, daily: false) { $0.preferences.weeklyDigestEnabled = true })
        XCTAssertEqual(plan, [.init(identifier: "weekly-digest", fireDate: date(14, 18), content: .weeklyDigest(saved: 2, unread: 2))])
    }

    func testWeeklyDigestIsOptInAndSkipsEmptyWeeks() {
        XCTAssertTrue(NotificationPlanner.plan(input(items: [item("a", day: 9)], daily: false)).isEmpty)
        let readOnly = input(items: [item("a", day: 1, isRead: true)], daily: false) { $0.preferences.weeklyDigestEnabled = true }
        XCTAssertTrue(NotificationPlanner.plan(readOnly).isEmpty)
    }

    func testWeeklyDigestStopsForSomeoneWhoLeft() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 1)], daily: false) {
            $0.preferences.weeklyDigestEnabled = true
            $0.lastOpened = self.date(1, 12)
        })
        XCTAssertTrue(plan.isEmpty)
    }

    func testWeeklyDigestWaitsForQuietHoursToEnd() {
        let plan = NotificationPlanner.plan(input(items: [item("a", day: 9)], daily: false) {
            $0.preferences.weeklyDigestEnabled = true
            $0.preferences.quietHours = QuietHours(isEnabled: true, startMinute: 17 * 60, endMinute: 7 * 60 + 30)
        })
        XCTAssertEqual(plan.first?.fireDate, date(15, 7, 30))
    }

    // MARK: - Quiet hours

    func testQuietHoursAcrossMidnightAndWithinADay() {
        let night = QuietHours()
        XCTAssertTrue(night.contains(minuteOfDay: 22 * 60))
        XCTAssertTrue(night.contains(minuteOfDay: 3 * 60))
        XCTAssertFalse(night.contains(minuteOfDay: 8 * 60))
        let noon = QuietHours(isEnabled: true, startMinute: 12 * 60, endMinute: 13 * 60)
        XCTAssertTrue(noon.contains(minuteOfDay: 12 * 60 + 30))
        XCTAssertFalse(noon.contains(minuteOfDay: 13 * 60))
        XCTAssertFalse(QuietHours(isEnabled: false).contains(minuteOfDay: 23 * 60))
        XCTAssertFalse(QuietHours(isEnabled: true, startMinute: 60, endMinute: 60).contains(minuteOfDay: 60))
    }

    // MARK: - Preferences

    func testDefaultsKeepMarketingAndTitlesOff() {
        let preferences = NotificationPreferences()
        XCTAssertFalse(preferences.productNewsEnabled)
        XCTAssertFalse(preferences.weeklyDigestEnabled)
        XCTAssertFalse(preferences.showsTitles)
        XCTAssertEqual(preferences.remoteTags["product_news"], "0")
        XCTAssertEqual(preferences.remoteTags["podcast_ready"], "1")
        XCTAssertEqual(preferences.remoteTags["quiet_start"], "22:00")
    }

    func testPreferencesDecodeWhenFieldsAreMissing() throws {
        let decoded = try JSONDecoder().decode(NotificationPreferences.self, from: Data(#"{"maxPerDay":3}"#.utf8))
        XCTAssertEqual(decoded.maxPerDay, 3)
        XCTAssertTrue(decoded.remindersEnabled)
        XCTAssertFalse(decoded.productNewsEnabled)
    }

    // MARK: - Payloads and routes

    func testRoutesFromLocalAndOneSignalPayloads() {
        let id = UUID()
        XCTAssertEqual(NotificationPayload.route(from: ["bookmarkID": id.uuidString]), .bookmark(id))
        XCTAssertEqual(NotificationPayload.route(from: ["dailyReview": true]), .dailyReview)
        XCTAssertEqual(NotificationPayload.route(from: ["kind": "weekly_digest"]), .dailyReview)
        let push: [AnyHashable: Any] = ["custom": ["i": "x", "a": ["podcast_episode_id": id.uuidString.lowercased()]], "aps": [:]]
        XCTAssertEqual(NotificationPayload.route(from: push), .podcast(id))
        XCTAssertEqual(NotificationPayload.kind(from: push), .podcastReady)
        XCTAssertNil(NotificationPayload.route(from: ["podcastEpisodeID": "not-a-uuid"]))
        XCTAssertNil(NotificationPayload.route(from: ["kind": "product_news"]))
    }

    func testForegroundPresentationFollowsPreferences() {
        var preferences = NotificationPreferences()
        let news: [AnyHashable: Any] = ["custom": ["a": ["kind": "product_news"]]]
        XCTAssertEqual(NotificationPayload.presentationOptions(for: news, preferences: preferences, isQuietNow: false), [])
        preferences.productNewsEnabled = true
        XCTAssertEqual(NotificationPayload.presentationOptions(for: news, preferences: preferences, isQuietNow: false), [.banner, .list])
        XCTAssertEqual(NotificationPayload.presentationOptions(for: ["podcastEpisodeID": UUID().uuidString], preferences: preferences, isQuietNow: false), [])
        XCTAssertTrue(NotificationPayload.presentationOptions(for: ["bookmarkID": UUID().uuidString], preferences: preferences, isQuietNow: true).contains(.sound))
    }

    func testSnoozeDates() {
        let now = date(10, 23, 15)
        XCTAssertEqual(NotificationAction.snoozeHour.snoozeDate(from: now, calendar: calendar), date(11, 0, 15))
        XCTAssertEqual(NotificationAction.snoozeTomorrow.snoozeDate(from: now, calendar: calendar), date(11, 9))
        XCTAssertNil(NotificationAction.markRead.snoozeDate(from: now, calendar: calendar))
    }

    // MARK: - Push identity

    func testPushIdentityFollowsSignInAndSignOut() {
        XCTAssertEqual(PushIdentity.change(from: nil, to: "ABC"), .login("abc"))
        XCTAssertNil(PushIdentity.change(from: "abc", to: "ABC"))
        XCTAssertEqual(PushIdentity.change(from: "abc", to: "def"), .login("def"))
        XCTAssertEqual(PushIdentity.change(from: "abc", to: nil), .logout)
        XCTAssertNil(PushIdentity.change(from: nil, to: nil))
        XCTAssertNil(PushIdentity.change(from: nil, to: ""))
    }

    // MARK: - Recovery

    func testRecoveryIsOfferedAtMostTwiceAMonthApart() {
        let now = date(10, 12)
        let day: TimeInterval = 86_400
        XCTAssertTrue(NotificationRecovery.shouldOffer(status: .denied, offers: [], now: now))
        XCTAssertFalse(NotificationRecovery.shouldOffer(status: .authorized, offers: [], now: now))
        XCTAssertFalse(NotificationRecovery.shouldOffer(status: .notDetermined, offers: [], now: now))
        XCTAssertFalse(NotificationRecovery.shouldOffer(status: .denied, offers: [now - 29 * day], now: now))
        XCTAssertTrue(NotificationRecovery.shouldOffer(status: .denied, offers: [now - 31 * day], now: now))
        XCTAssertFalse(NotificationRecovery.shouldOffer(status: .denied, offers: [now - 90 * day, now - 60 * day], now: now))
    }

    // MARK: - Localization

    func testNewCopyExistsInEveryLanguageWithMatchingPlaceholders() throws {
        let app = Bundle(for: SubscriptionManager.self)
        func table(_ language: String) throws -> [String: String] {
            let url = try XCTUnwrap(app.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
            return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
        }
        func placeholders(_ text: String) -> [String] {
            text.matches(of: /%(@|lld)/).map { String($0.output.0) }
        }
        let english = try table("en").filter { entry in
            ["notifications.", "settings.feedback", "primer.notifications."].contains { entry.key.hasPrefix($0) }
        }
        XCTAssertEqual(english.count, 42)
        for language in ["ar", "de", "ko", "tr", "zh-Hans", "zh-Hant"] {
            let translated = try table(language)
            for (key, value) in english {
                let text = try XCTUnwrap(translated[key], "\(language): \(key)")
                XCTAssertFalse(text.isEmpty)
                XCTAssertEqual(placeholders(text), placeholders(value), "\(language): \(key)")
            }
        }
    }
}
