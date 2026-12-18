import SwiftUI
import UIKit
import XCTest
@testable import Social_Bookmark

@MainActor
final class PodcastEpisodeTests: XCTestCase {

    // MARK: - Model & Legacy Compatibility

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
    private(set) var downloadURLs: [URL] = []
    private(set) var deletedIDs: [UUID] = []

    let isAvailable: Bool = true

    init(
        statusResponses: [PodcastStatusResponse] = [],
        repeatLastResponse: Bool = false,
        downloadResults: [Result<PodcastDownloadedAudio, Error>] = [],
        deleteError: Error? = nil
    ) {
        self.statusResponses = statusResponses
        self.repeatLastResponse = repeatLastResponse
        self.downloadResults = downloadResults
        self.deleteError = deleteError
    }

    func create(_ request: PodcastCreateRequest) async throws -> PodcastCreateResponse {
        PodcastCreateResponse(id: UUID(), status: .queued)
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
