import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import Social_Bookmark

@MainActor
final class PodcastEpisodeTests: XCTestCase {

    // MARK: - Model & Legacy Compatibility

    func testSharedAudioIsNamedAfterTheEpisode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("a1b2.mp3")
        try Data([1, 2, 3]).write(to: source)

        let copy = try PodcastAudioFile(url: source, title: "AI/Finans: Hafta").makeNamedCopy(in: folder)

        XCTAssertEqual(copy.lastPathComponent, "AI Finans  Hafta.mp3")
        XCTAssertEqual(try Data(contentsOf: copy), Data([1, 2, 3]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testSegmentNormalizesUnknownSpeakerToFirstHost() {
        XCTAssertEqual(PodcastSegment(speaker: 2, text: "İkinci").speaker, 2)
        XCTAssertEqual(PodcastSegment(speaker: 9, text: "Geçersiz").speaker, 1)
    }

    func testEpisodeRoundTripsThroughJSON() throws {
        let sourceID = UUID()
        let episode = PodcastEpisode(
            id: UUID(),
            remoteID: UUID(),
            status: .ready,
            title: "Haftalık Özet",
            summary: "Seçilen içeriklerin özeti",
            language: "tr",
            style: .deepDive,
            targetDurationMinutes: 5,
            sources: [PodcastSource(id: sourceID, title: "Kaynak", url: "https://example.com")],
            segments: [PodcastSegment(speaker: 1, text: "Merhaba", sourceIDs: [sourceID], startSeconds: 0.0)],
            durationSeconds: 286.4,
            localAudioFileName: "episode.m4a",
            errorMessage: nil,
            createdAt: Date(timeIntervalSince1970: 2_000_000_000)
        )

        let decoded = try JSONDecoder().decode(
            PodcastEpisode.self,
            from: JSONEncoder().encode(episode)
        )

        XCTAssertEqual(decoded, episode)
    }

    func testLegacyEpisodeJSONDecodesWithoutNewFields() throws {
        let episodeID = UUID()
        let sourceID = UUID()
        let segmentID = UUID()

        // Exact JSON structure produced before remoteID, status, durationSeconds,
        // localAudioFileName, errorMessage, and segment.startSeconds existed.
        let legacyJSON = """
        {
          "id": "\(episodeID.uuidString)",
          "title": "Eski Bölüm",
          "summary": "Sadece metin",
          "language": "tr",
          "style": "brief",
          "targetDurationMinutes": 3,
          "sources": [
            {
              "id": "\(sourceID.uuidString)",
              "title": "Makale",
              "url": "https://example.com/old"
            }
          ],
          "segments": [
            {
              "id": "\(segmentID.uuidString)",
              "speaker": 1,
              "text": "Eski senaryo satırı",
              "sourceIDs": ["\(sourceID.uuidString)"]
            }
          ],
          "createdAt": 700000000
        }
        """

        let decoded = try JSONDecoder().decode(PodcastEpisode.self, from: Data(legacyJSON.utf8))

        XCTAssertEqual(decoded.id, episodeID)
        XCTAssertNil(decoded.remoteID)
        XCTAssertEqual(decoded.status, .ready)
        XCTAssertNil(decoded.durationSeconds)
        XCTAssertNil(decoded.localAudioFileName)
        XCTAssertNil(decoded.errorMessage)
        XCTAssertNil(decoded.lastPositionSeconds)
        XCTAssertFalse(decoded.isFinished)
        XCTAssertTrue(decoded.isLegacyTextOnly)
        XCTAssertFalse(decoded.hasAudio)
        XCTAssertEqual(decoded.segments.count, 1)
        XCTAssertEqual(decoded.segments[0].id, segmentID)
        XCTAssertNil(decoded.segments[0].startSeconds)
    }

    // MARK: - API Response Decoding

    func testCreateResponseDecodes202Payload() throws {
        let json = """
        {
          "id": "a1b2c3d4-e5f6-7890-abcd-ef1234567890",
          "status": "queued"
        }
        """
        let decoded = try JSONDecoder().decode(PodcastCreateResponse.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.id, UUID(uuidString: "a1b2c3d4-e5f6-7890-abcd-ef1234567890"))
        XCTAssertEqual(decoded.status, .queued)
    }

    func testStatusResponseDecodesProcessingPayload() throws {
        let json = """
        {
          "id": "a1b2c3d4-e5f6-7890-abcd-ef1234567890",
          "status": "voicing",
          "title": "Bölüm Başlığı",
          "summary": "Kısa özet",
          "created_at": "2026-12-18T09:50:00+00:00",
          "updated_at": "2026-12-18T09:50:15+00:00"
        }
        """
        let decoded = try JSONDecoder().decode(PodcastStatusResponse.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.status, .voicing)
        XCTAssertTrue(decoded.status.isPending)
        XCTAssertEqual(decoded.title, "Bölüm Başlığı")
        XCTAssertEqual(decoded.summary, "Kısa özet")
        XCTAssertNil(decoded.segments)
        XCTAssertNil(decoded.audioURL)
        XCTAssertNil(decoded.durationSeconds)
        XCTAssertNotNil(decoded.createdAt)
        XCTAssertNotNil(decoded.updatedAt)
    }

    func testStatusResponseDecodesReadyPayload() throws {
        let json = """
        {
          "id": "a1b2c3d4-e5f6-7890-abcd-ef1234567890",
          "status": "ready",
          "title": "Bölüm Başlığı",
          "summary": "Kısa özet",
          "segments": [
            {
              "speaker": 1,
              "text": "Merhaba, bugün bu makaleyi inceliyoruz.",
              "source_ids": ["550e8400-e29b-41d4-a716-446655440000"],
              "start_seconds": 0
            },
            {
              "speaker": 2,
              "text": "Evet, özellikle mimari kararlar dikkat çekici.",
              "source_ids": ["550e8400-e29b-41d4-a716-446655440000"],
              "start_seconds": 3.45
            }
          ],
          "duration_seconds": 286.4,
          "audio_url": "https://linkbookmark.tarikmaden.com/api/v1/ai/podcast/a1b2c3d4-e5f6-7890-abcd-ef1234567890/audio?expires=1797591060&signature=abc",
          "audio_url_expires_at": "2026-12-18T10:51:00+00:00",
          "created_at": "2026-12-18T09:50:00+00:00",
          "updated_at": "2026-12-18T09:51:00+00:00"
        }
        """
        let decoded = try JSONDecoder().decode(PodcastStatusResponse.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.status, .ready)
        XCTAssertEqual(decoded.durationSeconds, 286.4)
        XCTAssertNotNil(decoded.audioURL)
        XCTAssertNotNil(decoded.audioURLExpiresAt)
        let segments = decoded.toSegments()
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].speaker, 1)
        XCTAssertEqual(segments[0].startSeconds, 0)
        XCTAssertEqual(segments[1].speaker, 2)
        XCTAssertEqual(segments[1].startSeconds, 3.45)
        XCTAssertEqual(segments[1].sourceIDs, [UUID(uuidString: "550e8400-e29b-41d4-a716-446655440000")!])
    }

    func testStatusResponseDecodesFailedPayload() throws {
        let json = """
        {
          "id": "a1b2c3d4-e5f6-7890-abcd-ef1234567890",
          "status": "failed",
          "error": "Podcast senaryosu oluşturulamadı.",
          "created_at": "2026-12-18T09:50:00+00:00",
          "updated_at": "2026-12-18T09:50:20+00:00"
        }
        """
        let decoded = try JSONDecoder().decode(PodcastStatusResponse.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.status, .failed)
        XCTAssertFalse(decoded.status.isPending)
        XCTAssertEqual(decoded.error, "Podcast senaryosu oluşturulamadı.")
    }

    // MARK: - Polling State Machine

    func testPollerTransitionsQueuedToReadyWithCappedBackoff() async throws {
        let remoteID = UUID()
        let fakeClient = FakePodcastAPIClient(statusResponses: [
            PodcastStatusResponse(id: remoteID, status: .queued),
            PodcastStatusResponse(id: remoteID, status: .scripting, title: "Başlık"),
            PodcastStatusResponse(id: remoteID, status: .voicing, title: "Başlık"),
            PodcastStatusResponse(id: remoteID, status: .voicing, title: "Başlık"),
            PodcastStatusResponse(id: remoteID, status: .voicing, title: "Başlık"),
            PodcastStatusResponse(id: remoteID, status: .voicing, title: "Başlık"),
            PodcastStatusResponse(
                id: remoteID,
                status: .ready,
                title: "Final Başlık",
                summary: "Özet",
                segments: [.init(speaker: 1, text: "Merhaba", startSeconds: 0)],
                durationSeconds: 120,
                audioURLString: "https://example.com/audio.m4a"
            )
        ])

        let clock = FakeClock()
        let recorder = SleepRecorder()
        let poller = PodcastPoller(
            initialInterval: 2.0,
            maxInterval: 10.0,
            backoffMultiplier: 1.5,
            maxDuration: 360.0,
            sleep: { interval in
                recorder.record(interval)
                clock.advance(by: interval)
            },
            now: { clock.current }
        )

        let updates = StatusUpdateRecorder()
        let result = try await poller.poll(id: remoteID, client: fakeClient) { update in
            updates.record(update.status)
        }

        XCTAssertEqual(result.status, .ready)
        XCTAssertEqual(result.title, "Final Başlık")
        XCTAssertEqual(updates.statuses, [.queued, .scripting, .voicing, .voicing, .voicing, .voicing, .ready])
        // Backoff: 2.0 -> 3.0 -> 4.5 -> 6.75 -> 10.0 -> 10.0
        XCTAssertEqual(recorder.intervals, [2.0, 3.0, 4.5, 6.75, 10.0, 10.0])
    }

