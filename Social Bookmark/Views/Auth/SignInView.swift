//
//  SignInView.swift
//  Social Bookmark
//
//  Created by Ünal Köseoğlu on 15.12.2025.
//

import SwiftUI
import OSLog
import AuthenticationServices

struct SignInView: View {
    @EnvironmentObject private var sessionStore: SessionStore
    @ObservedObject private var languageManager = LanguageManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var showingError = false
    @State private var isSigningIn = false

    var isPresented: Bool = false
    var isFromPaywall: Bool = false
    var paywallReason: PaywallReason = .general
    var customSubtitle: String? = nil

    var body: some View {
        Group {
            if isFromPaywall {
                paywallSignInContent
            } else {
                NavigationStack {
                    mainStack
                        .modifier(SignInToolbarModifier(isPresented: isPresented, dismiss: dismiss))
                }
            }
        }
        .modifier(SignInLoadingModifier(isLoading: isSigningIn))
        .modifier(SignInAlertModifier(showingError: $showingError, error: sessionStore.error, sessionStore: sessionStore))
        .modifier(SignInLogicModifier(
            isPresented: isPresented,
            isFromPaywall: isFromPaywall,
            sessionStore: sessionStore,
            dismiss: dismiss,
            showingError: $showingError
        ))
    }

    private var mainStack: some View {
        VStack(spacing: 24) {
            Spacer()
            SignInHeader()
            Spacer()
            SignInButtons(sessionStore: sessionStore, cornerRadius: 16, onCompletion: handleAppleSignIn)
            footerSection
        }
        .frame(maxWidth: .infinity)
        .background(PaywallPalette.background.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var paywallSignInContent: some View {
        VStack(spacing: 0) {
            PaywallScrollArea {
                VStack(spacing: dynamicTypeSize.isAccessibilitySize ? 20 : 16) {
                    PaywallHeroHeader(reason: paywallReason)
                    PaywallHeadlineSection(
                        reason: paywallReason,
                        customSubtitle: customSubtitle
                    )
                    PaywallBenefitsSection(
                        benefits: PaywallViewModel.orderedBenefits(for: paywallReason)
                    )
                }
                .padding(.top, 52)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }

            paywallSignInBottomSection
        }
        .background(PaywallPalette.background.ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            PaywallCloseButton(isDisabled: isSigningIn) {
                dismiss()
            }
            .padding(.top, 12)
            .padding(.trailing, 14)
        }
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(isSigningIn)
    }

    private var paywallSignInBottomSection: some View {
        VStack(spacing: 12) {
            Text(languageManager.localized("paywall.signin_prompt"))
                .font(.footnote.weight(.medium))
                .foregroundStyle(PaywallPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            SignInButtons(
                sessionStore: sessionStore,
                horizontalPadding: 0,
                cornerRadius: 16,
                onCompletion: handleAppleSignIn
            )

            legalLinksFooter
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(PaywallPalette.background)
    }

    private var legalLinksFooter: some View {
        VStack(spacing: 6) {
            Text(languageManager.localized("auth.terms_notice"))
                .font(.caption2)
                .foregroundStyle(PaywallPalette.tertiaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Link(languageManager.localized("paywall.legal.terms"), destination: APIConstants.Legal.termsOfUseURL)
                Text("·")
                    .accessibilityHidden(true)
                Link(languageManager.localized("paywall.legal.privacy"), destination: APIConstants.Legal.privacyPolicyURL)
            }
            .font(.caption.weight(.medium))
            .tint(PaywallPalette.secondaryText)
        }
    }
}

// MARK: - Subviews

struct SignInHeader: View {
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 14) {
            Image("logo_light_app_icon")
                .resizable()
                .scaledToFit()
                .padding(18)
                .frame(width: 88, height: 88)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 1)
                )
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            Text(languageManager.localized("auth.signin_title"))
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(languageManager.localized("auth.welcome_subtitle"))
                .font(.body)
                .foregroundStyle(PaywallPalette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
        }
    }
}

struct SignInButtons: View {
    @ObservedObject var sessionStore: SessionStore
    @Environment(\.colorScheme) private var colorScheme
    var horizontalPadding: CGFloat = 24
    var cornerRadius: CGFloat = 12
    let onCompletion: (Result<ASAuthorization, Error>) -> Void

    var body: some View {
        VStack(spacing: 16) {
            SignInWithAppleButton(.signIn) { request in
                sessionStore.configureAppleRequest(request)
            } onCompletion: { result in
                onCompletion(result)
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 50)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .padding(.horizontal, horizontalPadding)
    }
}

// MARK: - Modifiers

struct SignInToolbarModifier: ViewModifier {
    let isPresented: Bool
    let dismiss: DismissAction

    func body(content: Content) -> some View {
        content.toolbar {
            if isPresented {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

struct SignInLoadingModifier: ViewModifier {
    let isLoading: Bool

    func body(content: Content) -> some View {
        content.overlay {
            if isLoading {
                ZStack {
                    Color.black.opacity(0.3).ignoresSafeArea()
                    ProgressView().tint(.white).scaleEffect(1.5)
                }
            }
        }
    }
}

struct SignInAlertModifier: ViewModifier {
    @Binding var showingError: Bool
    let error: AuthError?
    @ObservedObject var sessionStore: SessionStore

    func body(content: Content) -> some View {
        content.alert(
            Text(LanguageManager.shared.localized("auth.error_title")),
            isPresented: $showingError,
            presenting: error
        ) { _ in
            Button(LanguageManager.shared.localized("common.ok")) {
                sessionStore.clearError()
            }
        } message: { error in
            Text(error.errorDescription ?? LanguageManager.shared.localized("auth.error.unknown"))
        }
    }
}

struct SignInLogicModifier: ViewModifier {
    let isPresented: Bool
    let isFromPaywall: Bool
    @ObservedObject var sessionStore: SessionStore
    let dismiss: DismissAction
    @Binding var showingError: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: sessionStore.isAuthenticated) { _, isAuthenticated in
                if isAuthenticated && isPresented && !isFromPaywall {
                    dismiss()
                }
            }
            .onChange(of: sessionStore.error) { _, error in
                if error != nil {
                    showingError = true
                }
            }
    }
}

// MARK: - Logic Extension

extension SignInView {
    private var footerSection: some View {
        legalLinksFooter
            .padding(.horizontal, 32)
            .padding(.bottom, 16)
    }

    private func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            isSigningIn = true
            Task {
                await sessionStore.signInWithApple(credential: authorization)
                isSigningIn = false
            }
        case .failure(let error):
            isSigningIn = false
            sessionStore.handleAppleAuthorizationFailure(error)
        }
    }
}

// MARK: - Previews

#Preview("Sign In") {
    SignInView()
        .environmentObject(SessionStore())
}

#Preview("Sign In - Presented") {
    SignInView(isPresented: true)
        .environmentObject(SessionStore())
}

#Preview("Sign In - From Paywall") {
    SignInView(isPresented: true, isFromPaywall: true, paywallReason: .podcast)
        .environmentObject(SessionStore())
}
