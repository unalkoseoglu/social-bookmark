import Foundation
import UserNotifications
import Combine

nonisolated struct BookmarkReminder: Codable, Equatable, Identifiable {
    let bookmarkID: UUID
    let fireDate: Date
    let createdAt: Date

    var id: UUID { bookmarkID }
}

nonisolated struct DailyReviewPreference: Codable, Equatable {
    var isEnabled: Bool
    var hour: Int
    var minute: Int

    static let defaultValue = DailyReviewPreference(isEnabled: false, hour: 19, minute: 0)
}

enum ReminderServiceError: LocalizedError {
    case notificationsDenied
    case invalidDate

    var errorDescription: String? {
        switch self {
        case .notificationsDenied:
            return LanguageManager.shared.localized("reminders.error.permission")
        case .invalidDate:
            return LanguageManager.shared.localized("reminders.error.invalid_date")
        }
    }
}

/// The part of `UNUserNotificationCenter` used here, replaceable in tests.
@MainActor
protocol NotificationScheduling {
    func authorizationStatus() async -> UNAuthorizationStatus
    func requestPermission() async throws -> Bool
    func schedule(_ request: UNNotificationRequest) async throws
    func pendingIdentifiers() async -> [String]
    func removePending(_ identifiers: [String])
    func removeAll()
}

@MainActor
struct SystemNotificationScheduler: NotificationScheduling {
    private var center: UNUserNotificationCenter { .current() }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestPermission() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound, .badge])
    }

    func schedule(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }

    func pendingIdentifiers() async -> [String] {
        await center.pendingNotificationRequests().map(\.identifier)
    }

    func removePending(_ identifiers: [String]) {
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeAll() {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }
}

/// Schedules every local notification: reminders the user set, plus the daily
/// review and weekly digest worked out by `NotificationPlanner`.
@MainActor
final class ReminderService: ObservableObject {
    static let shared = ReminderService()

    static let bookmarkIdentifierPrefix = "bookmark-reminder."
    /// Up to 1.0.6 (24) this was one repeating request; it is removed on the first plan.
    static let dailyReviewIdentifier = "daily-review"
    static let dailyReviewSnoozeIdentifier = "snoozed-daily-review"

    @Published private(set) var reminders: [UUID: BookmarkReminder] = [:]
    @Published private(set) var dailyReviewPreference: DailyReviewPreference
    @Published private(set) var preferences: NotificationPreferences

    private let scheduler: any NotificationScheduling
    private let defaults: UserDefaults
    private let now: () -> Date
    private let remindersKey = "bookmarkReminders.v1"
    private let dailyReviewKey = "dailyReviewPreference.v1"
    private let preferencesKey = "notificationPreferences.v1"
    private let lastOpenedKey = "notificationLastOpened.v1"

    /// Nil until the bookmarks have been loaded once; nothing is planned before that.
    private var items: [NotificationPlanner.Item]?
    private var planTask: Task<Void, Never>?
    private var replanDebounce: Task<Void, Never>?

    init(
        scheduler: (any NotificationScheduling)? = nil,
        defaults: UserDefaults = UserDefaults(suiteName: "group.com.unal.socialbookmark") ?? .standard,
        now: @escaping () -> Date = { Date() }
    ) {
        self.scheduler = scheduler ?? SystemNotificationScheduler()
        self.defaults = defaults
        self.now = now

        dailyReviewPreference = Self.load(DailyReviewPreference.self, key: dailyReviewKey, from: defaults) ?? .defaultValue
        preferences = Self.load(NotificationPreferences.self, key: preferencesKey, from: defaults) ?? NotificationPreferences()
        let stored = Self.load([BookmarkReminder].self, key: remindersKey, from: defaults) ?? []
        reminders = Dictionary(stored.map { ($0.bookmarkID, $0) }, uniquingKeysWith: { _, last in last })
    }

    // MARK: - Bookmark reminders

    func reminderDate(for bookmarkID: UUID) -> Date? {
        reminders[bookmarkID]?.fireDate
    }

    func scheduleBookmarkReminder(bookmarkID: UUID, at date: Date) async throws {
        guard date > now() else { throw ReminderServiceError.invalidDate }
        try await ensureAuthorization()

        // Setting a reminder is a clear request for this kind of notification.
        if !preferences.remindersEnabled {
            preferences.remindersEnabled = true
            save(preferences, key: preferencesKey)
            await rescheduleReminders()
        }

        try await scheduler.schedule(reminderRequest(bookmarkID: bookmarkID, date: date))
        reminders[bookmarkID] = BookmarkReminder(bookmarkID: bookmarkID, fireDate: date, createdAt: now())
        persistReminders()
        NotificationManager.shared.checkAuthorizationStatus()
        await applyPlan()
    }