    func testPollerStopsImmediatelyOnFailed() async throws {
        let remoteID = UUID()
        let fakeClient = FakePodcastAPIClient(statusResponses: [
            PodcastStatusResponse(id: remoteID, status: .queued),
            PodcastStatusResponse(id: remoteID, status: .failed, error: "TTS hatası")
        ])

        let clock = FakeClock()
        let recorder = SleepRecorder()
        let poller = PodcastPoller(
            sleep: { interval in
                recorder.record(interval)
                clock.advance(by: interval)
            },
            now: { clock.current }
        )

        let result = try await poller.poll(id: remoteID, client: fakeClient)
        XCTAssertEqual(result.status, .failed)
        XCTAssertEqual(result.error, "TTS hatası")
        XCTAssertEqual(recorder.intervals, [2.0])
    }

    func testPollerThrowsTimedOutAfterMaxDuration() async {
        let remoteID = UUID()
        let fakeClient = FakePodcastAPIClient(statusResponses: [
            PodcastStatusResponse(id: remoteID, status: .voicing)
        ], repeatLastResponse: true)

        let clock = FakeClock()
        let poller = PodcastPoller(
            initialInterval: 2.0,
            maxInterval: 10.0,
            backoffMultiplier: 1.5,
            maxDuration: 25.0,
            sleep: { interval in
                clock.advance(by: interval)
            },
            now: { clock.current }
        )

        do {
            _ = try await poller.poll(id: remoteID, client: fakeClient)
            XCTFail("Expected PodcastGenerationError.timedOut")
        } catch let error as PodcastGenerationError {
            XCTAssertEqual(error, .timedOut)
            XCTAssertGreaterThanOrEqual(clock.elapsed, 25.0)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testPollerRespectsTaskCancellation() async {
        let remoteID = UUID()
        let fakeClient = FakePodcastAPIClient(statusResponses: [
            PodcastStatusResponse(id: remoteID, status: .scripting)
        ], repeatLastResponse: true)

        let poller = PodcastPoller(
            initialInterval: 10.0,
            sleep: { seconds in
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            }
        )

        let task = Task {
            try await poller.poll(id: remoteID, client: fakeClient)
        }

        // Allow first status call to enter sleep, then cancel.
        try? await Task.sleep(nanoseconds: 50_000_000)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Expected CancellationError, got \(error)")
        }
    }

    // MARK: - Active Segment Calculation Boundary Cases

    func testActiveSegmentIndexBoundaryCases() {
        // Empty segments
        XCTAssertNil(PodcastSegment.activeIndex(in: [], at: 0))

        // Legacy segments without startSeconds
        let legacySegments = [
            PodcastSegment(speaker: 1, text: "A", startSeconds: nil),
            PodcastSegment(speaker: 2, text: "B", startSeconds: nil)
        ]
        XCTAssertNil(PodcastSegment.activeIndex(in: legacySegments, at: 5.0))

        // Standard timed segments
        let timedSegments = [
            PodcastSegment(speaker: 1, text: "Intro", startSeconds: 0.0),
            PodcastSegment(speaker: 2, text: "Point 1", startSeconds: 3.45),
            PodcastSegment(speaker: 1, text: "Point 2", startSeconds: 12.0)
        ]

        // Non-finite inputs
        XCTAssertNil(PodcastSegment.activeIndex(in: timedSegments, at: .nan))
        XCTAssertNil(PodcastSegment.activeIndex(in: timedSegments, at: .infinity))

        // Negative jitter clamped to 0
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: -0.25), 0)

