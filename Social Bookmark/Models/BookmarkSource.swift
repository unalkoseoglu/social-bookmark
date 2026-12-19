import SwiftUI

/// Bookmark kaynak türleri
/// Her sosyal platform için özelleştirilmiş görünüm
enum BookmarkSource: String, CaseIterable, Identifiable, Codable {
    case twitter = "x.com"
    case reddit = "Reddit"
    case linkedin = "LinkedIn"
    case medium = "Medium"
    case youtube = "YouTube"
    case instagram = "Instagram"
    case github = "GitHub"
    case article = "Article"
    case document = "Document"
    case manual = "Manual"
    case other = "Other"
    
    var id: String { rawValue }
    
    /// Localization anahtarı (`LanguageManager.shared.localized` ile kullanılır)
    var localizationKey: String {
        switch self {
        case .twitter: return "source.twitter"
        case .reddit: return "source.reddit"
        case .linkedin: return "source.linkedin"
        case .medium: return "source.medium"
        case .youtube: return "source.youtube"
        case .instagram: return "source.instagram"
        case .github: return "source.github"
        case .article: return "source.article"
        case .document: return "source.document"
        case .manual: return "source.manual"
        case .other: return "source.other"
        }
    }

    /// Görünen isim
    var displayName: String {
        String(localized: String.LocalizationValue(localizationKey))
    }
    
    /// Platform emoji'si
    var emoji: String {
        switch self {
        case .twitter:
            return "𝕏"
        case .reddit:
            return "👽"
        case .linkedin:
            return "💼"
        case .medium:
            return "✍️"
        case .youtube:
            return "📺"
        case .instagram:
            return "📸"
        case .github:
            return "🧩"
        case .article:
            return "📰"
        case .document:
            return "📄"
        case .manual:
            return "✍️"
        case .other:
            return "🔗"
        }
    }
    
    /// Gerçek platform logosu asset adı (varsa `SourceIconView` bunu kullanır)
    var logoAssetName: String? {
        switch self {
        case .twitter: return "logo_x"
        case .reddit: return "logo_reddit"
        case .linkedin: return "logo_linkedin"
        case .medium: return "logo_medium"
        case .youtube: return "logo_youtube"
        case .instagram: return "logo_instagram"
        case .github: return "logo_github"
        case .article, .document, .manual, .other:
            return nil
        }
    }

    /// SF Symbol ikonu (logo olmayan kaynaklar ve yardımcı yerler için)
    var systemIcon: String {
        switch self {
        case .twitter: return "xmark"
        case .reddit: return "bubble.left.and.bubble.right"
        case .linkedin: return "briefcase.fill"
        case .medium: return "text.alignleft"
        case .youtube: return "play.rectangle.fill"
        case .instagram: return "camera.fill"
        case .github: return "chevron.left.forwardslash.chevron.right"
        case .article: return "doc.text"
        case .document: return "doc.fill"
        case .manual: return "square.and.pencil"
        case .other: return "link"
        }
    }
    
    var color: Color {
        switch self {
        case .twitter:
            return Color(hex: "#1D9BF0")

        case .reddit:
            return Color(hex: "#FF4500")

        case .linkedin:
            return Color(hex: "#0A66C2")

        case .medium:
            return .primary

        case .youtube:
            return Color(hex: "#FF0000")

        case .instagram:
            return Color(hex: "#E1306C")

        case .github:
            return .primary

        case .article:
            return Color(hex: "#6B7280")

        case .document:
            return Color(hex: "#10B981") // Emerald Green
        case .manual:
            return .blue
        case .other:
            return .secondary
        }
    }

    
    /// URL'den kaynak türünü tahmin et
    static func detect(from urlString: String) -> BookmarkSource {
        let lowercased = urlString.lowercased()
        
        if lowercased.contains("twitter.com") || lowercased.range(of: #"(^|//|\.)x\.com(/|$|\?|#)"#, options: .regularExpression) != nil {
            return .twitter
        } else if lowercased.contains("reddit.com") {
            return .reddit
        } else if lowercased.contains("linkedin.com") {
            return .linkedin
        } else if lowercased.contains("medium.com") {
            return .medium
        } else if lowercased.contains("youtube.com") || lowercased.contains("youtu.be") {
            return .youtube
        } else if lowercased.contains("instagram.com") {
            return .instagram
        } else if lowercased.contains("github.com") {
            return .github
        }
        
        // Genel makale siteleri
        let articleDomains = ["blog", "news", "article", "post", "dev.to", "hashnode"]
        if articleDomains.contains(where: { lowercased.contains($0) }) {
            return .article
        }
        
        return .other
    }
}
