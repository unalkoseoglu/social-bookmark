//
//  Social_BookmarkApp+Supabase.swift
//  Social Bookmark
//
//  Created by Claude on 15.12.2025.
//
//  Supabase entegrasyonu - Sync ve Auth
//

import SwiftUI
import SwiftData
import OSLog
import Combine

// MARK: - Root View with Supabase

struct RootView: View {
    // MARK: - Properties
    @Environment(\.colorScheme) private var colorScheme
    
    @StateObject private var sessionStore = SessionStore.shared
    // @StateObject private var networkMonitor = NetworkMonitor.shared // TODO: Re-enable when NetworkMonitor is implemented
    @StateObject private var syncService = SyncService.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @StateObject private var notificationManager = NotificationManager.shared
    private let podcastPlayer = PodcastPlayer.shared
    @ObservedObject private var languageManager = LanguageManager.shared
    @ObservedObject private var notificationPrimer = NotificationPrimer.shared
    
    @Environment(\.scenePhase) private var scenePhase
    
    let homeViewModel: HomeViewModel
    var requireExplicitSignIn: Bool = false
    
    /// İlk açılışta sync yapıldı mı?
    @State private var hasPerformedInitialSync = false
    @State private var showSplash = false
    
    // Onboarding
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    @State private var showOnboarding = false
    /// Lives here so answers survive the loading screen shown during sign-in.
    @State private var onboardingFlow: OnboardingFlow?
    /// Set when onboarding is finished; the paywall opens with it once onboarding is off screen.
    @State private var paywallReasonAfterOnboarding: PaywallReason?
    @State private var paywallReason: PaywallReason?
    @State private var notificationBookmark: Bookmark?
    @State private var showingNotificationReview = false
    @State private var notificationPodcast: PodcastEpisode?
    @State private var showingNotificationPodcasts = false

    // MARK: - Body
    
