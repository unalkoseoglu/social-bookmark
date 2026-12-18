import Foundation

enum PodcastStyle: String, Codable, CaseIterable, Identifiable, Sendable {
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

enum PodcastDuration: Int, Codable, CaseIterable, Identifiable, Sendable {
    case short = 3
    case medium = 5
    case long = 10

    var id: Int { rawValue }
}

enum PodcastEpisodeStatus: String, Codable, Equatable, Sendable {
    case queued
    case scripting
    case voicing
    case ready
    case failed

    var isPending: Bool {
        switch self {
        case .queued, .scripting, .voicing:
            return true
        case .ready, .failed:
            return false
        }
    }

    var stageTitleKey: String {
        switch self {
        case .queued: "podcast.status.queued"
        case .scripting: "podcast.status.scripting"
        case .voicing: "podcast.status.voicing"
        case .ready: "podcast.status.ready"
        case .failed: "podcast.status.failed"
        }
    }
}

struct PodcastSegment: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let speaker: Int
    let text: String
    let sourceIDs: [UUID]
    let startSeconds: Double?

    init(
        id: UUID = UUID(),
        speaker: Int,
        text: String,
        sourceIDs: [UUID] = [],
        startSeconds: Double? = nil
    ) {
        self.id = id
        self.speaker = speaker == 2 ? 2 : 1
        self.text = text
        self.sourceIDs = sourceIDs
        self.startSeconds = startSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case speaker
        case text
        case sourceIDs
        case startSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        let rawSpeaker = try container.decode(Int.self, forKey: .speaker)
        self.speaker = rawSpeaker == 2 ? 2 : 1
        self.text = try container.decode(String.self, forKey: .text)
        self.sourceIDs = try container.decodeIfPresent([UUID].self, forKey: .sourceIDs) ?? []
        self.startSeconds = try container.decodeIfPresent(Double.self, forKey: .startSeconds)
    }

    /// Computes the active segment index for a given playback time in seconds.
    /// Returns the last segment whose `startSeconds` is `<= max(0, time)`.
    static func activeIndex(in segments: [PodcastSegment], at time: Double) -> Int? {
        guard !segments.isEmpty, time.isFinite else { return nil }
        let effectiveTime = max(0, time)
        var matchedIndex: Int?
        for (index, segment) in segments.enumerated() {
            guard let start = segment.startSeconds, start.isFinite else { continue }
            if start <= effectiveTime {
                matchedIndex = index
            }
        }
        return matchedIndex
    }
}

struct PodcastSource: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let url: String?
}

