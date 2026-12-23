//
//  NotificationPrimer.swift
//  Social Bookmark
//
//  Explains why notifications help before iOS asks. Shown once, after the
//  person has saved a couple of things (not at first launch). The system
//  prompt only appears if they tap "Turn on notifications".
//

import Combine
import SwiftUI
import UserNotifications

@MainActor
final class NotificationPrimer: ObservableObject {
    static let shared = NotificationPrimer()

    @Published var isPresented = false

    static let minimumSaves = 2
    private static let shownKey = "notification_primer_shown"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasBeenShown: Bool { defaults.bool(forKey: Self.shownKey) }

    nonisolated static func shouldShow(
        alreadyShown: Bool,
        saveCount: Int,
        status: UNAuthorizationStatus
    ) -> Bool {
        !alreadyShown && saveCount >= minimumSaves && status == .notDetermined
    }

    /// After a save made in the app.
    func considerAfterSave() {
        consider(saveCount: ReviewManager.shared.savedCount, delay: 0.9)
    }

    /// When the app comes to the foreground (covers saves from the share sheet).
    func considerOnForeground(bookmarkCount: Int) {
        consider(saveCount: bookmarkCount, delay: 1.2)
    }

    private func consider(saveCount: Int, delay: Double) {
        guard !hasBeenShown, !isPresented, saveCount >= Self.minimumSaves else { return }
        Task { @MainActor in
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard Self.shouldShow(alreadyShown: hasBeenShown, saveCount: saveCount, status: status) else { return }
            try? await Task.sleep(for: .seconds(delay))
            guard !hasBeenShown else { return }
            defaults.set(true, forKey: Self.shownKey)
            isPresented = true
        }
    }

    func accept() {
        isPresented = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            NotificationManager.shared.requestAuthorization()
        }
    }

    func decline() {
        isPresented = false
    }
}

/// A quiet way back for people who refused notifications: offered next to
/// something they are waiting for, at most twice and a month apart.
@MainActor
final class NotificationRecovery {
    static let shared = NotificationRecovery()

    nonisolated static let maxOffers = 2
    nonisolated static let daysBetweenOffers = 30
    private static let offersKey = "notification_recovery_offers"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    nonisolated static func shouldOffer(status: UNAuthorizationStatus, offers: [Date], now: Date) -> Bool {
        guard status == .denied, offers.count < maxOffers else { return false }
        guard let last = offers.max() else { return true }
        return now.timeIntervalSince(last) >= Double(daysBetweenOffers) * 86_400
    }

    /// True when the offer may be shown now; counts it as shown.
    func claimOffer(status: UNAuthorizationStatus, now: Date = Date()) -> Bool {
        let offers = defaults.array(forKey: Self.offersKey) as? [Date] ?? []
        guard Self.shouldOffer(status: status, offers: offers, now: now) else { return false }
        defaults.set(offers + [now], forKey: Self.offersKey)
        return true
    }
}

/// Shows the way back inline, never as a sheet or an alert.
struct NotificationRecoveryCard: View {
    @ObservedObject private var notificationManager = NotificationManager.shared
    @ObservedObject private var languageManager = LanguageManager.shared
    @State private var isVisible = false

    var body: some View {
        Group {
            if isVisible, notificationManager.authorizationStatus == .denied {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "bell.slash")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(languageManager.localized("notifications.recovery.podcast"))
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Button(languageManager.localized("reminders.open_settings")) {
                            NotificationManager.openSystemSettings()
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    Spacer(minLength: 0)
                    Button {
                        isVisible = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 32, minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(languageManager.localized("common.dismiss"))
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .task {
            let status = await notificationManager.refreshAuthorizationStatus()
            isVisible = NotificationRecovery.shared.claimOffer(status: status)
        }
    }
}

struct NotificationPrimerSheet: View {
    @ObservedObject var primer: NotificationPrimer
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 72, height: 72)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .padding(.top, 32)
                .accessibilityHidden(true)

            Text(languageManager.localized("primer.notifications.title"))
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.top, 20)

            Text(languageManager.localized("primer.notifications.subtitle"))
                .font(.callout)
                .foregroundStyle(PaywallPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .padding(.horizontal, 12)

            VStack(alignment: .leading, spacing: 12) {
                row("headphones", "primer.notifications.point_podcast")
                row("book.fill", "primer.notifications.point_reminder")
                row("hand.raised.fill", "primer.notifications.point_quiet")
            }
            .padding(.top, 24)

            Spacer(minLength: 20)

            Button {
                primer.accept()
            } label: {
                Text(languageManager.localized("primer.notifications.allow"))
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .accessibilityIdentifier("primer.notifications.allow")

            Button {
                primer.decline()
            } label: {
                Text(languageManager.localized("primer.notifications.later"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PaywallPalette.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(.top, 4)
            .accessibilityIdentifier("primer.notifications.later")
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PaywallPalette.background.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .presentationDetents([.height(520), .large])
        .presentationDragIndicator(.visible)
    }

    private func row(_ icon: String, _ key: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(PaywallPalette.surface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .accessibilityHidden(true)
            Text(languageManager.localized(key))
                .font(.subheadline)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
