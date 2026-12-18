import SwiftData
import SwiftUI
import XCTest
@testable import Social_Bookmark

@MainActor
final class PodcastStudioViewModelTests: XCTestCase {

    // MARK: - Selection & 5-Limit Tests

    func testInitialSelectionPreservesValidIDsAndIgnoresUnknownIDs() {
        let b1 = makeBookmark(title: "Birinci", createdAtOffset: -60)
        let b2 = makeBookmark(title: "İkinci", createdAtOffset: -120)
        let unknownID = UUID()

        let vm = PodcastStudioViewModel(
            bookmarks: [b1, b2],
            categories: [],
            initialSelection: [b1.id, unknownID]
        )

        XCTAssertEqual(vm.selectedIDs, [b1.id])
        XCTAssertEqual(vm.selectedCount, 1)
        XCTAssertEqual(vm.selectedItems.map(\.id), [b1.id])
        XCTAssertEqual(vm.selectedBookmarks.map(\.id), [b1.id])
        XCTAssertFalse(vm.isAtSelectionLimit)
    }

    func testToggleSelectionEnforcesFiveItemLimitAndAllowsRemoval() {
        let bookmarks = (0..<7).map { idx in
            makeBookmark(title: "Kayıt \(idx)", createdAtOffset: TimeInterval(-idx * 60))
        }
        let vm = PodcastStudioViewModel(bookmarks: bookmarks)

        for idx in 0..<5 {
            XCTAssertEqual(vm.toggleSelection(for: bookmarks[idx].id), .selected)
        }
        XCTAssertEqual(vm.selectedCount, 5)
        XCTAssertTrue(vm.isAtSelectionLimit)

        // 6th item hits limit
        XCTAssertEqual(vm.toggleSelection(for: bookmarks[5].id), .limitReached)
        XCTAssertEqual(vm.selectedCount, 5)
        XCTAssertFalse(vm.selectedIDs.contains(bookmarks[5].id))

        // Removing one frees slot for another
        vm.removeSelection(bookmarks[0].id)
        XCTAssertEqual(vm.selectedCount, 4)
        XCTAssertFalse(vm.isAtSelectionLimit)

        XCTAssertEqual(vm.toggleSelection(for: bookmarks[5].id), .selected)
        XCTAssertEqual(vm.selectedCount, 5)
        XCTAssertEqual(vm.selectedOrder.last, bookmarks[5].id)

        // Toggling already selected item deselects it
        XCTAssertEqual(vm.toggleSelection(for: bookmarks[5].id), .deselected)
        XCTAssertEqual(vm.selectedCount, 4)
    }