struct PodcastEpisode: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var remoteID: UUID?
    var status: PodcastEpisodeStatus
    var title: String
    var summary: String
    let language: String
    let style: PodcastStyle
    let targetDurationMinutes: Int
    let sources: [PodcastSource]
    var segments: [PodcastSegment]
    var durationSeconds: Double?
    var localAudioFileName: String?
    var errorMessage: String?
    var lastPositionSeconds: Double?
    var isFinished: Bool
    let createdAt: Date

    init(
        id: UUID,
        remoteID: UUID? = nil,
        status: PodcastEpisodeStatus = .ready,
        title: String,
        summary: String,
        language: String,
        style: PodcastStyle,
        targetDurationMinutes: Int,
        sources: [PodcastSource],
        segments: [PodcastSegment],
        durationSeconds: Double? = nil,
        localAudioFileName: String? = nil,
        errorMessage: String? = nil,
        lastPositionSeconds: Double? = nil,
        isFinished: Bool = false,
        createdAt: Date
    ) {
        self.id = id
        self.remoteID = remoteID
        self.status = status
        self.title = title
        self.summary = summary
        self.language = language
        self.style = style
        self.targetDurationMinutes = targetDurationMinutes
        self.sources = sources
        self.segments = segments
        self.durationSeconds = durationSeconds
        self.localAudioFileName = localAudioFileName
        self.errorMessage = errorMessage
        self.lastPositionSeconds = lastPositionSeconds
        self.isFinished = isFinished
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case remoteID
        case status
        case title
        case summary
        case language
        case style
        case targetDurationMinutes
        case sources
        case segments
        case durationSeconds
        case localAudioFileName
        case errorMessage
        case lastPositionSeconds
        case isFinished
        case createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.remoteID = try container.decodeIfPresent(UUID.self, forKey: .remoteID)
        self.status = try container.decodeIfPresent(PodcastEpisodeStatus.self, forKey: .status) ?? .ready
        self.title = try container.decode(String.self, forKey: .title)
        self.summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.language = try container.decode(String.self, forKey: .language)
        self.style = try container.decode(PodcastStyle.self, forKey: .style)
        self.targetDurationMinutes = try container.decode(Int.self, forKey: .targetDurationMinutes)
        self.sources = try container.decodeIfPresent([PodcastSource].self, forKey: .sources) ?? []
        self.segments = try container.decodeIfPresent([PodcastSegment].self, forKey: .segments) ?? []
        self.durationSeconds = try container.decodeIfPresent(Double.self, forKey: .durationSeconds)
        self.localAudioFileName = try container.decodeIfPresent(String.self, forKey: .localAudioFileName)
        self.errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        self.lastPositionSeconds = try container.decodeIfPresent(Double.self, forKey: .lastPositionSeconds)
        self.isFinished = try container.decodeIfPresent(Bool.self, forKey: .isFinished) ?? false
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
    }

    var hasAudio: Bool {
        localAudioFileName != nil
    }

    var isLegacyTextOnly: Bool {
        status == .ready && localAudioFileName == nil && remoteID == nil
    }

    func activeSegmentIndex(at time: Double) -> Int? {
        PodcastSegment.activeIndex(in: segments, at: time)
    }
}

struct PodcastEntitlement: Decodable, Equatable, Sendable {
    let isPro: Bool
    let trialAvailable: Bool
    let trialResetsAt: Date?
    let maxDurationMinutes: Int?

    private enum CodingKeys: String, CodingKey {
        case isPro = "is_pro"
        case trialAvailable = "trial_available"
        case trialResetsAt = "trial_resets_at"
        case maxDurationMinutes = "max_duration_minutes"
    }

    init(
        isPro: Bool,
        trialAvailable: Bool,
        trialResetsAt: Date? = nil,
        maxDurationMinutes: Int? = nil
    ) {
        self.isPro = isPro
        self.trialAvailable = trialAvailable
        self.trialResetsAt = trialResetsAt
        self.maxDurationMinutes = maxDurationMinutes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isPro = try container.decodeIfPresent(Bool.self, forKey: .isPro) ?? false
        self.trialAvailable = try container.decodeIfPresent(Bool.self, forKey: .trialAvailable) ?? false
        let rawResetsAt = try container.decodeIfPresent(String.self, forKey: .trialResetsAt)
        self.trialResetsAt = PodcastStatusResponse.parseISO8601(rawResetsAt)
        self.maxDurationMinutes = try container.decodeIfPresent(Int.self, forKey: .maxDurationMinutes)
    }

    static func fallback(isPro: Bool) -> PodcastEntitlement {
        PodcastEntitlement(
            isPro: isPro,
            trialAvailable: false,
            trialResetsAt: nil,
            maxDurationMinutes: isPro ? nil : PodcastDuration.medium.rawValue
        )
    }

    var canGenerate: Bool {
        isPro || trialAvailable
    }

    var effectiveTrialMaxDurationMinutes: Int {
        max(1, maxDurationMinutes ?? PodcastDuration.medium.rawValue)
    }

    func isDurationAllowed(_ duration: PodcastDuration) -> Bool {
        if isPro { return true }
        guard trialAvailable else { return false }
        return duration.rawValue <= effectiveTrialMaxDurationMinutes
    }

    static func resolve(fetched: PodcastEntitlement?, localIsPro: Bool) -> PodcastEntitlement {
        guard let fetched else {
            return .fallback(isPro: localIsPro)
        }
        if localIsPro && !fetched.isPro {
            return PodcastEntitlement(
                isPro: true,
                trialAvailable: fetched.trialAvailable,
                trialResetsAt: fetched.trialResetsAt,
                maxDurationMinutes: nil
            )
        }
        return fetched
    }
}
