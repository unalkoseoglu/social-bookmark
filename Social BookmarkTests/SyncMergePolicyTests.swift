//
//  SyncMergePolicyTests.swift
//  Social BookmarkTests
//

import XCTest
@testable import Social_Bookmark

final class SyncMergePolicyTests: XCTestCase {

    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Unsent changes

    func testEverythingIsUnsentBeforeFirstUpload() {
        XCTAssertTrue(SyncMergePolicy.hasUnsentChanges(localUpdatedAt: base, lastSyncedAt: nil))
    }

    func testRecordChangedAfterUploadIsUnsent() {
        let uploadedAt = base
        XCTAssertTrue(SyncMergePolicy.hasUnsentChanges(
            localUpdatedAt: base.addingTimeInterval(1), lastSyncedAt: uploadedAt))
        XCTAssertFalse(SyncMergePolicy.hasUnsentChanges(
            localUpdatedAt: base.addingTimeInterval(-1), lastSyncedAt: uploadedAt))
    }

    // MARK: - Conflicts

    func testCloudWinsWhenLocalHasNoUnsentChanges() {
        XCTAssertTrue(SyncMergePolicy.shouldApplyCloud(
            localUpdatedAt: base,
            cloudUpdatedAt: base.addingTimeInterval(-100),
            lastSyncedAt: base.addingTimeInterval(10)))
    }

    func testNewerUnsentLocalEditIsKept() {
        // Edited offline after the last upload, and later than the server copy.
        XCTAssertFalse(SyncMergePolicy.shouldApplyCloud(
            localUpdatedAt: base.addingTimeInterval(50),
            cloudUpdatedAt: base.addingTimeInterval(20),
            lastSyncedAt: base))
    }

    func testNewerServerEditBeatsOlderUnsentLocalEdit() {
        XCTAssertTrue(SyncMergePolicy.shouldApplyCloud(
            localUpdatedAt: base.addingTimeInterval(20),
            cloudUpdatedAt: base.addingTimeInterval(50),
            lastSyncedAt: base))
    }

    func testUnsentLocalEditIsKeptWhenServerTimeIsUnknown() {
        XCTAssertFalse(SyncMergePolicy.shouldApplyCloud(
            localUpdatedAt: base.addingTimeInterval(20),
            cloudUpdatedAt: nil,
            lastSyncedAt: base))
    }

    // MARK: - Clock skew

    func testServerTimeInTheFutureIsClampedToNow() {
        let now = base
        XCTAssertEqual(SyncMergePolicy.clampedCloudDate(now.addingTimeInterval(3600), now: now), now)
        XCTAssertEqual(SyncMergePolicy.clampedCloudDate(now.addingTimeInterval(-60), now: now),
                       now.addingTimeInterval(-60))
        XCTAssertNil(SyncMergePolicy.clampedCloudDate(nil, now: now))
    }

    // MARK: - Batching

    func testBatchesSplitIntoChunksPreservingOrder() {
        let items = Array(1...250)
        let batches = SyncMergePolicy.batches(items, size: 100)
        XCTAssertEqual(batches.map(\.count), [100, 100, 50])
        XCTAssertEqual(batches.flatMap { $0 }, items)
    }

    func testBatchesOfEmptyInputIsEmpty() {
        XCTAssertTrue(SyncMergePolicy.batches([Int](), size: 100).isEmpty)
    }

    // MARK: - Category decoding

    func testNullCategoryIsDistinguishedFromMissingCategory() throws {
        let withNull = try decodeBookmark(extra: #","category_id":null"#)
        XCTAssertTrue(withNull.includesCategoryId)
        XCTAssertNil(withNull.categoryId)

        let missing = try decodeBookmark(extra: "")
        XCTAssertFalse(missing.includesCategoryId)

        let id = UUID()
        let withValue = try decodeBookmark(extra: #","category_id":"\#(id.uuidString)""#)
        XCTAssertTrue(withValue.includesCategoryId)
        XCTAssertEqual(withValue.categoryId, id)
    }

    private func decodeBookmark(extra: String) throws -> CloudBookmark {
        let json = """
        {"id":"\(UUID().uuidString)","title":"T","source":"other",\
        "is_read":false,"is_favorite":false,"sync_version":1\(extra)}
        """
        return try JSONDecoder().decode(CloudBookmark.self, from: Data(json.utf8))
    }
}

final class SharedInboxStoreTests: XCTestCase {

    private var directory: URL!
    private var store: SharedInboxStore!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SharedInboxStoreTests-\(UUID().uuidString)", isDirectory: true)
        store = SharedInboxStore(directoryURL: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testEmptyInboxHasNoPayloads() {
        XCTAssertTrue(store.pending().isEmpty)
    }

    func testPayloadsAreReturnedOldestFirstAndRemovedIndividually() throws {
        let older = SharedInboxPayload(createdAt: Date(timeIntervalSince1970: 100), urls: ["https://a.example"])
        let newer = SharedInboxPayload(createdAt: Date(timeIntervalSince1970: 200), urls: ["https://b.example"])
        try store.write(newer)
        try store.write(older)

        XCTAssertEqual(store.pending().map(\.id), [older.id, newer.id])

        store.remove(older)
        XCTAssertEqual(store.pending().map(\.id), [newer.id])
    }

    func testWriteWhileDrainingDoesNotLoseThePayload() throws {
        let first = SharedInboxPayload(urls: ["https://a.example"])
        try store.write(first)

        let snapshot = store.pending()
        // A share arrives after the app read the inbox but before it removed anything.
        let late = SharedInboxPayload(urls: ["https://late.example"])
        try store.write(late)

        snapshot.forEach(store.remove)
        XCTAssertEqual(store.pending().map(\.id), [late.id])
    }

    func testUndecodableFilesAreIgnoredAndKept() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let junk = directory.appendingPathComponent("junk.json")
        try Data("not json".utf8).write(to: junk)

        XCTAssertTrue(store.pending().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: junk.path))
    }
}

final class PlanLimitErrorTests: XCTestCase {

