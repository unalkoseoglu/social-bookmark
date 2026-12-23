import Foundation

/// Notification kinds the user can switch on and off separately.
nonisolated enum NotificationKind: String, CaseIterable, Codable, Sendable {
    case reminder = "reminder"
    case dailyReview = "daily_review"
    case podcastReady = "podcast_ready"
    case weeklyDigest = "weekly_digest"
    case productNews = "product_news"
}

/// A daily window (minutes after midnight) in which automatic notifications wait or stay silent.
nonisolated struct QuietHours: Codable, Equatable, Sendable {
    var isEnabled = true
    var startMinute = 22 * 60
    var endMinute = 8 * 60

    func contains(minuteOfDay minute: Int) -> Bool {
        guard isEnabled, startMinute != endMinute else { return false }
        if startMinute < endMinute {
            return minute >= startMinute && minute < endMinute
        }
        return minute >= startMinute || minute < endMinute
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        contains(minuteOfDay: Self.minuteOfDay(date, calendar: calendar))
    }

    /// The date itself when it is allowed, otherwise the end of the quiet window it falls in.
    func nextAllowedDate(from date: Date, calendar: Calendar = .current) -> Date {
        guard contains(date, calendar: calendar) else { return date }
        let end = DateComponents(hour: endMinute / 60, minute: endMinute % 60, second: 0)
        return calendar.nextDate(after: date, matching: end, matchingPolicy: .nextTime) ?? date
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// Everything on the notification screen except the daily review, which keeps
/// its own `DailyReviewPreference`.
nonisolated struct NotificationPreferences: Codable, Equatable, Sendable {
    var remindersEnabled = true
    var podcastReadyEnabled = true
    var weeklyDigestEnabled = false
    /// Marketing: stays off until the user turns it on (App Review Guideline 4.5.4).
    var productNewsEnabled = false
    /// Titles can be read on the lock screen, so this is opt-in.
    var showsTitles = false
    /// Reminders the user set always arrive; automatic ones only fill what is left.
    var maxPerDay = 2
    var quietHours = QuietHours()

    static let maxPerDayRange = 1...3

    init() {}

    // Missing keys fall back to the defaults, so fields can be added later.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = NotificationPreferences()
        remindersEnabled = try values.decodeIfPresent(Bool.self, forKey: .remindersEnabled) ?? fallback.remindersEnabled
        podcastReadyEnabled = try values.decodeIfPresent(Bool.self, forKey: .podcastReadyEnabled) ?? fallback.podcastReadyEnabled
        weeklyDigestEnabled = try values.decodeIfPresent(Bool.self, forKey: .weeklyDigestEnabled) ?? fallback.weeklyDigestEnabled
        productNewsEnabled = try values.decodeIfPresent(Bool.self, forKey: .productNewsEnabled) ?? fallback.productNewsEnabled
        showsTitles = try values.decodeIfPresent(Bool.self, forKey: .showsTitles) ?? fallback.showsTitles
        maxPerDay = try values.decodeIfPresent(Int.self, forKey: .maxPerDay) ?? fallback.maxPerDay
        quietHours = try values.decodeIfPresent(QuietHours.self, forKey: .quietHours) ?? fallback.quietHours
    }

    /// OneSignal tags, so pushes sent from the server can respect the same choices.
    var remoteTags: [String: String] {
        [
            NotificationKind.podcastReady.rawValue: podcastReadyEnabled ? "1" : "0",
            NotificationKind.productNews.rawValue: productNewsEnabled ? "1" : "0",
            "quiet_start": quietHours.isEnabled ? Self.clock(quietHours.startMinute) : "off",
            "quiet_end": quietHours.isEnabled ? Self.clock(quietHours.endMinute) : "off"
        ]
    }

    private static func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", locale: Locale(identifier: "en_US_POSIX"), minute / 60, minute % 60)
    }
}
