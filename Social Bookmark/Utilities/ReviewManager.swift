//
//  ReviewManager.swift
//  Social Bookmark
//
//  Asks for an App Store rating only right after a good moment (a finished
//  podcast, a working AI summary, a save, an emptied reading list), and only
//  for people who have used the app on several days. Never on launch, never
//  over another screen, and never soon after an error, a limit or a paywall.
//

import Foundation
import OSLog
import StoreKit
import UIKit

@MainActor
final class ReviewManager {
    static let shared = ReviewManager()

    enum Moment: String {
        case bookmarkSaved
        case summaryReady
        case podcastFinished
        case readingListCleared
    }

    /// Something that went badly for the person; delays the next request.
    enum Friction: String {
        case error
        case paywall
    }

    struct Policy {
        var minActiveDays = 3
        var minSavesForSaveMoment = 5
        var minDaysBetweenRequests = 90
        /// iOS shows the prompt at most three times in 365 days.
        var maxRequestsPerYear = 3
        var hoursAfterFriction = 48
    }

    /// The parts that touch the system, replaceable in tests.
    struct Environment {
        /// True when a scene is active and nothing (sheet, alert, keyboard) would be interrupted.
        var canPresent: () -> Bool
        /// Shows the system prompt. Returns false when there was no scene to show it in.
        var present: () -> Bool
        var sleep: (Double) async -> Void
        var now: () -> Date

        static let live = Environment(
            canPresent: { ScreenState.isIdle },
            present: {
                guard let scene = ScreenState.activeScene else { return false }
                AppStore.requestReview(in: scene)
                return true
            },
            sleep: { try? await Task.sleep(for: .seconds($0)) },
            now: { Date() }
        )
    }

    private enum Keys {
        static let activeDays = "review.active_days"
        static let savedCount = "review.saved_count"
        static let lastRequestDate = "review.last_request_date"
        static let lastRequestVersion = "review.last_request_version"
        static let requestDates = "review.request_dates"
        static let lastFrictionDate = "review.last_friction_date"
    }

    nonisolated static let writeReviewURL = URL(string: "https://apps.apple.com/app/id6756815228?action=write-review")!

