import Foundation
import Observation

// MARK: - Filter & Display Models

enum PodcastSourceFilter: Hashable, Identifiable, Sendable {
    case all
    case recent
    case favorites
    case unread
    case category(UUID)
    case source(BookmarkSource)

    var id: String {
        switch self {
        case .all: return "all"
        case .recent: return "recent"
        case .favorites: return "favorites"
        case .unread: return "unread"
        case .category(let uuid): return "category_\(uuid.uuidString)"
        case .source(let source): return "source_\(source.rawValue)"
        }
    }
}

struct PodcastSourceItem: Identifiable {
    let id: UUID
    let bookmark: Bookmark
    let title: String
    let domain: String?
    let note: String
    let source: BookmarkSource
    let categoryId: UUID?
    let createdAt: Date
    let isFavorite: Bool
    let isRead: Bool
    let isLimitedContent: Bool
    let relativeDate: String
}

struct PodcastSourceSection: Identifiable {
    enum Kind: Hashable, Sendable {
        case category(id: UUID, name: String, icon: String, colorHex: String)
        case uncategorized
    }

    let id: String
    let kind: Kind
    let items: [PodcastSourceItem]

    var totalCount: Int { items.count }

    var categoryID: UUID? {
        switch kind {
        case .category(let id, _, _, _): return id
        case .uncategorized: return nil
        }
    }
}

enum PodcastSelectionFeedback: Equatable, Sendable {
    case selected
    case deselected
    case limitReached
    case batchAdded(count: Int, truncatedByLimit: Bool)
    case batchAlreadySelected
}

// MARK: - Podcast Studio ViewModel

@MainActor
@Observable
final class PodcastStudioViewModel {
    static let maxSelectionCount = 5
    static let groupPreviewLimit = 3
    static let quickSelectLimit = 5

    private static let preferredSourceOrder: [BookmarkSource] = [
        .article, .youtube, .twitter, .reddit,
        .linkedin, .medium, .github, .instagram, .document, .manual, .other
    ]

    // MARK: - Selection State

    private(set) var selectedIDs: Set<UUID>
    private(set) var selectedOrder: [UUID]

    var selectedCount: Int { selectedIDs.count }
    var isAtSelectionLimit: Bool { selectedIDs.count >= Self.maxSelectionCount }

    // MARK: - Filter & Search State

    private(set) var selectedFilter: PodcastSourceFilter = .all
    private(set) var searchText: String = ""
    private(set) var activeSearchQuery: String = ""
    private(set) var expandedSectionIDs: Set<String> = []

    // MARK: - Cached Outputs

    private(set) var availableCategories: [Category] = []
    private(set) var availableSources: [BookmarkSource] = []
    private(set) var cachedSections: [PodcastSourceSection] = []
    private(set) var cachedFlatItems: [PodcastSourceItem] = []
    private(set) var recomputeCount: Int = 0

    var isGroupedMode: Bool {
        selectedFilter == .all && activeSearchQuery.isEmpty
    }

    var totalBookmarkCount: Int { sortedItems.count }

    var selectedItems: [PodcastSourceItem] {
        selectedOrder.compactMap { itemsByID[$0] }
    }

    var selectedBookmarks: [Bookmark] {
        selectedOrder.compactMap { itemsByID[$0]?.bookmark }
    }

    // MARK: - Internal Index

    @ObservationIgnored private var sortedItems: [PodcastSourceItem] = []
    @ObservationIgnored private var itemsByID: [UUID: PodcastSourceItem] = [:]
    @ObservationIgnored private var categoriesByID: [UUID: Category] = [:]
    @ObservationIgnored private var referenceDate: Date
    @ObservationIgnored private var searchDebounceTask: Task<Void, Never>?

    deinit {
        searchDebounceTask?.cancel()
    }

    // MARK: - Init

    init(
        bookmarks: [Bookmark] = [],
        categories: [Category] = [],
        initialSelection: Set<UUID> = [],
        referenceDate: Date = Date(),
        locale: Locale = LanguageManager.shared.currentLanguage.locale
    ) {
        self.referenceDate = referenceDate
        let validIDs = Set(bookmarks.map(\.id))
        let intersection = initialSelection.intersection(validIDs)
        self.selectedIDs = intersection
        self.selectedOrder = bookmarks
            .filter { intersection.contains($0.id) }
            .sorted { $0.createdAt > $1.createdAt }
            .map(\.id)

        configure(bookmarks: bookmarks, categories: categories, referenceDate: referenceDate, locale: locale)
    }

    // MARK: - Configuration & Indexing

    private static var relativeDateFormatters: [String: RelativeDateTimeFormatter] = [:]

    private static func cachedRelativeDateFormatter(for locale: Locale) -> RelativeDateTimeFormatter {
        let key = locale.identifier
        if let existing = relativeDateFormatters[key] {
            return existing
        }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.locale = locale
        relativeDateFormatters[key] = formatter
        return formatter
    }