    func cancelBookmarkReminder(bookmarkID: UUID) {
        scheduler.removePending([Self.bookmarkIdentifierPrefix + bookmarkID.uuidString])
        guard reminders.removeValue(forKey: bookmarkID) != nil else { return }
        persistReminders()
        setNeedsReplan()
    }

    func pruneReminders(validBookmarkIDs: Set<UUID>, now: Date = Date()) {
        let staleIDs = reminders.values
            .filter { !validBookmarkIDs.contains($0.bookmarkID) || $0.fireDate <= now }
            .map(\.bookmarkID)

        guard !staleIDs.isEmpty else { return }
        scheduler.removePending(staleIDs.map { Self.bookmarkIdentifierPrefix + $0.uuidString })
        for id in staleIDs {
            reminders.removeValue(forKey: id)
        }
        persistReminders()
    }

    private func rescheduleReminders() async {
        let current = reminders.values.filter { $0.fireDate > now() }
        guard preferences.remindersEnabled else {
            scheduler.removePending(reminders.keys.map { Self.bookmarkIdentifierPrefix + $0.uuidString })
            return
        }
        for reminder in current {
            try? await scheduler.schedule(reminderRequest(bookmarkID: reminder.bookmarkID, date: reminder.fireDate))
        }
    }

    // MARK: - Daily review

    func updateDailyReview(isEnabled: Bool, time: Date) async throws {
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        if isEnabled {
            try await ensureAuthorization()
        }
        dailyReviewPreference = DailyReviewPreference(
            isEnabled: isEnabled,
            hour: components.hour ?? 19,
            minute: components.minute ?? 0
        )
        save(dailyReviewPreference, key: dailyReviewKey)
        if !isEnabled {
            scheduler.removePending([Self.dailyReviewSnoozeIdentifier])
        }
        NotificationManager.shared.checkAuthorizationStatus()
        await applyPlan()
    }

    func dailyReviewTime(referenceDate: Date = Date()) -> Date {
        Calendar.current.date(
            bySettingHour: dailyReviewPreference.hour,
            minute: dailyReviewPreference.minute,
            second: 0,
            of: referenceDate
        ) ?? referenceDate
    }

    func snoozeDailyReview(until date: Date) async {
        let unread = items?.filter { !$0.isRead }.count ?? 0
        // Launched only to handle the button: the list may not be loaded, so use the general text.
        let content = unread > 0
            ? content(for: .dailyReview(unread: unread, featuredTitle: ""), hidesTitle: true)
            : baseContent(
                title: "review.notification.title",
                body: LanguageManager.shared.localized("review.notification.body"),
                kind: .dailyReview
            )
        try? await scheduler.schedule(UNNotificationRequest(
            identifier: Self.dailyReviewSnoozeIdentifier,
            content: content,
            trigger: Self.trigger(for: date)
        ))
    }

    // MARK: - Preferences

    /// Turning a category on asks for permission first; if it is refused nothing changes.
    func updatePreferences(_ newValue: NotificationPreferences) async throws {
        let old = preferences
        guard newValue != old else { return }
        let turnsSomethingOn = (newValue.remindersEnabled && !old.remindersEnabled)
            || (newValue.podcastReadyEnabled && !old.podcastReadyEnabled)
            || (newValue.weeklyDigestEnabled && !old.weeklyDigestEnabled)
            || (newValue.productNewsEnabled && !old.productNewsEnabled)
        if turnsSomethingOn {
            try await ensureAuthorization()
        }
        preferences = newValue
        save(newValue, key: preferencesKey)
        NotificationManager.shared.checkAuthorizationStatus()
        NotificationManager.shared.syncRemoteTags(newValue)

        if newValue.remindersEnabled != old.remindersEnabled || newValue.showsTitles != old.showsTitles {
            await rescheduleReminders()
        }
        await applyPlan()
    }

    // MARK: - Planning

    func noteAppOpened() {
        defaults.set(now(), forKey: lastOpenedKey)
        setNeedsReplan()
    }

    /// Call whenever the bookmark list changes.
    func updateContent(_ newItems: [NotificationPlanner.Item]) {
        guard newItems != items else { return }
        items = newItems
        setNeedsReplan()
    }

