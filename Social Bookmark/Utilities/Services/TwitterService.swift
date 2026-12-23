import Foundation
import OSLog
/// Twitter/X içeriklerini çeken servis
/// FxTwitter API kullanır - ücretsiz ve stabil
/// FixUpX alternatif olarak kullanılır
final class TwitterService {
    // MARK: - Singleton
    
    static let shared = TwitterService()
    private init() {}
    
    // MARK: - Models
    
    struct Tweet {
        let id: String
        let text: String
        let authorName: String
        let authorUsername: String
        let authorAvatarURL: URL?
        let mediaURLs: [URL]
        let createdAt: Date?
        let likeCount: Int
        let retweetCount: Int
        let replyCount: Int
        let originalURL: URL
        let title: String?
        let language: String?
        let translatedText: String?
        let isArticle: Bool

        init(
            id: String,
            text: String,
            authorName: String,
            authorUsername: String,
            authorAvatarURL: URL?,
            mediaURLs: [URL],
            createdAt: Date?,
            likeCount: Int,
            retweetCount: Int,
            replyCount: Int,
            originalURL: URL,
            title: String? = nil,
            language: String? = nil,
            translatedText: String? = nil,
            isArticle: Bool = false
        ) {
            self.id = id
            self.text = text
            self.authorName = authorName
            self.authorUsername = authorUsername
            self.authorAvatarURL = authorAvatarURL
            self.mediaURLs = mediaURLs
            self.createdAt = createdAt
            self.likeCount = likeCount
            self.retweetCount = retweetCount
            self.replyCount = replyCount
            self.originalURL = originalURL
            self.title = title
            self.language = language
            self.translatedText = translatedText
            self.isArticle = isArticle
        }
        
        var fullText: String {
            """
            @\(authorUsername) (\(authorName)):
            
            \(text)
            """
        }
        
        var shortSummary: String {
            let maxLength = 80
            let source = translatedText ?? text
            let cleanText = source.replacingOccurrences(of: "\n", with: " ")
            if cleanText.count > maxLength {
                return String(cleanText.prefix(maxLength)) + "..."
            }
            return cleanText
        }
        
        var hasMedia: Bool {
            !mediaURLs.isEmpty
        }
        
        var firstImageURL: URL? {
            mediaURLs.first
        }
    }
    
    // MARK: - API Response Models
    
    private struct FxTwitterResponse: Codable {
        let code: Int?
        let message: String?
        let tweet: FxTweet?
    }
    
    private struct FxTweet: Codable {
        let id: String?
        let text: String?
        let lang: String?
        let author: FxAuthor?
        let media: FxMedia?
        let translation: FxTranslation?
        let article: FxArticle?
        let created_at: String?
        let likes: Int?
        let retweets: Int?
        let replies: Int?
        let url: String?
    }

    private struct FxTranslation: Codable {
        let text: String?
        let source_lang: String?
        let target_lang: String?
        let provider: String?
    }

    /// Flexible X Article schema: all fields are optional so unknown or evolving fxtwitter fields never fail decoding.
    private struct FxArticle: Codable {
        let title: String?
        let preview_text: String?
        let cover_media: FxArticleCoverMedia?
        let media_entities: [FxArticleCoverMedia]?
        let content: FxArticleContent?
    }