    func configure(
        bookmarks: [Bookmark],
        categories: [Category],
        referenceDate: Date = Date(),
        locale: Locale = LanguageManager.shared.currentLanguage.locale
    ) {
        self.referenceDate = referenceDate

        let formatter = Self.cachedRelativeDateFormatter(for: locale)

        let sortedCategories = categories.sorted { lhs, rhs in
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.name.localizedCompare(rhs.name) == .orderedAscending
        }
        var catLookup: [UUID: Category] = [:]
        for category in sortedCategories {
            catLookup[category.id] = category
        }
        self.categoriesByID = catLookup

        var indexed: [PodcastSourceItem] = []
        indexed.reserveCapacity(bookmarks.count)
        var lookup: [UUID: PodcastSourceItem] = [:]
        lookup.reserveCapacity(bookmarks.count)
        var presentCategoryIDs = Set<UUID>()
        var presentSources = Set<BookmarkSource>()

        for bookmark in bookmarks {
            let domain: String?
            if let url = bookmark.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
                let parsed = BookmarkDisplayModel.displayDomain(from: url)
                domain = parsed.isEmpty ? nil : parsed
            } else {
                domain = nil
            }

            let item = PodcastSourceItem(
                id: bookmark.id,
                bookmark: bookmark,
                title: bookmark.title,
                domain: domain,
                note: bookmark.note,
                source: bookmark.source,
                categoryId: bookmark.categoryId,
                createdAt: bookmark.createdAt,
                isFavorite: bookmark.isFavorite,
                isRead: bookmark.isRead,
                isLimitedContent: Self.hasLimitedContent(bookmark),
                relativeDate: formatter.localizedString(for: bookmark.createdAt, relativeTo: referenceDate)
            )
            indexed.append(item)
            lookup[item.id] = item
            if let catId = bookmark.categoryId, catLookup[catId] != nil {
                presentCategoryIDs.insert(catId)
            }
            presentSources.insert(bookmark.source)
        }

        indexed.sort { $0.createdAt > $1.createdAt }
        self.sortedItems = indexed
        self.itemsByID = lookup
        self.availableCategories = sortedCategories.filter { presentCategoryIDs.contains($0.id) }
        self.availableSources = Self.preferredSourceOrder.filter { presentSources.contains($0) }

        let validIDs = Set(lookup.keys)
        selectedIDs.formIntersection(validIDs)
        selectedOrder.removeAll { !selectedIDs.contains($0) }

        if case .category(let activeCatID) = selectedFilter, !presentCategoryIDs.contains(activeCatID) {
            selectedFilter = .all
        } else if case .source(let activeSource) = selectedFilter, !presentSources.contains(activeSource) {
            selectedFilter = .all
        }

