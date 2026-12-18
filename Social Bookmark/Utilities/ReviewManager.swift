//
//  ReviewManager.swift
//  Social Bookmark
//
//  Asks for an App Store rating only right after a good moment
//  (a podcast is ready, an AI summary worked, the 5th save), and only for
//  people who have used the app on several days. Never on launch.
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
        case podcastReady
    }

    struct Policy {
        var minActiveDays = 3
        var minSavesForSaveMoment = 5
        var minDaysBetweenRequests = 90
    }

    private enum Keys {
        static let activeDays = "review.active_days"
        static let savedCount = "review.saved_count"
        static let lastRequestDate = "review.last_request_date"
        static let lastRequestVersion = "review.last_request_version"
    }

    private let defaults: UserDefaults
    private let policy: Policy
    private var pendingRequest = false

    init(defaults: UserDefaults = .standard, policy: Policy = Policy()) {
        self.defaults = defaults
        self.policy = policy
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
    func record(_ moment: Moment, now: Date = Date()) {
        if moment == .bookmarkSaved {
            defaults.set(defaults.integer(forKey: Keys.savedCount) + 1, forKey: Keys.savedCount)
        }
        guard shouldRequestReview(for: moment, now: now) else { return }
        // Podcast: wait until the "ready" banner has gone.
        scheduleRequest(now: now, delay: moment == .podcastReady ? 7 : 1.5)
    }

    // MARK: - Decision

    var activeDayCount: Int { (defaults.stringArray(forKey: Keys.activeDays) ?? []).count }
    var savedCount: Int { defaults.integer(forKey: Keys.savedCount) }

    func shouldRequestReview(for moment: Moment, now: Date = Date()) -> Bool {
        Self.shouldRequest(
            moment: moment,
            activeDays: activeDayCount,
            savedCount: savedCount,
            lastRequest: defaults.object(forKey: Keys.lastRequestDate) as? Date,
            lastVersion: defaults.string(forKey: Keys.lastRequestVersion),
            currentVersion: Self.currentVersion,
            now: now,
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
        policy: Policy = Policy()
    ) -> Bool {
        guard activeDays >= policy.minActiveDays else { return false }
        if moment == .bookmarkSaved, savedCount < policy.minSavesForSaveMoment { return false }
        if let lastVersion, lastVersion == currentVersion { return false }
        if let lastRequest,
           now.timeIntervalSince(lastRequest) < Double(policy.minDaysBetweenRequests) * 86_400 {
            return false
        }
        return true
    }

    // MARK: - Requesting

    private func scheduleRequest(now: Date, delay: Double) {
        guard !pendingRequest else { return }
        pendingRequest = true
        defaults.set(now, forKey: Keys.lastRequestDate)
        defaults.set(Self.currentVersion, forKey: Keys.lastRequestVersion)

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            pendingRequest = false
            guard let scene = Self.activeScene else { return }
            Logger.app.logDebug("⭐️ Requesting App Store review")
            AppStore.requestReview(in: scene)
        }
    }

    /// From Settings: the user asked to rate, so open the system prompt right away.
    func requestReviewManually() {
        guard let scene = Self.activeScene else { return }
        AppStore.requestReview(in: scene)
    }

    // MARK: - Helpers

    private static var activeScene: UIWindowScene? {
        UIApplication.shared.connectedScenes
            .first { $0.activationState == .foregroundActive } as? UIWindowScene
    }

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