        // Exact boundaries and midpoints
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 0.0), 0)
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 3.449), 0)
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 3.45), 1)
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 8.0), 1)
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 11.999), 1)
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 12.0), 2)
        XCTAssertEqual(PodcastSegment.activeIndex(in: timedSegments, at: 999.0), 2)

        // First segment starting after 0s (intro music/silence)
        let delayedStart = [
            PodcastSegment(speaker: 1, text: "Delayed", startSeconds: 2.0),
            PodcastSegment(speaker: 2, text: "Next", startSeconds: 6.0)
        ]
        XCTAssertNil(PodcastSegment.activeIndex(in: delayedStart, at: 0.5))
        XCTAssertEqual(PodcastSegment.activeIndex(in: delayedStart, at: 2.0), 0)

        // Missing middle timestamp is safely skipped
        let sparseSegments = [
            PodcastSegment(speaker: 1, text: "Start", startSeconds: 0.0),
            PodcastSegment(speaker: 2, text: "Untimed", startSeconds: nil),
            PodcastSegment(speaker: 1, text: "Later", startSeconds: 10.0)
        ]
        XCTAssertEqual(PodcastSegment.activeIndex(in: sparseSegments, at: 5.0), 0)
        XCTAssertEqual(PodcastSegment.activeIndex(in: sparseSegments, at: 10.0), 2)
    }

    // MARK: - Audio Download Retry, Deletion, Sources & Error Mapping

    func testAudioDownloadRefreshesSignedURLOnceOnFailure() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let remoteID = UUID()
        let episodeID = UUID()
        let refreshedResponse = PodcastStatusResponse(
            id: remoteID,
            status: .ready,
            title: "Hazır",
            audioURLString: "https://example.com/fresh-audio"
        )
        let fakeClient = FakePodcastAPIClient(
            statusResponses: [refreshedResponse],
            downloadResults: [
                .failure(PodcastGenerationError.audioDownloadFailed),
                .success(PodcastDownloadedAudio(data: Data("RIFFwavdata".utf8), contentType: "audio/wav"))
            ]
        )

        let store = PodcastEpisodeStore(directoryURL: tempDir, client: fakeClient)
        let initialResponse = PodcastStatusResponse(
            id: remoteID,
            status: .ready,
            title: "Hazır",
            audioURLString: "https://example.com/expired-audio"
        )

        let (fileName, latest) = try await store.downloadAndStoreAudio(
            episodeID: episodeID,
            remoteID: remoteID,
            initialResponse: initialResponse
        )

        XCTAssertTrue(fileName.hasSuffix(".wav"))
        XCTAssertEqual(latest.audioURLString, "https://example.com/fresh-audio")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent(fileName).path))
        XCTAssertEqual(fakeClient.downloadURLs.map(\.absoluteString), [
            "https://example.com/expired-audio",
            "https://example.com/fresh-audio"
        ])
    }

    // MARK: - Restore from server

    private func makeTempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func readyResponse(id: UUID, title: String, createdAt: String, sourceIDs: [UUID] = []) -> PodcastStatusResponse {
        PodcastStatusResponse(
            id: id,
            status: .ready,
            title: title,
            summary: "Özet",
            segments: [.init(speaker: 1, text: "Merhaba", sourceIDs: sourceIDs, startSeconds: 0)],
            durationSeconds: 300,
            audioURLString: "https://example.com/\(id).m4a",
            createdAtRaw: createdAt
        )
    }

    private var audioResult: Result<PodcastDownloadedAudio, Error> {
        .success(PodcastDownloadedAudio(data: Data("audio".utf8), contentType: "audio/mp4"))
    }

    func testRestoreBringsBackMissingEpisodesWithAudioAndSources() async throws {
        let directory = makeTempDirectory()
        let bookmark = Bookmark(title: "Kaynak", url: "https://example.com/a")
        let newer = readyResponse(id: UUID(), title: "Yeni", createdAt: "2026-12-20T10:00:00+00:00", sourceIDs: [bookmark.id, bookmark.id, UUID()])
        let older = readyResponse(id: UUID(), title: "Eski", createdAt: "2026-12-19T10:00:00+00:00")
        let client = FakePodcastAPIClient(
            statusResponses: [newer, older],
            downloadResults: [audioResult, audioResult],
            listResult: .success([newer, older])
        )
        let store = PodcastEpisodeStore(directoryURL: directory, client: client)

        await store.restoreFromServer(bookmarks: [bookmark])

        XCTAssertEqual(store.episodes.map(\.title), ["Yeni", "Eski"])
        let first = try XCTUnwrap(store.episodes.first)
        XCTAssertEqual(first.remoteID, newer.id)
        XCTAssertEqual(first.sources, [PodcastSource(id: bookmark.id, title: "Kaynak", url: "https://example.com/a")])
        XCTAssertEqual(first.segments.map(\.text), ["Merhaba"])
        XCTAssertNotNil(store.audioFileURL(for: first))
        XCTAssertNil(store.readyBannerEpisode)
        XCTAssertFalse(store.isRestoring)

        // Survives a relaunch, and a second restore adds nothing.
        let relaunched = PodcastEpisodeStore(directoryURL: directory, client: client)
        await relaunched.restoreFromServer(bookmarks: [])
        XCTAssertEqual(relaunched.episodes.count, 2)
        XCTAssertEqual(client.downloadURLs.count, 2)
    }

    func testRestoreSkipsFailedDownloadsAndRetriesNextTime() async {
        let broken = readyResponse(id: UUID(), title: "Bozuk", createdAt: "2026-12-20T10:00:00+00:00")
        let good = readyResponse(id: UUID(), title: "Sağlam", createdAt: "2026-12-19T10:00:00+00:00")
        let failure: Result<PodcastDownloadedAudio, Error> = .failure(PodcastGenerationError.audioDownloadFailed)
        let client = FakePodcastAPIClient(
            statusResponses: [broken, broken, good, broken],
            downloadResults: [failure, failure, audioResult, audioResult],
            listResult: .success([broken, good])
        )
        let store = PodcastEpisodeStore(directoryURL: makeTempDirectory(), client: client)

        await store.restoreFromServer(bookmarks: [])
        XCTAssertEqual(store.episodes.map(\.title), ["Sağlam"])

        await store.restoreFromServer(bookmarks: [])
        XCTAssertEqual(store.episodes.map(\.title), ["Bozuk", "Sağlam"])
    }

    func testDeletedEpisodeIsNotRestoredWhenServerDeleteFailed() async throws {
        let directory = makeTempDirectory()
        let remote = readyResponse(id: UUID(), title: "Silinen", createdAt: "2026-12-20T10:00:00+00:00")
        let client = FakePodcastAPIClient(
            statusResponses: [remote],
            repeatLastResponse: true,
            downloadResults: [audioResult, audioResult],
            deleteError: PodcastGenerationError.unavailable,
            listResult: .success([remote])
        )
        let store = PodcastEpisodeStore(directoryURL: directory, client: client)
        await store.restoreFromServer(bookmarks: [])
        store.delete(try XCTUnwrap(store.episodes.first))

        let relaunched = PodcastEpisodeStore(directoryURL: directory, client: client)
        await relaunched.restoreFromServer(bookmarks: [])
        XCTAssertTrue(relaunched.episodes.isEmpty)
    }

    func testRestoreKeepsLocalEpisodesWhenListingFails() async {
        let client = FakePodcastAPIClient(listResult: .failure(PodcastGenerationError.notFound))
        let store = PodcastEpisodeStore(directoryURL: makeTempDirectory(), client: client)
        store.save(PodcastEpisode(
            id: UUID(), title: "Yerel", summary: "", language: "tr", style: .brief,
            targetDurationMinutes: 3, sources: [], segments: [], createdAt: Date()
        ))

        await store.restoreFromServer(bookmarks: [])

        XCTAssertEqual(store.episodes.map(\.title), ["Yerel"])
        XCTAssertFalse(store.isRestoring)
    }

    func testListResponseDecodesServerPayload() throws {
        let json = #"{"data":[{"id":"a1b2c3d4-e5f6-7890-abcd-ef1234567890","status":"ready","is_trial":false,"title":"Hafta","summary":null,"duration_seconds":300,"created_at":"2026-12-20T10:00:00+00:00","updated_at":null}]}"#
        let response = try JSONDecoder().decode(PodcastListResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.data.first?.title, "Hafta")
        XCTAssertNotNil(response.data.first?.createdAt)
    }

    func testDeleteRemovesLocalAudioEvenWhenRemoteDeleteFails() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeClient = FakePodcastAPIClient(deleteError: PodcastGenerationError.unavailable)
        let store = PodcastEpisodeStore(directoryURL: tempDir, client: fakeClient)

        let fileName = "local-episode.m4a"
        let audioURL = tempDir.appendingPathComponent(fileName)
        try Data("audio-bytes".utf8).write(to: audioURL)

        let remoteID = UUID()
        let episode = PodcastEpisode(
            id: UUID(),
            remoteID: remoteID,
            status: .ready,
            title: "Silinecek",
            summary: "",
            language: "tr",
            style: .brief,
            targetDurationMinutes: 3,
            sources: [],
            segments: [],
            durationSeconds: 90,
            localAudioFileName: fileName,
            createdAt: Date()
        )
        store.save(episode)
        XCTAssertNotNil(store.audioFileURL(for: episode))

        store.delete(episode)

        XCTAssertTrue(store.episodes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: audioURL.path))

        // Give the detached remote delete task a brief moment to run.
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(fakeClient.deletedIDs, [remoteID])
    }

    func testMakeSourcesOmitsEmptyTextAndKeepsURL() {
        let urlOnly = Bookmark(title: "", url: "https://example.com/article", note: "")
        let withText = Bookmark(title: "Swift", url: "https://swift.org", note: "Concurrency notes")
        let emptyBoth = Bookmark(title: "", url: nil, note: "")

        let sources = CloudPodcastService.makeSources(from: [urlOnly, withText, emptyBoth])

        XCTAssertEqual(sources.count, 2)
        XCTAssertNil(sources[0].text)
        XCTAssertEqual(sources[0].url, "https://example.com/article")
        XCTAssertNotNil(sources[1].text)
        XCTAssertEqual(sources[1].url, "https://swift.org")
    }

    func testErrorMappingCovers403And503() {
        XCTAssertEqual(
            CloudPodcastService.mapError(UsageLimitError.proFeatureRequired) as? PodcastGenerationError,
            .proRequired
        )
        XCTAssertEqual(
            CloudPodcastService.mapError(NetworkError.forbidden, isProUser: false) as? PodcastGenerationError,
            .proRequired
        )
        XCTAssertEqual(
            CloudPodcastService.mapError(NetworkError.forbidden, isProUser: true) as? PodcastGenerationError,
            .quotaExceeded
        )
        XCTAssertEqual(
            CloudPodcastService.mapError(NetworkError.unexpectedStatusCode(503)) as? PodcastGenerationError,
            .unavailable
        )
        XCTAssertEqual(
            CloudPodcastService.mapError(NetworkError.serverError("AI podcast is not configured")) as? PodcastGenerationError,
            .unavailable
        )
    }

    func testEndpointHelperFormatsLowercaseUUID() {
        let id = UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!
        XCTAssertEqual(APIConstants.Endpoints.aiPodcast, "/ai/podcast")
        XCTAssertEqual(
            APIConstants.Endpoints.aiPodcast(id: id),
            "/ai/podcast/a1b2c3d4-e5f6-7890-abcd-ef1234567890"
        )
    }

    // MARK: - Player Speed Pill & Controls Row Layout

    func testSpeedPillMaintainsSingleLineAndStableWidthAcrossRatesAndDynamicType() {
        let rates = ["1×", "1.25×", "1.5×", "2×"]
        // .large = default, .accessibility2 = UIContentSizeCategory.accessibilityLarge, .accessibility5 = largest.
        let typeSizes: [DynamicTypeSize] = [.large, .accessibility2, .accessibility5]
        // iPhone 17 Pro width (402pt) minus ScrollView (32pt) and card (32pt) horizontal padding.
        let cardInnerWidth: CGFloat = 338

        for typeSize in typeSizes {
            let referencePill = measureView(
                PodcastSpeedPill(formattedRate: PodcastSpeedPill.widestRateLabel)
                    .environment(\.dynamicTypeSize, typeSize),
                proposedWidth: cardInnerWidth
            )
            XCTAssertGreaterThan(referencePill.width, 0)
            XCTAssertGreaterThan(referencePill.height, 0)

            // Verify single-line height: a 2-line wrapped pill would be ~1.6-2x taller than 1 line + vertical padding (12pt).
            let singleLineText = measureView(
                Text("1.25×")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .environment(\.dynamicTypeSize, typeSize),
                proposedWidth: cardInnerWidth
            )
            XCTAssertEqual(
                referencePill.height,
                singleLineText.height + 12,
                accuracy: 2.0,
                "Speed pill should remain single-line at \(typeSize)"
            )

            // All rates must render at the exact same width & height as "1.25×" so cycling never shifts layout.
            for rate in rates {
                let pillSize = measureView(
                    PodcastSpeedPill(formattedRate: rate)
                        .environment(\.dynamicTypeSize, typeSize),
                    proposedWidth: cardInnerWidth
                )
                XCTAssertEqual(
                    pillSize.width,
                    referencePill.width,
                    accuracy: 0.5,
                    "Speed pill width shifted for \(rate) at \(typeSize)"
                )
                XCTAssertEqual(
                    pillSize.height,
                    referencePill.height,
                    accuracy: 0.5,
                    "Speed pill height shifted for \(rate) at \(typeSize)"
                )
            }

            // Full controls row must fit within cardInnerWidth without shifting when cycling rates.
            let baselineRow = measureView(
                PodcastPlayerControlsRow(
                    formattedRate: "1.25×",
                    isPlaying: false,
                    onCycleRate: {},
                    onSkipBackward: {},
                    onTogglePlayPause: {},
                    onSkipForward: {}
                )
                .environment(\.dynamicTypeSize, typeSize),
                proposedWidth: cardInnerWidth
            )
            XCTAssertLessThanOrEqual(
                baselineRow.width,
                cardInnerWidth + 0.5,
                "Controls row overflowed card width at \(typeSize)"
            )

            for rate in rates {
                let rowSize = measureView(
                    PodcastPlayerControlsRow(
                        formattedRate: rate,
                        isPlaying: false,
                        onCycleRate: {},
                        onSkipBackward: {},
                        onTogglePlayPause: {},
                        onSkipForward: {}
                    )
                    .environment(\.dynamicTypeSize, typeSize),
                    proposedWidth: cardInnerWidth
                )
                XCTAssertEqual(
                    rowSize.width,
                    baselineRow.width,
                    accuracy: 0.5,
                    "Controls row width shifted for \(rate) at \(typeSize)"
                )
                XCTAssertEqual(
                    rowSize.height,
                    baselineRow.height,
                    accuracy: 0.5,
                    "Controls row height shifted for \(rate) at \(typeSize)"
                )
            }
        }
    }

    // MARK: - Home & Library Podcast Card State

    func testHomePodcastCardHiddenWhenNoBookmarksAndNoEpisodes() {
        let state = PodcastHomeCardState.resolve(bookmarkCount: 0, episodes: [])
        XCTAssertNil(state)
    }

    func testHomePodcastCardShowsCreateWhenZeroEpisodesAndHasBookmarks() throws {
        let state = try XCTUnwrap(PodcastHomeCardState.resolve(bookmarkCount: 5, episodes: []))
        XCTAssertEqual(state.content, .create)
        XCTAssertEqual(state.destination, .studio)

        let trStrings = localizedCardStrings(for: state, language: "tr")
        XCTAssertEqual(trStrings.title, "Kişisel podcast oluştur")
        XCTAssertEqual(trStrings.subtitle, "Seçtiğin içerikleri iki sunuculu bir sohbete dönüştür")
        XCTAssertEqual(trStrings.accessibilityHint, "Podcast stüdyosunu açar")
    }

    func testHomePodcastCardShowsPreparingWhenPendingEpisodeExists() throws {
        let olderReady = makeTestEpisode(
            status: .ready,
            title: "Önceki Bölüm",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let voicing = makeTestEpisode(
            status: .voicing,
            title: "Yeni Bölüm",
            createdAt: Date(timeIntervalSince1970: 1_700_001_000)
        )

        let state = try XCTUnwrap(
            PodcastHomeCardState.resolve(bookmarkCount: 3, episodes: [olderReady, voicing])
        )
        XCTAssertEqual(state.content, .preparing(totalCount: 2, pendingCount: 1))
        XCTAssertEqual(state.destination, .episodesList)

        let trStrings = localizedCardStrings(for: state, language: "tr")
        XCTAssertEqual(trStrings.title, "Podcastlerim")
        XCTAssertEqual(trStrings.subtitle, "1 bölüm hazırlanıyor…")
        XCTAssertEqual(trStrings.accessibilityLabel, "Podcastlerim, 2 bölüm, 1 bölüm hazırlanıyor…")
    }

    func testHomePodcastCardShowsCountAndLatestTitleForReadyEpisodes() throws {
        let oldest = makeTestEpisode(
            status: .ready,
            title: "Birinci Bölüm",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let newest = makeTestEpisode(
            status: .ready,
            title: "Swift 6 İncelemesi",
            createdAt: Date(timeIntervalSince1970: 1_700_005_000)
        )
        let middle = makeTestEpisode(
            status: .ready,
            title: "İkinci Bölüm",
            createdAt: Date(timeIntervalSince1970: 1_700_002_000)
        )

        // Intentionally unsorted to verify newest ready episode is always selected.
        let state = try XCTUnwrap(
            PodcastHomeCardState.resolve(bookmarkCount: 10, episodes: [oldest, middle, newest])
        )
        XCTAssertEqual(state.content, .episodes(totalCount: 3, latestTitle: "Swift 6 İncelemesi"))
        XCTAssertEqual(state.destination, .episodesList)

        let trStrings = localizedCardStrings(for: state, language: "tr")
        XCTAssertEqual(trStrings.title, "Podcastlerim")
        XCTAssertEqual(trStrings.subtitle, "3 bölüm · son: Swift 6 İncelemesi")
        XCTAssertEqual(trStrings.accessibilityLabel, "Podcastlerim, 3 bölüm · son: Swift 6 İncelemesi")

        let enStrings = localizedCardStrings(for: state, language: "en")
        XCTAssertEqual(enStrings.title, "My Podcasts")
        XCTAssertEqual(enStrings.subtitle, "3 episodes · latest: Swift 6 İncelemesi")
    }

    func testHomePodcastCardRemainsVisibleWhenNoBookmarksButEpisodesExist() throws {
        let episode = makeTestEpisode(
            status: .ready,
            title: "Kaydedilmiş Bölüm",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let state = try XCTUnwrap(
            PodcastHomeCardState.resolve(bookmarkCount: 0, episodes: [episode])
        )
        XCTAssertEqual(state.content, .episodes(totalCount: 1, latestTitle: "Kaydedilmiş Bölüm"))
        XCTAssertEqual(state.destination, .episodesList)

        let trStrings = localizedCardStrings(for: state, language: "tr")
        XCTAssertEqual(trStrings.title, "Podcastlerim")
        XCTAssertEqual(trStrings.subtitle, "1 bölüm · son: Kaydedilmiş Bölüm")
    }

    func testHomePodcastCardFallsBackToCountWhenLatestTitleIsBlank() throws {
        let blankTitle = makeTestEpisode(
            status: .ready,
            title: "   ",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let state = try XCTUnwrap(
            PodcastHomeCardState.resolve(bookmarkCount: 1, episodes: [blankTitle])
        )
        XCTAssertEqual(state.content, .episodes(totalCount: 1, latestTitle: nil))

        let trStrings = localizedCardStrings(for: state, language: "tr")
        XCTAssertEqual(trStrings.subtitle, "1 bölüm")
    }

    func testLibraryPodcastCardStringsAcrossStates() {
        let emptyState = PodcastLibraryCardState.resolve(episodes: [])
        XCTAssertEqual(emptyState.totalCount, 0)
        XCTAssertEqual(emptyState.pendingCount, 0)
        let emptyTR = localizedLibraryCardStrings(for: emptyState, language: "tr")
        XCTAssertEqual(emptyTR.title, "Podcastlerim")
        XCTAssertEqual(emptyTR.subtitle, "Henüz bölüm yok")
        XCTAssertEqual(emptyTR.accessibilityLabel, "Podcastlerim, Henüz bölüm yok")

        let readyEpisodes = [
            makeTestEpisode(status: .ready, title: "A", createdAt: Date()),
            makeTestEpisode(status: .ready, title: "B", createdAt: Date()),
            makeTestEpisode(status: .ready, title: "C", createdAt: Date())
        ]
        let readyState = PodcastLibraryCardState.resolve(episodes: readyEpisodes)
        let readyTR = localizedLibraryCardStrings(for: readyState, language: "tr")
        XCTAssertEqual(readyTR.title, "Podcastlerim")
        XCTAssertEqual(readyTR.subtitle, "3 bölüm")
        XCTAssertEqual(readyTR.accessibilityLabel, "Podcastlerim, 3 bölüm")

        let pendingState = PodcastLibraryCardState.resolve(episodes: [
            makeTestEpisode(status: .queued, title: "Hazırlanıyor", createdAt: Date())
        ])
        let pendingTR = localizedLibraryCardStrings(for: pendingState, language: "tr")
        XCTAssertEqual(pendingTR.subtitle, "1 bölüm hazırlanıyor…")
        XCTAssertEqual(pendingTR.accessibilityLabel, "Podcastlerim, 1 bölüm hazırlanıyor…")
    }

    func testReadyBannerScopePreventsDuplicateOverlaysAcrossSheetHierarchy() {
        // 1. Neither studio nor modal episodes sheet is presented: only RootView shows banner.
        XCTAssertTrue(PodcastBannerScope.whenModalPodcastSheetsHidden.shouldDisplay(isStudioPresented: false, isEpisodesSheetPresented: false))
        XCTAssertFalse(PodcastBannerScope.never.shouldDisplay(isStudioPresented: false, isEpisodesSheetPresented: false))

        // 2. Modal episodes sheet is open (from Home), studio is closed: only modal episodes sheet shows banner.
        XCTAssertFalse(PodcastBannerScope.whenModalPodcastSheetsHidden.shouldDisplay(isStudioPresented: false, isEpisodesSheetPresented: true))
        XCTAssertTrue(PodcastBannerScope.whenStudioHidden.shouldDisplay(isStudioPresented: false, isEpisodesSheetPresented: true))

        // 3. Studio is open (either directly or on top of modal episodes sheet): only studio shows banner.
        XCTAssertFalse(PodcastBannerScope.whenModalPodcastSheetsHidden.shouldDisplay(isStudioPresented: true, isEpisodesSheetPresented: true))
        XCTAssertFalse(PodcastBannerScope.whenStudioHidden.shouldDisplay(isStudioPresented: true, isEpisodesSheetPresented: true))
        XCTAssertTrue(PodcastBannerScope.always.shouldDisplay(isStudioPresented: true, isEpisodesSheetPresented: true))
    }

    func testPodcastCardsAndRowsFitDynamicTypeWithoutHorizontalOverflow() {
        let readyEpisode = makeTestEpisode(
            status: .ready,
            title: "Uzun Bir Yapay Zeka ve Yazılım Mimarisi Podcast Bölümü Başlığı",
            durationSeconds: 286.4,
            localAudioFileName: "audio.m4a",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let pendingEpisode = makeTestEpisode(
            status: .scripting,
            title: "Hazırlanan Uzun Bölüm Başlığı",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let failedEpisode = makeTestEpisode(
            status: .failed,
            title: "Başarısız Bölüm",
            errorMessage: "Bağlantı zaman aşımına uğradı, lütfen tekrar dene.",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        let cardWidth: CGFloat = 370
        let typeSizes: [DynamicTypeSize] = [.large, .accessibility2, .accessibility5]

        for typeSize in typeSizes {
            let cardSize = measureView(
                PodcastLibraryCard(episodes: [readyEpisode, pendingEpisode])
                    .environment(\.dynamicTypeSize, typeSize),
                proposedWidth: cardWidth
            )
            XCTAssertGreaterThan(cardSize.height, 0)
            XCTAssertLessThanOrEqual(cardSize.width, cardWidth + 0.5, "PodcastLibraryCard overflowed at \(typeSize)")

            for episode in [readyEpisode, pendingEpisode, failedEpisode] {
                let rowSize = measureView(
                    PodcastEpisodeRow(episode: episode, onSelect: {}, onRetry: {})
                        .environment(\.dynamicTypeSize, typeSize),
                    proposedWidth: cardWidth
                )
                XCTAssertGreaterThan(rowSize.height, 0)
                XCTAssertLessThanOrEqual(rowSize.width, cardWidth + 0.5, "PodcastEpisodeRow(\(episode.status)) overflowed at \(typeSize)")
            }
        }
    }

    // MARK: - Resume Position, Progress Evaluation & Episode Row Progress

    func testEpisodeRoundTripsPlaybackProgressFields() throws {
        let episode = PodcastEpisode(
            id: UUID(),
            remoteID: UUID(),
            status: .ready,
            title: "İlerleme Testi",
            summary: "Özet",
            language: "tr",
            style: .deepDive,
            targetDurationMinutes: 5,
            sources: [],
            segments: [],
            durationSeconds: 300,
            localAudioFileName: "progress.m4a",
            errorMessage: nil,
            lastPositionSeconds: 124.5,
            isFinished: false,
            createdAt: Date(timeIntervalSince1970: 2_000_000_000)
        )

        let decoded = try JSONDecoder().decode(PodcastEpisode.self, from: JSONEncoder().encode(episode))
        XCTAssertEqual(decoded.lastPositionSeconds, 124.5)
        XCTAssertFalse(decoded.isFinished)
    }

    func testInitialPlaybackPositionRules() {
        // Unstarted / invalid inputs -> 0
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: nil, durationSeconds: 300, isFinished: false), 0)
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: 0, durationSeconds: 300, isFinished: false), 0)
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: -10, durationSeconds: 300, isFinished: false), 0)
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: .nan, durationSeconds: 300, isFinished: false), 0)

        // Mid-episode -> resumes from saved position
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: 85.5, durationSeconds: 300, isFinished: false), 85.5)

        // Exactly 5 seconds remaining -> still resumes
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: 295.0, durationSeconds: 300, isFinished: false), 295.0)

        // Less than 5 seconds remaining -> restarts from 0
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: 295.1, durationSeconds: 300, isFinished: false), 0)
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: 300.0, durationSeconds: 300, isFinished: false), 0)

        // Already finished -> restarts from 0
        XCTAssertEqual(PodcastPlaybackRules.initialPlaybackPosition(lastPositionSeconds: 120.0, durationSeconds: 300, isFinished: true), 0)
    }

    func testEvaluateProgressAndPeriodicSaveThreshold() {
        let mid = PodcastPlaybackRules.evaluateProgress(position: 90, duration: 300)
        XCTAssertEqual(mid.savedPosition, 90)
        XCTAssertFalse(mid.isFinished)

        // Within 5s of end -> finished
        let nearEnd = PodcastPlaybackRules.evaluateProgress(position: 296, duration: 300)
        XCTAssertEqual(nearEnd.savedPosition, 300)
        XCTAssertTrue(nearEnd.isFinished)

        // Very short clip (<= 5s): mid-playback should not prematurely mark finished
        let shortMid = PodcastPlaybackRules.evaluateProgress(position: 2, duration: 4)
        XCTAssertEqual(shortMid.savedPosition, 2)
        XCTAssertFalse(shortMid.isFinished)

        // Reached end explicitly marks finished
        let shortEnded = PodcastPlaybackRules.evaluateProgress(position: 4, duration: 4, reachedEnd: true)
        XCTAssertTrue(shortEnded.isFinished)

        // Periodic save interval checks
        XCTAssertFalse(
            PodcastPlaybackRules.shouldSavePeriodicProgress(currentPosition: 10, lastSavedPosition: 5, elapsedSinceLastSave: 4.9)
        )
        XCTAssertTrue(
            PodcastPlaybackRules.shouldSavePeriodicProgress(currentPosition: 10, lastSavedPosition: 5, elapsedSinceLastSave: 5.0)
        )
        XCTAssertFalse(
            PodcastPlaybackRules.shouldSavePeriodicProgress(currentPosition: 5.2, lastSavedPosition: 5.0, elapsedSinceLastSave: 6.0)
        )
    }

    func testEpisodeProgressStateResolution() {
        let unstarted = makeTestEpisode(status: .ready, title: "A", durationSeconds: 300, localAudioFileName: "a.m4a", createdAt: Date())
        XCTAssertEqual(PodcastEpisodeProgressState.resolve(for: unstarted), .unstarted)

        var inProgress = unstarted
        inProgress.lastPositionSeconds = 120 // 180s = 3 min left
        XCTAssertEqual(
            PodcastEpisodeProgressState.resolve(for: inProgress),
            .inProgress(remainingMinutes: 3, fraction: 0.4)
        )

        var underOneMinLeft = unstarted
        underOneMinLeft.lastPositionSeconds = 270 // 30s left -> rounds up to 1 min left
        XCTAssertEqual(
            PodcastEpisodeProgressState.resolve(for: underOneMinLeft),
            .inProgress(remainingMinutes: 1, fraction: 0.9)
        )

        var finished = unstarted
        finished.isFinished = true
        XCTAssertEqual(PodcastEpisodeProgressState.resolve(for: finished), .finished)

        var nearEnd = unstarted
        nearEnd.lastPositionSeconds = 297
        XCTAssertEqual(PodcastEpisodeProgressState.resolve(for: nearEnd), .finished)

        let textOnly = makeTestEpisode(status: .ready, title: "Legacy", durationSeconds: nil, localAudioFileName: nil, createdAt: Date())
        XCTAssertEqual(PodcastEpisodeProgressState.resolve(for: textOnly), .unstarted)
    }

    // MARK: - Queue Selection (Next / Previous & Auto-Advance)

    func testQueueSelectionSkipsFinishedAndNonPlayableEpisodes() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let ep1 = makeTestEpisode(status: .ready, title: "Ep 1", durationSeconds: 180, localAudioFileName: "1.m4a", createdAt: t0.addingTimeInterval(400))
        let pending = makeTestEpisode(status: .voicing, title: "Pending", createdAt: t0.addingTimeInterval(350))
        var ep2Finished = makeTestEpisode(status: .ready, title: "Ep 2", durationSeconds: 180, localAudioFileName: "2.m4a", createdAt: t0.addingTimeInterval(300))
        ep2Finished.isFinished = true
        let textOnly = makeTestEpisode(status: .ready, title: "Text", localAudioFileName: nil, createdAt: t0.addingTimeInterval(250))
        let ep3Unfinished = makeTestEpisode(status: .ready, title: "Ep 3", durationSeconds: 180, localAudioFileName: "3.m4a", createdAt: t0.addingTimeInterval(200))
        let failed = makeTestEpisode(status: .failed, title: "Failed", createdAt: t0.addingTimeInterval(100))

        let list = [ep1, pending, ep2Finished, textOnly, ep3Unfinished, failed]

        // Auto-advance skips finished ep2 and non-playable items -> lands on ep3
        XCTAssertEqual(PodcastPlaybackRules.nextUnfinishedEpisode(after: ep1.id, in: list)?.id, ep3Unfinished.id)
        XCTAssertNil(PodcastPlaybackRules.nextUnfinishedEpisode(after: ep3Unfinished.id, in: list))

        // Manual next/previous follows playable list order [ep1, ep2Finished, ep3Unfinished]
        XCTAssertEqual(PodcastPlaybackRules.nextPlayableEpisode(after: ep1.id, in: list)?.id, ep2Finished.id)
        XCTAssertEqual(PodcastPlaybackRules.nextPlayableEpisode(after: ep2Finished.id, in: list)?.id, ep3Unfinished.id)
        XCTAssertNil(PodcastPlaybackRules.nextPlayableEpisode(after: ep3Unfinished.id, in: list))

        XCTAssertNil(PodcastPlaybackRules.previousPlayableEpisode(before: ep1.id, in: list))
        XCTAssertEqual(PodcastPlaybackRules.previousPlayableEpisode(before: ep2Finished.id, in: list)?.id, ep1.id)
        XCTAssertEqual(PodcastPlaybackRules.previousPlayableEpisode(before: ep3Unfinished.id, in: list)?.id, ep2Finished.id)
    }

    // MARK: - Sleep Timer Pure Calculations

    func testSleepTimerCountdownFadeOutAndFormatting() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)

        let offState = PodcastSleepTimerLogic.makeState(for: nil, now: start)
        XCTAssertEqual(offState, .off)
        XCTAssertFalse(offState.isActive)
        XCTAssertNil(PodcastSleepTimerLogic.remainingSeconds(for: offState, now: start))
        XCTAssertFalse(PodcastSleepTimerLogic.isExpired(offState, now: start.addingTimeInterval(999)))

        let endOfEpState = PodcastSleepTimerLogic.makeState(for: .endOfEpisode, now: start)
        XCTAssertEqual(endOfEpState, .endOfEpisode)
        XCTAssertTrue(endOfEpState.isActive)
        XCTAssertNil(PodcastSleepTimerLogic.remainingSeconds(for: endOfEpState, now: start))
        XCTAssertFalse(PodcastSleepTimerLogic.isExpired(endOfEpState, now: start.addingTimeInterval(999)))

        let fifteenMin = PodcastSleepTimerLogic.makeState(for: .minutes(15), now: start)
        XCTAssertTrue(fifteenMin.isActive)
        XCTAssertEqual(PodcastSleepTimerLogic.remainingSeconds(for: fifteenMin, now: start.addingTimeInterval(60)) ?? -1, 840, accuracy: 0.001)
        XCTAssertFalse(PodcastSleepTimerLogic.isExpired(fifteenMin, now: start.addingTimeInterval(899)))
        XCTAssertTrue(PodcastSleepTimerLogic.isExpired(fifteenMin, now: start.addingTimeInterval(900)))
        XCTAssertEqual(PodcastSleepTimerLogic.remainingSeconds(for: fifteenMin, now: start.addingTimeInterval(950)) ?? -1, 0, accuracy: 0.001)

        // Smooth 5-second fade-out curve
        XCTAssertEqual(PodcastSleepTimerLogic.fadeVolume(remainingSeconds: 10.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(PodcastSleepTimerLogic.fadeVolume(remainingSeconds: 5.0), 1.0, accuracy: 0.001)
        XCTAssertEqual(PodcastSleepTimerLogic.fadeVolume(remainingSeconds: 2.5), 0.5, accuracy: 0.001)
        XCTAssertEqual(PodcastSleepTimerLogic.fadeVolume(remainingSeconds: 0.0), 0.0, accuracy: 0.001)
        XCTAssertEqual(PodcastSleepTimerLogic.fadeVolume(remainingSeconds: -2.0), 0.0, accuracy: 0.001)

        // Countdown formatting
        XCTAssertEqual(PodcastSleepTimerLogic.formattedRemaining(0), "0:00")
        XCTAssertEqual(PodcastSleepTimerLogic.formattedRemaining(4.2), "0:05")
        XCTAssertEqual(PodcastSleepTimerLogic.formattedRemaining(65), "1:05")
        XCTAssertEqual(PodcastSleepTimerLogic.formattedRemaining(3601), "1:00:01")
    }

    // MARK: - Player Deletion Interaction & Shared Artwork

    func testDeletingActiveEpisodeStopsPlayerAndClearsCurrentEpisode() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = PodcastEpisodeStore(directoryURL: tempDir, client: FakePodcastAPIClient())
        let suiteName = "PodcastPlayerTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let player = PodcastPlayer(store: store, userDefaults: defaults)
        defer { player.stopAndDismiss(saveProgress: false) }

        let audio1 = tempDir.appendingPathComponent("ep1.m4a")
        let audio2 = tempDir.appendingPathComponent("ep2.m4a")
        try Data("stub1".utf8).write(to: audio1)
        try Data("stub2".utf8).write(to: audio2)

        let ep1 = makeTestEpisode(status: .ready, title: "Çalan Bölüm", durationSeconds: 180, localAudioFileName: "ep1.m4a", createdAt: Date())
        let ep2 = makeTestEpisode(status: .ready, title: "Diğer Bölüm", durationSeconds: 120, localAudioFileName: "ep2.m4a", createdAt: Date().addingTimeInterval(-60))
        store.save(ep1)
        store.save(ep2)

        player.open(episode: ep1)
        XCTAssertEqual(player.currentEpisode?.id, ep1.id)
        XCTAssertTrue(player.isLoaded)

        // Deleting an unrelated episode keeps active episode loaded
        store.delete(ep2)
        XCTAssertEqual(player.currentEpisode?.id, ep1.id)

        // Deleting the active episode stops player & hides mini player immediately
        store.delete(ep1)
        XCTAssertNil(player.currentEpisode)
        XCTAssertFalse(player.isLoaded)
        XCTAssertFalse(player.isPlaying)
    }

    func testLockScreenArtworkRendersAndCachesSquareImage() throws {
        let first = try XCTUnwrap(PodcastArtworkRenderer.lockScreenImage())
        let second = try XCTUnwrap(PodcastArtworkRenderer.lockScreenImage())
        XCTAssertEqual(first.size.width, 512, accuracy: 1)
        XCTAssertEqual(first.size.height, 512, accuracy: 1)
        XCTAssertTrue(first === second, "Lock screen artwork should be rendered once and cached")
    }

    func testMiniPlayerAndProgressRowsFitDynamicTypeWithoutHorizontalOverflow() {
        let cardWidth: CGFloat = 370
        let typeSizes: [DynamicTypeSize] = [.large, .accessibility2, .accessibility5]

        var inProgressEpisode = makeTestEpisode(
            status: .ready,
            title: "Uzun Yapay Zeka Bölümü Başlığı ve İlerleme Göstergesi",
            durationSeconds: 300,
            localAudioFileName: "ep.m4a",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        inProgressEpisode.lastPositionSeconds = 120

        var finishedEpisode = inProgressEpisode
        finishedEpisode.isFinished = true

        for typeSize in typeSizes {
            let miniSize = measureView(
                PodcastMiniPlayerBar(
                    episodeTitle: inProgressEpisode.title,
                    isPlaying: true,
                    progress: 0.4,
                    onOpenPlayer: {},
                    onTogglePlayPause: {},
                    onSkipForward: {},
                    onClose: {}
                )
                .environment(\.dynamicTypeSize, typeSize),
                proposedWidth: cardWidth
            )
            XCTAssertGreaterThan(miniSize.height, 0)
            XCTAssertLessThanOrEqual(miniSize.width, cardWidth + 0.5, "Mini player overflowed at \(typeSize)")

            for ep in [inProgressEpisode, finishedEpisode] {
                let rowSize = measureView(
                    PodcastEpisodeRow(episode: ep, onSelect: {}, onRetry: {}, isCurrentEpisode: true, isPlaying: true)
                        .environment(\.dynamicTypeSize, typeSize),
                    proposedWidth: cardWidth
                )
                XCTAssertGreaterThan(rowSize.height, 0)
                XCTAssertLessThanOrEqual(rowSize.width, cardWidth + 0.5, "Progress row overflowed at \(typeSize)")
            }

            let controlsSize = measureView(
                PodcastPlayerControlsRow(
                    formattedRate: "1.25×",
                    isPlaying: true,
                    sleepTimerState: .countdown(endDate: Date().addingTimeInterval(600), durationMinutes: 15),
                    sleepTimerRemainingSeconds: 600,
                    onCycleRate: {},
                    onSkipBackward: {},
                    onTogglePlayPause: {},
                    onSkipForward: {},
                    onSelectSleepTimer: { _ in }
                )
                .environment(\.dynamicTypeSize, typeSize),
                proposedWidth: 338
            )
            XCTAssertLessThanOrEqual(controlsSize.width, 338.5, "Controls row with sleep timer overflowed at \(typeSize)")
        }
    }

    // MARK: - Podcast UX Stage A (Entitlement, Studio, Trial Used, Hero Card)

    func testEntitlementDecodingWithMissingFieldsAndFallback() async throws {
        let fullJSON = """
        {
          "is_pro": false,
          "trial_available": true,
          "trial_resets_at": "2026-01-01T00:00:00Z",
          "max_duration_minutes": 5
        }
        """
        let full = try JSONDecoder().decode(PodcastEntitlement.self, from: Data(fullJSON.utf8))
        XCTAssertFalse(full.isPro)
        XCTAssertTrue(full.trialAvailable)
        XCTAssertNotNil(full.trialResetsAt)
        XCTAssertEqual(full.maxDurationMinutes, 5)
        XCTAssertTrue(full.canGenerate)

        // Missing optional fields decode cleanly without failing
        let partialJSON = """
        {
          "trial_available": true
        }
        """
        let partial = try JSONDecoder().decode(PodcastEntitlement.self, from: Data(partialJSON.utf8))
        XCTAssertFalse(partial.isPro)
        XCTAssertTrue(partial.trialAvailable)
        XCTAssertNil(partial.trialResetsAt)
        XCTAssertNil(partial.maxDurationMinutes)
        XCTAssertEqual(partial.effectiveTrialMaxDurationMinutes, 5)

        let empty = try JSONDecoder().decode(PodcastEntitlement.self, from: Data("{}".utf8))
        XCTAssertFalse(empty.isPro)
        XCTAssertFalse(empty.trialAvailable)
        XCTAssertFalse(empty.canGenerate)

        // Endpoint error falls back to local isPro
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let failingClient = FakePodcastAPIClient(entitlementResult: .failure(PodcastGenerationError.notFound))
        let store = PodcastEpisodeStore(directoryURL: tempDir, client: failingClient)

        let fallbackPro = await store.refreshEntitlement(localIsPro: true)
        XCTAssertTrue(fallbackPro.isPro)
        XCTAssertFalse(fallbackPro.trialAvailable)

        let fallbackFree = await store.refreshEntitlement(localIsPro: false)
        XCTAssertFalse(fallbackFree.isPro)
        XCTAssertFalse(fallbackFree.trialAvailable)
    }

    func testStudioActionStateAcrossSelectionsAndEntitlements() {
        let pro = PodcastEntitlement(isPro: true, trialAvailable: false)
        let trial = PodcastEntitlement(isPro: false, trialAvailable: true, maxDurationMinutes: 5)
        let noEntitlement = PodcastEntitlement(isPro: false, trialAvailable: false)

        // Pro
        let proZero = PodcastStudioActionState.resolve(selectionCount: 0, entitlement: pro, isSubmitting: false)
        XCTAssertTrue(proZero.isButtonDisabled)
        XCTAssertEqual(proZero.action, .generate)
        XCTAssertEqual(proZero.disabledReasonKey, "podcast.studio.reason.min_one")
        XCTAssertNil(proZero.aboveButtonTrialMinutes)

        let proValid = PodcastStudioActionState.resolve(selectionCount: 3, entitlement: pro, isSubmitting: false)
        XCTAssertFalse(proValid.isButtonDisabled)
        XCTAssertEqual(proValid.action, .generate)
        XCTAssertEqual(proValid.buttonTitleKey, "podcast.empty.action")
        XCTAssertNil(proValid.disabledReasonKey)

        let proTooMany = PodcastStudioActionState.resolve(selectionCount: 6, entitlement: pro, isSubmitting: false)
        XCTAssertTrue(proTooMany.isButtonDisabled)
        XCTAssertEqual(proTooMany.disabledReasonKey, "podcast.studio.reason.max_five")

        // Trial
        let trialZero = PodcastStudioActionState.resolve(selectionCount: 0, entitlement: trial, isSubmitting: false)
        XCTAssertTrue(trialZero.isButtonDisabled)
        XCTAssertEqual(trialZero.aboveButtonTrialMinutes, 5)
        XCTAssertEqual(trialZero.disabledReasonKey, "podcast.studio.reason.min_one")

        let trialValid = PodcastStudioActionState.resolve(selectionCount: 1, entitlement: trial, isSubmitting: false)
        XCTAssertFalse(trialValid.isButtonDisabled)
        XCTAssertEqual(trialValid.action, .generate)
        XCTAssertEqual(trialValid.aboveButtonTrialMinutes, 5)
        XCTAssertNil(trialValid.disabledReasonKey)

        let trialTooMany = PodcastStudioActionState.resolve(selectionCount: 6, entitlement: trial, isSubmitting: false)
        XCTAssertTrue(trialTooMany.isButtonDisabled)
        XCTAssertEqual(trialTooMany.disabledReasonKey, "podcast.studio.reason.max_five")

        // No entitlement
        for count in [0, 2, 6] {
            let state = PodcastStudioActionState.resolve(selectionCount: count, entitlement: noEntitlement, isSubmitting: false)
            XCTAssertFalse(state.isButtonDisabled)
            XCTAssertEqual(state.action, .openPaywall)
            XCTAssertEqual(state.buttonTitleKey, "podcast.studio.create_with_pro")
            XCTAssertNil(state.aboveButtonTrialMinutes)
            XCTAssertNil(state.disabledReasonKey)
        }
    }

    func testTrialModeDisallowsLongDuration() {
        let pro = PodcastEntitlement(isPro: true, trialAvailable: false)
        let trial = PodcastEntitlement(isPro: false, trialAvailable: true, maxDurationMinutes: 5)

        XCTAssertFalse(PodcastStudioActionState.isDurationOptionDisabled(.long, entitlement: pro))
        XCTAssertEqual(PodcastStudioActionState.sanitizedDuration(.long, entitlement: pro), .long)

        XCTAssertFalse(PodcastStudioActionState.isDurationOptionDisabled(.short, entitlement: trial))
        XCTAssertFalse(PodcastStudioActionState.isDurationOptionDisabled(.medium, entitlement: trial))
        XCTAssertTrue(PodcastStudioActionState.isDurationOptionDisabled(.long, entitlement: trial))
        XCTAssertFalse(trial.isDurationAllowed(.long))
        XCTAssertEqual(PodcastStudioActionState.sanitizedDuration(.long, entitlement: trial), .medium)
    }

    func testTrialUsed403MapsToPaywallErrorWithServerMessage() async throws {
        let serverMessage = "Bu ayki ücretsiz deneme hakkın doldu."
        let json = """
        {
          "code": "trial_used",
          "message": "\(serverMessage)"
        }
        """

        let forbiddenError = try XCTUnwrap(NetworkManager.podcastForbiddenError(from: Data(json.utf8)))
        XCTAssertEqual(forbiddenError.code, "trial_used")
        XCTAssertEqual(forbiddenError.message, serverMessage)

        let mapped = CloudPodcastService.mapError(forbiddenError) as? PodcastGenerationError
        XCTAssertEqual(mapped, .trialUsed(serverMessage))
        XCTAssertTrue(mapped?.isPaywallError == true)
        XCTAssertEqual(mapped?.errorDescription, serverMessage)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let client = FakePodcastAPIClient(
            entitlementResult: .success(PodcastEntitlement(isPro: false, trialAvailable: true, maxDurationMinutes: 5)),
            createError: PodcastGenerationError.trialUsed(serverMessage)
        )
        let store = PodcastEpisodeStore(directoryURL: tempDir, client: client)
        _ = await store.refreshEntitlement(localIsPro: false)
        XCTAssertTrue(store.entitlement.trialAvailable)

        let bookmark = Bookmark(title: "Test", url: "https://example.com", note: "İçerik")
        do {
            _ = try await store.startGeneration(from: [bookmark], style: .deepDive, duration: .medium, language: "tr")
            XCTFail("Expected trialUsed error")
        } catch let error as PodcastGenerationError {
            XCTAssertEqual(error, .trialUsed(serverMessage))
            XCTAssertTrue(error.isPaywallError)
            XCTAssertTrue(store.episodes.isEmpty)
            XCTAssertFalse(store.entitlement.trialAvailable)
        }
    }

    func testHeroCardStatesEmptyPreparingEpisodesHiddenAndDynamicType() throws {
        // 1. Empty (0 episodes, has bookmarks, trial available)
        let empty = try XCTUnwrap(
            PodcastHeroCardState.resolve(
                bookmarkCount: 4,
                episodes: [],
                isHidden: false,
                isPro: false,
                trialAvailable: true
            )
        )
        XCTAssertEqual(empty.content, .empty)
        XCTAssertTrue(empty.showFreeTrialBadge)
        XCTAssertNil(empty.episodesCount)

        let emptyStrings = localizedHeroCardStrings(for: empty, language: "tr")
        XCTAssertEqual(emptyStrings.title, "Kayıtlarını dinle")
        XCTAssertEqual(emptyStrings.subtitle, "Seçtiğin içeriklerden kısa bir podcast oluştur.")
        XCTAssertEqual(emptyStrings.createButtonTitle, "Podcast oluştur")
        XCTAssertEqual(emptyStrings.freeTrialBadgeTitle, "1 ücretsiz deneme")
        XCTAssertNil(emptyStrings.episodesLinkTitle)

        // 2. Preparing
        let scripting = makeTestEpisode(status: .scripting, title: "Taslak", createdAt: Date())
        let preparing = try XCTUnwrap(
            PodcastHeroCardState.resolve(
                bookmarkCount: 4,
                episodes: [scripting],
                isHidden: false,
                isPro: false,
                trialAvailable: false
            )
        )
        XCTAssertEqual(preparing.content, .preparing(totalCount: 1, pendingCount: 1, stage: .scripting))
        XCTAssertFalse(preparing.showFreeTrialBadge)
        XCTAssertEqual(preparing.episodesCount, 1)

        let prepStrings = localizedHeroCardStrings(for: preparing, language: "tr")
        XCTAssertEqual(prepStrings.subtitle, "Senaryo yazılıyor…")
        XCTAssertEqual(prepStrings.episodesLinkTitle, "Podcastlerim · 1")

        // 3. Has episodes
        let ep1 = makeTestEpisode(status: .ready, title: "Bölüm 1", createdAt: Date())
        let ep2 = makeTestEpisode(status: .ready, title: "Bölüm 2", createdAt: Date().addingTimeInterval(-60))
        let withEpisodes = try XCTUnwrap(
            PodcastHeroCardState.resolve(
                bookmarkCount: 4,
                episodes: [ep1, ep2],
                isHidden: false,
                isPro: true,
                trialAvailable: false
            )
        )
        XCTAssertEqual(withEpisodes.content, .episodes(totalCount: 2))
        XCTAssertFalse(withEpisodes.showFreeTrialBadge)
        let episodeStrings = localizedHeroCardStrings(for: withEpisodes, language: "en")
        XCTAssertEqual(episodeStrings.title, "Listen to your saves")
        XCTAssertEqual(episodeStrings.episodesLinkTitle, "My Podcasts · 2")

        // 4. Hidden -> hero nil, compact fallback remains available
        XCTAssertNil(
            PodcastHeroCardState.resolve(
                bookmarkCount: 4,
                episodes: [ep1, ep2],
                isHidden: true,
                isPro: false,
                trialAvailable: true
            )
        )
        XCTAssertNotNil(PodcastHomeCardState.resolve(bookmarkCount: 4, episodes: [ep1, ep2]))

        // Dynamic Type layout check
        let cardWidth: CGFloat = 370
        for typeSize in [DynamicTypeSize.large, .accessibility2, .accessibility5] {
            for state in [empty, preparing, withEpisodes] {
                let size = measureView(
                    PodcastHeroCard(state: state, onCreateTap: {}, onEpisodesTap: {}, onHide: {})
                        .environment(\.dynamicTypeSize, typeSize),
                    proposedWidth: cardWidth
                )
                XCTAssertGreaterThan(size.height, 0)
                XCTAssertLessThanOrEqual(size.width, cardWidth + 0.5, "PodcastHeroCard overflowed at \(typeSize)")
            }
        }
    }

    func testBookmarkDetailAndStudioRenderInLightAndDarkModes() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: Bookmark.self, Category.self, configurations: config)
        let context = container.mainContext
        let bookmarkRepo = BookmarkRepository(modelContext: context)
        let categoryRepo = CategoryRepository(modelContext: context)
        let viewModel = HomeViewModel(bookmarkRepository: bookmarkRepo, categoryRepository: categoryRepo)
        let sample = Bookmark(
            title: "SwiftUI Performans Rehberi",
            url: "https://developer.apple.com/swiftui",
            note: "LazyVStack ve kimlik kararlılığı üzerine kısa notlar.",
            source: .article
        )
        try bookmarkRepo.create(sample)
        try context.save()
        viewModel.loadData()

        let heroState = PodcastHeroCardState(content: .episodes(totalCount: 2), showFreeTrialBadge: true)

        for (style, suffix) in [(UIUserInterfaceStyle.light, "light"), (.dark, "dark")] {
            let colorScheme: ColorScheme = style == .dark ? .dark : .light

            let heroImage = renderSnapshot(
                ZStack {
                    Color(.systemGroupedBackground).ignoresSafeArea()
                    PodcastHeroCard(state: heroState, onCreateTap: {}, onEpisodesTap: {}, onHide: {})
                        .padding(16)
                }
                .environment(\.colorScheme, colorScheme),
                interfaceStyle: style
            )
            XCTAssertGreaterThan(heroImage.size.width, 0)
            let heroAttachment = XCTAttachment(image: heroImage)
            heroAttachment.name = "hero_\(suffix)"
            heroAttachment.lifetime = .keepAlways
            add(heroAttachment)

            let detailImage = renderSnapshot(
                NavigationStack {
                    BookmarkDetailView(bookmark: sample, viewModel: viewModel)
                }
                .modelContainer(container)
                .environment(\.colorScheme, colorScheme),
                interfaceStyle: style
            )
            XCTAssertGreaterThan(detailImage.size.width, 0)
            let detailAttachment = XCTAttachment(image: detailImage)
            detailAttachment.name = "detail_\(suffix)"
            detailAttachment.lifetime = .keepAlways
            add(detailAttachment)

            let studioImage = renderSnapshot(
                PodcastStudioView(bookmarks: [sample], initialSelection: [sample.id])
                    .modelContainer(container)
                    .environmentObject(SessionStore.shared)
                    .environmentObject(PodcastPlayer.shared)
                    .environment(\.colorScheme, colorScheme),
                interfaceStyle: style
            )
            XCTAssertGreaterThan(studioImage.size.width, 0)
            let studioAttachment = XCTAttachment(image: studioImage)
            studioAttachment.name = "studio_\(suffix)"
            studioAttachment.lifetime = .keepAlways
            add(studioAttachment)
        }
    }

    private func renderSnapshot<V: View>(_ view: V, interfaceStyle: UIUserInterfaceStyle) -> UIImage {
        let size = CGSize(width: 402, height: 874)
        let controller = UIHostingController(rootView: view)
        controller.overrideUserInterfaceStyle = interfaceStyle
        controller.view.frame = CGRect(origin: .zero, size: size)

        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first
        let window: UIWindow
        if let windowScene {
            window = UIWindow(windowScene: windowScene)
        } else {
            window = UIWindow(frame: CGRect(origin: .zero, size: size))
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.overrideUserInterfaceStyle = interfaceStyle
        window.rootViewController = controller
        window.isHidden = false

        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }

        // Tear down SwiftUI hierarchy and cancel .task/.query work before ModelContainer leaves scope.
        window.rootViewController = nil
        window.isHidden = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        return image
    }

    private func makeTestEpisode(
        status: PodcastEpisodeStatus,
        title: String,
        durationSeconds: Double? = nil,
        localAudioFileName: String? = nil,
        errorMessage: String? = nil,
        createdAt: Date
    ) -> PodcastEpisode {
        PodcastEpisode(
            id: UUID(),
            remoteID: UUID(),
            status: status,
            title: title,
            summary: "",
            language: "tr",
            style: .deepDive,
            targetDurationMinutes: 5,
            sources: [],
            segments: [],
            durationSeconds: durationSeconds,
            localAudioFileName: localAudioFileName,
            errorMessage: errorMessage,
            createdAt: createdAt
        )
    }

    private func localizedHeroCardStrings(
        for state: PodcastHeroCardState,
        language: String
    ) -> PodcastHeroCardStrings {
        let bundle = lprojBundle(language)
        return state.strings(
            localized: { bundle.localizedString(forKey: $0, value: nil, table: nil) },
            localizedCount: { key, count in
                String(format: bundle.localizedString(forKey: key, value: nil, table: nil), count)
            },
            localizedStringArg: { key, arg in
                String(format: bundle.localizedString(forKey: key, value: nil, table: nil), arg)
            }
        )
    }

    private func localizedCardStrings(
        for state: PodcastHomeCardState,
        language: String
    ) -> PodcastCardStrings {
        let bundle = lprojBundle(language)
        return state.strings(
            localized: { bundle.localizedString(forKey: $0, value: nil, table: nil) },
            localizedCount: { key, count in
                String(format: bundle.localizedString(forKey: key, value: nil, table: nil), count)
            },
            localizedCountAndTitle: { key, count, title in
                String(format: bundle.localizedString(forKey: key, value: nil, table: nil), count, title)
            }
        )
    }

    private func localizedLibraryCardStrings(
        for state: PodcastLibraryCardState,
        language: String
    ) -> PodcastCardStrings {
        let bundle = lprojBundle(language)
        return state.strings(
            localized: { bundle.localizedString(forKey: $0, value: nil, table: nil) },
            localizedCount: { key, count in
                String(format: bundle.localizedString(forKey: key, value: nil, table: nil), count)
            }
        )
    }

    private func lprojBundle(_ language: String) -> Bundle {
        let appBundle = Bundle(for: PodcastEpisodeStore.self)
        if let path = appBundle.path(forResource: language, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle
        }
        return appBundle
    }

    private func measureView<V: View>(_ view: V, proposedWidth: CGFloat) -> CGSize {
        let controller = UIHostingController(rootView: view)
        let targetSize = CGSize(width: proposedWidth, height: UIView.layoutFittingCompressedSize.height)
        return controller.sizeThatFits(in: targetSize)
    }
}

