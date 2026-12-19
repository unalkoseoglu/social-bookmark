import XCTest
import SwiftData
import CryptoKit
@testable import Social_Bookmark

final class ExtensionPaywallRoutingTests: XCTestCase {

    private var tempDirectory: URL!
    private var inboxStore: SharedInboxStore!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ExtensionPaywallRoutingTests-\(UUID().uuidString)", isDirectory: true)
        inboxStore = SharedInboxStore(directoryURL: tempDirectory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        super.tearDown()
    }

    // MARK: - SharedInboxPayload Decoding

    func testPayloadDecodesLegacyJSONWithoutOptionalFields() throws {
        let legacyJSON = """
        {
            "id": "legacy-1",
            "createdAt": "2026-01-01T12:00:00Z",
            "urls": ["https://example.com/legacy"],
            "texts": ["Legacy note"],
            "imageFileNames": []
        }
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(SharedInboxPayload.self, from: legacyJSON)

        XCTAssertEqual(payload.id, "legacy-1")
        XCTAssertEqual(payload.urls, ["https://example.com/legacy"])
        XCTAssertEqual(payload.texts, ["Legacy note"])
        XCTAssertEqual(payload.imageFileNames, [])
        XCTAssertNil(payload.title)
        XCTAssertNil(payload.note)
        XCTAssertNil(payload.tags)
        XCTAssertNil(payload.categoryId)
        XCTAssertNil(payload.source)
    }

    func testPayloadRoundTripsWithNewOptionalFields() throws {
        let categoryId = UUID()
        let original = SharedInboxPayload(
            id: "full-1",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            urls: ["https://x.com/user/status/123"],
            texts: ["Fallback text"],
            imageFileNames: ["img1.jpg"],
            title: "My Tweet",
            note: "Detailed note",
            tags: ["swift", "ios"],
            categoryId: categoryId,
            source: BookmarkSource.twitter.rawValue
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SharedInboxPayload.self, from: data)

        XCTAssertEqual(decoded.id, "full-1")
        XCTAssertEqual(decoded.title, "My Tweet")
        XCTAssertEqual(decoded.note, "Detailed note")
        XCTAssertEqual(decoded.tags, ["swift", "ios"])
        XCTAssertEqual(decoded.categoryId, categoryId)
        XCTAssertEqual(decoded.source, BookmarkSource.twitter.rawValue)
        XCTAssertEqual(decoded.imageFileNames, ["img1.jpg"])
    }

    // MARK: - InboxProcessingService Limit & Field Transfer

    @MainActor
    private func makeInMemoryContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        return try ModelContainer(for: Bookmark.self, Category.self, configurations: config)
    }

    @MainActor
    func testInboxKeepsPayloadWhenFreeUserAtBookmarkLimit() async throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        for i in 0..<UsageLimitService.Limits.freeBookmarkLimit {
            context.insert(Bookmark(title: "Item \(i)", url: "https://example.com/\(i)"))
        }
        try context.save()

        let pendingPayload = SharedInboxPayload(
            id: "pending-free",
            urls: ["https://example.com/overflow"],
            title: "Overflow Title",
            note: "Overflow Note",
            tags: ["waiting"]
        )
        try inboxStore.write(pendingPayload)

        let service = InboxProcessingService(
            modelContext: context,
            inboxStore: inboxStore,
            isProOverride: false,
            shouldSync: false
        )
        await service.processPendingPayloads()

        let count = try context.fetchCount(FetchDescriptor<Bookmark>())
        XCTAssertEqual(count, UsageLimitService.Limits.freeBookmarkLimit)
        XCTAssertEqual(inboxStore.pending().map(\.id), ["pending-free"])
    }

    @MainActor
    func testInboxAddsPayloadAndRemovesWhenProUserAndTransfersFields() async throws {
        let container = try makeInMemoryContainer()
        let context = container.mainContext

        for i in 0..<UsageLimitService.Limits.freeBookmarkLimit {
            context.insert(Bookmark(title: "Item \(i)", url: "https://example.com/\(i)"))
        }
        try context.save()

        let categoryId = UUID()
        let pendingPayload = SharedInboxPayload(
            id: "pending-pro",
            urls: ["https://medium.com/post"],
            title: "Saved Article",
            note: "Read later notes",
            tags: ["reading", "pro"],
            categoryId: categoryId,
            source: BookmarkSource.medium.rawValue
        )
        try inboxStore.write(pendingPayload)

        let service = InboxProcessingService(
            modelContext: context,
            inboxStore: inboxStore,
            isProOverride: true,
            shouldSync: false
        )
        await service.processPendingPayloads()

        XCTAssertTrue(inboxStore.pending().isEmpty)

        let bookmarks = try context.fetch(FetchDescriptor<Bookmark>())
        XCTAssertEqual(bookmarks.count, UsageLimitService.Limits.freeBookmarkLimit + 1)

        let added = try XCTUnwrap(bookmarks.first(where: { $0.url == "https://medium.com/post" }))
        XCTAssertEqual(added.title, "Saved Article")
        XCTAssertEqual(added.note, "Read later notes")
        XCTAssertEqual(added.tags, ["reading", "pro"])
        XCTAssertEqual(added.categoryId, categoryId)
        XCTAssertEqual(added.source, .medium)
    }

    // MARK: - URL Routing

    @MainActor
    func testPaywallDeepLinkTriggersPaywallCoordinator() async {
        let coordinator = PaywallDeepLinkCoordinator()
        let url = URL(string: "socialbookmark://paywall?reason=bookmark_limit")!

        let handled = coordinator.handle(url)

        XCTAssertTrue(handled)
        XCTAssertEqual(coordinator.pending?.reason, .bookmarkLimit)
    }

    @MainActor
    func testPairURLDoesNotTriggerPaywallAndWorksWithBrowserPairingCoordinator() async {
        let pairKey = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        let base64URL = pairKey.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let pairID = UUID().uuidString
        let pairURL = URL(string: "socialbookmark://pair?id=\(pairID)&k=\(base64URL)")!

        let paywallCoordinator = PaywallDeepLinkCoordinator()
        let pairingCoordinator = BrowserPairingCoordinator()

        XCTAssertFalse(paywallCoordinator.handle(pairURL))
        XCTAssertNil(paywallCoordinator.pending)

        XCTAssertTrue(pairingCoordinator.handle(pairURL))
        XCTAssertEqual(pairingCoordinator.pending?.id, pairID)
    }
}
