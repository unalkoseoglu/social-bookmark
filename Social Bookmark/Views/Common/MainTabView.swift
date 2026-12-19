import Combine
import SwiftUI

// MARK: - Tab Enum

enum AppTab: String, CaseIterable, Hashable {
    case home
    case library
    case add
    case search
}

// MARK: - MainTabView (iOS 26+ Liquid Glass)

/// Ana tab bar navigation - iOS 26 Liquid Glass Tab API
/// Search tab'ı role: .search ile ayrı gösterilir
@available(iOS 26.0, *)
struct MainTabView: View {
    // MARK: - Properties
    
    @Bindable var viewModel: HomeViewModel
    @State private var searchText = ""
    @EnvironmentObject private var sessionStore: SessionStore
    private let podcastPlayer = PodcastPlayer.shared
    @StateObject private var keyboardObserver = KeyboardVisibilityObserver()
    @State private var showingPodcastPlayer = false
    
    // MARK: - Body
    
    var body: some View {
        TabView(selection: $viewModel.selectedTab) {
            // Home Tab
            Tab(LanguageManager.shared.localized("tab.home"), systemImage: "house.fill", value: .home) {
                NavigationStack {
                    HomeView(viewModel: viewModel)
                        .environmentObject(sessionStore)
                }
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
            }
            
            // Library Tab
            Tab(LanguageManager.shared.localized("tab.library"), systemImage: "books.vertical.fill", value: .library) {
                NavigationStack {
                    LibraryView(viewModel: viewModel, selectedTab: $viewModel.selectedTab)
                        .environmentObject(sessionStore)
                }
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
            }
            
            // Add Tab
            Tab(LanguageManager.shared.localized("tab.add"), systemImage: "plus.circle.fill", value: .add) {
                AddTabContent(viewModel: viewModel, selectedTab: $viewModel.selectedTab)
                    .podcastMiniPlayerInset(
                        player: podcastPlayer,
                        isKeyboardVisible: keyboardObserver.isVisible,
                        onOpenPlayer: { showingPodcastPlayer = true }
                    )
            }
            
            // Search Tab - role: .search ile Liquid Glass'ta ayrı görünür
            Tab(value: .search, role: .search) {
                NavigationStack {
                    SearchView(viewModel: viewModel, selectedTab: $viewModel.selectedTab, searchText: $searchText)
                        .environmentObject(sessionStore)
                        .navigationTitle(LanguageManager.shared.localized("tab.search"))
                }
                .searchable(text: $searchText, placement: .automatic)
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown) // Scroll'da tab bar küçülür
        .sheet(isPresented: $showingPodcastPlayer) {
            if let episode = podcastPlayer.currentEpisode {
                PodcastEpisodeView(episode: episode)
                    .environmentObject(podcastPlayer)
                    .presentationDragIndicator(.visible)
            }
        }
        .onReceive(podcastPlayer.$currentEpisode.map { $0?.id }.removeDuplicates()) { newID in
            if newID == nil {
                showingPodcastPlayer = false
            }
        }
    }
}

// MARK: - MainTabView (iOS 18-25)

@available(iOS 18.0, *)
struct MainTabViewiOS18: View {
    @Bindable var viewModel: HomeViewModel
    @State private var searchText = ""
    @EnvironmentObject private var sessionStore: SessionStore
    private let podcastPlayer = PodcastPlayer.shared
    @StateObject private var keyboardObserver = KeyboardVisibilityObserver()
    @State private var showingPodcastPlayer = false
    
    var body: some View {
        TabView(selection: $viewModel.selectedTab) {
            // Home Tab
            Tab(LanguageManager.shared.localized("tab.home"), systemImage: "house.fill", value: .home) {
                NavigationStack {
                    HomeView(viewModel: viewModel)
                        .environmentObject(sessionStore)
                }
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
            }
            
            // Library Tab
            Tab(LanguageManager.shared.localized("tab.library"), systemImage: "books.vertical.fill", value: .library) {
                NavigationStack {
                    LibraryView(viewModel: viewModel, selectedTab: $viewModel.selectedTab)
                        .environmentObject(sessionStore)
                }
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
            }
            
            // Add Tab
            Tab(LanguageManager.shared.localized("tab.add"), systemImage: "plus.circle.fill", value: .add) {
                AddTabContent(viewModel: viewModel, selectedTab: $viewModel.selectedTab)
                    .podcastMiniPlayerInset(
                        player: podcastPlayer,
                        isKeyboardVisible: keyboardObserver.isVisible,
                        onOpenPlayer: { showingPodcastPlayer = true }
                    )
            }
            
            // Search Tab with role: .search
            Tab(value: .search, role: .search) {
                NavigationStack {
                    SearchView(viewModel: viewModel, selectedTab: $viewModel.selectedTab, searchText: $searchText)
                        .environmentObject(sessionStore)
                        .navigationTitle(LanguageManager.shared.localized("tab.search"))
                }
                .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always))
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
            }
        }
        .sheet(isPresented: $showingPodcastPlayer) {
            if let episode = podcastPlayer.currentEpisode {
                PodcastEpisodeView(episode: episode)
                    .environmentObject(podcastPlayer)
                    .presentationDragIndicator(.visible)
            }
        }
        .onReceive(podcastPlayer.$currentEpisode.map { $0?.id }.removeDuplicates()) { newID in
            if newID == nil {
                showingPodcastPlayer = false
            }
        }
    }
}