        rebuildResults()
    }

    // MARK: - Suitability

    /// Kaydın podcast senaryosu için anlamlı gövde metni/özeti olup olmadığını kontrol eder.
    /// Yalnızca URL veya boş içerikli kayıtlar sınırlı olarak işaretlenir (seçilebilir kalır).
    static func hasLimitedContent(_ bookmark: Bookmark) -> Bool {
        let trimmedURL = bookmark.url?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = bookmark.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasBodyNote = !trimmedNote.isEmpty && trimmedNote != trimmedURL
        let hasExtracted = !(bookmark.extractedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasSummary = !(bookmark.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasKeyPoints = bookmark.aiKeyPoints?.contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false

        return !(hasBodyNote || hasExtracted || hasSummary || hasKeyPoints)
    }

    // MARK: - Selection Actions

    @discardableResult
    func toggleSelection(for id: UUID) -> PodcastSelectionFeedback {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
            selectedOrder.removeAll { $0 == id }
            return .deselected
        }

        guard selectedIDs.count < Self.maxSelectionCount else {
            return .limitReached
        }

        guard itemsByID[id] != nil else { return .deselected }
        selectedIDs.insert(id)
        selectedOrder.append(id)
        return .selected
    }

    func removeSelection(_ id: UUID) {
        selectedIDs.remove(id)
        selectedOrder.removeAll { $0 == id }
    }

    func clearSelection() {
        selectedIDs.removeAll()
        selectedOrder.removeAll()
    }

    @discardableResult
    func selectLatest(inSection section: PodcastSourceSection, limit: Int = quickSelectLimit) -> PodcastSelectionFeedback {
        selectLatest(from: section.items, limit: limit)
    }

    @discardableResult
    func selectLatest(inCategory categoryID: UUID?, limit: Int = quickSelectLimit) -> PodcastSelectionFeedback {
        let candidates: [PodcastSourceItem]
        if let categoryID {
            candidates = sortedItems.filter { $0.categoryId == categoryID }
        } else {
            candidates = sortedItems.filter { item in
                guard let catId = item.categoryId else { return true }
                return categoriesByID[catId] == nil
            }
        }
        return selectLatest(from: candidates, limit: limit)
    }

    private func selectLatest(from orderedItems: [PodcastSourceItem], limit: Int) -> PodcastSelectionFeedback {
        let unselected = orderedItems.filter { !selectedIDs.contains($0.id) }
        guard !unselected.isEmpty else {
            return .batchAlreadySelected
        }

        let remaining = max(0, Self.maxSelectionCount - selectedIDs.count)
        guard remaining > 0 else {
            return .limitReached
        }

        let desiredCount = min(limit, unselected.count)
        let toAdd = Array(unselected.prefix(min(desiredCount, remaining)))
        for item in toAdd {
            selectedIDs.insert(item.id)
            selectedOrder.append(item.id)
        }

        return .batchAdded(count: toAdd.count, truncatedByLimit: desiredCount > remaining)
    }

    // MARK: - Section Expansion

    func isSectionExpanded(_ sectionID: String) -> Bool {
        expandedSectionIDs.contains(sectionID)
    }

    func toggleSectionExpanded(_ sectionID: String) {
        if expandedSectionIDs.contains(sectionID) {
            expandedSectionIDs.remove(sectionID)
        } else {
            expandedSectionIDs.insert(sectionID)
        }
    }

    func visibleItems(for section: PodcastSourceSection) -> [PodcastSourceItem] {
        if expandedSectionIDs.contains(section.id) || section.items.count <= Self.groupPreviewLimit {
            return section.items
        }
        return Array(section.items.prefix(Self.groupPreviewLimit))
    }

    // MARK: - Filter & Search

    func setFilter(_ filter: PodcastSourceFilter) {
        guard selectedFilter != filter else { return }
        selectedFilter = filter
        rebuildResults()
    }

    func setSearchText(_ text: String, debounceNanoseconds: UInt64 = 160_000_000) {
        searchText = text
        searchDebounceTask?.cancel()

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if !activeSearchQuery.isEmpty {
                activeSearchQuery = ""
                rebuildResults()
            }
            return
        }

        searchDebounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: debounceNanoseconds)
            guard !Task.isCancelled, let self else { return }
            if self.activeSearchQuery != trimmed {
                self.activeSearchQuery = trimmed
                self.rebuildResults()
            }
        }
    }

    func applySearchImmediately(_ text: String) {
        searchDebounceTask?.cancel()
        searchText = text
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if activeSearchQuery != trimmed {
            activeSearchQuery = trimmed
            rebuildResults()
        }
    }

    func resetFilters() {
        searchDebounceTask?.cancel()
        let filterChanged = selectedFilter != .all
        let queryChanged = !activeSearchQuery.isEmpty
        searchText = ""
        activeSearchQuery = ""
        selectedFilter = .all
        if filterChanged || queryChanged {
            rebuildResults()
        }
    }

    // MARK: - Cached Computation

    private func rebuildResults() {
        recomputeCount += 1

        if isGroupedMode {
            cachedSections = buildGroupedSections(from: sortedItems)
            cachedFlatItems = sortedItems
            return
        }

        cachedSections = []
        let query = activeSearchQuery

        cachedFlatItems = sortedItems.filter { item in
            matchesFilter(item, filter: selectedFilter) &&
            (query.isEmpty || matchesSearch(item, query: query))
        }
    }

    private func matchesFilter(_ item: PodcastSourceItem, filter: PodcastSourceFilter) -> Bool {
        switch filter {
        case .all:
            return true
        case .recent:
            return SmartListKind.recent.matches(item.bookmark, referenceDate: referenceDate)
        case .favorites:
            return SmartListKind.favorites.matches(item.bookmark, referenceDate: referenceDate)
        case .unread:
            return SmartListKind.unread.matches(item.bookmark, referenceDate: referenceDate)
        case .category(let categoryID):
            return item.categoryId == categoryID
        case .source(let source):
            return item.source == source
        }
    }

    private func matchesSearch(_ item: PodcastSourceItem, query: String) -> Bool {
        if item.title.localizedCaseInsensitiveContains(query) {
            return true
        }
        if let domain = item.domain, domain.localizedCaseInsensitiveContains(query) {
            return true
        }
        if !item.note.isEmpty && item.note.localizedCaseInsensitiveContains(query) {
            return true
        }
        return false
    }

    private func buildGroupedSections(from items: [PodcastSourceItem]) -> [PodcastSourceSection] {
        var groupedByCategory: [UUID: [PodcastSourceItem]] = [:]
        var uncategorized: [PodcastSourceItem] = []

        for item in items {
            if let catId = item.categoryId, categoriesByID[catId] != nil {
                groupedByCategory[catId, default: []].append(item)
            } else {
                uncategorized.append(item)
            }
        }

        var sections: [PodcastSourceSection] = []
        sections.reserveCapacity(availableCategories.count + (uncategorized.isEmpty ? 0 : 1))

        for category in availableCategories {
            guard let catItems = groupedByCategory[category.id], !catItems.isEmpty else { continue }
            sections.append(
                PodcastSourceSection(
                    id: "cat-\(category.id.uuidString)",
                    kind: .category(
                        id: category.id,
                        name: category.name,
                        icon: category.icon,
                        colorHex: category.colorHex
                    ),
                    items: catItems
                )
            )
        }

        if !uncategorized.isEmpty {
            sections.append(
                PodcastSourceSection(
                    id: "uncategorized",
                    kind: .uncategorized,
                    items: uncategorized
                )
            )
        }

        return sections
    }
}
