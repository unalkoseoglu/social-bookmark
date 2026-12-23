//
//  HomeViewModel.swift
//  Social Bookmark
//
//  ✅ DÜZELTME: Manuel sync çağrıları kaldırıldı
//  SyncableRepository kullanıldığı için otomatik sync yapılıyor

import SwiftUI
import Observation
import SwiftData
import OSLog

/// Ana sayfa ViewModel'i
/// Dashboard için gerekli tüm verileri yönetir
@MainActor
@Observable
final class HomeViewModel {
    // MARK: - Properties
    
    private(set) var bookmarks: [Bookmark] = []
    /// Rastgele keşif için seçili bookmark ID'leri (redraw'da sabit kalır)
    private(set) var randomBookmarkIDs: [UUID] = []
    /// Otomatik tweet özeti pass'i çalışıyor mu (tekrar tetiklenmesini önler)
    @ObservationIgnored private var isAutoSummarizing = false
    private(set) var categories: [Category] = []
    private(set) var isLoading = false
    var errorMessage: String?
    var isSessionExpiredError = false
    var offlineNoticeMessage: String?
    @ObservationIgnored private var offlineNoticeTask: Task<Void, Never>?
    
    static let recentDisplayLimit = 6
    
    let bookmarkRepository: BookmarkRepositoryProtocol
    let categoryRepository: CategoryRepositoryProtocol
    
    enum CategorySortOrder: String, CaseIterable, Identifiable {
        case manual = "manual"
        case newest = "newest"
        case alphabetical = "alphabetical"
        case count = "count"
        
        var id: String { rawValue }
        
        var title: String {
            switch self {
            case .manual: return LanguageManager.shared.localized("categories.sort.manual")
            case .newest: return LanguageManager.shared.localized("all.sort.newest")
            case .alphabetical: return LanguageManager.shared.localized("all.sort.alphabetical")
            case .count: return LanguageManager.shared.localized("categories.sort.count")
            }
        }
    }
    
    // MARK: - Navigation & Sort State
    var selectedTab: AppTab = .home
    var librarySegment: LibraryView.LibrarySegment = .all
    
    var categorySortOrder: CategorySortOrder = .manual {
        didSet {
            UserDefaults.standard.set(categorySortOrder.rawValue, forKey: "categorySortOrder")
        }
    }
    
    // MARK: - Computed Properties
    
