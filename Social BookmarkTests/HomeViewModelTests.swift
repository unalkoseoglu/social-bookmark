//
//  HomeViewModelTests.swift
//  Social BookmarkTests
//
//  HomeViewModel testleri
//

import XCTest
import SwiftUI
@testable import Social_Bookmark

@MainActor
final class HomeViewModelTests: XCTestCase {
    
    // MARK: - Properties
    
    var mockBookmarkRepo: MockBookmarkRepository!
    var mockCategoryRepo: MockCategoryRepository!
    var viewModel: HomeViewModel!
    
    // MARK: - Setup & Teardown
    
    override func setUpWithError() throws {
        mockBookmarkRepo = MockBookmarkRepository()
        mockCategoryRepo = MockCategoryRepository()
        viewModel = HomeViewModel(
            bookmarkRepository: mockBookmarkRepo,
            categoryRepository: mockCategoryRepo
        )
    }
    
    override func tearDownWithError() throws {
        mockBookmarkRepo.reset()
        mockCategoryRepo.reset()
        viewModel = nil
    }
    
    // MARK: - Computed Properties Tests
    
    func testTotalCount() {
        // Given
        XCTAssertEqual(viewModel.totalCount, 0)
        
        // When
        mockBookmarkRepo.addSampleData()
        
        // Then
        XCTAssertEqual(viewModel.totalCount, 5)
    }
    
    func testUnreadCount() {
        // Given
        mockBookmarkRepo.addSampleData()
        
        // When
        let unreadCount = mockBookmarkRepo.unreadCount
        
        // Then
        XCTAssertEqual(unreadCount, 4) // 1 tanesi read
    }
    
    func testAllBookmarks() {
        // Given
        mockBookmarkRepo.addSampleData()
        viewModel.loadData()
        
        // When
        let bookmarks = viewModel.allBookmarks
        
        // Then
        XCTAssertEqual(bookmarks.count, 5)
    }
    
    func testRecentBookmarks() {
        // Given
        mockBookmarkRepo.addSampleData()
        viewModel.loadData()
        
        // When
        let recent = viewModel.recentBookmarks
        
        // Then
        XCTAssertLessThanOrEqual(recent.count, 10)
    }
    
    // MARK: - Search Tests
    
    func testSearch() {
        // Given
        mockBookmarkRepo.addSampleData()
        
        // When
        let results = viewModel.search(query: "Swift")
        
        // Then
        XCTAssertEqual(results.count, 1)
    }
    
    func testSearchEmptyReturnsAll() {
        // Given
        mockBookmarkRepo.addSampleData()
        viewModel.loadData()
        
        // When
        let results = viewModel.search(query: "")
        
        // Then
        XCTAssertEqual(results.count, 5)
    }
    
    // MARK: - Bookmark Actions Tests
    
    func testToggleReadStatus() {
        // Given
        let bookmark = Bookmark(title: "Test", isRead: false)
        mockBookmarkRepo.create(bookmark)
        
        // When
        viewModel.toggleRead(bookmark)
        
        // Then
        XCTAssertTrue(bookmark.isRead)
        XCTAssertEqual(mockBookmarkRepo.updateCallCount, 1)
    }
    
    func testToggleFavorite() {
        // Given
        let bookmark = Bookmark(title: "Test", isFavorite: false)
        mockBookmarkRepo.create(bookmark)
        
        // When
        viewModel.toggleFavorite(bookmark)
        
        // Then
        XCTAssertTrue(bookmark.isFavorite)
        XCTAssertEqual(mockBookmarkRepo.updateCallCount, 1)
    }
    
    func testDeleteBookmark() {
        // Given
        mockBookmarkRepo.addSampleData()
        let initialCount = mockBookmarkRepo.count
        let bookmarkToDelete = mockBookmarkRepo.fetchAll().first!
        
        // When
        viewModel.deleteBookmark(bookmarkToDelete)
        
        // Then
        XCTAssertEqual(mockBookmarkRepo.count, initialCount - 1)
        XCTAssertEqual(mockBookmarkRepo.deleteCallCount, 1)
    }
    
