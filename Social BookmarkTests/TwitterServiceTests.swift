//
//  TwitterServiceTests.swift
//  Social BookmarkTests
//
//  TwitterService testleri
//

import XCTest
@testable import Social_Bookmark

final class TwitterServiceTests: XCTestCase {
    
    // MARK: - Properties
    
    var service: TwitterService!
    
    // MARK: - Setup
    
    override func setUpWithError() throws {
        service = TwitterService.shared
    }
    
    // MARK: - URL Detection Tests
    
    func testIsTwitterURL_ValidTwitterDotCom() {
        // Given
        let url = "https://twitter.com/user/status/123456789"
        
        // When
        let result = service.isTwitterURL(url)
        
        // Then
        XCTAssertTrue(result)
    }
    
    func testIsTwitterURL_ValidXDotCom() {
        // Given
        let url = "https://x.com/user/status/123456789"
        
        // When
        let result = service.isTwitterURL(url)
        
        // Then
        XCTAssertTrue(result)
    }
    
    func testIsTwitterURL_WithWWW() {
        // Given
        let url = "https://www.twitter.com/user/status/123"
        
        // When
        let result = service.isTwitterURL(url)
        
        // Then
        XCTAssertTrue(result)
    }
    
    func testIsTwitterURL_InvalidURL() {
        // Given
        let urls = [
            "https://facebook.com/post",
            "https://reddit.com/r/swift",
            "https://example.com",
            ""
        ]
        
        // When & Then
        for url in urls {
            XCTAssertFalse(service.isTwitterURL(url), "Should be false for: \(url)")
        }
    }
    
    func testIsTwitterURL_CaseInsensitive() {
        // Given
        let urls = [
            "https://TWITTER.COM/user/status/123",
            "https://Twitter.Com/user/status/123",
            "https://X.COM/user/status/123"
        ]
        
        // When & Then
        for url in urls {
            XCTAssertTrue(service.isTwitterURL(url), "Should be true for: \(url)")
        }
    }
    
    func testIsTwitterURL_MobileURL() {
        // Given
        let url = "https://mobile.twitter.com/user/status/123"
        
        // When
        let result = service.isTwitterURL(url)
        
        // Then
        XCTAssertTrue(result)
    }
    
    // MARK: - Tweet Model Tests
    
    func testTweetShortSummary_UnderLimit() {
        // Given
        let tweet = createTestTweet(text: "Short tweet text")
        
        // Then
        XCTAssertEqual(tweet.shortSummary, "Short tweet text")
    }
    
    func testTweetShortSummary_OverLimit() {
        // Given
        let longText = String(repeating: "a", count: 100)
        let tweet = createTestTweet(text: longText)
        
        // Then
        XCTAssertTrue(tweet.shortSummary.count <= 83) // 80 + "..."
        XCTAssertTrue(tweet.shortSummary.hasSuffix("..."))
    }
    
    func testTweetShortSummary_RemovesNewlines() {
        // Given
        let textWithNewlines = "First line\nSecond line\nThird line"
        let tweet = createTestTweet(text: textWithNewlines)
        
        // Then
        XCTAssertFalse(tweet.shortSummary.contains("\n"))
    }
    
    func testTweetHasMedia_WithMedia() {
        // Given
        let tweet = createTestTweet(
            text: "Test",
            mediaURLs: [URL(string: "https://example.com/image.jpg")!]
        )
        
        // Then
        XCTAssertTrue(tweet.hasMedia)
    }
    
    func testTweetHasMedia_WithoutMedia() {
        // Given
        let tweet = createTestTweet(text: "Test", mediaURLs: [])
        
        // Then
        XCTAssertFalse(tweet.hasMedia)
    }
    
