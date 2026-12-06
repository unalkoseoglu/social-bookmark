import XCTest
@testable import Social_Bookmark

@MainActor
final class PodcastEpisodeTests: XCTestCase {
    func testSegmentNormalizesUnknownSpeakerToFirstHost() {
        XCTAssertEqual(PodcastSegment(speaker: 2, text: "İkinci").speaker, 2)
        XCTAssertEqual(PodcastSegment(speaker: 9, text: "Geçersiz").speaker, 1)
    }

    func testEpisodeRoundTripsThroughJSON() throws {
        let sourceID = UUID()
        let episode = PodcastEpisode(
            id: UUID(),
            title: "Haftalık Özet",
            summary: "Seçilen içeriklerin özeti",
            language: "tr",
            style: .deepDive,
            targetDurationMinutes: 5,
            sources: [PodcastSource(id: sourceID, title: "Kaynak", url: "https://example.com")],
            segments: [PodcastSegment(speaker: 1, text: "Merhaba", sourceIDs: [sourceID])],
            createdAt: Date(timeIntervalSince1970: 2_000_000_000)
        )

        let decoded = try JSONDecoder().decode(
            PodcastEpisode.self,
            from: JSONEncoder().encode(episode)
        )

        XCTAssertEqual(decoded, episode)
    }
}
