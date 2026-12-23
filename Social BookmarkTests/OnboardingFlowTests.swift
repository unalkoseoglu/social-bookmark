import UIKit
import UserNotifications
import XCTest
@testable import Social_Bookmark

@MainActor
final class OnboardingFlowTests: XCTestCase {
    private final class FakeScheduler: NotificationScheduling {
        var status = UNAuthorizationStatus.notDetermined
        var grants = true
        var requests = 0

        func authorizationStatus() async -> UNAuthorizationStatus { status }
        func requestPermission() async throws -> Bool {
            requests += 1
            status = grants ? .authorized : .denied
            return grants
        }
        func schedule(_ request: UNNotificationRequest) async throws {}
        func pendingIdentifiers() async -> [String] { [] }
        func removePending(_ identifiers: [String]) {}
        func removeAll() {}
    }

    private let scheduler = FakeScheduler()
    private let repository = MockBookmarkRepository()
    private lazy var defaults: UserDefaults = {
        let suite = "OnboardingFlowTests.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }()
    private lazy var reminders = ReminderService(scheduler: scheduler, defaults: defaults)

    private func makeFlow() -> OnboardingFlow {
        OnboardingFlow(
            bookmarkRepository: repository,
            categoryRepository: MockCategoryRepository(),
            reminders: reminders,
            defaults: defaults
        )
    }

    /// Answers every question up to the given step.
    private func makeFlow(at step: OnboardingStep) async -> OnboardingFlow {
        let flow = makeFlow()
        while flow.step != step {
            switch flow.step {
            case .sources: flow.toggle(.youtube)
            case .problem: flow.choose(OnboardingProblem.time)
            case .mode: flow.choose(OnboardingMode.listen)
            case .firstSave: flow.choose(OnboardingStarter.ai)
            default: break
            }
            let finished = await flow.goForward()
            XCTAssertFalse(finished)
        }
        return flow
    }

    func testQuestionsNeedAnAnswer() async {
        let flow = makeFlow()
        _ = await flow.goForward()
        XCTAssertEqual(flow.step, .sources)
        XCTAssertFalse(flow.canContinue)
        _ = await flow.goForward()
        XCTAssertEqual(flow.step, .sources)
        flow.toggle(.x)
        XCTAssertTrue(flow.canContinue)
        flow.toggle(.x)
        XCTAssertFalse(flow.canContinue)
    }

    func testWholeFlowSavesTheStarterOnceAndSetsTheReminder() async {
        let flow = await makeFlow(at: .hour)
        flow.choose(OnboardingHour.morning)
        _ = await flow.goForward()
        XCTAssertEqual(flow.step, .plan)
        XCTAssertEqual(reminders.dailyReviewPreference, DailyReviewPreference(isEnabled: true, hour: 8, minute: 30))
        XCTAssertTrue(flow.draft.isReminderOn)

        _ = await flow.goForward()
        XCTAssertFalse(flow.canContinue)
        flow.signature = [[.zero]]
        XCTAssertFalse(flow.canContinue, "The promise needs a name too")
        flow.name = "Deniz"
        let signedOnly = await flow.goForward()
        XCTAssertFalse(signedOnly)
        XCTAssertTrue(flow.isSigned)
        let finished = await flow.goForward()
        XCTAssertTrue(finished)

        let saved = await flow.saveFirstItem { $0 }
        let savedAgain = await flow.saveFirstItem { $0 }
        XCTAssertTrue(saved)
        XCTAssertFalse(savedAgain)
        let bookmark = repository.fetchAll().first
        XCTAssertEqual(repository.fetchAll().count, 1)
        XCTAssertEqual(bookmark?.title, OnboardingStarter.ai.titleKey)
        XCTAssertNil(bookmark?.url)
        XCTAssertEqual(flow.draft.mode?.paywallReason, .podcast)
    }

    func testRefusedPermissionContinuesWithoutReminder() async {
        scheduler.grants = false
        let flow = await makeFlow(at: .hour)
        _ = await flow.goForward()
        XCTAssertEqual(flow.step, .plan)
        XCTAssertFalse(flow.draft.isReminderOn)
        XCTAssertFalse(reminders.dailyReviewPreference.isEnabled)
    }

    func testDecliningNeverAsksTheSystemAndTurnsAnEarlierReminderOff() async {
        let flow = await makeFlow(at: .hour)
        await flow.declineReminder()
        XCTAssertEqual(flow.step, .plan)
        XCTAssertEqual(scheduler.requests, 0)

        flow.goBack()
        _ = await flow.goForward()
        XCTAssertTrue(reminders.dailyReviewPreference.isEnabled)
        flow.goBack()
        await flow.declineReminder()
        XCTAssertFalse(reminders.dailyReviewPreference.isEnabled)
    }

    func testHoldingSignsWithoutNameOrDrawing() async {
        let flow = await makeFlow(at: .promise)
        flow.signByHolding()
        let finished = await flow.goForward()
        XCTAssertTrue(finished)
    }

    func testOwnLinkIsCheckedAndReplacesTheStarter() async {
        let flow = await makeFlow(at: .firstSave)
        flow.choose(OnboardingStarter.finance)
        flow.linkInput = "merhaba"
        XCTAssertNil(flow.draft.starter)
        _ = await flow.goForward()
        XCTAssertTrue(flow.isLinkInvalid)
        XCTAssertEqual(flow.step, .firstSave)

        flow.linkInput = "www.example.invalid/yazi"
        XCTAssertFalse(flow.isLinkInvalid)
        _ = await flow.goForward()
        XCTAssertEqual(flow.step, .firstSave, "The first tap saves, the next one continues")
        XCTAssertEqual(flow.draft.link, "https://www.example.invalid/yazi")
        XCTAssertEqual(flow.linkTitle, "example.invalid")

        flow.choose(OnboardingStarter.ai)
        XCTAssertNil(flow.draft.link)
        XCTAssertEqual(flow.linkInput, "")
    }

    func testClosingTheAppKeepsAnswersButNotTheSignature() async {
        let flow = await makeFlow(at: .promise)
        flow.name = "Deniz"
        flow.signature = [[.zero]]

        let reopened = makeFlow()
        XCTAssertEqual(reopened.draft, flow.draft)
        XCTAssertEqual(reopened.step, .promise)
        XCTAssertTrue(reopened.signature.isEmpty)
        XCTAssertTrue(reopened.name.isEmpty)

        reopened.clearDraft()
        XCTAssertEqual(makeFlow().step, .welcome)
    }

    func testEveryLanguageHasTheSameCopyAndPlaceholders() throws {
        let appBundle = Bundle(for: SubscriptionManager.self)
        func strings(_ language: String) throws -> [String: String] {
            let url = try XCTUnwrap(appBundle.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
            let all = try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String])
            return all.filter { $0.key.hasPrefix("onboarding.v3.") }
        }
        let english = try strings("en")
        for key in OnboardingProblem.allCases.flatMap({ [$0.titleKey, $0.replyKey, $0.promiseKey] })
            + OnboardingMode.allCases.flatMap({ [$0.titleKey, $0.detailKey] })
            + OnboardingStarter.allCases.flatMap({ [$0.topicKey, $0.titleKey] + $0.pointKeys })
            + OnboardingHour.allCases.map(\.titleKey) {
            XCTAssertNotNil(english[key], key)
        }
        for language in ["ar", "de", "ko", "tr", "zh-Hans", "zh-Hant"] {
            let translated = try strings(language)
            XCTAssertEqual(Set(translated.keys), Set(english.keys), language)
            for (key, value) in translated {
                XCTAssertFalse(value.isEmpty, "\(language): \(key)")
                XCTAssertEqual(value.components(separatedBy: "%").count, english[key]?.components(separatedBy: "%").count, "\(language): \(key)")
            }
        }
    }