    // MARK: - Category Tests
    
    func testAddCategory() {
        // Given
        let category = Category(name: "Test Category")
        
        // When
        viewModel.addCategory(category)
        
        // Then
        XCTAssertEqual(mockCategoryRepo.createCallCount, 1)
    }
    
    func testDeleteCategory() {
        // Given
        let category = Category(name: "Test Category")
        mockCategoryRepo.create(category)
        
        // When
        viewModel.deleteCategory(category)
        
        // Then
        XCTAssertEqual(mockCategoryRepo.deleteCallCount, 1)
    }
    
    func testBookmarkCountForCategory() {
        // Given
        let category = Category(name: "Test")
        let bookmark = Bookmark(title: "Test", categoryId: category.id)
        mockCategoryRepo.create(category)
        mockBookmarkRepo.create(bookmark)
        viewModel.loadData()
        
        // When
        let count = viewModel.bookmarkCount(for: category)
        
        // Then
        XCTAssertEqual(count, 1)
    }

    // MARK: - UI-01 Regression Tests

    func testRandomDiscoveryExcludesRecentDisplayedBookmarks() {
        // Given: 9 bookmarks with distinct createdAt timestamps
        let now = Date()
        for index in 0..<9 {
            let bookmark = Bookmark(title: "Bookmark \(index)")
            bookmark.createdAt = now.addingTimeInterval(TimeInterval(-index * 60))
            mockBookmarkRepo.create(bookmark)
        }
        viewModel.loadData()

        // When
        let recentIDs = Set(viewModel.recentDisplayBookmarks.prefix(HomeViewModel.recentDisplayLimit).map(\.id))
        let randomIDs = Set(viewModel.randomDisplayBookmarks.map(\.id))

        // Then
        XCTAssertEqual(recentIDs.count, 6)
        XCTAssertEqual(randomIDs.count, 3)
        XCTAssertTrue(recentIDs.isDisjoint(with: randomIDs))
    }

    func testRandomDiscoveryEmptyWhenSixOrFewerBookmarks() {
        // Given: 6 bookmarks (all fit in recent)
        let now = Date()
        for index in 0..<6 {
            let bookmark = Bookmark(title: "Bookmark \(index)")
            bookmark.createdAt = now.addingTimeInterval(TimeInterval(-index * 60))
            mockBookmarkRepo.create(bookmark)
        }
        viewModel.loadData()

        // Then
        XCTAssertTrue(viewModel.randomDisplayBookmarks.isEmpty)
    }

    func testSyncDidFailOfflineURLErrorDoesNotSetModalErrorMessage() {
        // Given
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.offlineNoticeMessage)

        // When
        NotificationCenter.default.post(
            name: .syncDidFail,
            object: URLError(.notConnectedToInternet)
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // Then
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNotNil(viewModel.offlineNoticeMessage)
        XCTAssertFalse(viewModel.isSessionExpiredError)
    }

