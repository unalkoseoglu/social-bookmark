import SwiftUI

/// Shows `SessionStore.error` in an alert and clears it when dismissed.
private struct AuthErrorAlertModifier: ViewModifier {
    @ObservedObject var sessionStore: SessionStore

    func body(content: Content) -> some View {
        content.alert(
            LanguageManager.shared.localized("auth.error_title"),
            isPresented: Binding(
                get: { sessionStore.error != nil },
                set: { if !$0 { sessionStore.clearError() } }
            ),
            presenting: sessionStore.error
        ) { _ in
            Button(LanguageManager.shared.localized("common.ok"), role: .cancel) { }
        } message: { error in
            Text(error.errorDescription ?? LanguageManager.shared.localized("auth.error.unknown"))
        }
    }
}

extension View {
    func authErrorAlert(_ sessionStore: SessionStore) -> some View {
        modifier(AuthErrorAlertModifier(sessionStore: sessionStore))
    }
}
