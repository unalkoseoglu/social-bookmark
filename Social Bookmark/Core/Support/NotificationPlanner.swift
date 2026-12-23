import Foundation

/// Decides which automatic notifications (daily review, weekly digest) to put on
/// the calendar. The plan is rebuilt on every app open and content change, so a
/// person who stops opening the app gets fewer and fewer, then none.
nonisolated enum NotificationPlanner {
    struct Item: Equatable, Sendable {
        let id: UUID
        let title: String
        let createdAt: Date
        let isRead: Bool
    }

    struct Input {
        var now: Date
        /// Last time the user had the app on screen.
        var lastOpened: Date
        var items: [Item]
        var dailyReview: DailyReviewPreference
        var preferences: NotificationPreferences
        /// Fire dates of the reminders the user set.
        var reminderDates: [Date] = []
        var calendar: Calendar = .current
    }

    enum Content: Equatable {
        case dailyReview(unread: Int, featuredTitle: String)
        case weeklyDigest(saved: Int, unread: Int)
    }

    struct Planned: Equatable {
        let identifier: String
        let fireDate: Date
        let content: Content
    }

    static let dailyPrefix = "daily-review"
    static let weeklyPrefix = "weekly-digest"

    /// Days after the last open on which the daily review may still be sent.
    static let dailyOffsets = [0, 1, 2, 3, 5, 8, 14, 21]
    /// Sunday at 18:00.
    static let weeklyWeekday = 1
    static let weeklyHour = 18

    static func plan(_ input: Input) -> [Planned] {
        var remainingByDay: [Date: Int] = [:]
        let limit = input.preferences.maxPerDay
        func remaining(on date: Date) -> Int {
            let day = input.calendar.startOfDay(for: date)
            if let value = remainingByDay[day] { return value }
            let reminders = input.preferences.remindersEnabled
                ? input.reminderDates.filter { input.calendar.isDate($0, inSameDayAs: date) }.count
                : 0
            return max(0, limit - reminders)
        }
        func reserve(_ planned: Planned) -> Bool {
            let left = remaining(on: planned.fireDate)
            guard left > 0 else { return false }
            remainingByDay[input.calendar.startOfDay(for: planned.fireDate)] = left - 1
            return true
        }

        // The digest is rarer, so it gets a free slot first.
        return (weeklyDigest(input).map { [$0] } ?? []).filter(reserve)
            + dailyReviews(input).filter(reserve)
    }

    private static func dailyReviews(_ input: Input) -> [Planned] {
        guard input.dailyReview.isEnabled else { return [] }
        let candidates = input.items.map {
            DailyReviewSelector.Candidate(id: $0.id, createdAt: $0.createdAt, isRead: $0.isRead)
        }
        let featured = DailyReviewSelector.select(from: candidates)
        guard !featured.isEmpty else { return [] }
        let titles = Dictionary(input.items.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let unread = input.items.filter { !$0.isRead }.count
        let firstDay = input.calendar.startOfDay(for: input.lastOpened)

        return dailyOffsets.enumerated().compactMap { index, offset in
            guard let day = input.calendar.date(byAdding: .day, value: offset, to: firstDay),
                  let fireDate = input.calendar.date(
                    bySettingHour: input.dailyReview.hour,
                    minute: input.dailyReview.minute,
                    second: 0,
                    of: day
                  ),
                  fireDate > input.now else { return nil }
            return Planned(
                identifier: "\(dailyPrefix).\(offset)",
                fireDate: fireDate,
                content: .dailyReview(unread: unread, featuredTitle: titles[featured[index % featured.count]] ?? "")
            )
        }
    }

    private static func weeklyDigest(_ input: Input) -> Planned? {
        guard input.preferences.weeklyDigestEnabled,
              let slot = input.calendar.nextDate(
                after: input.now,
                matching: DateComponents(hour: weeklyHour, minute: 0, second: 0, weekday: weeklyWeekday),
                matchingPolicy: .nextTime
              ) else { return nil }

        let fireDate = input.preferences.quietHours.nextAllowedDate(from: slot, calendar: input.calendar)
        let weekStart = input.calendar.date(byAdding: .day, value: -7, to: slot) ?? slot
        let saved = input.items.filter { $0.createdAt >= weekStart }.count
        let unread = input.items.filter { !$0.isRead }.count
        // Nothing new this week and nothing left to read: no digest.
        guard saved > 0 || unread > 0 else { return nil }
        // Someone who has been away for more than a week already got their last one.
        guard slot.timeIntervalSince(input.lastOpened) <= 8 * 86_400 else { return nil }
        return Planned(identifier: weeklyPrefix, fireDate: fireDate, content: .weeklyDigest(saved: saved, unread: unread))
    }
}