    func testQuickSelectLatestFiveInCategoryAddsNewestFirstAndRespectsRemainingSlots() {
        let tech = Category(name: "Teknoloji", icon: "laptopcomputer", colorHex: "#5856D6", order: 0)
        let otherCat = Category(name: "İş", icon: "briefcase.fill", colorHex: "#007AFF", order: 1)

        // 8 items in tech, newest is index 0
        let techBookmarks = (0..<8).map { idx in
            makeBookmark(
                title: "Tech \(idx)",
                categoryId: tech.id,
                createdAtOffset: TimeInterval(-idx * 60)
            )
        }
        let workBookmarks = (0..<4).map { idx in
            makeBookmark(
                title: "Work \(idx)",
                categoryId: otherCat.id,
                createdAtOffset: TimeInterval(-(100 + idx) * 60)
            )
        }

        let vm = PodcastStudioViewModel(
            bookmarks: techBookmarks + workBookmarks,
            categories: [tech, otherCat]
        )

        // 1. Pre-select 3 items from Work -> 2 slots left
        for idx in 0..<3 {
            XCTAssertEqual(vm.toggleSelection(for: workBookmarks[idx].id), .selected)
        }
        XCTAssertEqual(vm.selectedCount, 3)

        // 2. Quick select latest 5 from Tech -> only 2 remaining slots filled + truncated warning
        let feedback = vm.selectLatest(inCategory: tech.id)
        XCTAssertEqual(feedback, .batchAdded(count: 2, truncatedByLimit: true))
        XCTAssertEqual(vm.selectedCount, 5)
        XCTAssertTrue(vm.selectedIDs.contains(techBookmarks[0].id))
        XCTAssertTrue(vm.selectedIDs.contains(techBookmarks[1].id))
        XCTAssertFalse(vm.selectedIDs.contains(techBookmarks[2].id))

        // 3. Another quick select when full -> limitReached
        XCTAssertEqual(vm.selectLatest(inCategory: otherCat.id), .limitReached)

        // 4. Clear and quick select latest 5 from Tech -> 5 added, not truncated
        vm.clearSelection()
        XCTAssertEqual(vm.selectLatest(inCategory: tech.id), .batchAdded(count: 5, truncatedByLimit: false))
        XCTAssertEqual(vm.selectedCount, 5)
        for idx in 0..<5 {
            XCTAssertTrue(vm.selectedIDs.contains(techBookmarks[idx].id))
        }

        // 5. Quick select when remaining=2 and category has exactly 1 unselected -> not truncated
        vm.clearSelection()
        XCTAssertEqual(vm.toggleSelection(for: techBookmarks[0].id), .selected)
        XCTAssertEqual(vm.toggleSelection(for: techBookmarks[1].id), .selected)
        XCTAssertEqual(vm.toggleSelection(for: techBookmarks[2].id), .selected)
        XCTAssertEqual(vm.selectLatest(inCategory: otherCat.id, limit: 1), .batchAdded(count: 1, truncatedByLimit: false))
        XCTAssertEqual(vm.selectedCount, 4)
    }

    func testQuickSelectWhenAllCategoryItemsAlreadySelectedReturnsAlreadySelected() {
        let cat = Category(name: "Okuma", icon: "book.fill", colorHex: "#34C759", order: 0)
        let b1 = makeBookmark(title: "A", categoryId: cat.id, createdAtOffset: -60)
        let b2 = makeBookmark(title: "B", categoryId: cat.id, createdAtOffset: -120)

        let vm = PodcastStudioViewModel(bookmarks: [b1, b2], categories: [cat])
        XCTAssertEqual(vm.selectLatest(inCategory: cat.id), .batchAdded(count: 2, truncatedByLimit: false))
        XCTAssertEqual(vm.selectLatest(inCategory: cat.id), .batchAlreadySelected)
    }

    // MARK: - Grouping & Expand Tests

    func testGroupedSectionsOrderPreviewLimitThreeExpandAndUncategorizedGroup() {
        let cat1 = Category(name: "Birinci", icon: "star", colorHex: "#FF9500", order: 0)
        let cat2 = Category(name: "İkinci", icon: "folder", colorHex: "#007AFF", order: 1)
        let emptyCat = Category(name: "Boş", icon: "tray", colorHex: "#8E8E93", order: 2)

        let cat1Items = (0..<5).map { idx in
            makeBookmark(title: "C1-\(idx)", categoryId: cat1.id, createdAtOffset: TimeInterval(-idx * 60))
        }
        let cat2Items = (0..<2).map { idx in
            makeBookmark(title: "C2-\(idx)", categoryId: cat2.id, createdAtOffset: TimeInterval(-idx * 60))
        }
        let uncategorized = makeBookmark(title: "Kategorisiz", categoryId: nil, createdAtOffset: -10)
        let orphanCat = makeBookmark(title: "Yetim Kategori", categoryId: UUID(), createdAtOffset: -20)

        let vm = PodcastStudioViewModel(
            bookmarks: cat1Items + cat2Items + [uncategorized, orphanCat],
            categories: [cat2, emptyCat, cat1] // deliberately unsorted input
        )

        XCTAssertTrue(vm.isGroupedMode)
        XCTAssertEqual(vm.availableCategories.map(\.id), [cat1.id, cat2.id])
        XCTAssertEqual(vm.cachedSections.count, 3)
        XCTAssertEqual(vm.cachedSections[0].categoryID, cat1.id)
        XCTAssertEqual(vm.cachedSections[0].totalCount, 5)
        XCTAssertEqual(vm.cachedSections[1].categoryID, cat2.id)
        XCTAssertEqual(vm.cachedSections[1].totalCount, 2)
        XCTAssertEqual(vm.cachedSections[2].kind, .uncategorized)
        XCTAssertEqual(vm.cachedSections[2].totalCount, 2)

        // Collapsed shows newest 3
        let firstSection = vm.cachedSections[0]
        XCTAssertEqual(vm.visibleItems(for: firstSection).map(\.title), ["C1-0", "C1-1", "C1-2"])

        // Expand shows all 5
        vm.toggleSectionExpanded(firstSection.id)
        XCTAssertTrue(vm.isSectionExpanded(firstSection.id))
        XCTAssertEqual(vm.visibleItems(for: firstSection).count, 5)

        // Quick select on uncategorized selects both
        XCTAssertEqual(vm.selectLatest(inCategory: nil), .batchAdded(count: 2, truncatedByLimit: false))
        XCTAssertEqual(vm.selectedIDs, [uncategorized.id, orphanCat.id])
    }

