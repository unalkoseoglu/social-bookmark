import UserNotifications
import XCTest
@testable import Social_Bookmark

final class EngagementPromptTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Review

    func testReviewNeedsThreeActiveDays() {
        XCTAssertFalse(ReviewManager.shouldRequest(moment: .podcastReady, activeDays: 2, savedCount: 20, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now))
        XCTAssertTrue(ReviewManager.shouldRequest(moment: .podcastReady, activeDays: 3, savedCount: 0, lastRequest: nil, lastVersion: nil, currentVersion: "1.0.6", now: now))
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
            return (afterSameDay, manager.activeDayCount, manager.shouldRequestReview(for: .podcastReady, now: start))
        }
        XCTAssertEqual(result.0, 1)
        XCTAssertEqual(result.1, 2)
        XCTAssertFalse(result.2)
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
