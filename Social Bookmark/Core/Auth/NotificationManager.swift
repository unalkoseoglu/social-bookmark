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

enum NotificationRoute: Equatable {
    case bookmark(UUID)
    case dailyReview
    case podcast(UUID)
}

class NotificationManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    
    static let shared = NotificationManager()
    
    @Published var isAuthorized = false
    @Published var deviceToken: String?
    @Published private(set) var pendingRoute: NotificationRoute?
    
    private override init() {
        super.init()
        checkAuthorizationStatus()
    }
    
    /// Bildirim izinlerini kontrol eder
    func checkAuthorizationStatus() {
        let permission = OneSignal.Notifications.permission
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
                self.isAuthorized = permission
        }
    }
    
    /// Bildirim izni ister
    func requestAuthorization(completion: ((Bool) -> Void)? = nil) {
        if (try? AppConfig.onesignalAppID) != nil {
            OneSignal.Notifications.requestPermission { [weak self] accepted in
                DispatchQueue.main.async {
                    self?.isAuthorized = accepted
                    completion?(accepted)
                }
            }
        } else {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] accepted, _ in
                DispatchQueue.main.async {
                    self?.isAuthorized = accepted
                    completion?(accepted)
                }
            }
        }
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
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                await MainActor.run {
                    self.isAuthorized = true
                    completion?(true)
                }
            case .notDetermined:
                await MainActor.run {
                    self.requestAuthorization(completion: completion)
                }
            case .denied:
                await MainActor.run {
                    self.isAuthorized = false
                    completion?(false)
                }
            @unknown default:
                await MainActor.run {
                    completion?(false)
                }
            }
        }
    }

    /// Yerel "podcast hazır" bildirimi zamanlar (izin verilmişse).
    func schedulePodcastReadyLocalNotificationIfAuthorized(
        episodeID: UUID,
        title: String,
        body: String
    ) async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = ["podcastEpisodeID": episodeID.uuidString]

        let request = UNNotificationRequest(
            identifier: "podcast-ready-\(episodeID.uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        try? await UNUserNotificationCenter.current().add(request)
    }
    
    /// External User ID set eder (Böylece kullanıcıyı Supabase ID'si ile eşleştirebilirsiniz)
    func setExternalUserId(_ userId: String) {
        OneSignal.login(userId)
        Logger.auth.logDebug("🚀 OneSignal External User ID set edildi: \(userId)")
    }
    
    /// Kullanıcı çıkış yaptığında OneSignal oturumunu kapatır
    func logout() {
        OneSignal.logout()
    }
    
    /// Cihaz token'ını kaydeder (OneSignal bunu otomatik yapar ama referans için tutuyoruz)
    func handleDeviceToken(_ token: Data) {
        let tokenString = token.map { String(format: "%02.2hhx", $0) }.joined()
        self.deviceToken = tokenString
        Logger.auth.logDebug("🚀 APNs Device Token: \(tokenString)")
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
        // Bildirimi göster (banner, sound, badge)
        completionHandler([.banner, .sound, .badge])
    }
    
    /// Kullanıcı bildirime tıkladığında çağrılır
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let route: NotificationRoute?
        if let rawID = userInfo["bookmarkID"] as? String, let id = UUID(uuidString: rawID) {
            route = .bookmark(id)
        } else if let rawPodcastID = userInfo["podcastEpisodeID"] as? String, let podcastID = UUID(uuidString: rawPodcastID) {
            route = .podcast(podcastID)
        } else if userInfo["dailyReview"] as? Bool == true {
            route = .dailyReview
        } else {
            route = nil
        }

        if let route {
            DispatchQueue.main.async { [weak self] in
                self?.pendingRoute = route
            }
        }
        completionHandler()
    }
}