    // MARK: - Filter & Search Tests

    func testFilterChipsSmartListsCategoriesAndAvailableSources() {
        let now = Date()
        let cat = Category(name: "Araştırma", icon: "magnifyingglass", colorHex: "#FF9500", order: 0)

        let recentUnreadArticle = makeBookmark(
            title: "Yeni Makale",
            url: "https://example.com/post",
            note: "Detaylı not",
            source: .article,
            isRead: false,
            isFavorite: false,
            categoryId: cat.id,
            createdAt: now.addingTimeInterval(-3600)
        )
        let oldFavoriteYouTube = makeBookmark(
            title: "Eski Video",
            url: "https://youtu.be/abc",
            note: "Video özeti",
            source: .youtube,
            isRead: true,
            isFavorite: true,
            categoryId: nil,
            createdAt: now.addingTimeInterval(-20 * 24 * 3600)
        )
        let unreadTweet = makeBookmark(
            title: "X Paylaşımı",
            url: "https://x.com/user/status/1",
            note: "Kısa thread",
            source: .twitter,
            isRead: false,
            isFavorite: true,
            categoryId: nil,
            createdAt: now.addingTimeInterval(-2 * 24 * 3600)
        )

        let vm = PodcastStudioViewModel(
            bookmarks: [recentUnreadArticle, oldFavoriteYouTube, unreadTweet],
            categories: [cat],
            referenceDate: now
        )

        // Only present sources appear in preferred order
        XCTAssertEqual(vm.availableSources, [.article, .youtube, .twitter])

        vm.setFilter(.recent)
        XCTAssertFalse(vm.isGroupedMode)
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [recentUnreadArticle.id, unreadTweet.id])