    func testTweetFirstImageURL() {
        // Given
        let imageURLs = [
            URL(string: "https://example.com/first.jpg")!,
            URL(string: "https://example.com/second.jpg")!
        ]
        let tweet = createTestTweet(text: "Test", mediaURLs: imageURLs)
        
        // Then
        XCTAssertEqual(tweet.firstImageURL?.absoluteString, "https://example.com/first.jpg")
    }
    
    func testTweetFullText() {
        // Given
        let tweet = createTestTweet(
            text: "Hello World!",
            authorName: "Test User",
            authorUsername: "testuser"
        )
        
        // Then
        XCTAssertTrue(tweet.fullText.contains("@testuser"))
        XCTAssertTrue(tweet.fullText.contains("Test User"))
        XCTAssertTrue(tweet.fullText.contains("Hello World!"))
    }

    // MARK: - Translation & X Article Tests (B6)

    func testDecodeTweet_WithTranslation_FormatsTranslatedFirstAndOriginalBelow() throws {
        let json = """
        {
          "code": 200,
          "message": "OK",
          "tweet": {
            "id": "20",
            "text": "just setting up my twttr",
            "lang": "en",
            "author": {
              "name": "jack",
              "screen_name": "jack",
              "avatar_url": "https://pbs.twimg.com/profile_images/test.jpg"
            },
            "translation": {
              "text": "sadece twttr'mi kuruyorum",
              "source_lang": "en",
              "target_lang": "tr",
              "provider": "google"
            }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/jack/status/20")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "tr")

        XCTAssertEqual(tweet.language, "en")
        XCTAssertEqual(tweet.translatedText, "sadece twttr'mi kuruyorum")
        XCTAssertTrue(tweet.text.hasPrefix("sadece twttr'mi kuruyorum"))
        XCTAssertTrue(tweet.text.contains("Orijinal:"))
        XCTAssertTrue(tweet.text.contains("just setting up my twttr"))
        XCTAssertEqual(tweet.shortSummary, "sadece twttr'mi kuruyorum")
    }

    func testDecodeTweet_WithoutTranslation_KeepsOriginalTextOnly() throws {
        let json = """
        {
          "code": 200,
          "tweet": {
            "id": "21",
            "text": "Merhaba dunya",
            "lang": "tr",
            "author": { "name": "Test", "screen_name": "test" }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/test/status/21")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "tr")

        XCTAssertNil(tweet.translatedText)
        XCTAssertEqual(tweet.text, "Merhaba dunya")
        XCTAssertFalse(tweet.text.contains("Orijinal:"))
    }

    func testDecodeTweet_XArticleWithBlocksAndUnknownFields() throws {
        let json = """
        {
          "code": 200,
          "tweet": {
            "id": "999",
            "text": "https://t.co/article",
            "lang": "en",
            "author": { "name": "Author", "screen_name": "author" },
            "article": {
              "title": "Deep Dive into SwiftData",
              "preview_text": "Short preview",
              "unknown_future_field": { "nested": [1, 2, 3] },
              "cover_media": {
                "media_info": {
                  "original_img_url": "https://pbs.twimg.com/media/cover.jpg"
                }
              },
              "content": {
                "blocks": [
                  { "text": "First paragraph.", "type": "unstyled" },
                  { "text": "   " },
                  { "text": "Second paragraph.", "type": "unstyled" }
                ]
              }
            }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/author/status/999")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "en")

        XCTAssertTrue(tweet.isArticle)
        XCTAssertEqual(tweet.title, "Deep Dive into SwiftData")
        XCTAssertEqual(tweet.text, "First paragraph.\n\nSecond paragraph.")
        XCTAssertEqual(tweet.firstImageURL?.absoluteString, "https://pbs.twimg.com/media/cover.jpg")
    }

    func testDecodeTweet_XArticleWithoutBlocks_FallsBackToPreviewAndStringCover() throws {
        let json = """
        {
          "code": 200,
          "tweet": {
            "id": "1000",
            "text": "fallback tweet text",
            "lang": "en",
            "author": { "name": "Author", "screen_name": "author" },
            "article": {
              "title": "Preview Only Article",
              "preview_text": "Here is the preview text.",
              "cover_media": "https://pbs.twimg.com/media/string-cover.jpg"
            }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/author/status/1000")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "en")

        XCTAssertTrue(tweet.isArticle)
        XCTAssertEqual(tweet.title, "Preview Only Article")
        XCTAssertEqual(tweet.text, "Here is the preview text.")
        XCTAssertEqual(tweet.firstImageURL?.absoluteString, "https://pbs.twimg.com/media/string-cover.jpg")
    }

    // MARK: - Real X Article Fixture & Edge Case Tests (X-Article-02)

    func testDecodeTweet_RealXArticleFixture() throws {
        let bundle = Bundle(for: Self.self)
        let fixtureURL = bundle.url(forResource: "x-article", withExtension: "json")
            ?? bundle.url(forResource: "x-article", withExtension: "json", subdirectory: "Fixtures")
        let resolvedURL = try XCTUnwrap(fixtureURL, "x-article.json fixture must be present in the test bundle")
        let data = try Data(contentsOf: resolvedURL)

        let url = URL(string: "https://x.com/furkancavlakcom/status/2133963223011315767")!
        let tweet = try service.decodeTweet(from: data, originalURL: url, targetLanguage: "tr")

        XCTAssertTrue(tweet.isArticle)
        XCTAssertNil(tweet.translatedText)
        XCTAssertEqual(tweet.title, "2 günde 500 Takipçi. Tek yaptığım insanlara \"kaydet\" demek oldu")
        XCTAssertTrue(tweet.text.hasPrefix("14-16 Aralık arasında, 2 günde X'e 5 post attım."))
        XCTAssertFalse(tweet.text.contains("https://x.com/i/article/"))

        // Unordered list formatting (single newline between items)
        XCTAssertTrue(tweet.text.contains("\n\n• X'in kodunda hangi hareketin ne kadar ağır olduğu\n• 5 postun rakamları, tek tek\n• kopyalayıp kullanacağın post şablonu ve kendi oranını ölçme yolu"))

        // Ordered list formatting (sequential numbers, single newline between items)
        XCTAssertTrue(tweet.text.contains("\n\n1. Ne işe yarar? Tek cümle."))
        XCTAssertTrue(tweet.text.contains("\n2. Durumu ne? Yıldız sayısı"))
        XCTAssertTrue(tweet.text.contains("\n3. Bize ne ifade eder? Hangi projemde"))

        // Header & blockquote formatting
        XCTAssertTrue(tweet.text.contains("\n\nX'in kodunda kaydetmenin ağırlığı yok"))
        XCTAssertTrue(tweet.text.contains("\n\n> [Okurun yaptığı iş] için [somut çıktı] gerekiyorsa bunu kaydedin."))

        // No atomic whitespace blocks leaked
        let lines = tweet.text.components(separatedBy: "\n")
        XCTAssertFalse(lines.contains(" "))
        XCTAssertFalse(tweet.text.contains("\n\n\n"))

        // Media URLs: cover first + 4 media_entities in order, deduplicated
        XCTAssertEqual(tweet.mediaURLs.first?.absoluteString, "https://pbs.twimg.com/media/HZ1a7UCWgAA4Hni.jpg")
        XCTAssertEqual(tweet.mediaURLs.count, 5)
        XCTAssertEqual(tweet.mediaURLs.map(\.absoluteString), [
            "https://pbs.twimg.com/media/HZ1a7UCWgAA4Hni.jpg",
            "https://pbs.twimg.com/media/HZ1bIwSXIAEw-HU.jpg",
            "https://pbs.twimg.com/media/HZ1bTadWYAEc2tc.jpg",
            "https://pbs.twimg.com/media/HZ1bYqiXwAAglNE.jpg",
            "https://pbs.twimg.com/media/HZ1berQWQAA0ygT.jpg"
        ])
    }

    func testDecodeTweet_XArticleWithTranslation_IgnoresTranslationAndKeepsArticleBody() throws {
        let json = """
        {
          "code": 200,
          "tweet": {
            "id": "2001",
            "text": "https://t.co/onlylink",
            "lang": "en",
            "author": { "name": "Author", "screen_name": "author" },
            "translation": {
              "text": "https://t.co/onlylink (translated)",
              "source_lang": "en",
              "target_lang": "tr",
              "provider": "google"
            },
            "article": {
              "title": "English Article",
              "content": {
                "blocks": [
                  { "type": "unstyled", "text": "Real article body paragraph." }
                ],
                "entityMap": []
              }
            }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/author/status/2001")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "tr")

        XCTAssertTrue(tweet.isArticle)
        XCTAssertNil(tweet.translatedText)
        XCTAssertEqual(tweet.text, "Real article body paragraph.")
        XCTAssertFalse(tweet.text.contains("Orijinal:"))
        XCTAssertFalse(tweet.text.contains("onlylink"))
    }

    func testDecodeTweet_XArticleFormatting_ResetsOrderedListAndHandlesVariants() throws {
        let json = """
        {
          "code": 200,
          "tweet": {
            "id": "2002",
            "text": "https://t.co/abc",
            "lang": null,
            "author": { "name": "Author", "screen_name": "author" },
            "article": {
              "title": "Edge Case Article",
              "cover_media": {
                "media_info": { "original_img_url": "https://pbs.twimg.com/media/dup.jpg" }
              },
              "media_entities": [
                { "media_info": { "original_img_url": "https://pbs.twimg.com/media/dup.jpg" } },
                { "media_info": { "original_img_url": "https://pbs.twimg.com/media/second.jpg" } }
              ],
              "content": {
                "blocks": [
                  { "type": "ordered-list-item", "text": "First" },
                  { "type": "ordered-list-item", "text": "Second" },
                  { "type": "atomic", "text": " " },
                  { "type": "ordered-list-item", "text": "Restarted" },
                  { "type": "unknown-custom-block", "text": "Plain fallback line" }
                ],
                "entityMap": {
                  "0": { "type": "LINK", "data": { "url": "https://example.com" } }
                }
              }
            }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/author/status/2002")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "tr")

        XCTAssertEqual(tweet.text, "1. First\n2. Second\n\n1. Restarted\n\nPlain fallback line")
        XCTAssertEqual(tweet.mediaURLs.map(\.absoluteString), [
            "https://pbs.twimg.com/media/dup.jpg",
            "https://pbs.twimg.com/media/second.jpg"
        ])
    }

    func testDecodeTweet_XArticleWithMalformedEntityMap_DoesNotFail() throws {
        let json = """
        {
          "code": 200,
          "tweet": {
            "id": "2003",
            "text": "https://t.co/xyz",
            "author": { "name": "Author", "screen_name": "author" },
            "article": {
              "title": "Malformed EntityMap",
              "content": {
                "blocks": [
                  { "type": "unstyled", "text": "Still decodes cleanly." }
                ],
                "entityMap": "unexpected-string"
              }
            }
          }
        }
        """.data(using: .utf8)!

        let url = URL(string: "https://x.com/author/status/2003")!
        let tweet = try service.decodeTweet(from: json, originalURL: url, targetLanguage: "tr")

        XCTAssertTrue(tweet.isArticle)
        XCTAssertEqual(tweet.text, "Still decodes cleanly.")
    }

    // MARK: - URLMetadataService Image Extraction Tests (B5)

    func testURLMetadataExtractOGImage_SupportsAttributeOrdersAndEntities() {
        let baseURL = URL(string: "https://example.com/blog/post")!
        let html = """
        <html><head>
        <meta content="https://cdn.example.com/hero.jpg?w=1200&amp;h=630" property="og:image">
        </head></html>
        """
        let imageURL = URLMetadataService.shared.extractOGImage(from: html, baseURL: baseURL)
        XCTAssertEqual(imageURL?.absoluteString, "https://cdn.example.com/hero.jpg?w=1200&h=630")
    }

    func testURLMetadataExtractOGImage_SupportsTwitterImageFallback() {
        let baseURL = URL(string: "https://example.com/blog/post")!
        let html = """
        <html><head>
        <meta name="twitter:image" content="/images/card.png">
        </head></html>
        """
        let imageURL = URLMetadataService.shared.extractOGImage(from: html, baseURL: baseURL)
        XCTAssertEqual(imageURL?.absoluteString, "https://example.com/images/card.png")
    }

    func testURLMetadataYouTubeThumbnailURL() {
        XCTAssertEqual(
            URLMetadataService.youtubeThumbnailURL(from: URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ")!)?.absoluteString,
            "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
        )
        XCTAssertEqual(
            URLMetadataService.youtubeThumbnailURL(from: URL(string: "https://youtu.be/dQw4w9WgXcQ")!)?.absoluteString,
            "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg"
        )
        XCTAssertEqual(
            URLMetadataService.youtubeThumbnailURL(from: URL(string: "https://www.youtube.com/shorts/abc123")!)?.absoluteString,
            "https://i.ytimg.com/vi/abc123/hqdefault.jpg"
        )
    }

    func testMissingImageRecovery_DetectsOwnStorageURL() {
        XCTAssertTrue(MissingImageRecoveryService.isOwnStorageURL("https://linkbookmark.tarikmaden.com/storage/bookmarks/images/foo.jpg"))
        XCTAssertFalse(MissingImageRecoveryService.isOwnStorageURL("https://pbs.twimg.com/media/foo.jpg"))
    }

    @MainActor
    func testMissingImageRecovery_404RemovesOnlyDeadURLAndKeepsOthers() async {
        let suiteName = "test.recovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let deadURL = "https://linkbookmark.tarikmaden.com/storage/bookmarks/images/dead.jpg"
        let healthyOwnURL = "https://linkbookmark.tarikmaden.com/storage/bookmarks/images/healthy.jpg"
        let externalURL = "https://pbs.twimg.com/media/keep.jpg"
        let expectedData = Data([0x01, 0x02, 0x03])

        let bookmark = Bookmark(
            title: "Test",
            url: "https://example.com/article",
            imageUrls: [deadURL, healthyOwnURL, externalURL]
        )

        let recovery = MissingImageRecoveryService(
            defaults: defaults,
            isConnected: { true },
            statusChecker: { url in
                XCTAssertEqual(url.absoluteString, deadURL)
                return 404
            },
            extractor: { _ in [URL(string: "https://example.com/new.jpg")!] },
            imageDownloader: { _ in expectedData }
        )

        await recovery.performRecoveryNow(for: bookmark, failedURL: deadURL)

        XCTAssertEqual(bookmark.imageUrls, [healthyOwnURL, externalURL])
        XCTAssertEqual(bookmark.imageData, expectedData)
        XCTAssertTrue(recovery.hasAttempted(bookmark.id))
    }

    @MainActor
    func testMissingImageRecovery_410MarksAttemptedWhenNoImageFound() async {
        let suiteName = "test.recovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let deadURL = "https://linkbookmark.tarikmaden.com/storage/bookmarks/images/gone.jpg"
        let otherURL = "https://linkbookmark.tarikmaden.com/storage/bookmarks/images/other.jpg"

        let bookmark = Bookmark(
            title: "Test",
            url: "https://example.com/no-image",
            imageUrls: [deadURL, otherURL]
        )

        let recovery = MissingImageRecoveryService(
            defaults: defaults,
            isConnected: { true },
            statusChecker: { _ in 410 },
            extractor: { _ in [] },
            imageDownloader: { _ in Data() }
        )

        await recovery.performRecoveryNow(for: bookmark, failedURL: deadURL)

        XCTAssertEqual(bookmark.imageUrls, [otherURL])
        XCTAssertNil(bookmark.imageData)
        XCTAssertTrue(recovery.hasAttempted(bookmark.id))
    }

    @MainActor
    func testMissingImageRecovery_NetworkErrorOr500LeavesURLsUntouchedAndNotAttempted() async {
        let suiteName = "test.recovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let urlString = "https://linkbookmark.tarikmaden.com/storage/bookmarks/images/temp.jpg"
        let originalURLs = [urlString]
        let statuses: [Int?] = [nil, 500, 403]

        for status in statuses {
            var currentTime = Date(timeIntervalSince1970: 1_000_000)
            var statusChecks = 0
            var extractorCalls = 0
            let bookmark = Bookmark(
                title: "Test",
                url: "https://example.com/article",
                imageUrls: originalURLs
            )

            let recovery = MissingImageRecoveryService(
                defaults: defaults,
                isConnected: { true },
                statusChecker: { _ in
                    statusChecks += 1
                    return status
                },
                extractor: { _ in
                    extractorCalls += 1
                    return []
                },
                imageDownloader: { _ in Data() },
                now: { currentTime }
            )

            await recovery.performRecoveryNow(for: bookmark, failedURL: urlString)

            XCTAssertEqual(bookmark.imageUrls, originalURLs, "Status \(String(describing: status)) must not delete URLs")
            XCTAssertFalse(recovery.hasAttempted(bookmark.id), "Status \(String(describing: status)) must not mark attempted")
            XCTAssertEqual(statusChecks, 1)
            XCTAssertEqual(extractorCalls, 0)

            // Backoff: immediate retry is skipped
            await recovery.performRecoveryNow(for: bookmark, failedURL: urlString)
            XCTAssertEqual(statusChecks, 1, "Immediate retry should be blocked by 10-minute backoff")

            // After 10 minutes, retry is allowed again
            currentTime = currentTime.addingTimeInterval(601)
            await recovery.performRecoveryNow(for: bookmark, failedURL: urlString)
            XCTAssertEqual(statusChecks, 2, "Retry should proceed after 10-minute backoff expires")
        }
    }

    @MainActor
    func testMissingImageRecovery_OfflineSkipsCompletely() async {
        let suiteName = "test.recovery.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let urlString = "https://linkbookmark.tarikmaden.com/storage/bookmarks/images/offline.jpg"
        let bookmark = Bookmark(
            title: "Test",
            url: "https://example.com/article",
            imageUrls: [urlString]
        )
        var statusChecks = 0

        let recovery = MissingImageRecoveryService(
            defaults: defaults,
            isConnected: { false },
            statusChecker: { _ in
                statusChecks += 1
                return 404
            },
            extractor: { _ in [] },
            imageDownloader: { _ in Data() }
        )

        await recovery.performRecoveryNow(for: bookmark, failedURL: urlString)

        XCTAssertEqual(statusChecks, 0)
        XCTAssertEqual(bookmark.imageUrls, [urlString])
        XCTAssertFalse(recovery.hasAttempted(bookmark.id))
    }
    
    // MARK: - Helper Methods
    
    private func createTestTweet(
        text: String,
        authorName: String = "Test User",
        authorUsername: String = "testuser",
        mediaURLs: [URL] = []
    ) -> TwitterService.Tweet {
        return TwitterService.Tweet(
            id: "123456789",
            text: text,
            authorName: authorName,
            authorUsername: authorUsername,
            authorAvatarURL: nil,
            mediaURLs: mediaURLs,
            createdAt: nil,
            likeCount: 10,
            retweetCount: 5,
            replyCount: 2,
            originalURL: URL(string: "https://twitter.com/testuser/status/123456789")!
        )
    }
}
