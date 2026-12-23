import Foundation

/// Model for data exchanged between Share Extension and Main App via App Group
struct SharedInboxPayload: Codable {
    let id: String
    let createdAt: Date
    var urls: [String]
    var texts: [String]
    var imageFileNames: [String]
    var title: String?
    var note: String?
    var tags: [String]?
    var categoryId: UUID?
    var source: String?
    
    init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        urls: [String] = [],
        texts: [String] = [],
        imageFileNames: [String] = [],
        title: String? = nil,
        note: String? = nil,
        tags: [String]? = nil,
        categoryId: UUID? = nil,
        source: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.urls = urls
        self.texts = texts
        self.imageFileNames = imageFileNames
        self.title = title
        self.note = note
        self.tags = tags
        self.categoryId = categoryId
        self.source = source
    }
}

/// File-based inbox shared by the Share Extension (writer) and the main app (reader).
///
/// Each payload is its own JSON file, written atomically. The two processes never
/// read-modify-write a shared blob, so a share that arrives while the app is draining
/// the inbox cannot be lost, and a payload is removed only after it was saved.
struct SharedInboxStore {
    static let legacyDefaultsKey = "share_inbox_payloads"
    private static let directoryName = "ShareInbox"

    let directoryURL: URL

    init?(appGroupId: String = APIConstants.appGroupId) {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupId
        ) else { return nil }
        self.init(directoryURL: container.appendingPathComponent(Self.directoryName, isDirectory: true))
    }

    init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    func write(_ payload: SharedInboxPayload) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(payload)
        try data.write(to: fileURL(for: payload), options: .atomic)
    }

    /// Pending payloads, oldest first. Files that cannot be decoded are left in place.
    func pending() -> [SharedInboxPayload] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil
        )) ?? []

        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                (try? Data(contentsOf: url)).flatMap {
                    try? Self.decoder.decode(SharedInboxPayload.self, from: $0)
                }
            }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func remove(_ payload: SharedInboxPayload) {
        try? FileManager.default.removeItem(at: fileURL(for: payload))
    }

    private func fileURL(for payload: SharedInboxPayload) -> URL {
        let safeName = payload.id.replacingOccurrences(of: "/", with: "_")
        return directoryURL.appendingPathComponent("\(safeName).json")
    }
}