// MARK: - MainTabView Legacy (iOS 17)

struct MainTabViewLegacy: View {
    @Bindable var viewModel: HomeViewModel
    @State private var searchText = ""
    @EnvironmentObject private var sessionStore: SessionStore
    private let podcastPlayer = PodcastPlayer.shared
    @StateObject private var keyboardObserver = KeyboardVisibilityObserver()
    @State private var showingPodcastPlayer = false
    
    var body: some View {
        TabView(selection: $viewModel.selectedTab) {
            // Home
            NavigationStack {
                HomeView(viewModel: viewModel)
                    .environmentObject(sessionStore)
            }
            .podcastMiniPlayerInset(
                player: podcastPlayer,
                isKeyboardVisible: keyboardObserver.isVisible,
                onOpenPlayer: { showingPodcastPlayer = true }
            )
            .tabItem {
                Label(LanguageManager.shared.localized("tab.home"), systemImage: "house.fill")
            }
            .tag(AppTab.home)
            
            // Library
            NavigationStack {
                LibraryView(viewModel: viewModel, selectedTab: $viewModel.selectedTab)
                    .environmentObject(sessionStore)
            }
            .podcastMiniPlayerInset(
                player: podcastPlayer,
                isKeyboardVisible: keyboardObserver.isVisible,
                onOpenPlayer: { showingPodcastPlayer = true }
            )
            .tabItem {
                Label(LanguageManager.shared.localized("tab.library"), systemImage: "books.vertical.fill")
            }
            .tag(AppTab.library)
            
            // Add
            AddTabContent(viewModel: viewModel, selectedTab: $viewModel.selectedTab)
                .podcastMiniPlayerInset(
                    player: podcastPlayer,
                    isKeyboardVisible: keyboardObserver.isVisible,
                    onOpenPlayer: { showingPodcastPlayer = true }
                )
                .tabItem {
                    Label(LanguageManager.shared.localized("tab.add"), systemImage: "plus.circle.fill")
                }
                .tag(AppTab.add)
            
            // Search
            NavigationStack {
                SearchView(viewModel: viewModel, selectedTab: $viewModel.selectedTab, searchText: $searchText)
                    .environmentObject(sessionStore)
                    .navigationTitle(LanguageManager.shared.localized("tab.search"))
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always))
            .podcastMiniPlayerInset(
                player: podcastPlayer,
                isKeyboardVisible: keyboardObserver.isVisible,
                onOpenPlayer: { showingPodcastPlayer = true }
            )
            .tabItem {
                Label(LanguageManager.shared.localized("tab.search"), systemImage: "magnifyingglass")
            }
            .tag(AppTab.search)
        }
        .sheet(isPresented: $showingPodcastPlayer) {
            if let episode = podcastPlayer.currentEpisode {
                PodcastEpisodeView(episode: episode)
                    .environmentObject(podcastPlayer)
                    .presentationDragIndicator(.visible)
            }
        }
        .onReceive(podcastPlayer.$currentEpisode.map { $0?.id }.removeDuplicates()) { newID in
            if newID == nil {
                showingPodcastPlayer = false
            }
        }
    }
}

// MARK: - Add Tab Content (Shared)

/// Add Tab için ayrı struct - lazy loading ve state preservation
private struct AddTabContent: View {
    let viewModel: HomeViewModel
    @Binding var selectedTab: AppTab
    @State private var addViewModel: AddBookmarkViewModel?
    
    var body: some View {
        NavigationStack {
            Group {
                if let addVM = addViewModel {
                    AddBookmarkView(
                        viewModel: addVM,
                        onSaved: {
                            Task{
                                await  viewModel.refresh()
                            }
                            selectedTab = .home
                        }
                    )
                } else {
                    ProgressView()
                        .onAppear {
                            addViewModel = AddBookmarkViewModel(
                                repository: viewModel.bookmarkRepository,
                                categoryRepository: viewModel.categoryRepository
                            )
                        }
                }
            }
        }
    }
}

// MARK: - Adaptive MainTabView

struct AdaptiveMainTabView: View {
    @Bindable var viewModel: HomeViewModel
    
    var body: some View {
        if #available(iOS 26.0, *) {
            MainTabView(viewModel: viewModel)
        } else if #available(iOS 18.0, *) {
            MainTabViewiOS18(viewModel: viewModel)
        } else {
            MainTabViewLegacy(viewModel: viewModel)
        }
    }
}

// MARK: - Preview

#Preview {
    AdaptiveMainTabView(
        viewModel: HomeViewModel(
            bookmarkRepository: PreviewMockRepository.shared,
            categoryRepository: PreviewMockCategoryRepository.shared
        )
    )
    .environmentObject(SessionStore.shared)
    .environmentObject(PodcastPlayer.shared)
}
