//
//  AuthError.swift
//  Social Bookmark
//
//  Created by Ünal Köseoğlu on 15.12.2025.
//

import Foundation

/// Auth işlemlerinde oluşabilecek hatalar
enum AuthError: LocalizedError, Equatable {
    case notAuthenticated
    case sessionExpired
    case notAnonymous
    case signUpFailed
    case appleSignInFailed(String)
    case nonceGenerationFailed
    case invalidCredentials
    case emailNotConfirmed
    case userAlreadyExists
    case weakPassword
    case invalidEmail
    case rateLimited
    case userNotFound
    case networkError
    case unknown(String)
    
    // MARK: - LocalizedError
    
    var errorDescription: String? {
        let base = LanguageManager.shared.localized(localizationKey)
        switch self {
        case .appleSignInFailed(let reason):
            // Reason may itself be a localization key or a short diagnostic code.
            if reason.hasPrefix("auth.error.") {
                return LanguageManager.shared.localized(reason)
            }
            return reason.isEmpty ? base : "\(base) (\(reason))"
        case .unknown(let message):
            return message.isEmpty ? base : message
        default:
            return base
        }
    }
    
    // MARK: - Localization Key
    
    var localizationKey: String {
        switch self {
        case .notAuthenticated:
            return "auth.error.not_authenticated"
        case .sessionExpired:
            return "auth.error.session_expired"
        case .notAnonymous:
            return "auth.error.not_anonymous"
        case .signUpFailed:
            return "auth.error.sign_up_failed"
        case .appleSignInFailed:
            return "auth.error.apple_sign_in_failed"
        case .nonceGenerationFailed:
            return "auth.error.nonce_generation"
        case .invalidCredentials:
            return "auth.error.invalid_credentials"
        case .emailNotConfirmed:
            return "auth.error.email_not_confirmed"
        case .userAlreadyExists:
            return "auth.error.user_already_exists"
        case .weakPassword:
            return "auth.error.weak_password"
        case .invalidEmail:
            return "auth.error.invalid_email"
        case .rateLimited:
            return "auth.error.rate_limit"
        case .userNotFound:
            return "auth.error.user_not_found"
        case .networkError:
            return "auth.error.network"
        case .unknown:
            return "auth.error.unknown"
        }
    }
    
    // MARK: - Equatable
    
    static func == (lhs: AuthError, rhs: AuthError) -> Bool {
        lhs.localizationKey == rhs.localizationKey
    }
}