    private func map(_ json: String) -> UsageLimitError? {
        NetworkManager.planLimitError(from: Data(json.utf8))
    }

    func testBookmarkAndCategoryLimitsAreMapped() {
        guard case .bookmarkLimitReached? = map(#"{"message":"x","code":"plan_limit_reached","limit":"bookmarks"}"#) else {
            return XCTFail("expected bookmark limit")
        }
        guard case .categoryLimitReached? = map(#"{"message":"x","code":"plan_limit_reached","limit":"categories"}"#) else {
            return XCTFail("expected category limit")
        }
    }

    func testUnknownLimitFallsBackToProRequired() {
        guard case .proFeatureRequired? = map(#"{"code":"plan_limit_reached"}"#) else {
            return XCTFail("expected pro required")
        }
    }

    func testOtherForbiddenResponsesAreNotLimits() {
        XCTAssertNil(map(#"{"message":"Forbidden"}"#))
        XCTAssertNil(map(#"{"message":"x","code":"something_else"}"#))
        XCTAssertNil(map("not json"))
    }
}

final class SyncWireFormatTests: XCTestCase {

    func testAnyEncodableUsesTheEncodersDateStrategy() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let data = try encoder.encode(["created_at": AnyEncodable(date)])
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("2023-11-14T22:13:20Z"), json)
    }

    private func decodeDelta(_ updatedBookmarks: String) throws -> DeltaSyncResponse {
        let json = """
        {"updated_categories": [], "updated_bookmarks": \(updatedBookmarks),
         "deleted_ids": {"bookmarks": [], "categories": []},
         "current_server_time": "2026-12-18T00:00:00Z"}
        """
        return try JSONDecoder().decode(DeltaSyncResponse.self, from: Data(json.utf8))
    }

    func testNullOrEmptyChangeListsMeanNothingChanged() throws {
        XCTAssertEqual(try decodeDelta("null").updatedBookmarks.count, 0)
        XCTAssertEqual(try decodeDelta("[]").updatedBookmarks.count, 0)
    }

    func testUndecodableChangeListFailsInsteadOfLookingEmpty() {
        // A record missing required fields must fail the sync, so its timestamp is not
        // advanced past changes that were never applied.
        XCTAssertThrowsError(try decodeDelta(#"[{"unexpected": true}]"#))
    }
}

final class SessionRecoveryTests: XCTestCase {

    // MARK: - SessionRecovery.decide

    func testDecideCreatesAnonymousWhenNoPreviousSession() {
        XCTAssertEqual(
            SessionRecovery.decide(lastUserId: nil, lastWasAnonymous: false),
            .createAnonymous
        )
        XCTAssertEqual(
            SessionRecovery.decide(lastUserId: nil, lastWasAnonymous: true),
            .createAnonymous
        )
        XCTAssertEqual(
            SessionRecovery.decide(lastUserId: "", lastWasAnonymous: false),
            .createAnonymous
        )
    }

    func testDecideReplacesExpiredAnonymousSession() {
        XCTAssertEqual(
            SessionRecovery.decide(lastUserId: "user-anon-1", lastWasAnonymous: true),
            .replaceExpiredAnonymous
        )
    }

    func testDecideRequiresSignInWhenSignedInSessionExpired() {
        XCTAssertEqual(
            SessionRecovery.decide(lastUserId: "user-apple-1", lastWasAnonymous: false),
            .requireSignIn
        )
    }

    // MARK: - SessionRecovery.shouldWipeLocalData

    func testShouldNotWipeForSameUserId() {
        XCTAssertFalse(
            SessionRecovery.shouldWipeLocalData(lastId: "user-1", newId: "user-1", adoptFlag: false)
        )
    }

    func testShouldNotWipeForDifferentUserIdWhenAdoptFlagIsSet() {
        XCTAssertFalse(
            SessionRecovery.shouldWipeLocalData(lastId: "user-1", newId: "user-2", adoptFlag: true)
        )
    }

    func testShouldWipeForDifferentUserIdWithoutAdoptFlag() {
        XCTAssertTrue(
            SessionRecovery.shouldWipeLocalData(lastId: "user-1", newId: "user-2", adoptFlag: false)
        )
    }

    func testShouldWipeForFirstUserWithoutAdoptFlag() {
        XCTAssertTrue(
            SessionRecovery.shouldWipeLocalData(lastId: nil, newId: "user-1", adoptFlag: false)
        )
    }

    func testShouldNotWipeForFirstUserWhenAdoptFlagIsSet() {
        XCTAssertFalse(
            SessionRecovery.shouldWipeLocalData(lastId: nil, newId: "user-1", adoptFlag: true)
        )
    }
}
