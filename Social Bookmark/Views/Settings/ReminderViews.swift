import SwiftUI
import UIKit

struct ReminderSettingsView: View {
    @ObservedObject private var languageManager = LanguageManager.shared
    @StateObject private var reminderService = ReminderService.shared
    @StateObject private var notificationManager = NotificationManager.shared
    @State private var selectedTime = Date()
    @State private var isSaving = false
    @State private var errorMessage: String?

    var body: some View {
        Form {
            Section {
                Toggle(
                    languageManager.localized("review.daily.toggle"),
                    isOn: Binding(
                        get: { reminderService.dailyReviewPreference.isEnabled },
                        set: { newValue in save(isEnabled: newValue, time: selectedTime) }
                    )
                )
                .disabled(isSaving)

                DatePicker(
                    languageManager.localized("review.daily.time"),
                    selection: $selectedTime,
                    displayedComponents: .hourAndMinute
                )
                .disabled(!reminderService.dailyReviewPreference.isEnabled || isSaving)
                .onChange(of: selectedTime) { _, newValue in
                    guard reminderService.dailyReviewPreference.isEnabled else { return }
                    save(isEnabled: true, time: newValue)
                }
            } footer: {
                Text(languageManager.localized("review.daily.footer"))
            }

            if !notificationManager.isAuthorized {
                Section {
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Label(languageManager.localized("reminders.open_settings"), systemImage: "gear")
                    }
                } footer: {
                    Text(languageManager.localized("reminders.permission_footer"))
                }
            }

            Section {
                LabeledContent(
                    languageManager.localized("reminders.active_count"),
                    value: "\(reminderService.reminders.count)"
                )
            } footer: {
                Text(languageManager.localized("reminders.privacy_footer"))
            }
        }
        .navigationTitle(languageManager.localized("reminders.title"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if isSaving { ProgressView() }
        }
        .onAppear {
            selectedTime = reminderService.dailyReviewTime()
            notificationManager.checkAuthorizationStatus()
        }
        .alert(languageManager.localized("common.error"), isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button(languageManager.localized("common.ok"), role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func save(isEnabled: Bool, time: Date) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            do {
                try await reminderService.updateDailyReview(isEnabled: isEnabled, time: time)
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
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
    @State private var errorMessage: String?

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
            .alert(languageManager.localized("common.error"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(languageManager.localized("common.ok"), role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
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
                errorMessage = error.localizedDescription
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
