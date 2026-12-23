import Combine
import UIKit
import XCTest
@testable import Social_Bookmark

private struct StubPodcastAPIClient: PodcastAPIClient {
    var isAvailable: Bool { false }
    func entitlement() async throws -> PodcastEntitlement { throw URLError(.cannotConnectToHost) }
    func create(_ request: PodcastCreateRequest) async throws -> PodcastCreateResponse { throw URLError(.cannotConnectToHost) }
    func status(id: UUID) async throws -> PodcastStatusResponse { throw URLError(.cannotConnectToHost) }
    func list() async throws -> [PodcastStatusResponse] { throw URLError(.cannotConnectToHost) }
    func delete(id: UUID) async throws {}
    func downloadAudio(from url: URL) async throws -> PodcastDownloadedAudio { throw URLError(.cannotConnectToHost) }
}

@MainActor
final class UXPerf01Tests: XCTestCase {

    func testPodcastPlayerTimeTicksDoNotTriggerPlayerObjectWillChange() async {
        let suiteName = "UXPerf01Tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = PodcastEpisodeStore(directoryURL: tempDir, client: StubPodcastAPIClient())
        let player = PodcastPlayer(store: store, userDefaults: defaults)
        defer { player.stopAndDismiss(saveProgress: false) }

        var playerChangeCount = 0
        var progressChangeCount = 0

        let playerCancellable = player.objectWillChange.sink { _ in
            playerChangeCount += 1
        }
        let progressCancellable = player.progress.objectWillChange.sink { _ in
            progressChangeCount += 1
        }
        defer {
            playerCancellable.cancel()
            progressCancellable.cancel()
        }

        player.duration = 120
        player.currentTime = 10
        player.currentTime = 25
        player.currentTime = 60

        XCTAssertEqual(playerChangeCount, 0, "Time and duration ticks must not trigger PodcastPlayer.objectWillChange")
        XCTAssertGreaterThanOrEqual(progressChangeCount, 4, "Progress ticks must trigger PodcastPlaybackProgress.objectWillChange")
        XCTAssertEqual(player.progress.progressFraction, 0.5, accuracy: 0.0001)
        XCTAssertEqual(player.progress.remainingTime, 60, accuracy: 0.0001)

        // Rare state change still notifies PodcastPlayer subscribers.
        player.cycleRate()
        XCTAssertEqual(playerChangeCount, 1)
    }

    func testPodcastPlayerCyclesThroughAllSupportedRatesIncluding075() async {
        let suiteName = "UXPerf01Rates.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(suiteName, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = PodcastEpisodeStore(directoryURL: tempDir, client: StubPodcastAPIClient())
        let player = PodcastPlayer(store: store, userDefaults: defaults)
        defer { player.stopAndDismiss(saveProgress: false) }

        XCTAssertEqual(PodcastPlayer.supportedRates, [1.0, 1.25, 1.5, 2.0, 0.75])
        XCTAssertEqual(player.playbackRate, 1.0)

        var visited: [Float] = []
        for _ in 0..<PodcastPlayer.supportedRates.count {
            player.cycleRate()
            visited.append(player.playbackRate)
        }
        XCTAssertEqual(visited, [1.25, 1.5, 2.0, 0.75, 1.0])
    }

    func testBookmarkSourceLogoAssetMapping() {
        XCTAssertEqual(BookmarkSource.twitter.logoAssetName, "logo_x")
        XCTAssertEqual(BookmarkSource.youtube.logoAssetName, "logo_youtube")
        XCTAssertEqual(BookmarkSource.instagram.logoAssetName, "logo_instagram")
        XCTAssertEqual(BookmarkSource.reddit.logoAssetName, "logo_reddit")
        XCTAssertEqual(BookmarkSource.linkedin.logoAssetName, "logo_linkedin")
        XCTAssertEqual(BookmarkSource.medium.logoAssetName, "logo_medium")
        XCTAssertEqual(BookmarkSource.github.logoAssetName, "logo_github")

        XCTAssertNil(BookmarkSource.article.logoAssetName)
        XCTAssertNil(BookmarkSource.document.logoAssetName)
        XCTAssertNil(BookmarkSource.manual.logoAssetName)
        XCTAssertNil(BookmarkSource.other.logoAssetName)
    }

    func testThumbnailCacheDownsamplesAndCachesImage() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 400))
        let largeImage = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 400))
        }
        let data = try XCTUnwrap(largeImage.pngData())

        let decoded = await ThumbnailCache.shared.decodeThumbnail(for: data, maxPixelSize: 120)
        let image = try XCTUnwrap(decoded)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 120)

        let cached = ThumbnailCache.shared.cachedImage(for: data, maxPixelSize: 120)
        XCTAssertNotNil(cached)
        XCTAssertTrue(cached === image)
    }
}
