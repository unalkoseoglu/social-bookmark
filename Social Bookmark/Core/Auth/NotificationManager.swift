//
//  NotificationManager.swift
//  Social Bookmark
//
//  Created by Antigravity on 28.01.2026.
//

import Foundation
import OSLog
import UserNotifications
import UIKit
import OneSignalFramework
import Combine

nonisolated enum NotificationRoute: Equatable {
    case bookmark(UUID)
    case dailyReview
    /// Local episode id, or the server's id when the push came from the backend.
    case podcast(UUID)
}

/// Reads what a notification is about, whether it was scheduled here or sent
/// through OneSignal (which nests custom data under `custom.a`).
nonisolated enum NotificationPayload {
    static let kindKey = "kind"
    static let bookmarkIDKey = "bookmarkID"
    static let podcastIDKey = "podcastEpisodeID"

    static func values(from userInfo: [AnyHashable: Any]) -> [String: Any] {
        var values: [String: Any] = [:]
        for (key, value) in userInfo {
            if let key = key as? String { values[key] = value }
        }
        if let custom = values["custom"] as? [String: Any], let additional = custom["a"] as? [String: Any] {
            values.merge(additional) { _, remote in remote }
        }
        return values
    }

    static func kind(from userInfo: [AnyHashable: Any]) -> NotificationKind? {
        let values = values(from: userInfo)
        if let raw = values[kindKey] as? String, let kind = NotificationKind(rawValue: raw) { return kind }
        switch route(from: userInfo) {
        case .bookmark: return .reminder
        case .podcast: return .podcastReady
        case .dailyReview: return .dailyReview
        case nil: return nil
        }
    }

    static func route(from userInfo: [AnyHashable: Any]) -> NotificationRoute? {
        let values = values(from: userInfo)
        if let id = uuid(values, bookmarkIDKey, "bookmark_id") { return .bookmark(id) }
        if let id = uuid(values, podcastIDKey, "podcast_episode_id") { return .podcast(id) }
        // Requests scheduled by versions up to 1.0.6 (24) carry only this flag.
        if values["dailyReview"] as? Bool == true { return .dailyReview }
        switch (values[kindKey] as? String).flatMap(NotificationKind.init(rawValue:)) {
        case .dailyReview, .weeklyDigest: return .dailyReview
        default: return nil
        }
    }

    private static func uuid(_ values: [String: Any], _ keys: String...) -> UUID? {
        keys.lazy.compactMap { (values[$0] as? String).flatMap(UUID.init(uuidString:)) }.first
    }

    /// How a notification appears while the app is open.
    static func presentationOptions(
        for userInfo: [AnyHashable: Any],
        preferences: NotificationPreferences,
        isQuietNow: Bool
    ) -> UNNotificationPresentationOptions {
        switch kind(from: userInfo) {
        case .podcastReady:
            // The app shows its own "podcast ready" banner.
            return []
        case .productNews:
            guard preferences.productNewsEnabled else { return [] }
            return isQuietNow ? [.list] : [.banner, .list]
        case .weeklyDigest, .dailyReview:
            return [.banner, .list]
        case .reminder, nil:
            return [.banner, .list, .sound]
        }
    }
}

/// Buttons on a notification.
nonisolated enum NotificationAction: String {
    case markRead = "mark_read"
    case snoozeHour = "snooze_hour"
    case snoozeTomorrow = "snooze_tomorrow"

    func snoozeDate(from now: Date, calendar: Calendar = .current) -> Date? {
        switch self {
        case .markRead:
            return nil
        case .snoozeHour:
            return now.addingTimeInterval(3_600)
        case .snoozeTomorrow:
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow)
        }
    }
}

/// Decides when the push provider has to be told about a different user.
nonisolated struct PushIdentity {
    enum Change: Equatable {
        case login(String)
        case logout
    }

    /// The backend and RevenueCat use lowercase UUIDs, so the external id must match that form.
    static func change(from current: String?, to userID: String?) -> Change? {
        let next = userID.flatMap { $0.isEmpty ? nil : $0.lowercased() }
        guard next != current else { return nil }
        return next.map(Change.login) ?? .logout
    }
}