// MARK: - Test Doubles

private final class FakePodcastAPIClient: PodcastAPIClient, @unchecked Sendable {
    private let lock = NSLock()
    private var statusResponses: [PodcastStatusResponse]
    private let repeatLastResponse: Bool
    private var downloadResults: [Result<PodcastDownloadedAudio, Error>]
    private let deleteError: Error?
    private let entitlementResult: Result<PodcastEntitlement, Error>
    private let createError: Error?
    private let listResult: Result<[PodcastStatusResponse], Error>
    private(set) var downloadURLs: [URL] = []
    private(set) var deletedIDs: [UUID] = []

    let isAvailable: Bool = true

    init(
        statusResponses: [PodcastStatusResponse] = [],
        repeatLastResponse: Bool = false,
        downloadResults: [Result<PodcastDownloadedAudio, Error>] = [],
        deleteError: Error? = nil,
        entitlementResult: Result<PodcastEntitlement, Error> = .success(.fallback(isPro: true)),
        createError: Error? = nil,
        listResult: Result<[PodcastStatusResponse], Error> = .success([])
    ) {
        self.listResult = listResult
        self.statusResponses = statusResponses
        self.repeatLastResponse = repeatLastResponse
        self.downloadResults = downloadResults
        self.deleteError = deleteError
        self.entitlementResult = entitlementResult
        self.createError = createError
    }