    /// Rebuilds the plan shortly, so several changes in a row cost one pass.
    func setNeedsReplan() {
        replanDebounce?.cancel()
        replanDebounce = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.applyPlan()
        }
    }

    func applyPlan() async {
        // One pass at a time: two overlapping passes could leave stale requests behind.
        let previous = planTask
        let task = Task { [weak self] in
            await previous?.value
            await self?.performPlan()
        }
        planTask = task
        await task.value
    }

    private func performPlan() async {
        guard let items else { return }
        let pending = await scheduler.pendingIdentifiers()
        scheduler.removePending(pending.filter {
            $0.hasPrefix(NotificationPlanner.dailyPrefix) || $0.hasPrefix(NotificationPlanner.weeklyPrefix)
        })

        switch await scheduler.authorizationStatus() {
        case .authorized, .provisional, .ephemeral: break
        default: return
        }

        let current = now()
        let plan = NotificationPlanner.plan(.init(
            now: current,
            lastOpened: defaults.object(forKey: lastOpenedKey) as? Date ?? current,
            items: items,
            dailyReview: dailyReviewPreference,
            preferences: preferences,
            reminderDates: reminders.values.map(\.fireDate)
        ))
        for planned in plan {
            try? await scheduler.schedule(UNNotificationRequest(
                identifier: planned.identifier,
                content: content(for: planned.content, hidesTitle: !preferences.showsTitles),
                trigger: Self.trigger(for: planned.fireDate)
            ))
        }
    }

    /// Removes everything scheduled for the account that just signed out.
    func handleSignOut() {
        scheduler.removeAll()
        reminders = [:]
        persistReminders()
        items = nil
    }

    // MARK: - Content

    private func reminderRequest(bookmarkID: UUID, date: Date) -> UNNotificationRequest {
        let title = preferences.showsTitles ? items?.first { $0.id == bookmarkID }?.title : nil
        let content = baseContent(
            title: "reminders.notification.title",
            body: title.flatMap { $0.isEmpty ? nil : $0 }
                ?? LanguageManager.shared.localized("reminders.notification.body"),
            kind: .reminder
        )
        content.userInfo[NotificationPayload.bookmarkIDKey] = bookmarkID.uuidString
        return UNNotificationRequest(
            identifier: Self.bookmarkIdentifierPrefix + bookmarkID.uuidString,
            content: content,
            trigger: Self.trigger(for: date)
        )
    }

    private func content(for planned: NotificationPlanner.Content, hidesTitle: Bool) -> UNMutableNotificationContent {
        let language = LanguageManager.shared
        switch planned {
        case .dailyReview(let unread, let featuredTitle):
            let body: String
            if hidesTitle || featuredTitle.isEmpty {
                body = unread == 1
                    ? language.localized("notifications.daily.body_one")
                    : language.localized("notifications.daily.body_many", unread)
            } else {
                body = unread == 1
                    ? language.localized("notifications.daily.titled_one", featuredTitle)
                    : language.localized("notifications.daily.titled_many", featuredTitle, unread - 1)
            }
            return baseContent(title: "review.notification.title", body: body, kind: .dailyReview)
        case .weeklyDigest(let saved, let unread):
            let content = baseContent(
                title: "notifications.weekly.title",
                body: language.localized("notifications.weekly.body", saved, unread),
                kind: .weeklyDigest
            )
            content.interruptionLevel = .passive
            return content
        }
    }

    private func baseContent(title: String, body: String, kind: NotificationKind) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = LanguageManager.shared.localized(title)
        content.body = body
        content.sound = .default
        content.threadIdentifier = kind.rawValue
        content.categoryIdentifier = kind.rawValue
        content.userInfo = [NotificationPayload.kindKey: kind.rawValue]
        return content
    }

    /// Wall-clock time, so a reminder for 9:00 still means 9:00 after a time zone change.
    static func trigger(for date: Date) -> UNCalendarNotificationTrigger {
        UNCalendarNotificationTrigger(
            dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date),
            repeats: false
        )
    }

    // MARK: - Storage

    private func ensureAuthorization() async throws {
        switch await scheduler.authorizationStatus() {
        case .authorized, .provisional, .ephemeral:
            return
        case .notDetermined:
            guard try await scheduler.requestPermission() else { throw ReminderServiceError.notificationsDenied }
        case .denied:
            throw ReminderServiceError.notificationsDenied
        @unknown default:
            throw ReminderServiceError.notificationsDenied
        }
    }

    private func persistReminders() {
        save(reminders.values.sorted { $0.fireDate < $1.fireDate }, key: remindersKey)
    }

    private func save(_ value: some Encodable, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String, from defaults: UserDefaults) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }
}

nonisolated enum DailyReviewSelector {
    struct Candidate: Equatable {
        let id: UUID
        let createdAt: Date
        let isRead: Bool
    }

    static func select(from candidates: [Candidate], limit: Int = 5) -> [UUID] {
        guard limit > 0 else { return [] }
        return candidates
            .filter { !$0.isRead }
            .sorted {
                if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
                return $0.id.uuidString < $1.id.uuidString
            }
            .prefix(limit)
            .map(\.id)
    }
}
