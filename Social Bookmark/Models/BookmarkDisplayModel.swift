import SwiftUI
import Foundation

/// UI için güvenli, detached bookmark modeli.
/// SwiftData objesi silindiğinde crash olmasını engeller.
struct BookmarkDisplayModel: Identifiable, Hashable {
    let id: UUID
    let title: String
    let url: String?
    let note: String?
    let extractedText: String?
    let source: BookmarkSource
    let isRead: Bool
    let isFavorite: Bool
    let createdAt: Date
    let imageUrls: [String]?
    let imageData: Data?
    let categoryName: String?
    let categoryColorHex: String?
    
    // MARK: - Computed Properties
    
    var contentPreview: String {
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return note
        } else if let extractedText = extractedText?.trimmingCharacters(in: .whitespacesAndNewlines), !extractedText.isEmpty {
            return extractedText
        } else if let url = url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            return Self.displayDomain(from: url)
        }
        return LanguageManager.shared.localized("bookmark.no_content")
    }

    /// Önizleme metni not/çıkarılmış metin yerine alan adı (URL) gösteriyorsa `true`.
    var isDomainPreview: Bool {
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            return false
        }
        if let extractedText = extractedText?.trimmingCharacters(in: .whitespacesAndNewlines), !extractedText.isEmpty {
            return false
        }
        if let url = url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            return true
        }
        return false
    }

    static func displayDomain(from urlString: String) -> String {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let parsedURL = URL(string: trimmed).flatMap { $0.host != nil ? $0 : nil }
            ?? URL(string: "https://\(trimmed)")

        guard let host = parsedURL?.host, !host.isEmpty else {
            return trimmed
        }

        if host.lowercased().hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }
    
    var relativeDate: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.locale = LanguageManager.shared.currentLanguage.locale
        return formatter.localizedString(for: createdAt, relativeTo: Date())
    }
    
    var categoryColor: Color {
        if let hex = categoryColorHex {
            return Color(hex: hex) ?? .blue
        }
        return .blue
    }
    
    // MARK: - Initialization
    
    init(bookmark: Bookmark, category: Category? = nil) {
        self.id = bookmark.id
        self.title = bookmark.title
        self.url = bookmark.url
        self.note = bookmark.note
        self.extractedText = bookmark.extractedText
        self.source = bookmark.source
        self.isRead = bookmark.isRead
        self.isFavorite = bookmark.isFavorite
        self.createdAt = bookmark.createdAt
        self.imageUrls = bookmark.imageUrls
        self.imageData = bookmark.imageData
        
        self.categoryName = category?.name
        self.categoryColorHex = category?.colorHex
    }
}