    private struct FxArticleContent: Codable {
        let blocks: [FxArticleBlock]?
        let entityMap: FxArticleEntityMap?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.blocks = try? container.decodeIfPresent([FxArticleBlock].self, forKey: .blocks)
            self.entityMap = try? container.decodeIfPresent(FxArticleEntityMap.self, forKey: .entityMap)
        }
    }

    private struct FxArticleBlock: Codable {
        let text: String?
        let type: String?
    }

    /// Supports both array (`[{ key, value: { type, data: { url } } }]`) and dictionary (`{ "0": { type, data: { url } } }`) shapes.
    /// Malformed or unexpected shapes silently decode as empty.
    private struct FxArticleEntityMap: Codable {
        let entities: [String: FxArticleEntity]

        private struct Entry: Codable {
            let key: String?
            let value: FxArticleEntity?

            private enum CodingKeys: String, CodingKey {
                case key
                case value
            }

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                if let strKey = try? container.decodeIfPresent(String.self, forKey: .key) {
                    self.key = strKey
                } else if let intKey = try? container.decodeIfPresent(Int.self, forKey: .key) {
                    self.key = String(intKey)
                } else {
                    self.key = nil
                }
                self.value = try? container.decodeIfPresent(FxArticleEntity.self, forKey: .value)
            }
        }

        init(entities: [String: FxArticleEntity] = [:]) {
            self.entities = entities
        }

        init(from decoder: Decoder) throws {
            if let dict = try? decoder.singleValueContainer().decode([String: FxArticleEntity].self) {
                self.entities = dict
                return
            }
            if let entries = try? decoder.singleValueContainer().decode([Entry].self) {
                var map: [String: FxArticleEntity] = [:]
                for entry in entries {
                    if let key = entry.key, let value = entry.value {
                        map[key] = value
                    }
                }
                self.entities = map
                return
            }
            self.entities = [:]
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(entities)
        }
    }

    private struct FxArticleEntity: Codable {
        let type: String?
        let data: FxArticleEntityData?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.type = try? container.decodeIfPresent(String.self, forKey: .type)
            self.data = try? container.decodeIfPresent(FxArticleEntityData.self, forKey: .data)
        }
    }

    private struct FxArticleEntityData: Codable {
        let url: String?

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.url = try? container.decodeIfPresent(String.self, forKey: .url)
        }
    }

    private struct FxArticleCoverMedia: Codable {
        let url: String?

        private enum CodingKeys: String, CodingKey {
            case url
            case media_url
            case thumbnail_url
            case media_info
        }

        private struct MediaInfo: Codable {
            let original_img_url: String?
            let url: String?
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let stringURL = try? single.decode(String.self) {
                self.url = stringURL
                return
            }
            if let container = try? decoder.container(keyedBy: CodingKeys.self) {
                let direct = (try? container.decodeIfPresent(String.self, forKey: .url))
                    ?? (try? container.decodeIfPresent(String.self, forKey: .media_url))
                    ?? (try? container.decodeIfPresent(String.self, forKey: .thumbnail_url))
                if let direct, !direct.isEmpty {
                    self.url = direct
                    return
                }
                if let info = try? container.decodeIfPresent(MediaInfo.self, forKey: .media_info) {
                    self.url = info.original_img_url ?? info.url
                    return
                }
            }
            self.url = nil
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(url)
        }
    }
    
    private struct FxAuthor: Codable {
        let name: String?
        let screen_name: String?
        let avatar_url: String?
    }
    
    private struct FxMedia: Codable {
        let all: [FxMediaItem]?
        let photos: [FxPhoto]?
        let videos: [FxVideo]?
        let mosaic: FxMosaic?
    }
    
    private struct FxMediaItem: Codable {
        let type: String?
        let url: String?
        let thumbnail_url: String?
        let width: Int?
        let height: Int?
    }
    
    private struct FxPhoto: Codable {
        let url: String?
        let width: Int?
        let height: Int?
    }
    
    private struct FxVideo: Codable {
        let url: String?
        let thumbnail_url: String?
        let width: Int?
        let height: Int?
    }
    
    private struct FxMosaic: Codable {
        let formats: FxMosaicFormats?
    }
    
    private struct FxMosaicFormats: Codable {
        let jpeg: String?
        let webp: String?
    }
    
    // MARK: - API Endpoints (with fallbacks)
    
    private let apiEndpoints = [
        "https://api.fxtwitter.com",
        "https://api.vxtwitter.com",
        "https://api.fixupx.com"
    ]
    
    // MARK: - Public Methods
    
    func fetchTweet(from urlString: String) async throws -> Tweet {
        guard let tweetId = extractTweetId(from: urlString),
              let originalURL = URL(string: urlString) else {
            throw TwitterError.invalidURL
        }
        
        Logger.network.logDebug("🐦 Twitter: Tweet ID: \(tweetId)")
        
        // Her endpoint'i dene
        var lastError: Error = TwitterError.networkError
        
        for endpoint in apiEndpoints {
            do {
                let tweet = try await fetchFromEndpoint(endpoint, tweetId: tweetId, originalURL: originalURL)
                return tweet
            } catch {
                Logger.network.logWarning("⚠️ Twitter: \(endpoint) başarısız: \(error.localizedDescription)")
                lastError = error
                continue
            }
        }
        
        throw lastError
    }
    
    private func fetchFromEndpoint(_ endpoint: String, tweetId: String, originalURL: URL) async throws -> Tweet {
        let targetLang = Self.resolvedTargetLanguageCode()
        let baseData = try await performFetch(apiURL: "\(endpoint)/status/\(tweetId)")
        let baseTweet = try decodeFxTweet(from: baseData)

        // If tweet language differs from the app language and fxtwitter is used, request translation.
        // Fallback endpoints (vxtwitter, fixupx) may not support /{lang}; if translation fails, return original.
        if endpoint.contains("fxtwitter.com"),
           baseTweet.article == nil,
           let tweetLang = baseTweet.lang?.lowercased(),
           !tweetLang.isEmpty,
           tweetLang != targetLang,
           tweetLang != "und",
           baseTweet.translation == nil {
            let translatedURL = "\(endpoint)/status/\(tweetId)/\(targetLang)"
            if let translatedData = try? await performFetch(apiURL: translatedURL),
               let translatedTweet = try? decodeFxTweet(from: translatedData) {
                return convertToTweet(translatedTweet, originalURL: originalURL, targetLanguage: targetLang)
            }
        }

        return convertToTweet(baseTweet, originalURL: originalURL, targetLanguage: targetLang)
    }

    private func performFetch(apiURL: String) async throws -> Data {
        guard let url = URL(string: apiURL) else {
            throw TwitterError.invalidURL
        }
        
        Logger.network.logDebug("🔍 Twitter API isteği: \(apiURL)")
        
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148", forHTTPHeaderField: "User-Agent")
        
        let (data, response) = try await URLSession.shared.data(for: request)
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TwitterError.networkError
        }
        
        Logger.network.logDebug("📡 HTTP Status: \(httpResponse.statusCode)")
        
        if httpResponse.statusCode == 429 {
            Logger.network.logWarning("⚠️ Twitter: Rate limit, sonraki endpoint deneniyor...")
            throw TwitterError.rateLimited
        }
        
        guard httpResponse.statusCode == 200 else {
            throw TwitterError.apiError(statusCode: httpResponse.statusCode)
        }
        
        if let jsonString = String(data: data, encoding: .utf8) {
            Logger.network.logDebug("📦 Raw JSON (ilk 1000 karakter):")
            Logger.network.logDebug(String(jsonString.prefix(1000)))
        }
        
        return data
    }

    /// Decodes a raw fxtwitter JSON response into a `Tweet` (exposed internally for unit tests).
    func decodeTweet(from data: Data, originalURL: URL, targetLanguage: String? = nil) throws -> Tweet {
        let fxTweet = try decodeFxTweet(from: data)
        return convertToTweet(fxTweet, originalURL: originalURL, targetLanguage: targetLanguage)
    }

    private func decodeFxTweet(from data: Data) throws -> FxTweet {
        let decoder = JSONDecoder()
        let fxResponse = try decoder.decode(FxTwitterResponse.self, from: data)
        
        if let code = fxResponse.code, code != 200 {
            throw TwitterError.tweetNotFound
        }
        
        guard let fxTweet = fxResponse.tweet else {
            throw TwitterError.tweetNotFound
        }
        
        Logger.network.logDebug("🖼️ Media bilgisi:")
        Logger.network.logDebug("   - media.all: \(fxTweet.media?.all?.count ?? 0) adet")
        Logger.network.logDebug("   - media.photos: \(fxTweet.media?.photos?.count ?? 0) adet")
        Logger.network.logDebug("   - media.videos: \(fxTweet.media?.videos?.count ?? 0) adet")
        Logger.network.logDebug("   - media.mosaic: \(fxTweet.media?.mosaic?.formats?.jpeg ?? "yok")")
        
        return fxTweet
    }

    static func resolvedTargetLanguageCode(from language: AppLanguage = LanguageManager.shared.currentLanguage) -> String {
        if let code = language.languageCode {
            return code.split(separator: "-").first.map { String($0).lowercased() } ?? code.lowercased()
        }
        let identifier = language.locale.language.languageCode?.identifier ?? language.locale.identifier
        return identifier.split(separator: "-").first.map { String($0).lowercased() } ?? identifier.lowercased()
    }
    
    func isTwitterURL(_ urlString: String) -> Bool {
        let lowercased = urlString.lowercased()
        return lowercased.contains("twitter.com/") ||
               lowercased.contains("x.com/") ||
               lowercased.contains("fxtwitter.com/") ||
               lowercased.contains("vxtwitter.com/") ||
               lowercased.contains("fixupx.com/")
    }
    
    // MARK: - Private Methods
    
    private func extractTweetId(from urlString: String) -> String? {
        let patterns = [
            #"/status/(\d+)"#,
            #"/statuses/(\d+)"#,
            #"[?&]id=(\d+)"#
        ]
        
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: urlString, range: NSRange(urlString.startIndex..., in: urlString)),
               let range = Range(match.range(at: 1), in: urlString) {
                return String(urlString[range])
            }
        }
        
        return nil
    }
    
    private func convertToTweet(_ fxTweet: FxTweet, originalURL: URL, targetLanguage: String? = nil) -> Tweet {
        var mediaURLs: [URL] = []

        // Article cover image comes first, followed by article body media_entities (in order, deduplicated)
        if let coverString = fxTweet.article?.cover_media?.url,
           let coverURL = URL(string: coverString),
           !mediaURLs.contains(coverURL) {
            mediaURLs.append(coverURL)
        }
        if let articleMedia = fxTweet.article?.media_entities {
            for item in articleMedia {
                if let urlString = item.url,
                   let url = URL(string: urlString),
                   !mediaURLs.contains(url) {
                    mediaURLs.append(url)
                }
            }
        }
        
        // ÖNCE: media.all array'inden çek (daha güvenilir)
        if let allMedia = fxTweet.media?.all {
            for item in allMedia {
                // Fotoğraf için url, video için thumbnail_url
                if let urlString = item.url ?? item.thumbnail_url,
                   let url = URL(string: urlString),
                   !mediaURLs.contains(url) {
                    mediaURLs.append(url)
                }
            }
        }
        
        // Mosaic (çoklu görsel için tek birleştirilmiş görsel)
        if mediaURLs.isEmpty, let mosaicURL = fxTweet.media?.mosaic?.formats?.jpeg {
            if let url = URL(string: mosaicURL) {
                mediaURLs.append(url)
            }
        }
        
        // SONRA: Eski yöntem (fallback)
        if mediaURLs.isEmpty {
            if let photos = fxTweet.media?.photos {
                for photo in photos {
                    if let urlString = photo.url, let url = URL(string: urlString) {
                        mediaURLs.append(url)
                    }
                }
            }
            
            if let videos = fxTweet.media?.videos {
                for video in videos {
                    if let urlString = video.thumbnail_url, let url = URL(string: urlString) {
                        mediaURLs.append(url)
                    }
                }
            }
        }

        // Tarih parse
        var createdAt: Date?
        if let dateString = fxTweet.created_at {
            // ISO 8601 formatı
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            createdAt = formatter.date(from: dateString)
            
            // Alternatif format: "Sat Jun 10 12:34:56 +0000 2023"
            if createdAt == nil {
                let altFormatter = DateFormatter()
                altFormatter.dateFormat = "EEE MMM dd HH:mm:ss Z yyyy"
                altFormatter.locale = Locale(identifier: "en_US_POSIX")
                createdAt = altFormatter.date(from: dateString)
            }
            
            // Alternatif format 2: RFC 2822
            if createdAt == nil {
                let rfc2822Formatter = DateFormatter()
                rfc2822Formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
                rfc2822Formatter.locale = Locale(identifier: "en_US_POSIX")
                createdAt = rfc2822Formatter.date(from: dateString)
            }
        }
        
        // Avatar URL
        var avatarURL: URL? = nil
        if let avatarString = fxTweet.author?.avatar_url {
            avatarURL = URL(string: avatarString)
        }

        // X Article parsing (formatted blocks -> preview_text -> tweet text)
        let isArticle = fxTweet.article != nil
        let articleTitle = fxTweet.article?.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let articleBody = fxTweet.article.flatMap { Self.formatArticleBody(from: $0) }

        let originalText = (articleBody?.isEmpty == false ? articleBody : nil) ?? fxTweet.text ?? ""

        // Translation handling:
        // fxtwitter's `translation` field only translates `tweet.text` (for X Articles that is just a t.co link).
        // Ignore `translation` whenever `article` is present so the article body is always preserved.
        let rawTranslated = isArticle ? nil : fxTweet.translation?.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let translatedText: String? = {
            guard !isArticle, let rawTranslated, !rawTranslated.isEmpty else { return nil }
            if let targetLanguage,
               let translationTarget = fxTweet.translation?.target_lang?.lowercased(),
               !translationTarget.isEmpty,
               translationTarget != targetLanguage.lowercased() {
                return nil
            }
            if rawTranslated == originalText.trimmingCharacters(in: .whitespacesAndNewlines) {
                return nil
            }
            return rawTranslated
        }()

        let finalText: String
        if let translatedText {
            finalText = """
            \(translatedText)

            ---
            Orijinal:
            \(originalText)
            """
        } else {
            finalText = originalText
        }

        let tweet = Tweet(
            id: fxTweet.id ?? "",
            text: finalText,
            authorName: fxTweet.author?.name ?? "Unknown",
            authorUsername: fxTweet.author?.screen_name ?? "unknown",
            authorAvatarURL: avatarURL,
            mediaURLs: mediaURLs,
            createdAt: createdAt,
            likeCount: fxTweet.likes ?? 0,
            retweetCount: fxTweet.retweets ?? 0,
            replyCount: fxTweet.replies ?? 0,
            originalURL: originalURL,
            title: (articleTitle?.isEmpty == false ? articleTitle : nil),
            language: fxTweet.lang,
            translatedText: translatedText,
            isArticle: isArticle
        )
        
        return tweet
    }

    private static func formatArticleBody(from article: FxArticle) -> String? {
        if let blocks = article.content?.blocks {
            var result = ""
            var previousListType: String?
            var orderedListIndex = 0

            for block in blocks {
                let blockType = block.type?.lowercased() ?? "unstyled"

                if blockType == "atomic" {
                    orderedListIndex = 0
                    previousListType = nil
                    continue
                }

                guard let rawText = block.text else {
                    if blockType != "ordered-list-item" {
                        orderedListIndex = 0
                    }
                    previousListType = nil
                    continue
                }

                let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    if blockType != "ordered-list-item" {
                        orderedListIndex = 0
                    }
                    previousListType = nil
                    continue
                }

                let line: String
                let currentListType: String?

                switch blockType {
                case "unordered-list-item":
                    orderedListIndex = 0
                    line = "• \(trimmed)"
                    currentListType = "unordered-list-item"
                case "ordered-list-item":
                    orderedListIndex += 1
                    line = "\(orderedListIndex). \(trimmed)"
                    currentListType = "ordered-list-item"
                case "blockquote":
                    orderedListIndex = 0
                    line = "> \(trimmed)"
                    currentListType = nil
                case "header-one", "header-two":
                    orderedListIndex = 0
                    line = trimmed
                    currentListType = nil
                default:
                    orderedListIndex = 0
                    line = trimmed
                    currentListType = nil
                }

                if !result.isEmpty {
                    if let currentListType, currentListType == previousListType {
                        result += "\n"
                    } else {
                        result += "\n\n"
                    }
                }
                result += line
                previousListType = currentListType
            }

            if !result.isEmpty {
                return result
            }
        }

        if let preview = article.preview_text?.trimmingCharacters(in: .whitespacesAndNewlines),
           !preview.isEmpty {
            return preview
        }
        return nil
    }
}

// MARK: - Error Types

enum TwitterError: LocalizedError {
    case invalidURL
    case networkError
    case apiError(statusCode: Int)
    case tweetNotFound
    case parseError
    case rateLimited
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Geçersiz Twitter URL'i"
        case .networkError:
            return "Ağ bağlantısı hatası"
        case .apiError(let code):
            return "API hatası (kod: \(code))"
        case .tweetNotFound:
            return "Tweet bulunamadı veya silindi"
        case .parseError:
            return "Tweet verisi okunamadı"
        case .rateLimited:
            return "Çok fazla istek, lütfen bekleyin"
        }
    }
}
