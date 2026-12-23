import Foundation
import LinkPresentation

/// URL'den metadata (başlık, görsel, açıklama) çeken servis
/// LinkPresentation framework'ü kullanır - iOS 13+
final class URLMetadataService {
    // MARK: - Singleton
    
    static let shared = URLMetadataService()
    private init() {}
    
    // MARK: - Models
    
    /// Çekilen metadata bilgileri
    struct URLMetadata {
        let title: String?
        let description: String?
        let imageURL: URL?
        let originalURL: URL
        
        /// Başlık var mı?
        var hasTitle: Bool {
            title != nil && !(title?.isEmpty ?? true)
        }
        
        /// Açıklama var mı?
        var hasDescription: Bool {
            description != nil && !(description?.isEmpty ?? true)
        }
        
        /// Görsel var mı?
        var hasImage: Bool {
            imageURL != nil
        }
    }
    
    // MARK: - Public Methods
    
    /// URL'den metadata çek
    /// - Parameter urlString: URL string
    /// - Returns: URLMetadata veya nil (geçersiz URL ise)
    func fetchMetadata(from urlString: String) async throws -> URLMetadata {
        // URL validation
        guard let url = URL(string: urlString) else {
            throw URLMetadataError.invalidURL
        }
        
        do {
            // HTML'den description ve gerçek og:image URL'sini çıkar
            var description: String? = nil
            var imageURL: URL? = Self.youtubeThumbnailURL(from: url)
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                    description = extractMetaDescription(from: html)
                    if let ogImage = extractOGImage(from: html, baseURL: url) {
                        imageURL = ogImage
                    }
                }
            } catch {
                // HTML çekilemezse devam et
            }

            // LinkPresentation provider ile başlık ve canonical URL çek
            let provider = LPMetadataProvider()
            provider.timeout = 10.0

            if let metadata = try? await provider.startFetchingMetadata(for: url) {
                return URLMetadata(
                    title: metadata.title,
                    description: description,
                    imageURL: imageURL,
                    originalURL: metadata.url ?? url
                )
            }

            // LinkPresentation başarısız olursa HTML fallback'i kullan
            return try await fetchMetadataFallback(from: urlString)
        } catch let error as URLMetadataError {
            throw error
        } catch {
            throw URLMetadataError.fetchFailed(error.localizedDescription)
        }
    }
    
    /// Basit HTML parsing ile metadata çek (fallback)
    /// LinkPresentation başarısız olursa bu metod kullanılır
    func fetchMetadataFallback(from urlString: String) async throws -> URLMetadata {
        guard let url = URL(string: urlString) else {
            throw URLMetadataError.invalidURL
        }
        
        // HTTP request
        let (data, response) = try await URLSession.shared.data(from: url)
        
        // Response kontrolü
        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLMetadataError.invalidResponse
        }
        
        // HTML'i string'e çevir
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw URLMetadataError.invalidData
        }
        
        // Basit regex ile title çek
        let title = extractTitle(from: html)
        let description = extractMetaDescription(from: html)
        let imageURL = extractOGImage(from: html, baseURL: url) ?? Self.youtubeThumbnailURL(from: url)
        
        return URLMetadata(
            title: title,
            description: description,
            imageURL: imageURL,
            originalURL: url
        )
    }
    
    // MARK: - Private Helpers
    
    /// LPLinkMetadata'dan açıklama çıkar
    private func extractDescription(from metadata: LPLinkMetadata) -> String? {
        // Not: LinkPresentation'ın kendi description field'ı yok
        // Bu yüzden HTML'den çekmemiz gerekiyor
        return nil
    }
    
    /// HTML'den <title> tag'ini çıkar
    private func extractTitle(from html: String) -> String? {
        let pattern = "<title>(.*?)</title>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let titleRange = Range(match.range(at: 1), in: html) else {
            return nil
        }
        
        return String(html[titleRange])
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
    }
    
    /// HTML'den meta description çıkar
    private func extractMetaDescription(from html: String) -> String? {
        let pattern = "<meta[^>]*name=[\"']description[\"'][^>]*content=[\"'](.*?)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
            return nil
        }
        
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        guard let match = regex.firstMatch(in: html, range: range),
              let descRange = Range(match.range(at: 1), in: html) else {
            return nil
        }
        
        return String(html[descRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    
    /// HTML'den og:image / og:image:secure_url / twitter:image çıkar (her iki attribute sırasını da destekler)
    func extractOGImage(from html: String, baseURL: URL) -> URL? {
        let patterns = [
            "<meta[^>]*property=[\"']og:image:secure_url[\"'][^>]*content=[\"'](.*?)[\"']",
            "<meta[^>]*content=[\"'](.*?)[\"'][^>]*property=[\"']og:image:secure_url[\"']",
            "<meta[^>]*property=[\"']og:image[\"'][^>]*content=[\"'](.*?)[\"']",
            "<meta[^>]*content=[\"'](.*?)[\"'][^>]*property=[\"']og:image[\"']",
            "<meta[^>]*name=[\"']twitter:image[\"'][^>]*content=[\"'](.*?)[\"']",
            "<meta[^>]*content=[\"'](.*?)[\"'][^>]*name=[\"']twitter:image[\"']",
            "<meta[^>]*property=[\"']twitter:image[\"'][^>]*content=[\"'](.*?)[\"']",
            "<meta[^>]*content=[\"'](.*?)[\"'][^>]*property=[\"']twitter:image[\"']"
        ]

        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]),
                  let match = regex.firstMatch(in: html, range: range),
                  let imageRange = Range(match.range(at: 1), in: html) else {
                continue
            }

            let rawValue = String(html[imageRange])
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "&amp;", with: "&")

            guard !rawValue.isEmpty else { continue }

            // Relative URL'i absolute'a çevir
            if rawValue.hasPrefix("http://") || rawValue.hasPrefix("https://") {
                return URL(string: rawValue)
            } else if rawValue.hasPrefix("//") {
                return URL(string: "https:" + rawValue)
            } else if rawValue.hasPrefix("/") {
                guard let scheme = baseURL.scheme, let host = baseURL.host else { return nil }
                return URL(string: scheme + "://" + host + rawValue)
            } else {
                return URL(string: rawValue, relativeTo: baseURL)?.absoluteURL
            }
        }

        return nil
    }

    /// YouTube linkleri için doğrudan küçük resim URL'sini üretir (watch, youtu.be, shorts).
    static func youtubeThumbnailURL(from url: URL) -> URL? {
        guard let host = url.host?.lowercased() else { return nil }
        var videoId: String?

        if host.contains("youtu.be") {
            let trimmed = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !trimmed.isEmpty { videoId = trimmed }
        } else if host.contains("youtube.com") {
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
               !v.isEmpty {
                videoId = v
            } else {
                let pathParts = url.path.split(separator: "/").map(String.init)
                if let idx = pathParts.firstIndex(where: { $0 == "shorts" || $0 == "embed" || $0 == "live" }),
                   idx + 1 < pathParts.count {
                    videoId = pathParts[idx + 1]
                }
            }
        }

        guard let id = videoId, !id.isEmpty else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")
    }
}

// MARK: - Error Types

enum URLMetadataError: LocalizedError {
    case invalidURL
    case invalidResponse
    case invalidData
    case fetchFailed(String)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Geçersiz URL formatı"
        case .invalidResponse:
            return "Sunucu yanıt vermedi"
        case .invalidData:
            return "Veri okunamadı"
        case .fetchFailed(let message):
            return "Metadata çekilemedi: \(message)"
        }
    }
}
