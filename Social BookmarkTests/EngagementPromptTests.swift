import UserNotifications
import XCTest
@testable import Social_Bookmark

final class EngagementPromptTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Review

    func testReviewNeedsThreeActiveDays() {
        XCTAssertFalse(ReviewManager.shouldRequest(moment: .podcastFinished, activeDays: 2, savedCount: 20, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now))
        XCTAssertTrue(ReviewManager.shouldRequest(moment: .podcastFinished, activeDays: 3, savedCount: 0, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now))
    }

    func testSaveMomentNeedsFiveSaves() {
        XCTAssertFalse(ReviewManager.shouldRequest(moment: .bookmarkSaved, activeDays: 5, savedCount: 4, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now))
        XCTAssertTrue(ReviewManager.shouldRequest(moment: .bookmarkSaved, activeDays: 5, savedCount: 5, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now))
    }

    func testReviewAskedOncePerVersionAndNinetyDaysApart() {
        XCTAssertFalse(ReviewManager.shouldRequest(moment: .summaryReady, activeDays: 9, savedCount: 9, lastRequest: nil, lastVersion: "1.0.6", currentVersion: "1.0.6", now: now))
        let recent = now.addingTimeInterval(-30 * 86_400)
        XCTAssertFalse(ReviewManager.shouldRequest(moment: .summaryReady, activeDays: 9, savedCount: 9, lastRequest: recent, lastVersion: "1.0.5", currentVersion: "1.0.6", now: now))
        let old = now.addingTimeInterval(-91 * 86_400)
        XCTAssertTrue(ReviewManager.shouldRequest(moment: .summaryReady, activeDays: 9, savedCount: 9, lastRequest: old, lastVersion: "1.0.5", currentVersion: "1.0.6", now: now))
    }

    func testLaunchCountsEachDayOnceAndNeverPrompts() async {
        let suite = "EngagementPromptTests.launch"
        UserDefaults().removePersistentDomain(forName: suite)
        let start = now
        let result = await MainActor.run { () -> (Int, Int, Bool) in
            let manager = ReviewManager(defaults: UserDefaults(suiteName: suite)!)
            manager.logLaunch(now: start)
            manager.logLaunch(now: start.addingTimeInterval(3_600))
            let afterSameDay = manager.activeDayCount
            manager.logLaunch(now: start.addingTimeInterval(86_400 * 2))
            return (afterSameDay, manager.activeDayCount, manager.shouldRequestReview(for: .podcastFinished, now: start))
        }
        XCTAssertEqual(result.0, 1)
        XCTAssertEqual(result.1, 2)
        XCTAssertFalse(result.2)
    }

    func testReviewWaitsAfterErrorsAndPaywalls() {
        func allowed(hoursSinceFriction hours: Double) -> Bool {
            ReviewManager.shouldRequest(moment: .summaryReady, activeDays: 9, savedCount: 9, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now, lastFriction: now.addingTimeInterval(-hours * 3_600))
        }
        XCTAssertFalse(allowed(hoursSinceFriction: 1))
        XCTAssertFalse(allowed(hoursSinceFriction: 47))
        XCTAssertTrue(allowed(hoursSinceFriction: 49))
    }

    func testReviewAskedAtMostThreeTimesAYear() {
        let day: TimeInterval = 86_400
        func allowed(_ daysAgo: [Double]) -> Bool {
            let dates = daysAgo.map { now.addingTimeInterval(-$0 * day) }
            return ReviewManager.shouldRequest(moment: .summaryReady, activeDays: 9, savedCount: 9, lastRequest: dates.max(), lastVersion: "1.0.5", currentVersion: "1.0.6", now: now, requestDates: dates)
        }
        XCTAssertFalse(allowed([300, 200, 100]))
        XCTAssertTrue(allowed([370, 200, 100]))
    }

    @MainActor
    private final class FakeScreen {
        var time: Date
        var isCalm = false
        var hasScene = true
        var presented = 0
        var onSleep: (() -> Void)?
        init(time: Date) { self.time = time }

        func manager(suite: String) -> (ReviewManager, UserDefaults) {
            UserDefaults().removePersistentDomain(forName: suite)
            let defaults = UserDefaults(suiteName: suite)!
            let manager = ReviewManager(defaults: defaults, environment: .init(
                canPresent: { self.isCalm },
                present: {
                    guard self.hasScene else { return false }
                    self.presented += 1
                    return true
                },
                sleep: { seconds in
                    self.time += seconds
                    self.onSleep?()
                    await Task.yield()
                },
                now: { self.time }
            ))
            for day in 0..<3 { manager.logLaunch(now: time.addingTimeInterval(Double(-day) * 86_400)) }
            return (manager, defaults)
        }
    }

    @MainActor
    func testMissedRequestDoesNotUseUpTheChance() async {
        let screen = FakeScreen(time: now)
        let (manager, _) = screen.manager(suite: "EngagementPromptTests.missed")
        manager.record(.summaryReady)
        await manager.pendingAttempt?.value
        XCTAssertEqual(screen.presented, 0)
        XCTAssertTrue(manager.requestDates.isEmpty)

        screen.isCalm = true
        screen.hasScene = false
        manager.record(.summaryReady)
        await manager.pendingAttempt?.value
        XCTAssertTrue(manager.requestDates.isEmpty)

        screen.hasScene = true
        manager.record(.summaryReady)
        await manager.pendingAttempt?.value
        XCTAssertEqual(screen.presented, 1)
        XCTAssertEqual(manager.requestDates.count, 1)

        manager.record(.summaryReady)
        XCTAssertNil(manager.pendingAttempt)
    }

    @MainActor
    func testRequestWaitsForSheetToCloseAndStopsOnError() async {
        let screen = FakeScreen(time: now)
        let (manager, _) = screen.manager(suite: "EngagementPromptTests.waits")
        let start = now
        screen.onSleep = { screen.isCalm = screen.time.timeIntervalSince(start) > 5 }
        manager.record(.podcastFinished)
        await manager.pendingAttempt?.value
        XCTAssertEqual(screen.presented, 1)

        let other = FakeScreen(time: now)
        let (second, _) = other.manager(suite: "EngagementPromptTests.friction")
        second.record(.podcastFinished)
        second.recordFriction(.error)
        other.isCalm = true
        await second.pendingAttempt?.value
        XCTAssertEqual(other.presented, 0)
        XCTAssertTrue(second.requestDates.isEmpty)
    }

    @MainActor
    func testLastRequestFromOlderVersionStillCounts() async { // async: the simulator runtime crashes when a main-actor object is freed outside a task
        let (manager, defaults) = FakeScreen(time: now).manager(suite: "EngagementPromptTests.legacy")
        defaults.set(now.addingTimeInterval(-10 * 86_400), forKey: "review.last_request_date")
        defaults.set("1.0.5", forKey: "review.last_request_version")
        XCTAssertFalse(manager.shouldRequestReview(for: .summaryReady, now: now))
    }

    func testRatingAndFeedbackLinks() {
        XCTAssertEqual(ReviewManager.writeReviewURL.absoluteString, "https://apps.apple.com/app/id6756815228?action=write-review")
        let mail = FeedbackMail.url(version: "1.0.6", build: "24", system: "26.1")
        XCTAssertEqual(mail.scheme, "mailto")
        XCTAssertTrue(mail.absoluteString.contains("subject=Link%20Bookmark%201.0.6"))
    }

    // MARK: - Notification primer

    func testPrimerShowsOnlyAfterTwoSavesWhenUndecided() {
        XCTAssertFalse(NotificationPrimer.shouldShow(alreadyShown: false, saveCount: 1, status: .notDetermined))
        XCTAssertTrue(NotificationPrimer.shouldShow(alreadyShown: false, saveCount: 2, status: .notDetermined))
        XCTAssertFalse(NotificationPrimer.shouldShow(alreadyShown: true, saveCount: 5, status: .notDetermined))
        XCTAssertFalse(NotificationPrimer.shouldShow(alreadyShown: false, saveCount: 5, status: .denied))
        XCTAssertFalse(NotificationPrimer.shouldShow(alreadyShown: false, saveCount: 5, status: .authorized))
    }

    func testOnboardingHasFourPagesWithLocalizedCopy() {
        XCTAssertEqual(OnboardingPage.allCases.count, 4)
        let appBundle = Bundle(for: SubscriptionManager.self)
        for lang in ["tr", "en"] {
            guard let path = appBundle.path(forResource: lang, ofType: "lproj"), let bundle = Bundle(path: path) else {
                XCTFail("Missing \(lang).lproj")
                continue
            }
            var keys = OnboardingPage.allCases.flatMap { [$0.titleKey, $0.subtitleKey] }
            keys += [
                "onboarding.v2.share.tip", "onboarding.v2.share.saved", "onboarding.action.login",
                "primer.notifications.title", "primer.notifications.subtitle", "primer.notifications.allow",
                "primer.notifications.later", "paywall.scroll_hint"
            ]
            for key in keys {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: "__MISSING__", table: nil), "__MISSING__", "\(lang): \(key)")
            }
        }
    }
}
