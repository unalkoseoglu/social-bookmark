import Foundation

/// Thread-safe cached formatter helpers to avoid allocating expensive `DateFormatter` /
/// `RelativeDateTimeFormatter` instances inside SwiftUI `body` or list rows.
enum CachedFormatters {
    private static let lock = NSLock()
    private static var relativeFormatters: [String: RelativeDateTimeFormatter] = [:]
    private static var dateFormatters: [String: DateFormatter] = [:]

    static func relativeDate(
        from date: Date,
        relativeTo reference: Date = Date(),
        unitsStyle: RelativeDateTimeFormatter.UnitsStyle = .abbreviated,
        locale: Locale = .current,
        justNowText: String? = nil
    ) -> String {
        let elapsed = reference.timeIntervalSince(date)
        if elapsed < 60 {
            return justNowText ?? LanguageManager.shared.localized("common.just_now")
        }

        let key = "\(locale.identifier)|\(unitsStyle.rawValue)"
        lock.lock()
        let formatter: RelativeDateTimeFormatter
        if let existing = relativeFormatters[key] {
            formatter = existing
        } else {
            let created = RelativeDateTimeFormatter()
            created.unitsStyle = unitsStyle
            created.locale = locale
            relativeFormatters[key] = created
            formatter = created
        }
        let result = formatter.localizedString(for: date, relativeTo: reference)
        lock.unlock()
        return result
    }

    static func formattedDate(
        _ date: Date,
        dateStyle: DateFormatter.Style,
        timeStyle: DateFormatter.Style,
        locale: Locale = .current
    ) -> String {
        let key = "s|\(locale.identifier)|\(dateStyle.rawValue)|\(timeStyle.rawValue)"
        lock.lock()
        let formatter: DateFormatter
        if let existing = dateFormatters[key] {
            formatter = existing
        } else {
            let created = DateFormatter()
            created.locale = locale
            created.dateStyle = dateStyle
            created.timeStyle = timeStyle
            dateFormatters[key] = created
            formatter = created
        }
        let result = formatter.string(from: date)
        lock.unlock()
        return result
    }

    static func formattedDate(
        _ date: Date,
        dateFormat: String,
        locale: Locale = .current
    ) -> String {
        let key = "f|\(locale.identifier)|\(dateFormat)"
        lock.lock()
        let formatter: DateFormatter
        if let existing = dateFormatters[key] {
            formatter = existing
        } else {
            let created = DateFormatter()
            created.locale = locale
            created.dateFormat = dateFormat
            dateFormatters[key] = created
            formatter = created
        }
        let result = formatter.string(from: date)
        lock.unlock()
        return result
    }
}
