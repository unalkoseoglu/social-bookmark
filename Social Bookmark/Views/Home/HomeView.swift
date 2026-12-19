import SwiftUI
import OSLog

/// Ana ekran - Yeni Dashboard tasarımı
/// Saat bazlı selamlama, kategoriler (max 6), son eklenenler, ve widgetlar
struct HomeView: View {
    // MARK: - Properties
    
    @Bindable var viewModel: HomeViewModel
    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var languageManager = LanguageManager.shared
    @ObservedObject private var podcastStore = PodcastEpisodeStore.shared
    @State private var selectedCategory: Category?
    @State private var selectedFilter: QuickFilter?
    @State private var showingAddCategory = false
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var pendingInboxCount = 0
    @State private var showingFavorites = false
    @State private var showingPaywall = false
    @State private var paywallReason: PaywallReason = .general
    @State private var showingAnalytics = false
    @State private var showingDailyReview = false
    @State private var showingPodcastStudio = false
    @State private var showingPodcastEpisodes = false
    @State private var shouldOpenPodcastEpisodesAfterStudio = false
    @State private var showingSignIn = false
    @AppStorage("hidePodcastHeroCard") private var hidePodcastHeroCard = false
    @ScaledMetric(relativeTo: .body) private var compactCardIconSize: CGFloat = 36
    
