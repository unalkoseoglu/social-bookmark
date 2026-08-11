import Foundation

/// Migration-free smart lists derived from fields that already sync with the backend.
enum SmartListKind: String, CaseIterable, Identifiable, Sendable {
    case inbox
    case unread
    case favorites
    case recent
    case neglected

    var id: String { rawValue }

    func matches(
        _ bookmark: Bookmark,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        switch self {
        case .inbox:
            return bookmark.categoryId == nil
        case .unread:
            return !bookmark.isRead
        case .favorites:
            return bookmark.isFavorite
        case .recent:
            let cutoff = calendar.date(byAdding: .day, value: -7, to: referenceDate) ?? .distantPast
            return bookmark.createdAt >= cutoff && bookmark.createdAt <= referenceDate
        case .neglected:
            let cutoff = calendar.date(byAdding: .day, value: -30, to: referenceDate) ?? referenceDate
            return !bookmark.isRead && bookmark.createdAt < cutoff
        }
    }
}