    private let defaults: UserDefaults
    private let policy: Policy
    private let environment: Environment
    private(set) var pendingAttempt: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, policy: Policy = Policy(), environment: Environment? = nil) {
        self.defaults = defaults
        self.policy = policy
        self.environment = environment ?? .live
    }

    // MARK: - Recording

    /// Records that the app was opened today. Never shows a prompt.
    func logLaunch(now: Date = Date()) {
        var days = defaults.stringArray(forKey: Keys.activeDays) ?? []
        let today = Self.dayString(now)
        if !days.contains(today) {
            days.append(today)
            defaults.set(Array(days.suffix(30)), forKey: Keys.activeDays)
        }
    }

    /// Call after something went well for the user. May show the system rating prompt.
    func record(_ moment: Moment) {
        if moment == .bookmarkSaved {
            defaults.set(defaults.integer(forKey: Keys.savedCount) + 1, forKey: Keys.savedCount)
        }
        guard pendingAttempt == nil, shouldRequestReview(for: moment, now: environment.now()) else { return }
        pendingAttempt = Task { [weak self] in
            await self?.attemptRequest(for: moment)
            self?.pendingAttempt = nil
        }
    }

    /// Call when the user hit an error, a limit or a paywall.
    func recordFriction(_ friction: Friction) {
        Logger.app.logDebug("⭐️ Review paused after friction: \(friction.rawValue)")
        defaults.set(environment.now(), forKey: Keys.lastFrictionDate)
    }

    // MARK: - Decision

    var activeDayCount: Int { (defaults.stringArray(forKey: Keys.activeDays) ?? []).count }
    var savedCount: Int { defaults.integer(forKey: Keys.savedCount) }

    var requestDates: [Date] {
        if let dates = defaults.array(forKey: Keys.requestDates) as? [Date] { return dates }
        // Versions up to 1.0.6 (24) stored only the last date.
        return (defaults.object(forKey: Keys.lastRequestDate) as? Date).map { [$0] } ?? []
    }

    func shouldRequestReview(for moment: Moment, now: Date = Date()) -> Bool {
        Self.shouldRequest(
            moment: moment,
            activeDays: activeDayCount,
            savedCount: savedCount,
            lastRequest: requestDates.max(),
            lastVersion: defaults.string(forKey: Keys.lastRequestVersion),
            currentVersion: Self.currentVersion,
            now: now,
            requestDates: requestDates,
            lastFriction: defaults.object(forKey: Keys.lastFrictionDate) as? Date,
            policy: policy
        )
    }

    nonisolated static func shouldRequest(
        moment: Moment,
        activeDays: Int,
        savedCount: Int,
        lastRequest: Date?,
        lastVersion: String?,
        currentVersion: String,
        now: Date,
        requestDates: [Date] = [],
        lastFriction: Date? = nil,
        policy: Policy = Policy()
    ) -> Bool {
        guard activeDays >= policy.minActiveDays else { return false }
        if moment == .bookmarkSaved, savedCount < policy.minSavesForSaveMoment { return false }
        if let lastVersion, lastVersion == currentVersion { return false }
        if let lastRequest,
           now.timeIntervalSince(lastRequest) < Double(policy.minDaysBetweenRequests) * 86_400 {
            return false
        }
        let yearAgo = now.addingTimeInterval(-365 * 86_400)
        if requestDates.filter({ $0 > yearAgo }).count >= policy.maxRequestsPerYear { return false }
        if let lastFriction,
           now.timeIntervalSince(lastFriction) < Double(policy.hoursAfterFriction) * 3_600 {
            return false
        }
        return true
    }

    // MARK: - Requesting

    /// Waits briefly for a calm screen. If none comes the moment has passed, and
    /// nothing is recorded, so the next good moment can still ask.
    private func attemptRequest(for moment: Moment) async {
        await environment.sleep(1.5)
        let deadline = environment.now().addingTimeInterval(moment == .podcastFinished ? 60 : 20)

        while environment.now() < deadline {
            // Checked again each time: an error or a paywall may have appeared meanwhile.
            guard shouldRequestReview(for: moment, now: environment.now()) else { return }
            if environment.canPresent(), environment.present() {
                Logger.app.logDebug("⭐️ Requested App Store review after \(moment.rawValue)")
                markRequested()
                return
            }
            await environment.sleep(1)
        }
    }

    private func markRequested() {
        let now = environment.now()
        defaults.set(Array((requestDates + [now]).suffix(10)), forKey: Keys.requestDates)
        defaults.set(now, forKey: Keys.lastRequestDate)
        defaults.set(Self.currentVersion, forKey: Keys.lastRequestVersion)
    }

    /// From Settings: opens the App Store review form. The system prompt is not
    /// used here because iOS may silently decide not to show it.
    func openWriteReviewPage() {
        UIApplication.shared.open(Self.writeReviewURL)
    }

    // MARK: - Helpers

    nonisolated static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    nonisolated static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

/// What is on screen right now, used to avoid interrupting the user.
@MainActor
enum ScreenState {
    static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .first { $0.activationState == .foregroundActive } as? UIWindowScene
    }

    /// Active, with no sheet or alert open and no text field being edited.
    static var isIdle: Bool {
        guard let window = activeScene?.keyWindow, let root = window.rootViewController else { return false }
        return !hasPresentedController(root) && !hasFirstResponderInput(window)
    }

    static var hasModal: Bool {
        guard let root = activeScene?.keyWindow?.rootViewController else { return false }
        return hasPresentedController(root)
    }

    private static func hasPresentedController(_ controller: UIViewController) -> Bool {
        controller.presentedViewController != nil || controller.children.contains(where: hasPresentedController)
    }

    private static func hasFirstResponderInput(_ view: UIView) -> Bool {
        if view.isFirstResponder, view is any UITextInput { return true }
        return view.subviews.contains(where: hasFirstResponderInput)
    }
}