    // MARK: - Time-based Greeting
    
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        
        switch hour {
        case 5..<12:
            return languageManager.localized("greeting.morning")
        case 12..<18:
            return languageManager.localized("greeting.afternoon")
        case 18..<22:
            return languageManager.localized("greeting.evening")
        default:
            return languageManager.localized("greeting.night")
        }
    }
    
    private var formattedDate: String {
        CachedFormatters.formattedDate(
            Date(),
            dateFormat: "d MMMM, EEEE",
            locale: languageManager.currentLanguage.locale
        )
    }
    
    // MARK: - Body
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header: Greeting + Tarih
                headerSection
                    .padding(.horizontal, 16)
                
                // Bekleyen inbox kayıtları varsa ve kullanıcı ücretsizse bilgi kartı
                if !subscriptionManager.isPro && pendingInboxCount > 0 {
                    pendingInboxCard
                        .padding(.horizontal, 16)
                }

                // Pro Limit Uyarısı (Eğer free kullanıcı ve limit dolmak üzereyse)
                if !subscriptionManager.isPro && viewModel.totalCount >= (UsageLimitService.Limits.freeBookmarkLimit - 10) {
                    limitWarningCard
                        .padding(.horizontal, 16)
                }

                // 0. AI Podcast Hero Kartı
                if let heroState = homePodcastHeroCardState {
                    PodcastHeroCard(
                        state: heroState,
                        onCreateTap: { showingPodcastStudio = true },
                        onEpisodesTap: { showingPodcastEpisodes = true },
                        onHide: {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                hidePodcastHeroCard = true
                            }
                        }
                    )
                    .padding(.horizontal, 16)
                }
                
                // 1. Kategoriler (tek satır yatay kaydırma)
                categoriesSection

                // 2. Son Eklenenler (max 6)
                recentBookmarksSection

                // 3. Öneri kartları (kompakt)
                suggestionCardsSection

                // 4. Rastgele Keşfet (Son Eklenenler hariç)
                randomBookmarksSection

                // 5. İstatistikler
                widgetsSection
                
                Spacer(minLength: 20)
            }
            .containerRelativeFrame(.horizontal)
            .padding(.top, 8)
        }
        .scrollIndicators(.hidden)
        
        .background(Color(.systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottom) {
            if let notice = viewModel.offlineNoticeMessage {
                HStack(spacing: 8) {
                    Image(systemName: "wifi.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(notice)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, x: 0, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: viewModel.offlineNoticeMessage)
       
        .sheet(item: $selectedCategory) { category in
            CategoryDetailView(category: category, viewModel: viewModel)
                .environmentObject(sessionStore)
        }
        .sheet(isPresented: $showingFavorites) {
            FavoritesBookmarksView(viewModel: viewModel)
                .environmentObject(sessionStore)
        }
        .sheet(item: $selectedFilter) { filter in
            FilteredBookmarksView(filter: filter, viewModel: viewModel)
                .environmentObject(sessionStore)
        }
        .sheet(isPresented: $showingAddCategory) {
            AddCategoryView { category in
                 viewModel.addCategory(category)
            }
            .environmentObject(sessionStore)
        }
        .refreshable {
          await viewModel.refresh()
        }
        .sheet(isPresented: $showingPaywall) {
            PaywallView(reason: paywallReason)
                .environmentObject(sessionStore)
        }
        .sheet(isPresented: $showingAnalytics) {
            AnalyticsView(modelContext: modelContext, homeViewModel: viewModel)
        }
        .sheet(isPresented: $showingDailyReview) {
            DailyReviewView(viewModel: viewModel)
        }
        .sheet(isPresented: $showingPodcastStudio, onDismiss: {
            if shouldOpenPodcastEpisodesAfterStudio {
                shouldOpenPodcastEpisodesAfterStudio = false
                showingPodcastEpisodes = true
            }
        }) {
            PodcastStudioView(
                bookmarks: viewModel.bookmarks,
                categories: viewModel.categories,
                onGoToEpisodes: {
                    shouldOpenPodcastEpisodesAfterStudio = true
                }
            )
            .environmentObject(sessionStore)
            .environmentObject(PodcastPlayer.shared)
        }
        .sheet(isPresented: $showingPodcastEpisodes) {
            NavigationStack {
                PodcastEpisodesListView(
                    bookmarks: viewModel.bookmarks,
                    categories: viewModel.categories,
                    isPresentedInSheet: true
                )
            }
            .environmentObject(sessionStore)
            .environmentObject(PodcastPlayer.shared)
        }
        .sheet(isPresented: $showingSignIn) {
            SignInView(isPresented: true)
                .environmentObject(sessionStore)
        }
        .id(languageManager.refreshID)
        .onAppear {
            Logger.app.logDebug("🏠 [HomeView] onAppear - loading data")
            viewModel.loadData()
            pendingInboxCount = InboxProcessingService.pendingCount()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                pendingInboxCount = InboxProcessingService.pendingCount()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .inboxPendingCountDidChange)) { _ in
            pendingInboxCount = InboxProcessingService.pendingCount()
        }
        .onReceive(NotificationCenter.default.publisher(for: .inboxDidProcessBookmarks)) { _ in
            pendingInboxCount = InboxProcessingService.pendingCount()
            viewModel.loadData()
        }
        .task {
            await podcastStore.refreshEntitlement(localIsPro: subscriptionManager.isPro)
        }
        .onChange(of: subscriptionManager.isPro) { _, isPro in
            podcastStore.syncLocalProStatus(isPro)
        }
        .onReceive(NotificationCenter.default.publisher(for: .userDidSignIn)) { _ in
            Logger.app.logDebug("🔐 [HomeView] User signed in - triggering explicit refresh")
            Task {
                await viewModel.refresh()
                await podcastStore.refreshEntitlement(localIsPro: subscriptionManager.isPro)
            }
        }
        .alert(LanguageManager.shared.localized("common.error"), isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    viewModel.errorMessage = nil
                    viewModel.isSessionExpiredError = false
                }
            }
        )) {
            if viewModel.isSessionExpiredError {
                Button(LanguageManager.shared.localized("auth.sign_in")) {
                    showingSignIn = true
                }
                Button(LanguageManager.shared.localized("common.cancel"), role: .cancel) { }
            } else {
                Button(LanguageManager.shared.localized("common.ok"), role: .cancel) { }
            }
        } message: {
            if let error = viewModel.errorMessage {
                Text(error)
            }
        }
    }
    
    // MARK: - Header Section

    private var dailyReviewBookmarks: [Bookmark] {
        let candidates = viewModel.bookmarks.map {
            DailyReviewSelector.Candidate(id: $0.id, createdAt: $0.createdAt, isRead: $0.isRead)
        }
        let ids = Set(DailyReviewSelector.select(from: candidates))
        return viewModel.bookmarks.filter { ids.contains($0.id) }
    }

    private var homePodcastHeroCardState: PodcastHeroCardState? {
        PodcastHeroCardState.resolve(
            bookmarkCount: viewModel.bookmarks.count,
            episodes: podcastStore.episodes,
            isHidden: hidePodcastHeroCard,
            isPro: podcastStore.entitlement.isPro || subscriptionManager.isPro,
            trialAvailable: podcastStore.entitlement.trialAvailable
        )
    }

    private var homePodcastCardState: PodcastHomeCardState? {
        guard hidePodcastHeroCard else { return nil }
        return PodcastHomeCardState.resolve(
            bookmarkCount: viewModel.bookmarks.count,
            episodes: podcastStore.episodes
        )
    }

    @ViewBuilder
    private var suggestionCardsSection: some View {
        if !dailyReviewBookmarks.isEmpty || homePodcastCardState != nil {
            VStack(spacing: 8) {
                if !dailyReviewBookmarks.isEmpty {
                    dailyReviewCard
                }

                if let podcastCardState = homePodcastCardState {
                    podcastCard(for: podcastCardState)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var dailyReviewCard: some View {
        let iconSize = min(compactCardIconSize, 48)
        return Button {
            showingDailyReview = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "checklist")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(Color.indigo.gradient)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text(languageManager.localized("review.card.title"))
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(languageManager.localized("review.card.subtitle %lld", Int64(dailyReviewBookmarks.count)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityHint(languageManager.localized("review.card.hint"))
    }

    private func podcastCard(for state: PodcastHomeCardState) -> some View {
        let iconSize = min(compactCardIconSize, 48)
        let copy = state.strings(
            localized: { languageManager.localized($0) },
            localizedCount: { languageManager.localized($0, $1) },
            localizedCountAndTitle: { languageManager.localized($0, $1, $2) }
        )
        let isPreparing: Bool = {
            if case .preparing = state.content { return true }
            return false
        }()

        return Button {
            switch state.destination {
            case .studio:
                showingPodcastStudio = true
            case .episodesList:
                showingPodcastEpisodes = true
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(copy.title)
                        .font(.subheadline)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(copy.subtitle)
                        .font(.caption)
                        .foregroundStyle(isPreparing ? .primary : .secondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(copy.accessibilityLabel)
        .accessibilityHint(copy.accessibilityHint)
        .contextMenu {
            Button {
                withAnimation(.easeInOut(duration: 0.25)) {
                    hidePodcastHeroCard = false
                }
            } label: {
                Label(languageManager.localized("podcast.hero.show_featured"), systemImage: "rectangle.badge.plus")
            }
        }
    }

    private var headerSection: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(greeting)
                    .font(.title)
                    .fontWeight(.bold)
                
                Text(formattedDate)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            
            Spacer()
            
            HStack(spacing: 16) {
                if !subscriptionManager.isPro {
                    Button {
                        paywallReason = .general
                        showingPaywall = true
                    } label: {
                        Image(systemName: "crown.fill")
                            .font(.title3)
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [.yellow, .orange],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .padding(8)
                            .background(Color.orange.opacity(0.1))
                            .clipShape(Circle())
                    }
                }else if subscriptionManager.isPro {
                    ProBadge()
                }

                NavigationLink {
                    SettingsView(homeViewModel: viewModel).environmentObject(sessionStore)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
    
    // MARK: - Pending Inbox Card

    private var pendingInboxCard: some View {
        Button {
            paywallReason = .bookmarkLimit
            showingPaywall = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "tray.full.fill")
                    .font(.subheadline)
                    .foregroundStyle(.primary)

                Text(String(format: languageManager.localized("home.pending_inbox.banner"), pendingInboxCount))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Limit Warning Card
    
    private var limitWarningCard: some View {
        Button {
            paywallReason = .bookmarkLimit
            showingPaywall = true
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.1))
                        .frame(width: 48, height: 48)
                    
                    Image(systemName: "info.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.orange)
                }
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(LanguageManager.shared.localized("home.limit.approaching"))
                        .font(.subheadline)
                        .fontWeight(.bold)
                    
                    Text(LanguageManager.shared.localized("home.limit.approaching_desc"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
                
                Text(LanguageManager.shared.localized("home.action.upgrade"))
                    .font(.caption)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.blue)
                    .clipShape(Capsule())
            }
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.orange.opacity(0.2), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Categories Section (single-row horizontal scroll)
    
    private var categoriesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HomeSectionHeader(
                title: languageManager.localized("home.section.categories"),
                icon: "folder.fill"
            ) {
                if !viewModel.categories.isEmpty {
                    Button {
                        viewModel.librarySegment = .categories
                        viewModel.selectedTab = .library
                    } label: {
                        Text(languageManager.localized("home.action.see_all"))
                            .font(.subheadline)
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 16)
            
            if viewModel.categories.isEmpty {
                emptyCategoriesCard
                    .padding(.horizontal, 16)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        // Favoriler (Her zaman en başta)
                        CompactCategoryTile(
                            icon: "star.fill",
                            color: .yellow,
                            title: LanguageManager.shared.localized("common.favorites"),
                            count: viewModel.favoritesCount
                        ) {
                            showingFavorites = true
                        }
                        
                        ForEach(viewModel.sortedCategories) { category in
                            CompactCategoryCard(
                                category: category,
                                count: viewModel.bookmarkCount(for: category)
                            ) {
                                selectedCategory = category
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }
    
    private var emptyCategoriesCard: some View {
        Button {
            showingAddCategory = true
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.1))
                        .frame(width: 56, height: 56)
                    
                    Image(systemName: "folder.badge.plus")
                        .font(.title2)
                        .foregroundStyle(.blue)
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(LanguageManager.shared.localized("home.empty.add_category"))
                        .font(.headline)
                        .foregroundStyle(.primary)
                    
                    Text(LanguageManager.shared.localized("home.empty.add_category_desc"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                
                Spacer()
                
                Image(systemName: "chevron.right")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
            }
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }
    
    // MARK: - Recent Bookmarks Section (max 6)
    
    private var recentBookmarksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HomeSectionHeader(
                title: languageManager.localized("home.section.recent"),
                icon: "bookmark.fill"
            ) {
                if viewModel.bookmarks.count > 6 {
                    NavigationLink {
                        AllBookmarksView(viewModel: viewModel)
                    } label: {
                        Text(languageManager.localized("home.action.see_all"))
                            .font(.subheadline)
                            .foregroundStyle(.blue)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 16)
            
                if viewModel.recentDisplayBookmarks.isEmpty {
                    emptyRecentCard
                        .padding(.horizontal, 16)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.recentDisplayBookmarks.prefix(6).enumerated()), id: \.element.id) { index, displayModel in
                            let realBookmark = viewModel.bookmark(with: displayModel.id)
                            
                            Group {
                                if let realBookmark = realBookmark {
                                    NavigationLink {
                                        BookmarkDetailView(
                                            bookmark: realBookmark,
                                            viewModel: viewModel
                                        )
                                    } label: {
                                        EnhancedBookmarkRow(bookmark: displayModel)
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 12)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    EnhancedBookmarkRow(bookmark: displayModel)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                }
                            }
                            .contextMenu {
                                if let realBookmark = realBookmark {
                                    Button {
                                        realBookmark.isFavorite.toggle()
                                        viewModel.bookmarkRepository.update(realBookmark)
                                    } label: {
                                        Label(realBookmark.isFavorite ? LanguageManager.shared.localized("all.action.unfavorite") : LanguageManager.shared.localized("all.action.favorite"),
                                              systemImage: realBookmark.isFavorite ? "star.slash" : "star.fill")
                                    }
                                    
                                    Divider()
                                    
                                    Button(role: .destructive) {
                                        // ✅ FIXED: Use ViewModel's deleteBookmark which handles optimistic updates
                                        viewModel.deleteBookmark(realBookmark)
                                        // Task { await viewModel.refresh() } // ViewModel already handles this
                                    } label: {
                                        Label(LanguageManager.shared.localized("common.delete"), systemImage: "trash")
                                    }
                                }
                            }
                            
                            if index < min(5, viewModel.recentDisplayBookmarks.count - 1) {
                                Divider()
                                    .padding(.leading, 88)
                            }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 16)
                }
        }
    }
    
    private var randomBookmarksSection: some View {
        Group {
            if !viewModel.randomDisplayBookmarks.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    HomeSectionHeader(
                        title: languageManager.localized("home.section.random"),
                        icon: "shuffle"
                    ) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                viewModel.shuffleRandomBookmarks()
                            }
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.blue)
                        }
                        .accessibilityLabel(languageManager.localized("home.action.shuffle"))
                    }
                    .padding(.horizontal, 16)

                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.randomDisplayBookmarks.enumerated()), id: \.element.id) { index, displayModel in
                            let realBookmark = viewModel.bookmark(with: displayModel.id)

                            Group {
                                if let realBookmark = realBookmark {
                                    NavigationLink {
                                        BookmarkDetailView(
                                            bookmark: realBookmark,
                                            viewModel: viewModel
                                        )
                                    } label: {
                                        EnhancedBookmarkRow(bookmark: displayModel)
                                            .padding(.horizontal, 16)
                                            .padding(.vertical, 12)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    EnhancedBookmarkRow(bookmark: displayModel)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                }
                            }
                            .contextMenu {
                                if let realBookmark = realBookmark {
                                    Button {
                                        realBookmark.isFavorite.toggle()
                                        viewModel.bookmarkRepository.update(realBookmark)
                                    } label: {
                                        Label(realBookmark.isFavorite ? LanguageManager.shared.localized("all.action.unfavorite") : LanguageManager.shared.localized("all.action.favorite"),
                                              systemImage: realBookmark.isFavorite ? "star.slash" : "star.fill")
                                    }

                                    Divider()

                                    Button(role: .destructive) {
                                        viewModel.deleteBookmark(realBookmark)
                                    } label: {
                                        Label(LanguageManager.shared.localized("common.delete"), systemImage: "trash")
                                    }
                                }
                            }

                            if index < viewModel.randomDisplayBookmarks.count - 1 {
                                Divider()
                                    .padding(.leading, 88)
                            }
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private var emptyRecentCard: some View {
        VStack(spacing: 16) {
            Image(systemName: "bookmark")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            
            VStack(spacing: 4) {
                Text(LanguageManager.shared.localized("home.empty.no_bookmarks"))
                    .font(.headline)
                    .foregroundStyle(.primary)
                
                Text(LanguageManager.shared.localized("home.empty.no_bookmarks_desc"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(40)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
    
    // MARK: - Widgets Section
    
    private var widgetsSection: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                // Quick Stats Widget
                Button {
                    showingAnalytics = true
                } label: {
                    QuickStatsWidget(
                        todayCount: viewModel.todayCount,
                        weekCount: viewModel.thisWeekCount,
                        favoritesCount: viewModel.favoritesCount
                    ) { filter in
                        selectedFilter = filter
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            
        
            
        }
    }
}

// MARK: - Home Section Header

struct HomeSectionHeader<Trailing: View>: View {
    let title: String
    let icon: String
    private let trailing: Trailing

    init(
        title: String,
        icon: String,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.icon = icon
        self.trailing = trailing()
    }

    init(title: String, icon: String) where Trailing == EmptyView {
        self.title = title
        self.icon = icon
        self.trailing = EmptyView()
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                titleLabel(fixedHorizontal: true)
                Spacer(minLength: 0)
                trailing
                    .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: 4) {
                titleLabel(fixedHorizontal: false)
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func titleLabel(fixedHorizontal: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)

            if fixedHorizontal {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .tracking(0.3)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .tracking(0.3)
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}

// MARK: - Compact Category Tile (horizontal scroll)

private struct CompactCategoryTile: View {
    let icon: String
    let color: Color
    let title: String
    let count: Int
    let action: () -> Void
    
    @ScaledMetric(relativeTo: .body) private var rawIconSize: CGFloat = 34
    
    private var iconSize: CGFloat {
        min(rawIconSize, 46)
    }
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: iconSize, height: iconSize)
                    .background(color)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    
                    Text(LanguageManager.shared.localized("categories.management.bookmark_count %lld", Int64(count)))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

struct CompactCategoryCard: View {
    let category: Category
    let count: Int
    let action: () -> Void
    
    var body: some View {
        CompactCategoryTile(
            icon: category.icon,
            color: category.color,
            title: category.name,
            count: count,
            action: action
        )
    }
}



// MARK: - Reading Progress Widget

// MARK: - Quick Stats Widget

struct QuickStatsWidget: View {
    let todayCount: Int
    let weekCount: Int
    let favoritesCount: Int
    let onFilterTap: (QuickFilter) -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "chart.bar.fill")
                    .foregroundStyle(.purple)
                Text(LanguageManager.shared.localized("widget.quick_stats"))
                    .font(.caption)
                    .fontWeight(.semibold)
            }
            
            Spacer()
            
            VStack(spacing: 10) {
                quickStatRow(
                    icon: "sun.max.fill",
                    title: LanguageManager.shared.localized("common.today"),
                    count: todayCount,
                    color: .orange
                ) {
                    onFilterTap(.today)
                }
                
                quickStatRow(
                    icon: "calendar",
                    title: LanguageManager.shared.localized("common.this_week"),
                    count: weekCount,
                    color: .green
                ) {
                    // TODO: This week filter
                }
                
                quickStatRow(
                    icon: "star.fill",
                    title: LanguageManager.shared.localized("common.favorites"),
                    count: favoritesCount,
                    color: .yellow
                ) {
                    onFilterTap(.favorites)
                }
            }
            
            Spacer()
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
    
    private func quickStatRow(
        icon: String,
        title: String,
        count: Int,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(color)
                    .frame(width: 20)
                
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                
                Spacer()
                
                Text("\(count)")
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Popular Tags Widget

struct PopularTagsWidget: View {
    let tags: [String]
    let viewModel: HomeViewModel
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "tag.fill")
                    .foregroundStyle(.green)
                Text(LanguageManager.shared.localized("widget.popular_tags"))
                    .font(.caption)
                    .fontWeight(.semibold)
                
                Spacer()
            }
            
            FlowLayout(spacing: 8) {
                ForEach(tags, id: \.self) { tag in
                    NavigationLink {
                        TaggedBookmarksView(tag: tag, viewModel: viewModel)
                    } label: {
                        Text("#\(tag)")
                            .font(.subheadline)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color(.systemGray5))
                            .foregroundStyle(.primary)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding()
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Tagged Bookmarks View (for tag navigation)

struct TaggedBookmarksView: View {
    let tag: String
    let viewModel: HomeViewModel
    
    private var filteredBookmarks: [Bookmark] {
        viewModel.bookmarks.filter { $0.tags.contains(tag) }
    }
    
    var body: some View {
        UnifiedBookmarkList(
            bookmarks: filteredBookmarks.map { bookmark in
                BookmarkDisplayModel(bookmark: bookmark, category: viewModel.categories.first { cat in cat.id == bookmark.categoryId })
            },
            viewModel: viewModel,
            emptyTitle: "#\(tag)",
            emptySubtitle: LanguageManager.shared.localized("all.empty.no_results"),
            emptyIcon: "tag"
        )
        .navigationTitle("#\(tag)")
        .navigationBarTitleDisplayMode(.large)
    }
}

// MARK: - Quick Filter Enum

enum QuickFilter: String, Identifiable {
    case favorites
    case today

    var id: String { rawValue }

    var title: String {
        switch self {
        case .favorites: return LanguageManager.shared.localized("home.filter.favorites")
        case .today: return LanguageManager.shared.localized("home.filter.today")
        }
    }

    var icon: String {
        switch self {
        case .favorites: return "star.fill"
        case .today: return "sun.max.fill"
        }
    }

    var color: Color {
        switch self {
        case .favorites: return .yellow
        case .today: return .blue
        }
    }
}

// MARK: - Flow Layout

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = FlowResult(in: proposal.width ?? 0, subviews: subviews, spacing: spacing)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = FlowResult(in: bounds.width, subviews: subviews, spacing: spacing)
        for (index, subview) in subviews.enumerated() {
            let maxWidth = bounds.width > 0 ? min(result.sizes[index].width, bounds.width) : result.sizes[index].width
            subview.place(at: CGPoint(x: bounds.minX + result.positions[index].x,
                                      y: bounds.minY + result.positions[index].y),
                         proposal: ProposedViewSize(width: maxWidth, height: result.sizes[index].height))
        }
    }
    
    struct FlowResult {
        var size: CGSize = .zero
        var positions: [CGPoint] = []
        var sizes: [CGSize] = []
        
        init(in width: CGFloat, subviews: Subviews, spacing: CGFloat) {
            var x: CGFloat = 0
            var y: CGFloat = 0
            var lineHeight: CGFloat = 0
            
            for subview in subviews {
                var subviewSize = subview.sizeThatFits(.unspecified)
                if width > 0 && subviewSize.width > width {
                    subviewSize = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
                }
                
                if x + subviewSize.width > width && x > 0 {
                    x = 0
                    y += lineHeight + spacing
                    lineHeight = 0
                }
                
                positions.append(CGPoint(x: x, y: y))
                sizes.append(subviewSize)
                lineHeight = max(lineHeight, subviewSize.height)
                x += subviewSize.width + spacing
            }
            
            self.size = CGSize(width: width, height: y + lineHeight)
        }
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        HomeView(
            viewModel: HomeViewModel(
                bookmarkRepository: PreviewMockRepository.shared,
                categoryRepository: PreviewMockCategoryRepository.shared
            )
        )
        .environmentObject(SessionStore())
    }
}
