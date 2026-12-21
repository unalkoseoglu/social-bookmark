//
//  Social_BookmarkApp.swift
//  Social Bookmark
//
//  Created by Ünal Köseoğlu on 15.12.2025.
//
//  ✅ DÜZELTME: SyncableRepository'ler kullanılıyor

import SwiftUI
import SwiftData
import OneSignalFramework
import OSLog

class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        // UNUserNotificationCenterDelegate set et
        UNUserNotificationCenter.current().delegate = NotificationManager.shared
        
        // Sadece teknik kayıt (Authorized ise token döner)
        application.registerForRemoteNotifications()

        // Reattach to a podcast request that kept running while the app was gone.
        _ = PodcastGenerationManager.shared

        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        PodcastGenerationManager.shared.handleBackgroundEvents(
            identifier: identifier,
            completionHandler: completionHandler
        )
    }
    
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        NotificationManager.shared.handleDeviceToken(deviceToken)
    }
    
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        NotificationManager.shared.handleRegistrationError(error)
    }
}

@available(iOS 17.0, *)
@main
struct Social_BookmarkApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "SocialBookmark",
        category: "Startup"
    )

    @State private var startupState: StartupState
    
    @ObservedObject private var languageManager = LanguageManager.shared
    @ObservedObject private var browserPairing = BrowserPairingCoordinator.shared
    
    // MARK: - Initialization
    
    @available(iOS 17.0, *)
    init() {
        let initialState = Self.makeStartupState()
        _startupState = State(initialValue: initialState)

        // Services initialization
        if case .ready(let modelContainer) = initialState {
            Self.configureDataServices(with: modelContainer)
        }
        initializeOneSignal(launchOptions: nil)
        SubscriptionManager.shared.configure()
        ReviewManager.shared.logLaunch()
    }
    
    var body: some Scene {
        WindowGroup {
            Group {
                switch startupState {
                case .ready(let modelContainer):
                    LanguageWrapperView(modelContainer: modelContainer)
                        .modelContainer(modelContainer)
                case .failed(let failure):
                    StartupFailureView(failure: failure, retryAction: retryModelContainer)
                }
            }
                .environment(\.locale, languageManager.currentLanguage.locale)
                .id(languageManager.refreshID)
                // socialbookmark://pair?... (browser extension QR scanned with the Camera app)
                .onOpenURL { browserPairing.handle($0) }
                .sheet(item: $browserPairing.pending) { BrowserPairingSheet(request: $0) }
        }
    }

    private static func makeStartupState() -> StartupState {
        let appGroupID = "group.com.unal.socialbookmark"
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID
        ) else {
            logger.fault("App Group container is unavailable")
            return .failed(.appGroupUnavailable)
        }

        let storeURL = containerURL.appendingPathComponent("bookmark.sqlite")
        let configuration = ModelConfiguration(url: storeURL, allowsSave: true)

        do {
            let modelContainer = try ModelContainer(
                for: Bookmark.self, Category.self,
                configurations: configuration
            )
            return .ready(modelContainer)
        } catch {
            logger.fault("SwiftData container creation failed: \(error.localizedDescription, privacy: .public)")
            return .failed(.dataStoreUnavailable)
        }
    }

    private static func configureDataServices(with modelContainer: ModelContainer) {
        AccountMigrationService.shared.configure(modelContext: modelContainer.mainContext)
    }

    private func retryModelContainer() {
        let nextState = Self.makeStartupState()
        if case .ready(let modelContainer) = nextState {
            Self.configureDataServices(with: modelContainer)
        }
        startupState = nextState
    }
}

private enum StartupState {
    case ready(ModelContainer)
    case failed(StartupFailure)
}

private enum StartupFailure {
    case appGroupUnavailable
    case dataStoreUnavailable

    var messageKey: LocalizedStringKey {
        switch self {
        case .appGroupUnavailable:
            "startup.error.app_group"
        case .dataStoreUnavailable:
            "startup.error.data_store"
        }
    }
}

private struct StartupFailureView: View {
    let failure: StartupFailure
    let retryAction: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("startup.error.title", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            VStack(spacing: 8) {
                Text(failure.messageKey)
                Text("startup.error.help")
            }
        } actions: {
            Button("startup.error.retry", action: retryAction)
                .buttonStyle(.borderedProminent)
        }
    }
}

/// A wrapper view that handles the lifecycle of the Main ViewModel and reacts to language changes.
@available(iOS 17.0, *)
struct LanguageWrapperView: View {
    let modelContainer: ModelContainer
    
    @State private var homeViewModel: HomeViewModel
    let bookmarkRepository: BookmarkRepositoryProtocol
    let categoryRepository: CategoryRepositoryProtocol
    
    init(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
        
        let baseBookmarkRepo = BookmarkRepository(modelContext: modelContainer.mainContext)
        let baseCategoryRepo = CategoryRepository(modelContext: modelContainer.mainContext)
        
        let bRepo = SyncableBookmarkRepository(baseRepository: baseBookmarkRepo)
        let cRepo = SyncableCategoryRepository(baseRepository: baseCategoryRepo)
        
        self.bookmarkRepository = bRepo
        self.categoryRepository = cRepo
        
        let vm = HomeViewModel(
            bookmarkRepository: bRepo,
            categoryRepository: cRepo
        )
        _homeViewModel = State(initialValue: vm)
    }
    
    var body: some View {
        RootView(homeViewModel: homeViewModel)
            .onAppear {
                SyncService.shared.configure(modelContext: modelContainer.mainContext)
                
                // Process any pending inbox payloads from Share Extension
                Task {
                    let inboxService = InboxProcessingService(modelContext: modelContainer.mainContext)
                    await inboxService.processPendingPayloads()
                }
            }
    }
}