    /// Kategoriler (Seçilen sıralama tercihine göre)
    var sortedCategories: [Category] {
        var result = categories
        
        switch categorySortOrder {
        case .manual:
            result.sort { cat1, cat2 in
                if cat1.order != cat2.order {
                    return cat1.order < cat2.order
                }
                return bookmarkCount(for: cat1) > bookmarkCount(for: cat2)
            }
        case .newest:
            result.sort { $0.createdAt > $1.createdAt }
        case .alphabetical:
            result.sort { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .count:
            result.sort { bookmarkCount(for: $0) > bookmarkCount(for: $1) }
        }
        
        return result
    }

    /// Sadece manuel sıralamaya göre kategoriler (Yönetim ekranı için)
    var manualSortedCategories: [Category] {
        categories.sorted { $0.order < $1.order }
    }
    
    /// Toplam bookmark sayısı
    var totalCount: Int {
        bookmarkRepository.count
    }
    
    var popularTags: [String] {
        let tags = allBookmarks.flatMap { $0.tags }
        let counts = Dictionary(grouping: tags, by: { $0 }).mapValues(\.count)
        return counts.sorted { $0.value > $1.value }.map(\.key)
    }
    
    var allBookmarks: [Bookmark] {
        bookmarks
    }
    
    /// Bu hafta eklenen bookmark sayısı
    var thisWeekCount: Int {
        let calendar = Calendar.current
        let now = Date()
        guard let weekStart = calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)) else {
            return 0
        }
        return bookmarkRepository.fetch(from: weekStart, to: now).count
    }
    
    /// Bugün eklenen bookmark sayısı
    var todayCount: Int {
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: Date())
        return bookmarkRepository.fetch(from: startOfDay, to: Date()).count
    }
    
    /// Favori bookmark sayısı
    var favoritesCount: Int {
        bookmarks.filter { $0.isFavorite }.count
    }
    
    /// Kategorisiz bookmark sayısı
    var uncategorizedCount: Int {
        bookmarks.filter { $0.categoryId == nil }.count
    }

    func smartListCount(for kind: SmartListKind, referenceDate: Date = Date()) -> Int {
        bookmarks.lazy.filter { kind.matches($0, referenceDate: referenceDate) }.count
    }

    func bookmarks(for kind: SmartListKind, referenceDate: Date = Date()) -> [Bookmark] {
        bookmarks
            .filter { kind.matches($0, referenceDate: referenceDate) }
            .sorted { $0.createdAt > $1.createdAt }
    }
    
    /// Son eklenenler (Safe for Display)
    var recentDisplayBookmarks: [BookmarkDisplayModel] {
        recentBookmarks
            .filter { $0.modelContext != nil } // Crash önlemi
            .map { bookmark in
                BookmarkDisplayModel(bookmark: bookmark, category: categories.first { cat in cat.id == bookmark.categoryId })
            }
    }
    
    /// Son Eklenenler bölümünde gösterilen kayıt ID'leri (en fazla 6)
    var recentDisplayedBookmarkIDs: Set<UUID> {
        Set(
            recentBookmarks
                .filter { $0.modelContext != nil }
                .prefix(Self.recentDisplayLimit)
                .map(\.id)
        )
    }

    /// Rastgele keşif için aday kayıtlar (Son Eklenenler'de görünenler hariç)
    private var randomDiscoveryPool: [Bookmark] {
        let recentIDs = recentDisplayedBookmarkIDs
        return bookmarks.filter { $0.modelContext != nil && !recentIDs.contains($0.id) }
    }

    /// Rastgele 3 kayıt (keşif için, Safe for Display — Son Eklenenler'i tekrar etmez)
    var randomDisplayBookmarks: [BookmarkDisplayModel] {
        let recentIDs = recentDisplayedBookmarkIDs
        return randomBookmarkIDs
            .filter { !recentIDs.contains($0) }
            .compactMap { id in bookmarks.first { $0.id == id } }
            .filter { $0.modelContext != nil }
            .map { bookmark in
                BookmarkDisplayModel(bookmark: bookmark, category: categories.first { cat in cat.id == bookmark.categoryId })
            }
    }

    /// Rastgele 3 kaydı yeniden seç (Son Eklenenler'de görünenleri hariç tutar)
    func shuffleRandomBookmarks() {
        randomBookmarkIDs = randomDiscoveryPool.shuffled().prefix(3).map(\.id)
    }

    /// Son eklenen bookmarklar
    var recentBookmarks: [Bookmark] {
        bookmarks.sorted { $0.createdAt > $1.createdAt }
    }
    
    /// Kaynak bazlı istatistikler
    var sourcesWithCounts: [(source: BookmarkSource, count: Int)] {
        BookmarkSource.allCases.compactMap { source in
            let count = bookmarks.filter { $0.source == source }.count
            return count > 0 ? (source: source, count: count) : nil
        }.sorted { $0.count > $1.count }
    }
    
    // MARK: - Initialization
    
    init(bookmarkRepository: BookmarkRepositoryProtocol, categoryRepository: CategoryRepositoryProtocol) {
        self.bookmarkRepository = bookmarkRepository
        self.categoryRepository = categoryRepository
        
        // Sıralama tercihini yükle
        let savedSort = UserDefaults.standard.string(forKey: "categorySortOrder") ?? "manual"
        self.categorySortOrder = CategorySortOrder(rawValue: savedSort) ?? .manual
        
        loadData()
        
        // ✅ YENİ: Sync tamamlandığında verileri yenile
        setupSyncObserver()
    }
    
    // MARK: - Private Setup
    
    /// ✅ YENİ: Sync ve Auth change observers
    private func setupSyncObserver() {
        NotificationCenter.default.addObserver(
            forName: .syncDidComplete,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("🔄 [HomeViewModel] Sync completed, refreshing data...")
            self?.offlineNoticeTask?.cancel()
            self?.offlineNoticeMessage = nil
            self?.loadData()
        }
        
        NotificationCenter.default.addObserver(
            forName: .categoriesDidSync,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("🔄 [HomeViewModel] Categories synced, refreshing data...")
            self?.loadData()
        }
        
        NotificationCenter.default.addObserver(
            forName: .bookmarksDidSync,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("🔄 [HomeViewModel] Bookmarks synced, refreshing data...")
            self?.loadData()
        }
        
        NotificationCenter.default.addObserver(
            forName: .userDidSignIn,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("🔐 [HomeViewModel] User signed in, refreshing and syncing...")
            Task {
                await self?.refresh()
            }
        }
        
        NotificationCenter.default.addObserver(
            forName: .userDidSignOut,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("👋 [HomeViewModel] User signed out, clearing data...")
            self?.loadData()
        }
        
        NotificationCenter.default.addObserver(
            forName: .localDataCleared,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("🧹 [HomeViewModel] Local data cleared, refreshing UI...")
            self?.loadData()
        }
        
        NotificationCenter.default.addObserver(
            forName: .syncDidFail,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Logger.app.logWarning("⚠️ [HomeViewModel] Sync failed notification received")
            // The server refuses saves past the free plan's limits; say so instead of a generic failure.
            if let limitError = notification.object as? UsageLimitError {
                self?.isSessionExpiredError = false
                self?.errorMessage = limitError.localizedDescription
            } else if Self.isOfflineOrNetworkError(notification.object) {
                Logger.app.logDebug("📡 [HomeViewModel] Sync deferred due to offline/network error")
                self?.showOfflineSyncNotice()
            } else {
                self?.isSessionExpiredError = false
                self?.errorMessage = LanguageManager.shared.localized("error.sync_failed")
            }
        }

        NotificationCenter.default.addObserver(
            forName: .authSessionExpired,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.isSessionExpiredError = true
            self?.errorMessage = LanguageManager.shared.localized("auth.error.session_expired")
        }
        
        NotificationCenter.default.addObserver(
            forName: .bookmarkDidUpdate,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Logger.app.logDebug("📝 [HomeViewModel] Bookmark updated, refreshing data...")
            self?.loadData()
        }
    }
    
    // MARK: - Public Methods
    
    /// Verileri yenile
    func refresh() async {
        isLoading = true
        
        Logger.app.logDebug("🔄 [HomeViewModel] Refreshing UI data...")
        loadData()

        isLoading = false
    }
    
    /// Belirli bir kategori için bookmark sayısı
    func bookmarkCount(for category: Category) -> Int {
        // Her zaman yerel veriyi kullan — kategori değişikliklerinde anlık güncellenir
        return bookmarks.filter { $0.categoryId == category.id }.count
    }
    
    /// Belirli bir kaynak için bookmark sayısı
    func bookmarkSourceCount(for source: BookmarkSource) -> Int {
        bookmarks.filter { $0.source == source }.count
    }
    
    /// Belirli bir kategorideki bookmarklar (Safe for Display)
    var displayBookmarks: [BookmarkDisplayModel] {
        bookmarks
            .filter { $0.modelContext != nil } // Crash önlemi: Sadece context'e bağlı olanları map'le
            .map { bookmark in
                BookmarkDisplayModel(bookmark: bookmark, category: categories.first { cat in cat.id == bookmark.categoryId })
            }
    }
    
    /// ID'ye göre bookmark bul (Safe lookup for Navigation)
    func bookmark(with id: UUID) -> Bookmark? {
        if let bookmark = bookmarks.first(where: { $0.id == id }), bookmark.modelContext != nil {
            return bookmark
        }
        return nil
    }
    
    /// Belirli bir kategorideki bookmarklar
    func bookmarks(for category: Category) -> [Bookmark] {
        let filtered = bookmarks.filter { $0.categoryId == category.id }
        // ... (logging removed for brevity)
        return filtered
    }
    
    /// Varsayılan kategorileri oluştur
    func createDefaultCategories() {
        categoryRepository.createDefaultsIfNeeded()
        loadCategories()
    }
    
    /// Yeni kategori ekle
    /// ✅ DÜZELTME: Manuel sync kaldırıldı - SyncableCategoryRepository otomatik sync yapıyor
    func addCategory(_ category: Category) {
        do {
            try categoryRepository.create(category)
            loadCategories()
        } catch {
            Logger.app.error("❌ [HomeViewModel] Add category failed: \(error.localizedDescription)")
            isSessionExpiredError = false
            errorMessage = error.localizedDescription
        }
    }
    
    /// Kategori sil
    /// SyncableCategoryRepository silme tombstone'unu kalıcı olarak kuyruğa alır.
    func deleteCategory(_ category: Category) {
        // Önce bu kategorideki bookmarkların categoryId'sini nil yap
        for bookmark in bookmarks(for: category) {
            bookmark.categoryId = nil
            bookmarkRepository.update(bookmark)
        }

        categoryRepository.delete(category)
        loadData()
    }
    
    /// Kategori güncelle
    /// ✅ DÜZELTME: Debug logları eklendi
    func updateCategory(_ category: Category) {
        Logger.app.logDebug("🔄 [HomeViewModel] updateCategory called")
        Logger.app.logDebug("   - ID: \(category.id)")
        Logger.app.logDebug("   - Name: \(category.name)")
        Logger.app.logDebug("   - Icon: \(category.icon)")
        Logger.app.logDebug("   - Color: \(category.colorHex)")
        
        categoryRepository.update(category)
        loadCategories()
        
        Logger.app.logDebug("✅ [HomeViewModel] updateCategory completed")
    }

    /// Kategorileri yeniden sırala ve manuel moduna geç
    func reorderCategories(_ reordered: [Category]) {
        for (index, category) in reordered.enumerated() {
            category.order = index
            categoryRepository.update(category)
        }
        withAnimation {
            categorySortOrder = .manual
        }
        loadCategories()
    }

    /// Birden fazla kategoriyi toplu güncelle
    func updateCategories(_ categories: [Category]) {
        for category in categories {
            categoryRepository.update(category)
        }
        loadCategories()
    }
    
    /// Bookmark sil
    /// ✅ DÜZELTME: Manuel sync kaldırıldı
    func deleteBookmark(_ bookmark: Bookmark) {
        ReminderService.shared.cancelBookmarkReminder(bookmarkID: bookmark.id)

        // 1. Optimistic update: UI'dan hemen kaldır (ID bazlı temizlik daha güvenli)
        bookmarks.removeAll { $0.id == bookmark.id }
        
        // 2. Fiziksel silme
        bookmarkRepository.delete(bookmark)
        
        // 3. Yenileme: Gecikmeli çağrıyı kaldırıyoruz çünkü crash'e sebep oluyor.
        // Repository'den tekrar yükleyerek state'i senkron tutuyoruz.
        loadBookmarks()
    }
    
    /// Bookmark favori toggle
    /// ✅ DÜZELTME: Manuel sync kaldırıldı
    func toggleFavorite(_ bookmark: Bookmark) {
        bookmark.isFavorite.toggle()
        bookmarkRepository.update(bookmark)
        loadBookmarks()
    }

    func toggleRead(_ bookmark: Bookmark) {
        bookmark.isRead.toggle()
        bookmarkRepository.update(bookmark)
        loadBookmarks()
    }

    /// Bildirimdeki "Okundu" düğmesi: uygulama yalnız bunun için arka planda açılmış olabilir.
    func markRead(id: UUID) {
        loadBookmarks()
        guard let bookmark = bookmark(with: id), !bookmark.isRead else { return }
        toggleRead(bookmark)
    }

    func assignBookmark(_ bookmark: Bookmark, to categoryID: UUID?) {
        bookmark.categoryId = categoryID
        bookmarkRepository.update(bookmark)
        loadBookmarks()
    }
    
    /// Arama yap
    func search(query: String) -> [Bookmark] {
        guard !query.isEmpty else { return bookmarks }
        return bookmarkRepository.search(query: query)
    }
    
    // MARK: - Private Methods
    
    func loadData() {
        Logger.app.logDebug("📥 [HomeViewModel] loadData called")
        isLoading = true
        loadBookmarks()
        loadCategories()
        
        // Context'in yerleşmesi için çok kısa bir bekleme ve UI yenileme
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.isLoading = false
            Logger.app.logDebug("✅ [HomeViewModel] loadData completed")
        }
    }
    
    private func loadBookmarks() {
        let fetched = bookmarkRepository.fetchAll()
        
        // ID bazlı tekilleştirme ve geçersiz (silinmiş/detached) nesneleri temizleme
        var seenIds = Set<UUID>()
        bookmarks = fetched.filter { bookmark in
            // SwiftData Safety: Detached veya silinmiş objeleri listeye alma
            guard bookmark.modelContext != nil else { return false }
            
            guard !seenIds.contains(bookmark.id) else { return false }
            seenIds.insert(bookmark.id)
            return true
        }

        ReminderService.shared.pruneReminders(validBookmarkIDs: Set(bookmarks.map(\.id)))
        ReminderService.shared.updateContent(bookmarks.map {
            .init(id: $0.id, title: $0.title, createdAt: $0.createdAt, isRead: $0.isRead)
        })
        
        // Rastgele keşif: ilk yüklemede veya mevcut seçim geçersiz/eksik kaldıysa yeniden seç
        let poolIDs = Set(randomDiscoveryPool.map(\.id))
        let targetCount = min(3, poolIDs.count)
        let validCurrent = randomBookmarkIDs.filter { poolIDs.contains($0) }
        if validCurrent.count < targetCount || validCurrent.count != randomBookmarkIDs.count {
            shuffleRandomBookmarks()
        }

        Logger.app.logDebug("📚 [HomeViewModel] Loaded \(bookmarks.count) unique and valid bookmarks")

        // Kaydetmede otomatik tweet özeti (cihaz-içi, Pro, arka plan)
        runAutoTweetSummaryIfNeeded()
    }

    // MARK: - Otomatik tweet özeti (cihaz-içi, Pro, arka plan)

    /// Özetsiz son tweet'leri cihaz-içi modelle sessizce özetler (pass başına en fazla 3).
    /// Yalnızca on-device → sıfır API maliyeti; asla buluta gitmez. Pro'ya özel, en iyi çaba.
    private func runAutoTweetSummaryIfNeeded() {
        guard !isAutoSummarizing else { return }
        guard SubscriptionManager.shared.isPro else { return }
        guard let summarizer = AISummaryProvider.onDeviceOnly() else { return }

        let candidateIDs = bookmarks
            .filter { $0.source == .twitter && !$0.hasAISummary && $0.modelContext != nil }
            .sorted { $0.createdAt > $1.createdAt }
            .prefix(3)
            .filter { let c = $0.contentForSummary; return c.count >= 40 && c.count <= 6000 }
            .map { $0.id }

        guard !candidateIDs.isEmpty else { return }
        isAutoSummarizing = true

        Task { [weak self] in
            guard let self else { return }
            defer { self.isAutoSummarizing = false }
            for id in candidateIDs {
                // Üretim öncesi tekrar doğrula (silinmiş/özetlenmiş olabilir)
                guard let bookmark = self.bookmarks.first(where: { $0.id == id }),
                      bookmark.modelContext != nil,
                      !bookmark.hasAISummary else { continue }
                let content = bookmark.contentForSummary
                let url = bookmark.url
                do {
                    let result = try await summarizer.summarize(text: content, url: url)
                    // Üretim sonrası tekrar doğrula ve kalıcı yaz
                    guard let target = self.bookmarks.first(where: { $0.id == id }),
                          target.modelContext != nil,
                          !target.hasAISummary else { continue }
                    target.aiSummary = result.summary
                    target.aiKeyPoints = result.keyPoints
                    target.aiSuggestedTags = result.suggestedTags
                    target.aiSummaryGeneratedAt = Date()
                    self.bookmarkRepository.update(target)
                } catch {
                    // En iyi çaba: sessizce geç
                    continue
                }
            }
        }
    }
    
    private func loadCategories() {
        categories = categoryRepository.fetchAll()
        
        let counts = NSCountedSet(array: categories.map { $0.name })
        for name in counts {
            if let nameStr = name as? String, counts.count(for: name) > 1 {
                Logger.app.logWarning("⚠️ [HomeViewModel] DUPLICATE CATEGORY NAME DETECTED: '\(nameStr)'")
                let ids = categories.filter { $0.name == nameStr }.map { $0.id }
                Logger.app.logDebug("   - IDs: \(ids)")
            }
        }
    }
    
    static func isOfflineOrNetworkError(_ error: Any?) -> Bool {
        let urlError: URLError?
        if let direct = error as? URLError {
            urlError = direct
        } else if let nsError = error as? NSError, nsError.domain == NSURLErrorDomain {
            urlError = URLError(URLError.Code(rawValue: nsError.code))
        } else {
            urlError = nil
        }

        guard let code = urlError?.code else { return false }
        switch code {
        case .notConnectedToInternet,
             .timedOut,
             .cannotFindHost,
             .cannotConnectToHost,
             .networkConnectionLost,
             .dnsLookupFailed,
             .dataNotAllowed,
             .internationalRoamingOff,
             .callIsActive:
            return true
        default:
            return false
        }
    }

    private func showOfflineSyncNotice() {
        offlineNoticeTask?.cancel()
        offlineNoticeMessage = LanguageManager.shared.localized("sync.notice.offline_queued")
        offlineNoticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.offlineNoticeMessage = nil
        }
    }

    deinit {
        offlineNoticeTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
}

// MARK: - Source with Count

struct SourceCount: Identifiable {
    let source: BookmarkSource
    let count: Int
    
    var id: String { source.rawValue }
}