    func testSyncDidFailUsageLimitErrorStillShowsModalError() {
        // When
        NotificationCenter.default.post(
            name: .syncDidFail,
            object: UsageLimitError.bookmarkLimitReached
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // Then
        XCTAssertEqual(viewModel.errorMessage, UsageLimitError.bookmarkLimitReached.localizedDescription)
        XCTAssertFalse(viewModel.isSessionExpiredError)
    }

    func testAuthSessionExpiredUsesSafeLocalDataMessageAndFlag() {
        // When
        NotificationCenter.default.post(name: .authSessionExpired, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        // Then
        XCTAssertEqual(
            viewModel.errorMessage,
            LanguageManager.shared.localized("auth.error.session_expired")
        )
        XCTAssertTrue(viewModel.isSessionExpiredError)
    }

    func testContentPreviewShowsDomainWithoutWWWWhenNoNote() {
        // Given
        let bookmark = Bookmark(
            title: "Figma Auto Layout",
            url: "https://www.linkedin.com/posts/designer_figma-autolayout",
            note: "",
            source: .linkedin
        )

        // When
        let displayModel = BookmarkDisplayModel(bookmark: bookmark)

        // Then
        XCTAssertEqual(displayModel.contentPreview, "linkedin.com")
    }

    func testReaderThemeSystemResolvesToSystemColorScheme() {
        XCTAssertEqual(ReaderTheme.system.resolved(for: .light), .light)
        XCTAssertEqual(ReaderTheme.system.resolved(for: .dark), .dark)
        XCTAssertEqual(ReaderTheme.sepia.resolved(for: .dark), .sepia)
        XCTAssertEqual(ReaderTheme.sepia.preferredColorScheme(for: .dark), .light)
        XCTAssertEqual(ReaderTheme.dark.preferredColorScheme(for: .light), .dark)
        XCTAssertEqual(ReaderTheme.black.preferredColorScheme(for: .light), .dark)
    }

    // MARK: - UI-02 Regression Tests

    func testIsDomainPreviewTrueOnlyWhenShowingDomainFallback() {
        let urlOnly = BookmarkDisplayModel(
            bookmark: Bookmark(
                title: "Apple HIG",
                url: "https://developer.apple.com/design/human-interface-guidelines",
                note: "",
                source: .article
            )
        )
        XCTAssertTrue(urlOnly.isDomainPreview)
        XCTAssertEqual(urlOnly.contentPreview, "developer.apple.com")

        let withNote = BookmarkDisplayModel(
            bookmark: Bookmark(
                title: "Apple HIG",
                url: "https://developer.apple.com/design",
                note: "Kısa not içeriği",
                source: .article
            )
        )
        XCTAssertFalse(withNote.isDomainPreview)

        let withExtractedText = BookmarkDisplayModel(
            bookmark: Bookmark(
                title: "OCR",
                url: "https://developer.apple.com",
                note: "",
                source: .article,
                extractedText: "Çıkarılmış metin"
            )
        )
        XCTAssertFalse(withExtractedText.isDomainPreview)

        let emptyAll = BookmarkDisplayModel(
            bookmark: Bookmark(
                title: "Boş kayıt",
                url: nil,
                note: "",
                source: .manual
            )
        )
        XCTAssertFalse(emptyAll.isDomainPreview)
    }

    func testDetailFontSizesAlwaysKeepTitleLargerThanMetaAndBody() {
        // Normal Dynamic Type (large): title=28, body=17, subheadline=15
        let normalDefault = BookmarkDetailView.resolvedFontSizes(
            readerFontSize: 14,
            scaledTitleMetric: 28,
            scaledBodyMetric: 17,
            scaledMetaMetric: 15
        )
        XCTAssertEqual(normalDefault.title, 21, accuracy: 0.01)
        XCTAssertEqual(normalDefault.body, 14, accuracy: 0.01)
        XCTAssertGreaterThan(normalDefault.title, 15)
        XCTAssertGreaterThan(normalDefault.title, normalDefault.body)

        // Accessibility Large (AX3): title=48, body=40, subheadline=36
        let axLargeDefault = BookmarkDetailView.resolvedFontSizes(
            readerFontSize: 14,
            scaledTitleMetric: 48,
            scaledBodyMetric: 40,
            scaledMetaMetric: 36
        )
        XCTAssertGreaterThan(axLargeDefault.title, 36)
        XCTAssertGreaterThan(axLargeDefault.title, axLargeDefault.body)

        // Accessibility ExtraExtraExtraLarge (AX5) with max slider (32): title=58, body=53, subheadline=49
        let axMax = BookmarkDetailView.resolvedFontSizes(
            readerFontSize: 32,
            scaledTitleMetric: 58,
            scaledBodyMetric: 53,
            scaledMetaMetric: 49
        )
        XCTAssertGreaterThan(axMax.title, 49)
        XCTAssertGreaterThan(axMax.title, axMax.body)
    }
}
