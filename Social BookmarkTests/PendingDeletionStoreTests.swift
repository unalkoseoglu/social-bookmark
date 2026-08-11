import XCTest
@testable import Social_Bookmark

@MainActor
final class PendingDeletionStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: PendingDeletionStore!
    private var storageKey: String!

    override func setUp() async throws {
        defaults = .standard
        storageKey = "pending-deletion-tests.\(UUID().uuidString)"
        defaults.removeObject(forKey: storageKey)
        store = PendingDeletionStore(defaults: defaults, storageKey: storageKey)
    }

    override func tearDown() async throws {
        defaults.removeObject(forKey: storageKey)
        store = nil
        defaults = nil
        storageKey = nil
    }

    func testEnqueuePersistsAndDeduplicatesOperation() async {
        let ownerID = UUID()
        let resourceID = UUID()
        let enqueuedAt = Date(timeIntervalSince1970: 100)

        store.enqueue(.bookmark, resourceID: resourceID, ownerID: ownerID, at: enqueuedAt)
        store.enqueue(.bookmark, resourceID: resourceID, ownerID: ownerID, at: Date())

        let reloadedStore = PendingDeletionStore(defaults: defaults, storageKey: storageKey)
        let operations = reloadedStore.operations(ownerID: ownerID)

        XCTAssertEqual(operations.count, 1)
        XCTAssertEqual(operations.first?.resourceID, resourceID)
        XCTAssertEqual(operations.first?.enqueuedAt, enqueuedAt)
        XCTAssertEqual(reloadedStore.count, 1)
    }

    func testMarkAttemptIsPersisted() async throws {
        let ownerID = UUID()
        let operation = store.enqueue(.category, resourceID: UUID(), ownerID: ownerID)
        let attemptDate = Date(timeIntervalSince1970: 200)

        store.markAttempt(operation, at: attemptDate)

        let stored = try XCTUnwrap(store.operations(ownerID: ownerID).first)
        XCTAssertEqual(stored.attemptCount, 1)
        XCTAssertEqual(stored.lastAttemptAt, attemptDate)
    }

    func testOperationsAreScopedToCurrentOwner() async {
        let firstOwner = UUID()
        let secondOwner = UUID()
        let firstResource = UUID()
        let secondResource = UUID()

        store.enqueue(.bookmark, resourceID: firstResource, ownerID: firstOwner)
        store.enqueue(.bookmark, resourceID: secondResource, ownerID: secondOwner)

        XCTAssertEqual(store.operations(ownerID: firstOwner).map(\.resourceID), [firstResource])
        XCTAssertEqual(store.operations(ownerID: secondOwner).map(\.resourceID), [secondResource])
    }

    func testRemoveDeletesOnlyMatchingOperation() async throws {
        let ownerID = UUID()
        let first = store.enqueue(.bookmark, resourceID: UUID(), ownerID: ownerID)
        let second = store.enqueue(.category, resourceID: UUID(), ownerID: ownerID)

        store.remove(first)

        let remaining = store.operations(ownerID: ownerID)
        XCTAssertEqual(remaining, [second])
        XCTAssertEqual(store.count, 1)
    }

    func testUnownedOperationIsAdoptedWhenOwnerBecomesKnown() async throws {
        let ownerID = UUID()
        let resourceID = UUID()
        store.enqueue(.bookmark, resourceID: resourceID, ownerID: nil)

        let adopted = store.enqueue(.bookmark, resourceID: resourceID, ownerID: ownerID)

        XCTAssertEqual(adopted.ownerID, ownerID)
        XCTAssertEqual(store.count, 1)
        XCTAssertEqual(try XCTUnwrap(store.operations(ownerID: ownerID).first).ownerID, ownerID)
    }
}