class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    
    static let shared = NotificationManager()
    
    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published var deviceToken: String?
    @Published private(set) var pendingRoute: NotificationRoute?

    /// Set by the app: marks a bookmark read from a notification button.
    var markReadHandler: ((UUID) -> Void)?

    private static let externalIDKey = "onesignal_external_id"

    var isAuthorized: Bool {
        switch authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    private var isPushConfigured: Bool { (try? AppConfig.onesignalAppID) != nil }
    
    private override init() {
        super.init()
        checkAuthorizationStatus()
    }

    // MARK: - Permission
    
    /// Bildirim izinlerini kontrol eder
    func checkAuthorizationStatus() {
        Task { await refreshAuthorizationStatus() }
    }

    @discardableResult
    func refreshAuthorizationStatus() async -> UNAuthorizationStatus {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status != authorizationStatus { authorizationStatus = status }
        return status
    }
    
    /// Bildirim izni ister
    func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        let finish: (Bool) -> Void = { [weak self] accepted in
            Task { @MainActor in
                await self?.refreshAuthorizationStatus()
                if accepted { await ReminderService.shared.applyPlan() }
                completion?(accepted)
            }
        }
        if isPushConfigured {
            OneSignal.Notifications.requestPermission { finish($0) }
        } else {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { accepted, _ in
                finish(accepted)
            }
        }
    }

    /// Opens this app's page in the Settings app, on the notification switches.
    static func openSystemSettings() {
        guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private static let podcastPermissionRequestedKey = "podcast_notification_permission_requested"

    /// İlk podcast gönderiminde bildirim izni ister; reddedilirse sessizce devam eder.
    func requestPodcastNotificationPermissionOnFirstSubmit(
        defaults: UserDefaults = .standard,
        completion: ((Bool) -> Void)? = nil
    ) {
        guard !defaults.bool(forKey: Self.podcastPermissionRequestedKey) else {
            completion?(isAuthorized)
            return
        }
        defaults.set(true, forKey: Self.podcastPermissionRequestedKey)

        Task {
            if await refreshAuthorizationStatus() == .notDetermined {
                requestAuthorization(completion: completion)
            } else {
                completion?(isAuthorized)
            }
        }
    }

    /// Yerel "podcast hazır" bildirimi gönderir (izin ve kategori açıksa).
    func notifyPodcastReady(episodeID: UUID, title: String, now: Date = Date()) async {
        let preferences = ReminderService.shared.preferences
        guard preferences.podcastReadyEnabled else { return }
        await refreshAuthorizationStatus()
        guard isAuthorized else { return }

        let content = UNMutableNotificationContent()
        content.title = LanguageManager.shared.localized("podcast.confirmation.ready_title")
        content.body = preferences.showsTitles && !title.isEmpty
            ? title
            : LanguageManager.shared.localized("podcast.confirmation.ready_subtitle")
        content.threadIdentifier = NotificationKind.podcastReady.rawValue
        content.userInfo = [
            NotificationPayload.kindKey: NotificationKind.podcastReady.rawValue,
            NotificationPayload.podcastIDKey: episodeID.uuidString
        ]
        // The user is waiting for this one, so in quiet hours it arrives silently instead of late.
        if preferences.quietHours.contains(now) {
            content.interruptionLevel = .passive
        } else {
            content.sound = .default
        }

        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "podcast-ready-\(episodeID.uuidString)",
            content: content,
            trigger: nil
        ))
    }

    // MARK: - Buttons

    /// Registers the buttons, in the current app language.
    func registerCategories() {
        func action(_ action: NotificationAction, _ titleKey: String, icon: String) -> UNNotificationAction {
            UNNotificationAction(
                identifier: action.rawValue,
                title: LanguageManager.shared.localized(titleKey),
                options: [],
                icon: UNNotificationActionIcon(systemImageName: icon)
            )
        }
        let hour = action(.snoozeHour, "notifications.action.snooze_hour", icon: "clock")
        let tomorrow = action(.snoozeTomorrow, "notifications.action.snooze_tomorrow", icon: "sunrise")
        let markRead = action(.markRead, "review.mark_read", icon: "checkmark")

        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(
                identifier: NotificationKind.reminder.rawValue,
                actions: [markRead, hour, tomorrow],
                intentIdentifiers: [],
                hiddenPreviewsBodyPlaceholder: LanguageManager.shared.localized("reminders.notification.body"),
                options: []
            ),
            UNNotificationCategory(
                identifier: NotificationKind.dailyReview.rawValue,
                actions: [hour],
                intentIdentifiers: [],
                hiddenPreviewsBodyPlaceholder: LanguageManager.shared.localized("review.notification.body"),
                options: []
            )
        ])
    }

    private func perform(_ action: NotificationAction, userInfo: [AnyHashable: Any]) async {
        let snoozeDate = action.snoozeDate(from: Date())
        switch NotificationPayload.route(from: userInfo) {
        case .bookmark(let id):
            if let snoozeDate {
                try? await ReminderService.shared.scheduleBookmarkReminder(bookmarkID: id, at: snoozeDate)
            } else {
                ReminderService.shared.cancelBookmarkReminder(bookmarkID: id)
                markReadHandler?(id)
                await ReminderService.shared.applyPlan()
            }
        case .dailyReview:
            if let snoozeDate { await ReminderService.shared.snoozeDailyReview(until: snoozeDate) }
        case .podcast, nil:
            break
        }
    }

    // MARK: - Push identity
    
    /// Links this device to the signed-in user, or unlinks it when `userID` is nil.
    func syncIdentity(userID: String?, defaults: UserDefaults = .standard) {
        guard isPushConfigured else { return }
        switch PushIdentity.change(from: defaults.string(forKey: Self.externalIDKey), to: userID) {
        case .login(let externalID):
            OneSignal.login(externalID)
            defaults.set(externalID, forKey: Self.externalIDKey)
            // Tags belong to the user, so the new one needs them too.
            syncRemoteTags(ReminderService.shared.preferences)
            Logger.auth.logDebug("OneSignal identity linked")
        case .logout:
            OneSignal.logout()
            defaults.removeObject(forKey: Self.externalIDKey)
            Logger.auth.logDebug("OneSignal identity cleared")
        case nil:
            break
        }
    }

    /// Mirrors the choices to OneSignal so remote pushes can be filtered by them.
    func syncRemoteTags(_ preferences: NotificationPreferences) {
        guard isPushConfigured else { return }
        OneSignal.User.addTags(preferences.remoteTags)
    }
    
    /// Cihaz token'ını kaydeder (OneSignal bunu otomatik yapar ama referans için tutuyoruz)
    func handleDeviceToken(_ token: Data) {
        deviceToken = token.map { String(format: "%02.2hhx", $0) }.joined()
    }
    
    /// Kayıt hatasını yönetir
    func handleRegistrationError(_ error: Error) {
        Logger.auth.logError("❌ Bildirim kaydı başarısız: \(error.localizedDescription)")
    }

    func consumePendingRoute() {
        pendingRoute = nil
    }
    
    // MARK: - UNUserNotificationCenterDelegate
    
    /// Uygulama foreground'dayken bildirim geldiğinde çağrılır
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let preferences = ReminderService.shared.preferences
        completionHandler(NotificationPayload.presentationOptions(
            for: notification.request.content.userInfo,
            preferences: preferences,
            isQuietNow: preferences.quietHours.contains(Date())
        ))
    }
    
    /// Kullanıcı bildirime veya düğmelerinden birine dokunduğunda çağrılır
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        if let action = NotificationAction(rawValue: response.actionIdentifier) {
            Task {
                await perform(action, userInfo: userInfo)
                completionHandler()
            }
            return
        }

        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let route = NotificationPayload.route(from: userInfo) {
            DispatchQueue.main.async { [weak self] in
                self?.pendingRoute = route
            }
        }
        completionHandler()
    }
}
