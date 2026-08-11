import Foundation
import UserNotifications
import Combine

struct BookmarkReminder: Codable, Equatable, Identifiable {
    let bookmarkID: UUID
    let fireDate: Date
    let createdAt: Date

    var id: UUID { bookmarkID }
}

struct DailyReviewPreference: Codable, Equatable {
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

@MainActor
final class ReminderService: ObservableObject {
    static let shared = ReminderService()

    static let bookmarkIdentifierPrefix = "bookmark-reminder."
    static let dailyReviewIdentifier = "daily-review"

    @Published private(set) var reminders: [UUID: BookmarkReminder] = [:]
    @Published private(set) var dailyReviewPreference: DailyReviewPreference

    private let notificationCenter: UNUserNotificationCenter
    private let defaults: UserDefaults
    private let remindersKey = "bookmarkReminders.v1"
    private let dailyReviewKey = "dailyReviewPreference.v1"

    init(
        notificationCenter: UNUserNotificationCenter = .current(),
        defaults: UserDefaults = UserDefaults(suiteName: "group.com.unal.socialbookmark") ?? .standard
    ) {
        self.notificationCenter = notificationCenter
        self.defaults = defaults

        if let data = defaults.data(forKey: remindersKey),
           let stored = try? JSONDecoder().decode([BookmarkReminder].self, from: data) {
            reminders = Dictionary(uniqueKeysWithValues: stored.map { ($0.bookmarkID, $0) })
        }

        if let data = defaults.data(forKey: dailyReviewKey),
           let stored = try? JSONDecoder().decode(DailyReviewPreference.self, from: data) {
            dailyReviewPreference = stored
        } else {
            dailyReviewPreference = .defaultValue
        }
    }

    func reminderDate(for bookmarkID: UUID) -> Date? {
        reminders[bookmarkID]?.fireDate
    }

    func scheduleBookmarkReminder(bookmarkID: UUID, at date: Date) async throws {
        guard date > Date() else { throw ReminderServiceError.invalidDate }
        try await ensureAuthorization()

        let content = UNMutableNotificationContent()
        content.title = LanguageManager.shared.localized("reminders.notification.title")
        content.body = LanguageManager.shared.localized("reminders.notification.body")
        content.sound = .default
        content.userInfo = ["bookmarkID": bookmarkID.uuidString]

        let interval = max(1, date.timeIntervalSinceNow)
        let request = UNNotificationRequest(
            identifier: Self.bookmarkIdentifierPrefix + bookmarkID.uuidString,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        )

        try await notificationCenter.add(request)
        reminders[bookmarkID] = BookmarkReminder(bookmarkID: bookmarkID, fireDate: date, createdAt: Date())
        persistReminders()
        NotificationManager.shared.checkAuthorizationStatus()
    }

    func cancelBookmarkReminder(bookmarkID: UUID) {
        notificationCenter.removePendingNotificationRequests(
            withIdentifiers: [Self.bookmarkIdentifierPrefix + bookmarkID.uuidString]
        )
        reminders.removeValue(forKey: bookmarkID)
        persistReminders()
    }

    func updateDailyReview(isEnabled: Bool, time: Date) async throws {
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        let preference = DailyReviewPreference(
            isEnabled: isEnabled,
            hour: components.hour ?? 19,
            minute: components.minute ?? 0
        )

        notificationCenter.removePendingNotificationRequests(withIdentifiers: [Self.dailyReviewIdentifier])

        if isEnabled {
            try await ensureAuthorization()

            let content = UNMutableNotificationContent()
            content.title = LanguageManager.shared.localized("review.notification.title")
            content.body = LanguageManager.shared.localized("review.notification.body")
            content.sound = .default
            content.userInfo = ["dailyReview": true]

            let request = UNNotificationRequest(
                identifier: Self.dailyReviewIdentifier,
                content: content,
                trigger: UNCalendarNotificationTrigger(
                    dateMatching: DateComponents(hour: preference.hour, minute: preference.minute),
                    repeats: true
                )
            )
            try await notificationCenter.add(request)
        }

        dailyReviewPreference = preference
        persistDailyReviewPreference()
        NotificationManager.shared.checkAuthorizationStatus()
    }

    func pruneReminders(validBookmarkIDs: Set<UUID>, now: Date = Date()) {
        let staleIDs = reminders.values
            .filter { !validBookmarkIDs.contains($0.bookmarkID) || $0.fireDate <= now }
            .map(\.bookmarkID)

        guard !staleIDs.isEmpty else { return }
        notificationCenter.removePendingNotificationRequests(
            withIdentifiers: staleIDs.map { Self.bookmarkIdentifierPrefix + $0.uuidString }
        )
        for id in staleIDs {
            reminders.removeValue(forKey: id)
        }
        persistReminders()
    }

    func dailyReviewTime(referenceDate: Date = Date()) -> Date {
        Calendar.current.date(
            bySettingHour: dailyReviewPreference.hour,
            minute: dailyReviewPreference.minute,
            second: 0,
            of: referenceDate
        ) ?? referenceDate
    }

    private func ensureAuthorization() async throws {
        let settings = await notificationCenter.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return
        case .notDetermined:
            let granted = try await notificationCenter.requestAuthorization(options: [.alert, .sound, .badge])
            guard granted else { throw ReminderServiceError.notificationsDenied }
        case .denied:
            throw ReminderServiceError.notificationsDenied
        @unknown default:
            throw ReminderServiceError.notificationsDenied
        }
    }

    private func persistReminders() {
        let values = reminders.values.sorted { $0.fireDate < $1.fireDate }
        if let data = try? JSONEncoder().encode(values) {
            defaults.set(data, forKey: remindersKey)
        }
    }

    private func persistDailyReviewPreference() {
        if let data = try? JSONEncoder().encode(dailyReviewPreference) {
            defaults.set(data, forKey: dailyReviewKey)
        }
    }
}

enum DailyReviewSelector {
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
