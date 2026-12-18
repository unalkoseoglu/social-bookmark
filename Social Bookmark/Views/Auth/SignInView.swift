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
        VStack(spacing: 32) {
            Spacer()
            SignInHeader()
            Spacer()
            SignInButtons(sessionStore: sessionStore, onCompletion: handleAppleSignIn)
            footerSection
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var paywallSignInContent: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ScrollView {
                    VStack(spacing: dynamicTypeSize.isAccessibilitySize ? 16 : 12) {
                        PaywallHeroHeader(reason: paywallReason)
                        PaywallHeadlineSection(
                            reason: paywallReason,
                            customSubtitle: customSubtitle
                        )
                        PaywallBenefitsSection(
                            benefits: PaywallViewModel.orderedBenefits(for: paywallReason)
                        )
                    }
                    .padding(.top, 44)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }

            paywallSignInBottomSection
        }
        .background(Color(.systemBackground))
        .overlay(alignment: .topTrailing) {
            PaywallCloseButton(isDisabled: isSigningIn) {
                dismiss()
            }
            .padding(.top, 12)
            .padding(.trailing, 14)
        }
        .interactiveDismissDisabled(isSigningIn)
    }

    private var paywallSignInBottomSection: some View {
        VStack(spacing: 10) {
            Text(languageManager.localized("paywall.signin_prompt"))
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            SignInButtons(
                sessionStore: sessionStore,
                horizontalPadding: 0,
                cornerRadius: 14,
                onCompletion: handleAppleSignIn
            )

            legalLinksFooter
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 12)
        .background(Color(.systemBackground))
    }

    private var legalLinksFooter: some View {
        VStack(spacing: 6) {
            Text(languageManager.localized("auth.terms_notice"))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Link(languageManager.localized("paywall.legal.terms"), destination: APIConstants.Legal.termsOfUseURL)
                Text("·")
                    .accessibilityHidden(true)
                Link(languageManager.localized("paywall.legal.privacy"), destination: APIConstants.Legal.privacyPolicyURL)
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Subviews

struct SignInHeader: View {
    @ObservedObject private var languageManager = LanguageManager.shared

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 60))
                .foregroundStyle(.blue)
            Text(languageManager.localized("auth.welcome_title"))
                .font(.title)
                .fontWeight(.bold)
            Text(languageManager.localized("auth.welcome_subtitle"))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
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
