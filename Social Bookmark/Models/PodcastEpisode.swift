import Foundation

enum PodcastStyle: String, Codable, CaseIterable, Identifiable {
    case brief
    case deepDive
    case critical

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .brief: "podcast.style.brief"
        case .deepDive: "podcast.style.deep_dive"
        case .critical: "podcast.style.critical"
        }
    }
}

enum PodcastDuration: Int, Codable, CaseIterable, Identifiable {
    case short = 3
    case medium = 5
    case long = 10

    var id: Int { rawValue }
}

struct PodcastSegment: Codable, Identifiable, Equatable {
    let id: UUID
    let speaker: Int
    let text: String
    let sourceIDs: [UUID]

    init(id: UUID = UUID(), speaker: Int, text: String, sourceIDs: [UUID] = []) {
        self.id = id
        self.speaker = speaker == 2 ? 2 : 1
        self.text = text
        self.sourceIDs = sourceIDs
    }
}

struct PodcastSource: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let url: String?
}

struct PodcastEpisode: Codable, Identifiable, Equatable {
    let id: UUID
    let title: String
    let summary: String
    let language: String
    let style: PodcastStyle
    let targetDurationMinutes: Int
    let sources: [PodcastSource]
    let segments: [PodcastSegment]
    let createdAt: Date
}

