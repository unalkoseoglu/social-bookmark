//
//  Social_BookmarkApp+OneSignal.swift
//  Social Bookmark
//
//  Created by Antigravity on 31.01.2026.
//

import Foundation
import OneSignalFramework
import OSLog

extension Social_BookmarkApp {
    
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SocialBookmark", category: "OneSignal")
    
    /// Connects notifications to the session and the bookmark list. Call once, before the first scene.
    func configureNotifications(homeViewModel: HomeViewModel?) {
        SessionStore.onIdentityChange = { userID in
            NotificationManager.shared.syncIdentity(userID: userID)
            if userID == nil { ReminderService.shared.handleSignOut() }
        }
        NotificationManager.shared.markReadHandler = { homeViewModel?.markRead(id: $0) }
        NotificationManager.shared.registerCategories()
    }

    /// OneSignal SDK'sını başlat
    /// init() içinde çağrılmalı
    func initializeOneSignal(launchOptions: [UIApplication.LaunchOptionsKey: Any]?) {
        do {
            let appID = try AppConfig.onesignalAppID
            
            // Log level set et
            OneSignal.Debug.setLogLevel(.LL_WARN)
            
            // SDK'yı başlat
            OneSignal.initialize(appID, withLaunchOptions: launchOptions)
            
            Self.logger.info("✅ OneSignal initialized successfully")
            
        } catch {
            Self.logger.error("❌ OneSignal initialization failed: \(error.localizedDescription)")
            // Eksik App ID, çalışma zamanında kayda alınan bir yapılandırma hatası olarak kalır.
        }
    }
}