    // MARK: - Mascot

    func testMascotArtworkIsComplete() {
        for part in AyracArtwork.Part.allCases {
            XCTAssertNotNil(UIImage(named: part.assetName), part.rawValue)
        }
    }

    func testMascotPlaysAMoveOnceThenRests() {
        let motion = AyracMotion(mood: .idle)
        motion.play(.cheer)
        var highest = 0.0
        for _ in 0..<60 { motion.step(1 / 60); highest = min(highest, motion.pose.y) }
        XCTAssertLessThan(highest, -40)
        for _ in 0..<240 { motion.step(1 / 60) }
        XCTAssertEqual(motion.mood, .idle)
        XCTAssertEqual(motion.pose.y, 0, accuracy: 1)
    }

    func testMascotStaysWithinBoundsOnSlowFrames() {
        for mood in AyracMood.allCases {
            let motion = AyracMotion(mood: mood)
            for _ in 0..<500 {
                motion.step(0.04)
                XCTAssertLessThanOrEqual(abs(motion.tasselAngle), 46)
                XCTAssertLessThanOrEqual(abs(motion.cordAngle), 9)
                XCTAssertTrue((-120...130).contains(motion.pose.leftArm))
            }
        }
    }

    func testMascotGlidesSoftlyBetweenScreens() throws {
        let stage = AyracStage()
        let start = CGRect(x: 150, y: 300, width: 236, height: 236), end = CGRect(x: 270, y: 0, width: 108, height: 108)
        stage.report(start, for: .welcome)
        var last = try XCTUnwrap(stage.step(1 / 60, cue: AyracCue(slot: .welcome)))
        XCTAssertEqual(last.midX, start.midX, accuracy: 0.5)

        let next = AyracCue(slot: .header(.sources))
        last = try XCTUnwrap(stage.step(1 / 60, cue: next))
        XCTAssertEqual(last.midY, start.midY, accuracy: 1, "Stays until the new place is known")
        stage.report(end, for: .header(.sources))
        var lastMove = 0.0
        for frame in 0..<90 {
            let rect = try XCTUnwrap(stage.step(1 / 60, cue: next))
            let move = hypot(rect.midX - last.midX, rect.midY - last.midY)
            XCTAssertLessThan(move, 28, "Never jumps (frame \(frame))")
            XCTAssertLessThan(abs(move - lastMove), 5, "Speeds up and slows down gently (frame \(frame))")
            XCTAssertGreaterThan(rect.minY, end.minY - 20, "Does not shoot past")
            (last, lastMove) = (rect, move)
        }
        XCTAssertEqual(last.midX, end.midX, accuracy: 1)
        XCTAssertEqual(last.midY, end.midY, accuracy: 1)
        XCTAssertEqual(last.width, end.width, accuracy: 1)

        // Scrolling moves the place itself: no lag.
        stage.report(end.offsetBy(dx: 0, dy: -30), for: .header(.sources))
        XCTAssertEqual(try XCTUnwrap(stage.step(1 / 60, cue: next)).midY, end.midY - 30, accuracy: 1)
    }

    func testMascotChangesDirectionMidwayWithoutJumping() throws {
        let stage = AyracStage()
        stage.report(CGRect(x: 0, y: 400, width: 200, height: 200), for: .welcome)
        stage.report(CGRect(x: 250, y: 0, width: 100, height: 100), for: .promise)
        var last = try XCTUnwrap(stage.step(1 / 60, cue: AyracCue(slot: .welcome)))
        for frame in 0..<200 {
            let slot: AyracSlot = (frame / 20).isMultiple(of: 2) ? .promise : .welcome
            let rect = try XCTUnwrap(stage.step(1 / 60, cue: AyracCue(slot: slot)))
            XCTAssertLessThan(hypot(rect.midX - last.midX, rect.midY - last.midY), 40)
            last = rect
        }
    }
}