        vm.setFilter(.favorites)
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [unreadTweet.id, oldFavoriteYouTube.id])

        vm.setFilter(.unread)
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [recentUnreadArticle.id, unreadTweet.id])

        vm.setFilter(.category(cat.id))
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [recentUnreadArticle.id])

        vm.setFilter(.source(.youtube))
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [oldFavoriteYouTube.id])
    }

    func testSearchMatchesTitleDomainAndNoteAndDebounceDoesNotRecomputePerSelection() async {
        let bTitle = makeBookmark(
            title: "SwiftUI Performans Rehberi",
            url: "https://example.org/a",
            note: "Genel"
        )
        let bDomain = makeBookmark(
            title: "Harika Yazı",
            url: "https://www.developer.apple.com/documentation",
            note: "Başka not"
        )
        let bNote = makeBookmark(
            title: "Podcast Fikirleri",
            url: "https://news.ycombinator.com",
            note: "Yapay zekâ ses sentezi hakkında"
        )

        let vm = PodcastStudioViewModel(bookmarks: [bTitle, bDomain, bNote])
        let initialRecomputes = vm.recomputeCount

        // Toggling selection must NOT trigger recompute
        _ = vm.toggleSelection(for: bTitle.id)
        XCTAssertEqual(vm.recomputeCount, initialRecomputes)

        // Search by domain (without www.)
        vm.applySearchImmediately("developer.apple")
        XCTAssertFalse(vm.isGroupedMode)
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [bDomain.id])

        // Search by note
        vm.applySearchImmediately("ses sentezi")
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [bNote.id])

        // Search by title
        vm.applySearchImmediately("performans")
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [bTitle.id])

        // Debounced search cancels stale query
        vm.setSearchText("performans", debounceNanoseconds: 60_000_000)
        vm.setSearchText("sentezi", debounceNanoseconds: 30_000_000)
        try? await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(vm.activeSearchQuery, "sentezi")
        XCTAssertEqual(vm.cachedFlatItems.map(\.id), [bNote.id])

        // Clearing search returns to grouped mode immediately
        vm.setSearchText("", debounceNanoseconds: 200_000_000)
        XCTAssertTrue(vm.isGroupedMode)
        XCTAssertEqual(vm.activeSearchQuery, "")
    }

    // MARK: - Suitability ("Sınırlı içerik") Tests

    func testLimitedContentDetection() {
        let urlOnly = Bookmark(title: "Sadece Link", url: "https://example.com", note: "")
        XCTAssertTrue(PodcastStudioViewModel.hasLimitedContent(urlOnly))

        let emptyAll = Bookmark(title: "Boş Kayıt", url: nil, note: "   ")
        XCTAssertTrue(PodcastStudioViewModel.hasLimitedContent(emptyAll))

        let noteSameAsURL = Bookmark(title: "Link", url: "https://example.com", note: "https://example.com")
        XCTAssertTrue(PodcastStudioViewModel.hasLimitedContent(noteSameAsURL))

        let withNote = Bookmark(title: "Notlu", url: "https://example.com", note: "Bu yazının ana fikri...")
        XCTAssertFalse(PodcastStudioViewModel.hasLimitedContent(withNote))

        let withOCR = Bookmark(title: "Ekran görüntüsü", url: nil, note: "", extractedText: "Çıkarılan metin")
        XCTAssertFalse(PodcastStudioViewModel.hasLimitedContent(withOCR))

        let withAISummary = Bookmark(title: "Özetli", url: "https://example.com", note: "")
        withAISummary.aiSummary = "Yapay zekâ özeti"
        XCTAssertFalse(PodcastStudioViewModel.hasLimitedContent(withAISummary))

        let withKeyPoints = Bookmark(title: "Kilit noktalı", url: "https://example.com", note: "")
        withKeyPoints.aiKeyPoints = ["Birinci nokta"]
        XCTAssertFalse(PodcastStudioViewModel.hasLimitedContent(withKeyPoints))

        // Limited-content items are still selectable
        let vm = PodcastStudioViewModel(bookmarks: [urlOnly])
        XCTAssertEqual(vm.toggleSelection(for: urlOnly.id), .selected)
        XCTAssertEqual(vm.selectedCount, 1)
    }

    // MARK: - 1000-Bookmark Scale & UI Snapshot / Localization Tests

    func testThousandBookmarksGroupingAndFilteringIsFast() {
        let categories = Category.createDefaults()
        let allSources = BookmarkSource.allCases
        let bookmarks: [Bookmark] = (0..<1000).map { idx in
            let noteText = idx % 5 == 0 ? "" : "Önemli not içeriği \(idx)"
            let source = allSources[idx % allSources.count]
            let catID: UUID? = idx % 10 == 9 ? nil : categories[idx % categories.count].id
            return makeBookmark(
                title: "Bookmark #\(idx) Yapay Zeka ve SwiftUI",
                url: "https://example\(idx % 10).com/item/\(idx)",
                note: noteText,
                source: source,
                isRead: idx % 2 == 0,
                isFavorite: idx % 7 == 0,
                categoryId: catID,
                createdAtOffset: TimeInterval(-idx * 60)
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let vm = PodcastStudioViewModel(bookmarks: bookmarks, categories: categories)
        vm.setFilter(.favorites)
        vm.applySearchImmediately("example3.com")
        vm.resetFilters()
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(vm.totalBookmarkCount, 1000)
        XCTAssertTrue(vm.isGroupedMode)
        XCTAssertLessThan(elapsed, 1.0, "1000-bookmark indexing + filter took too long: \(elapsed)s")
    }

    func testNewStudioSourcePickerLocalizationKeysExistInTurkishAndEnglish() {
        let keys = [
            "podcast.sources.empty_hint",
            "podcast.sources.selected_count_a11y %lld %lld",
            "podcast.sources.search_placeholder",
            "podcast.sources.search_clear",
            "podcast.sources.filter.all",
            "podcast.sources.other_group",
            "podcast.sources.see_all_count %lld",
            "podcast.sources.show_less",
            "podcast.sources.select_latest_five",
            "podcast.sources.context_add_latest_five",
            "podcast.sources.limited_content",
            "podcast.sources.max_limit_toast",
            "podcast.sources.limit_partial_added %lld",
            "podcast.sources.already_selected_toast",
            "podcast.sources.empty_results_title",
            "podcast.sources.empty_results_subtitle",
            "podcast.sources.empty_library_title",
            "podcast.sources.empty_library_subtitle",
            "podcast.sources.clear_filter",
            "podcast.sources.remove_format %@",
            "podcast.sources.selected_value",
            "podcast.sources.not_selected_value",
            "podcast.settings.expand_hint"
        ]

        let appBundle = Bundle(for: PodcastEpisodeStore.self)
        for lang in ["tr", "en"] {
            guard let path = appBundle.path(forResource: lang, ofType: "lproj"),
                  let bundle = Bundle(path: path) else {
                XCTFail("Missing lproj bundle for \(lang)")
                continue
            }
            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "__MISSING__", table: nil)
                XCTAssertNotEqual(value, "__MISSING__", "Missing \(lang) localization for \(key)")
                XCTAssertFalse(value.isEmpty)
            }
        }
    }

    func testStudioSourceRowFitsDynamicTypeWithoutHorizontalOverflow() {
        let bookmark = makeBookmark(
            title: "Çok uzun Türkçe başlık ile Dynamic Type erişilebilirlik boyutu testi burada kontrol ediliyor",
            url: "https://example.com",
            note: ""
        )
        let vm = PodcastStudioViewModel(bookmarks: [bookmark])
        guard let item = vm.cachedFlatItems.first else {
            XCTFail("Expected item")
            return
        }

        for width in [CGFloat(343), CGFloat(370)] {
            for typeSize in [DynamicTypeSize.large, .accessibility2, .accessibility4] {
                let row = PodcastSourceRow(
                    item: item,
                    isSelected: true,
                    isDimmed: false,
                    action: {}
                )
                .environment(\.dynamicTypeSize, typeSize)

                let controller = UIHostingController(rootView: row)
                let size = controller.sizeThatFits(
                    in: CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
                )
                XCTAssertGreaterThan(size.height, 0)
                XCTAssertLessThanOrEqual(size.width, width + 0.5, "PodcastSourceRow overflowed at width \(width), \(typeSize)")
            }
        }
    }

    // MARK: - Helpers

    private func makeBookmark(
        title: String,
        url: String? = "https://example.com",
        note: String = "İçerik notu",
        source: BookmarkSource = .article,
        isRead: Bool = false,
        isFavorite: Bool = false,
        categoryId: UUID? = nil,
        createdAt: Date? = nil,
        createdAtOffset: TimeInterval = 0
    ) -> Bookmark {
        let b = Bookmark(
            title: title,
            url: url,
            note: note,
            source: source,
            isRead: isRead,
            isFavorite: isFavorite,
            categoryId: categoryId
        )
        b.createdAt = createdAt ?? Date().addingTimeInterval(createdAtOffset)
        return b
    }
}
