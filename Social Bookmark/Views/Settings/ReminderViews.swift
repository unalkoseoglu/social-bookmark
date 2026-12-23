import SwiftUI
import UIKit

/// All notification choices in one place: what to receive, when, and what the lock screen shows.
struct NotificationSettingsView: View {
    @ObservedObject private var languageManager = LanguageManager.shared
    @ObservedObject private var reminderService = ReminderService.shared
    @ObservedObject private var notificationManager = NotificationManager.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var saveTask: Task<Void, Never>?
    @State private var error: Error?

    private var preferences: NotificationPreferences { reminderService.preferences }

    var body: some View {
        Form {
            permissionSection

            Section {
                toggle("notifications.kind.reminders", detail: "notifications.kind.reminders_detail", \.remindersEnabled)
                dailyReviewRows
                toggle("notifications.kind.podcast", detail: "notifications.kind.podcast_detail", \.podcastReadyEnabled)
                toggle("notifications.kind.weekly", detail: "notifications.kind.weekly_detail", \.weeklyDigestEnabled)
            } header: {
                Text(languageManager.localized("notifications.section.kinds"))
            } footer: {
                Text(languageManager.localized("notifications.kinds_footer"))
            }

            Section {
                toggle("notifications.kind.news", \.productNewsEnabled)
            } footer: {
                Text(languageManager.localized("notifications.kind.news_footer"))
            }

            Section {
                toggle("notifications.quiet.toggle", \.quietHours.isEnabled)
                if preferences.quietHours.isEnabled {
                    timePicker("notifications.quiet.start", \.quietHours.startMinute)
                    timePicker("notifications.quiet.end", \.quietHours.endMinute)
                }
            } footer: {
                Text(languageManager.localized("notifications.quiet.footer"))
            }

            Section {
                Picker(languageManager.localized("notifications.limit"), selection: binding(\.maxPerDay)) {
                    ForEach(NotificationPreferences.maxPerDayRange, id: \.self) { Text($0, format: .number).tag($0) }
                }
            } footer: {
                Text(languageManager.localized("notifications.limit_footer"))
            }

            Section {
                toggle("notifications.titles", \.showsTitles)
            } footer: {
                Text(languageManager.localized("notifications.titles_footer"))
            }

            Section {
                LabeledContent(
                    languageManager.localized("reminders.active_count"),
                    value: reminderService.reminders.count.formatted()
                )
            }
        }
        .navigationTitle(languageManager.localized("settings.notifications"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { notificationManager.checkAuthorizationStatus() }
        .onChange(of: scenePhase) { _, phase in
            // Back from the Settings app: the permission may have changed.
            if phase == .active { notificationManager.checkAuthorizationStatus() }
        }
        .notificationErrorAlert($error)
    }

    @ViewBuilder
    private var permissionSection: some View {
        switch notificationManager.authorizationStatus {
        case .denied:
            Section {
                Button {
                    NotificationManager.openSystemSettings()
                } label: {
                    Label(languageManager.localized("reminders.open_settings"), systemImage: "gear")
                }
            } footer: {
                Text(languageManager.localized("reminders.permission_footer"))
            }
        case .notDetermined:
            Section {
                Button {
                    notificationManager.requestAuthorization()
                } label: {
                    Label(languageManager.localized("primer.notifications.allow"), systemImage: "bell.badge")
                }
            } footer: {
                Text(languageManager.localized("primer.notifications.subtitle"))
            }
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var dailyReviewRows: some View {
        Toggle(isOn: Binding(
            get: { reminderService.dailyReviewPreference.isEnabled },
            set: { saveDailyReview(isEnabled: $0, time: reminderService.dailyReviewTime()) }
        )) {
            rowLabel("notifications.kind.daily", detail: "notifications.kind.daily_detail")
        }
        if reminderService.dailyReviewPreference.isEnabled {
            DatePicker(
                languageManager.localized("review.daily.time"),
                selection: Binding(
                    get: { reminderService.dailyReviewTime() },
                    set: { saveDailyReview(isEnabled: true, time: $0) }
                ),
                displayedComponents: .hourAndMinute
            )
        }
    }

    // MARK: - Rows

    private func rowLabel(_ key: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(languageManager.localized(key))
            if let detail {
                Text(languageManager.localized(detail))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func toggle(
        _ key: String,
        detail: String? = nil,
        _ field: WritableKeyPath<NotificationPreferences, Bool>
    ) -> some View {
        Toggle(isOn: binding(field)) { rowLabel(key, detail: detail) }
            .accessibilityIdentifier(key)
    }

    private func timePicker(_ key: String, _ field: WritableKeyPath<NotificationPreferences, Int>) -> some View {
        let minute = binding(field)
        return DatePicker(
            languageManager.localized(key),
            selection: Binding(
                get: {
                    Calendar.current.date(
                        bySettingHour: minute.wrappedValue / 60,
                        minute: minute.wrappedValue % 60,
                        second: 0,
                        of: Date()
                    ) ?? Date()
                },
                set: { minute.wrappedValue = QuietHours.minuteOfDay($0) }
            ),
            displayedComponents: .hourAndMinute
        )
    }

    // MARK: - Saving

    private func binding<Value>(_ field: WritableKeyPath<NotificationPreferences, Value>) -> Binding<Value> {
        Binding(
            get: { reminderService.preferences[keyPath: field] },
            set: { newValue in
                save {
                    var updated = reminderService.preferences
                    updated[keyPath: field] = newValue
                    try await reminderService.updatePreferences(updated)
                }
            }
        )
    }

    private func saveDailyReview(isEnabled: Bool, time: Date) {
        save { try await reminderService.updateDailyReview(isEnabled: isEnabled, time: time) }
    }

    private func save(_ operation: @escaping () async throws -> Void) {
        // One after another, so quick changes in a row are all kept.
        let previous = saveTask
        saveTask = Task {
            await previous?.value
            do {
                try await operation()
            } catch {
                self.error = error
            }
        }
    }
}

private extension View {
    /// Shows a notification error; when permission is missing, offers the way to turn it on.
    func notificationErrorAlert(_ error: Binding<Error?>) -> some View {
        let language = LanguageManager.shared
        var needsPermission = false
        if case .notificationsDenied? = error.wrappedValue as? ReminderServiceError { needsPermission = true }
        return alert(
            language.localized(needsPermission ? "notifications.denied.title" : "common.error"),
            isPresented: Binding(get: { error.wrappedValue != nil }, set: { if !$0 { error.wrappedValue = nil } })
        ) {
            if needsPermission {
                Button(language.localized("reminders.open_settings")) { NotificationManager.openSystemSettings() }
                Button(language.localized("primer.notifications.later"), role: .cancel) {}
            } else {
                Button(language.localized("common.ok"), role: .cancel) {}
            }
        } message: {
            Text(error.wrappedValue?.localizedDescription ?? "")
        }
    }
}

struct BookmarkReminderSheet: View {
    let bookmarkID: UUID

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var languageManager = LanguageManager.shared
    @StateObject private var reminderService = ReminderService.shared
    @State private var customDate = Date().addingTimeInterval(3_600)
    @State private var isSaving = false
    @State private var error: Error?

    var body: some View {
        NavigationStack {
            List {
                if let currentDate = reminderService.reminderDate(for: bookmarkID) {
                    Section {
                        LabeledContent(
                            languageManager.localized("reminders.current"),
                            value: currentDate.formatted(date: .abbreviated, time: .shortened)
                        )

                        Button(role: .destructive) {
                            reminderService.cancelBookmarkReminder(bookmarkID: bookmarkID)
                            dismiss()
                        } label: {
                            Label(languageManager.localized("reminders.cancel"), systemImage: "bell.slash")
                        }
                    }
                }

                Section(languageManager.localized("reminders.quick")) {
                    presetButton("reminders.tomorrow", icon: "sunrise", date: tomorrowMorning())
                    presetButton("reminders.weekend", icon: "calendar", date: nextWeekendMorning())
                    presetButton("reminders.next_week", icon: "calendar.badge.clock", date: nextWeekMorning())
                }

                Section(languageManager.localized("reminders.custom")) {
                    DatePicker(
                        languageManager.localized("reminders.date"),
                        selection: $customDate,
                        in: Date().addingTimeInterval(60)...,
                        displayedComponents: [.date, .hourAndMinute]
                    )

                    Button {
                        schedule(at: customDate)
                    } label: {
                        Label(languageManager.localized("reminders.schedule"), systemImage: "bell.badge")
                    }
                    .disabled(isSaving)
                }
            }
            .navigationTitle(languageManager.localized("reminders.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(languageManager.localized("common.cancel")) { dismiss() }
                }
            }
            .overlay {
                if isSaving { ProgressView() }
            }
            .notificationErrorAlert($error)
        }
    }

    private func presetButton(_ key: String, icon: String, date: Date) -> some View {
        Button { schedule(at: date) } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(languageManager.localized(key))
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: icon)
            }
        }
        .disabled(isSaving)
    }

    private func schedule(at date: Date) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do {
                try await reminderService.scheduleBookmarkReminder(bookmarkID: bookmarkID, at: date)
                dismiss()
            } catch {
                self.error = error
                isSaving = false
            }
        }
    }

    private func tomorrowMorning() -> Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86_400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func nextWeekendMorning() -> Date {
        let calendar = Calendar.current
        let todayWeekday = calendar.component(.weekday, from: Date())
        var daysUntilSaturday = (7 - todayWeekday + 7) % 7
        if daysUntilSaturday == 0 { daysUntilSaturday = 7 }
        let saturday = calendar.date(byAdding: .day, value: daysUntilSaturday, to: Date()) ?? Date().addingTimeInterval(604_800)
        return calendar.date(bySettingHour: 10, minute: 0, second: 0, of: saturday) ?? saturday
    }

    private func nextWeekMorning() -> Date {
        let calendar = Calendar.current
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: Date()) ?? Date().addingTimeInterval(604_800)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: nextWeek) ?? nextWeek
    }
}