    var body: some View {
        Group {
            if showSplash || sessionStore.isLoading || languageManager.languageJustChanged {
                loadingView
            } else if !sessionStore.isAuthenticated && requireExplicitSignIn {
                NavigationStack {
                    SignInView()
                        .environmentObject(sessionStore)
                }
            } else {
                // Ana uygulama
                AdaptiveMainTabView(viewModel: homeViewModel)
                    .id(languageManager.refreshID)
                    .environment(\.locale, languageManager.currentLanguage.locale)
                    .environmentObject(sessionStore)
                    .environmentObject(podcastPlayer)
                    // .offlineBanner() // TODO: Re-enable when NetworkMonitor is implemented
                    .fullScreenCover(isPresented: $showOnboarding, onDismiss: {
                        // Also runs when the loading screen replaces this view: only a finished onboarding counts.
                        guard let reason = paywallReasonAfterOnboarding else { return }
                        paywallReasonAfterOnboarding = nil
                        if !subscriptionManager.isPro { paywallReason = reason }
                    }) {
                        if let onboardingFlow {
                            OnboardingView(flow: onboardingFlow, onFinish: finishOnboarding)
                                .environmentObject(sessionStore)
                        }
                    }
                    .sheet(item: $paywallReason) { reason in
                        PaywallView(reason: reason)
                            .environmentObject(sessionStore)
                    }
                    .sheet(item: $notificationBookmark) { bookmark in
                        NavigationStack {
                            BookmarkDetailView(bookmark: bookmark, viewModel: homeViewModel)
                        }
                    }
                    .sheet(isPresented: $showingNotificationReview) {
                        DailyReviewView(viewModel: homeViewModel)
                    }
                    .sheet(item: $notificationPodcast) { episode in
                        PodcastEpisodeView(episode: episode)
                            .environmentObject(podcastPlayer)
                            .presentationDragIndicator(.visible)
                    }
                    .sheet(isPresented: $showingNotificationPodcasts) {
                        NavigationStack {
                            PodcastEpisodesListView(
                                bookmarks: homeViewModel.bookmarks,
                                categories: homeViewModel.categories,
                                isPresentedInSheet: true
                            )
                        }
                        .environmentObject(sessionStore)
                        .environmentObject(podcastPlayer)
                    }
                    .sheet(isPresented: $notificationPrimer.isPresented) {
                        NotificationPrimerSheet(primer: notificationPrimer)
                    }
                    .podcastReadyBanner(scope: .whenModalPodcastSheetsHidden)
            }
        }
        .task {
            // Onboarding kontrolü
            if !hasCompletedOnboarding && onboardingFlow == nil {
                onboardingFlow = OnboardingFlow(
                    bookmarkRepository: homeViewModel.bookmarkRepository,
                    categoryRepository: homeViewModel.categoryRepository
                )
                showOnboarding = true
            }
            
            showSplash = true
            await initializeAuth()
            showSplash = false
            
            // Dil değişimi sonrası splash gösteriliyorsa kapat
            if languageManager.languageJustChanged {
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                languageManager.languageJustChanged = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .appShouldRestart)) { _ in
            showSplash = true
            hasPerformedInitialSync = false
            Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                await initializeAuth()
                showSplash = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .userDidSignOut)) { _ in
            showSplash = true
            hasPerformedInitialSync = false
        }
        // Next run loop turn: @Published sends before it stores, so consuming the route here would be undone.
        .onReceive(notificationManager.$pendingRoute.compactMap { $0 }.receive(on: DispatchQueue.main)) { route in
            homeViewModel.loadData()
            switch route {
            case .bookmark(let id):
                notificationBookmark = homeViewModel.bookmark(with: id)
            case .dailyReview:
                showingNotificationReview = true
            case .podcast(let id):
                if let episode = PodcastEpisodeStore.shared.episode(matching: id), episode.status == .ready {
                    notificationPodcast = episode
                } else {
                    // Not downloaded here yet: the list shows its progress and fetches it.
                    showingNotificationPodcasts = true
                }
            }
            notificationManager.consumePendingRoute()
        }
        .onChange(of: isSignedIn) { _, isSignedIn in
            guard isSignedIn, showOnboarding, onboardingFlow?.isSigningIn == true else { return }
            closeOnboarding()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            handleScenePhaseChange(from: oldPhase, to: newPhase)
        }
        .environment(\.locale, languageManager.currentLanguage.locale)
        .environmentObject(podcastPlayer)
    }

    // MARK: - Onboarding

    private var isSignedIn: Bool { sessionStore.isAuthenticated && !sessionStore.isAnonymous }

    /// Finished or skipped: keeps the first save, then the paywall follows.
    private func finishOnboarding() {
        guard let flow = onboardingFlow, showOnboarding else { return }
        paywallReasonAfterOnboarding = flow.draft.mode?.paywallReason ?? .general
        closeOnboarding()
        Task {
            if await flow.saveFirstItem(localized: { languageManager.localized($0) }) {
                homeViewModel.loadData()
            }
        }
    }

    /// Marked as done only now, so closing the app halfway brings onboarding back where it was.
    private func closeOnboarding() {
        hasCompletedOnboarding = true
        onboardingFlow?.clearDraft()
        showOnboarding = false
    }

    // MARK: - Loading View
    
    private var loadingView: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()
            
            VStack(spacing: 16) {
                Image(colorScheme == .dark ? "logo_light_app_icon" : "logo_dark_app_icon")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120)
                
                ProgressView()
                    .scaleEffect(1.2)
                
                Text(languageManager.localized("common.loading"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
    
    // MARK: - Sync Status Button
    
    private var syncStatusButton: some View {
        Button {
            Task {
                await syncService.performFullSync()
            }
        } label: {
            Group {
                switch syncService.syncState {
                case .idle:
                    Image(systemName: "checkmark.icloud")
                        .foregroundStyle(.green)
                case .syncing, .uploading, .downloading:
                    ProgressView()
                        .scaleEffect(0.8)
                case .offline:
                    Image(systemName: "icloud.slash")
                        .foregroundStyle(.orange)
                case .error:
                    Image(systemName: "exclamationmark.icloud")
                        .foregroundStyle(.red)
                }
            }
        }
        .disabled(syncService.syncState == .syncing)
    }
    
    // MARK: - Auth Initialization
    
    private func initializeAuth() async {
        Logger.sync.info("🔄 [RootView] Initializing auth...")
        
        // SubscriptionManager'ı SessionStore ile bağla
        SubscriptionManager.shared.setupObservers(sessionStore: sessionStore)
        
        await sessionStore.initialize()
        
        Logger.sync.info("🔐 [RootView] Auth initialized. isAuthenticated: \(sessionStore.isAuthenticated)")
        
        if !requireExplicitSignIn && !sessionStore.isAuthenticated {
            Logger.sync.info("🔑 [RootView] Ensuring authentication...")
            await sessionStore.ensureAuthenticated()
            Logger.sync.info("🔐 [RootView] After ensureAuthenticated. isAuthenticated: \(sessionStore.isAuthenticated)")
        }
        
        // 3. Ensure encryption key is loaded before sync
        if sessionStore.isAuthenticated {
            Logger.sync.info("🔐 [RootView] Ensuring encryption key is loaded...")
            // Only load: a key is created by the first sync, and only when the
            // server holds no encrypted data that an existing key would be needed for.
            if EncryptionService.shared.loadExistingKey() != nil {
                Logger.sync.info("✅ [RootView] Encryption key loaded successfully")
            } else {
                Logger.sync.warning("⚠️ [RootView] No encryption key on this device yet")
            }
            
            Logger.sync.info("✅ [RootView] User authenticated - triggering sync")
            await performInitialSync()
            
            // Bildirim izni açılışta istenmez: kayıttan sonra veya arka plandan dönüşte (NotificationPrimer).
            PodcastEpisodeStore.shared.resumePendingEpisodes()
            // Ses indirmeleri splash ekranını bekletmesin.
            Task { await PodcastEpisodeStore.shared.restoreFromServer(bookmarks: homeViewModel.bookmarks) }
        } else {
            Logger.sync.warning("⚠️ [RootView] User not authenticated - skipping sync")
        }
    }
    
    // MARK: - Scene Phase Handling
    
    private func handleScenePhaseChange(from oldPhase: ScenePhase, to newPhase: ScenePhase) {
        switch newPhase {
        case .active:
            // Uygulama aktif olduğunda (açılış veya arka plandan dönüş)
            Logger.app.info("Scene became active")
            
            // Only sync if we've already done initial sync (prevents duplicate on first launch)
            // .task handles the very first sync
            if sessionStore.isAuthenticated && hasPerformedInitialSync {
                Logger.sync.info("✅ [RootView] App became active (from background) - triggering sync")
                Task {
                    // Reset flag to allow sync
                    hasPerformedInitialSync = false
                    await performInitialSync()
                }
            }
            if sessionStore.isAuthenticated {
                PodcastEpisodeStore.shared.resumePendingEpisodes()
            }
            // Bildirim iznini ilk açılışta değil, kullanıcı birkaç içerik kaydettikten sonra iste.
            if oldPhase == .background && !showOnboarding && paywallReason == nil && paywallReasonAfterOnboarding == nil {
                NotificationPrimer.shared.considerOnForeground(bookmarkCount: homeViewModel.bookmarks.count)
            }
            
        case .inactive:
            Logger.app.debug("Scene became inactive")
            podcastPlayer.saveProgressNow()
            
        case .background:
            // Arka plana geçerken son değişiklikleri kaydet
            Logger.app.debug("Scene went to background")
            podcastPlayer.saveProgressNow()
            PodcastEpisodeStore.shared.pausePollingForBackground()
            
        @unknown default:
            break
        }
    }
    
    // MARK: - Sync Methods
    
    /// İlk açılışta tam sync
    private func performInitialSync() async {
        // Don't guard on hasPerformedInitialSync - we want sync on every app launch
        Logger.sync.info("🔄 [RootView] Performing initial sync...")
        
        // Mark as performed to prevent duplicate syncs during this session
        hasPerformedInitialSync = true
        
        // Tam sync yap (önce download, sonra upload)
        await syncService.performFullSync()
        
        Logger.sync.info("✅ [RootView] Initial sync complete - refreshing UI")
        
        // ViewModel'i yenile
        await homeViewModel.refresh()
        
        Logger.sync.info("✅ [RootView] UI refresh complete")
    }
    
}

// MARK: - Preview

#if DEBUG
struct RootView_Previews: PreviewProvider {
    static var previews: some View {
        RootView(
            homeViewModel: HomeViewModel(
                bookmarkRepository: PreviewMockRepository.shared,
                categoryRepository: PreviewMockCategoryRepository.shared
            )
        )
    }
}
#endif
