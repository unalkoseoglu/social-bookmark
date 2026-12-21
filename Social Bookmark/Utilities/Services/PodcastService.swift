import Combine
import Foundation

enum PodcastGenerationError: LocalizedError {
    case noSources
    case tooManySources
    case unavailable
    case invalidResponse
    case quotaExceeded
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .noSources: String(localized: "podcast.error.no_sources")
        case .tooManySources: String(localized: "podcast.error.too_many_sources")
        case .unavailable: String(localized: "podcast.error.unavailable")
        case .invalidResponse: String(localized: "podcast.error.invalid_response")
        case .quotaExceeded: String(localized: "podcast.error.quota")
        case .generationFailed: String(localized: "podcast.error.failed")
        }
    }
}

@MainActor
protocol PodcastScriptGenerating {
    var isAvailable: Bool { get }
    func generate(
        from bookmarks: [Bookmark],
        style: PodcastStyle,
        duration: PodcastDuration,
        language: String
    ) async throws -> PodcastEpisode
}

struct CloudPodcastScriptGenerator: PodcastScriptGenerating {
    var isAvailable: Bool { AuthTokenStore.hasToken }

    func generate(
        from bookmarks: [Bookmark],
        style: PodcastStyle,
        duration: PodcastDuration,
        language: String
    ) async throws -> PodcastEpisode {
        guard !bookmarks.isEmpty else { throw PodcastGenerationError.noSources }
        guard bookmarks.count <= 5 else { throw PodcastGenerationError.tooManySources }
        guard isAvailable else { throw PodcastGenerationError.unavailable }

        let sources = bookmarks.map { bookmark in
            PodcastScriptRequest.Source(
                id: bookmark.id,
                title: bookmark.title,
                text: Self.sourceText(for: bookmark),
                url: bookmark.url
            )
        }
        let request = PodcastScriptRequest(
            sources: sources,
            style: style.rawValue,
            durationMinutes: duration.rawValue,
            language: language
        )

        do {
            let body = try JSONEncoder().encode(request)
            let response: PodcastScriptResponse = try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiPodcastScript,
                method: "POST",
                body: body
            )
            return try Self.episode(
                from: response,
                sources: bookmarks.map { PodcastSource(id: $0.id, title: $0.title, url: $0.url) },
                style: style,
                durationMinutes: duration.rawValue,
                language: language
            )
        } catch let error as PodcastGenerationError {
            throw error
        } catch let error as NetworkError {
            switch error {
            case .unauthorized: throw PodcastGenerationError.unavailable
            case .forbidden: throw PodcastGenerationError.quotaExceeded
            case .decodingError: throw PodcastGenerationError.invalidResponse
            default: throw PodcastGenerationError.generationFailed(error.localizedDescription)
            }
        } catch {
            throw PodcastGenerationError.generationFailed(error.localizedDescription)
        }
    }

    /// Turns the API response into an episode; shared with the background generator.
    static func episode(
        from response: PodcastScriptResponse,
        sources: [PodcastSource],
        style: PodcastStyle,
        durationMinutes: Int,
        language: String
    ) throws -> PodcastEpisode {
        let segments = response.segments.compactMap { segment -> PodcastSegment? in
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return PodcastSegment(speaker: segment.speaker, text: text, sourceIDs: segment.sourceIDs)
        }
        guard !segments.isEmpty else { throw PodcastGenerationError.invalidResponse }

        return PodcastEpisode(
            id: UUID(),
            title: response.title,
            summary: response.summary,
            language: language,
            style: style,
            targetDurationMinutes: durationMinutes,
            sources: sources,
            segments: segments,
            createdAt: Date()
        )
    }

    static func sourceText(for bookmark: Bookmark) -> String {
        [bookmark.aiSummary, bookmark.contentForSummary]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }
}

struct PodcastScriptRequest: Encodable {
    struct Source: Encodable {
        let id: UUID
        let title: String
        let text: String
        let url: String?
    }

    let sources: [Source]
    let style: String
    let durationMinutes: Int
    let language: String

    enum CodingKeys: String, CodingKey {
        case sources, style, language
        case durationMinutes = "duration_minutes"
    }
}

struct PodcastScriptResponse: Decodable {
    struct Segment: Decodable {
        let speaker: Int
        let text: String
        let sourceIDs: [UUID]

        enum CodingKeys: String, CodingKey {
            case speaker, text
            case sourceIDs = "source_ids"
        }
    }

    let title: String
    let summary: String
    let segments: [Segment]
}

@MainActor
final class PodcastEpisodeStore: ObservableObject {
    static let shared = PodcastEpisodeStore()

    @Published private(set) var episodes: [PodcastEpisode] = []
    private let fileURL: URL

    private init(fileManager: FileManager = .default) {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let directory = base.appendingPathComponent("PodcastEpisodes", isDirectory: true)
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("episodes.json")
        load()
    }

    func save(_ episode: PodcastEpisode) {
        episodes.removeAll { $0.id == episode.id }
        episodes.insert(episode, at: 0)
        persist()
    }

    func delete(_ episode: PodcastEpisode) {
        episodes.removeAll { $0.id == episode.id }
        persist()
        PodcastAudioRenderer.shared.deleteAudio(for: episode)
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([PodcastEpisode].self, from: data) else { return }
        episodes = stored.sorted { $0.createdAt > $1.createdAt }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(episodes) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }
}