    func entitlement() async throws -> PodcastEntitlement {
        try entitlementResult.get()
    }

    func create(_ request: PodcastCreateRequest) async throws -> PodcastCreateResponse {
        if let createError {
            throw createError
        }
        return PodcastCreateResponse(id: UUID(), status: .queued)
    }

    func status(id: UUID) async throws -> PodcastStatusResponse {
        lock.lock()
        defer { lock.unlock() }
        guard !statusResponses.isEmpty else {
            throw PodcastGenerationError.invalidResponse
        }
        if statusResponses.count == 1 && repeatLastResponse {
            return statusResponses[0]
        }
        return statusResponses.removeFirst()
    }

    func list() async throws -> [PodcastStatusResponse] {
        try listResult.get()
    }

    func delete(id: UUID) async throws {
        lock.lock()
        deletedIDs.append(id)
        let error = deleteError
        lock.unlock()
        if let error {
            throw error
        }
    }

    func downloadAudio(from url: URL) async throws -> PodcastDownloadedAudio {
        lock.lock()
        downloadURLs.append(url)
        let result = downloadResults.isEmpty
            ? Result<PodcastDownloadedAudio, Error>.failure(PodcastGenerationError.audioDownloadFailed)
            : downloadResults.removeFirst()
        lock.unlock()
        return try result.get()
    }
}

private final class FakeClock: @unchecked Sendable {
    private let lock = NSLock()
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private var offset: TimeInterval = 0

    var current: Date {
        lock.lock()
        defer { lock.unlock() }
        return start.addingTimeInterval(offset)
    }

    var elapsed: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return offset
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        offset += seconds
        lock.unlock()
    }
}

private final class SleepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var intervals: [TimeInterval] = []

    func record(_ interval: TimeInterval) {
        lock.lock()
        intervals.append(interval)
        lock.unlock()
    }
}

private final class StatusUpdateRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var statuses: [PodcastEpisodeStatus] = []

    func record(_ status: PodcastEpisodeStatus) {
        lock.lock()
        statuses.append(status)
        lock.unlock()
    }
}