struct DailyReviewView: View {
    @Bindable var viewModel: HomeViewModel
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var languageManager = LanguageManager.shared

    private var reviewBookmarks: [Bookmark] {
        let candidates = viewModel.bookmarks.map {
            DailyReviewSelector.Candidate(id: $0.id, createdAt: $0.createdAt, isRead: $0.isRead)
        }
        let selectedIDs = Set(DailyReviewSelector.select(from: candidates))
        return viewModel.bookmarks
            .filter { selectedIDs.contains($0.id) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    var body: some View {
        NavigationStack {
            Group {
                if reviewBookmarks.isEmpty {
                    ContentUnavailableView(
                        languageManager.localized("review.empty.title"),
                        systemImage: "checkmark.circle",
                        description: Text(languageManager.localized("review.empty.subtitle"))
                    )
                } else {
                    List(reviewBookmarks) { bookmark in
                        NavigationLink {
                            BookmarkDetailView(bookmark: bookmark, viewModel: viewModel)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(bookmark.title)
                                    .font(.headline)
                                    .lineLimit(2)
                                Text(bookmark.createdAt, style: .date)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 4)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button {
                                viewModel.toggleRead(bookmark)
                            } label: {
                                Label(languageManager.localized("review.mark_read"), systemImage: "checkmark")
                            }
                            .tint(.green)
                        }
                    }
                }
            }
            .onChange(of: reviewBookmarks.isEmpty) { _, isEmpty in
                // Everything read: a natural finish. The request waits until this sheet is closed.
                if isEmpty { ReviewManager.shared.record(.readingListCleared) }
            }
            .navigationTitle(languageManager.localized("review.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(languageManager.localized("common.done")) { dismiss() }
                }
            }
        }
    }
}
