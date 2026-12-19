import Foundation
import Combine
import SwiftUI
import OSLog

enum NetworkError: LocalizedError {
    case invalidURL
    case noData
    case decodingError
    case serverError(String)
    case unauthorized
    case forbidden
    case unexpectedStatusCode(Int)
    
    var errorDescription: String? {
        switch self {
        case .invalidURL: return String(localized: "network.error.invalid_url")
        case .noData: return String(localized: "network.error.no_data")
        case .decodingError: return String(localized: "network.error.decoding_error")
        case .serverError(let msg): return msg
        case .unauthorized: return String(localized: "network.error.unauthorized")
        case .forbidden: return String(localized: "network.error.forbidden")
        case .unexpectedStatusCode(let code): return String(localized: "network.error.unexpected_status_code \(Int64(code))")
        }
    }
}

extension Notification.Name {
    /// Posted (on the main thread) when the server rejects the stored token with 401.
    static let authSessionExpired = Notification.Name("authSessionExpired")
}

final class NetworkManager {
    static let shared = NetworkManager()
    
    private let session: URLSession
    private let decoder: JSONDecoder
    private let onProForbidden: @Sendable () async -> Void
    private let defaults: UserDefaults
    private let tokenProvider: @Sendable () -> String?

    private let sessionExpiredLock = NSLock()
    private var lastSessionExpiredNotice: Date?
    private var sessionVerificationTask: Task<Bool, Never>?
    private static let sessionExpiredNoticeInterval: TimeInterval = 600
    
    convenience private init() {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        self.init(
            session: URLSession(configuration: configuration),
            onProForbidden: {
                await SubscriptionManager.shared.refreshCustomerInfoIfConfigured()
            }
        )
    }

    init(
        session: URLSession,
        onProForbidden: @escaping @Sendable () async -> Void = {
            await SubscriptionManager.shared.refreshCustomerInfoIfConfigured()
        },
        defaults: UserDefaults = UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard,
        tokenProvider: @escaping @Sendable () -> String? = { AuthTokenStore.token }
    ) {
        self.session = session
        self.onProForbidden = onProForbidden
        self.defaults = defaults
        self.tokenProvider = tokenProvider

        self.decoder = JSONDecoder()
        self.decoder.keyDecodingStrategy = .useDefaultKeys
        self.decoder.dateDecodingStrategy = .iso8601
    }
    
    func request<T: Decodable>(
        endpoint: String,
        method: String = "GET",
        queryParameters: [String: String]? = nil,
        body: Data? = nil,
        headers: [String: String] = [:]
    ) async throws -> T {
        let urlString = APIConstants.baseURLString + endpoint
        
        guard var components = URLComponents(string: urlString) else {
            throw NetworkError.invalidURL
        }
        
        if let queryParameters = queryParameters {
            components.queryItems = queryParameters.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        
        guard let url = components.url else {
            throw NetworkError.invalidURL
        }
        
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        
        // Default headers
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        
        // Auth token
        let tokenValue = tokenProvider()
        let sentToken = tokenValue != nil
        if let token = tokenValue {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        // Custom headers
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        
        Logger.network.debug("🌐 [Network] \(method) \(url.absoluteString)")
        
        let startTime = Date()
        
        do {
            let (data, response) = try await session.data(for: request)
            
            #if DEBUG
            NetworkLogger.shared.log(
                url: url.absoluteString,
                method: method,
                requestHeaders: request.allHTTPHeaderFields,
                requestBody: request.httpBody,
                response: response,
                responseBody: data,
                error: nil,
                duration: Date().timeIntervalSince(startTime)
            )
            #endif
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw NetworkError.serverError("Geçersiz yanıt")
            }
            
            switch httpResponse.statusCode {
            case 200...299:
                if T.self is EmptyResponse.Type {
                    guard let emptyResponse = EmptyResponse() as? T else {
                        throw NetworkError.decodingError
                    }
                    return emptyResponse
                }
                do {
                    return try decoder.decode(T.self, from: data)
                } catch {
                    Logger.network.error("❌ [Network] Decoding Error: \(error)")
                    throw NetworkError.decodingError
                }
            case 401:
                reportSessionExpired(
                    sentToken: sentToken,
                    token: tokenValue,
                    skipVerification: method == "GET" && endpoint == APIConstants.Endpoints.profile
                )
                throw NetworkError.unauthorized
            case 403:
                await onProForbidden()
                if let limitError = Self.planLimitError(from: data) { throw limitError }
                if let codedError = Self.podcastForbiddenError(from: data), codedError.code == "trial_used" {
                    throw codedError
                }
                throw NetworkError.forbidden
            default:
                if let serverError = try? JSONDecoder().decode(ServerErrorResponse.self, from: data) {
                    throw NetworkError.serverError(serverError.message)
                }
                throw NetworkError.unexpectedStatusCode(httpResponse.statusCode)
            }
        } catch {
            #if DEBUG
            NetworkLogger.shared.log(
                url: url.absoluteString,
                method: method,
                requestHeaders: request.allHTTPHeaderFields,
                requestBody: request.httpBody,
                response: nil,
                responseBody: nil,
                error: error,
                duration: Date().timeIntervalSince(startTime)
            )
            #endif
            throw error
        }
    }
    
    struct FileUpload {
        let data: Data
        let fileName: String
        let mimeType: String
        let fieldName: String
    }

    func upload<T: Decodable>(
        endpoint: String,
        files: [FileUpload] = [],
        additionalFields: [String: String] = [:]
    ) async throws -> T {
        guard let url = URL(string: APIConstants.baseURLString + endpoint) else {
            throw NetworkError.invalidURL
        }
        
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        
        let tokenValue = tokenProvider()
        let sentToken = tokenValue != nil
        if let token = tokenValue {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        
        let body = NSMutableData()
        
        for (key, value) in additionalFields {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(key)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }
        
        for file in files {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(file.fieldName)\"; filename=\"\(file.fileName)\"\r\n".utf8))
            body.append(Data("Content-Type: \(file.mimeType)\r\n\r\n".utf8))
            body.append(file.data)
            body.append(Data("\r\n".utf8))
        }
        
        body.append(Data("--\(boundary)--\r\n".utf8))
        request.httpBody = body as Data
        
        let totalSize = files.reduce(0) { $0 + $1.data.count }
        let startTime = Date()
        
        Logger.network.info("🌐 [Network] MULTIPART UPLOAD \(url.absoluteString) (\(totalSize / 1024) KB, \(files.count) files)")
        
        do {
            let (data, response) = try await session.data(for: request)
            
            #if DEBUG
            NetworkLogger.shared.log(
                url: url.absoluteString,
                method: "POST",
                requestHeaders: request.allHTTPHeaderFields,
                requestBody: nil, // Don't log full multipart body to save memory
                response: response,
                responseBody: data,
                error: nil,
                duration: Date().timeIntervalSince(startTime)
            )
            #endif
            
            guard let httpResponse = response as? HTTPURLResponse else {
                throw NetworkError.serverError("Geçersiz yanıt")
            }
            
            switch httpResponse.statusCode {
            case 200...299:
                if let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
                   contentType.contains("text/html") {
                    throw NetworkError.unexpectedStatusCode(httpResponse.statusCode)
                }
                do {
                    return try decoder.decode(T.self, from: data)
                } catch {
                    Logger.network.error("❌ [Network] Upload Decoding Error: \(error)")
                    throw NetworkError.decodingError
                }
            case 401:
                reportSessionExpired(sentToken: sentToken, token: tokenValue, skipVerification: false)
                throw NetworkError.unauthorized
            case 403:
                await onProForbidden()
                if let limitError = Self.planLimitError(from: data) {
                    throw limitError
                }
                if let serverError = try? JSONDecoder().decode(ServerErrorResponse.self, from: data),
                   !serverError.message.isEmpty {
                    throw NetworkError.serverError(serverError.message)
                }
                throw NetworkError.unexpectedStatusCode(httpResponse.statusCode)
            case 300...399:
                throw NetworkError.unexpectedStatusCode(httpResponse.statusCode)
            default:
                if let serverError = try? JSONDecoder().decode(ServerErrorResponse.self, from: data),
                   !serverError.message.isEmpty {
                    throw NetworkError.serverError(serverError.message)
                }
                throw NetworkError.unexpectedStatusCode(httpResponse.statusCode)
            }
        } catch {
            #if DEBUG
            NetworkLogger.shared.log(
                url: url.absoluteString,
                method: "POST",
                requestHeaders: request.allHTTPHeaderFields,
                requestBody: nil,
                response: nil,
                responseBody: nil,
                error: error,
                duration: Date().timeIntervalSince(startTime)
            )
            #endif
            throw error
        }
    }
}

extension NetworkManager {
    /// A single 401 on a non-profile endpoint can be a transient proxy/upload glitch rather than a
    /// revoked token. Verify `GET /profile` once with the same token before announcing expiration,
    /// sharing one in-flight verification across concurrent 401s.
    fileprivate func reportSessionExpired(sentToken: Bool, token: String?, skipVerification: Bool) {
        guard sentToken, let token else { return }

        if defaults.bool(forKey: APIConstants.Keys.sessionIsAnonymous) {
            Logger.network.info("🔒 [Network] Server rejected anonymous token (401); skipping sign-in prompt")
            return
        }

        if skipVerification {
            postSessionExpiredIfAllowed()
            return
        }

        sessionExpiredLock.lock()
        if let last = lastSessionExpiredNotice,
           Date().timeIntervalSince(last) <= Self.sessionExpiredNoticeInterval {
            sessionExpiredLock.unlock()
            return
        }
        if sessionVerificationTask != nil {
            sessionExpiredLock.unlock()
            return
        }
        let verificationTask = Task<Bool, Never> { [session] in
            guard let url = URL(string: APIConstants.baseURLString + APIConstants.Endpoints.profile) else {
                return false
            }
            var verifyRequest = URLRequest(url: url)
            verifyRequest.httpMethod = "GET"
            verifyRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            verifyRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            do {
                let (_, response) = try await session.data(for: verifyRequest)
                guard let httpResponse = response as? HTTPURLResponse else { return false }
                return httpResponse.statusCode == 401
            } catch {
                return false
            }
        }
        sessionVerificationTask = verificationTask
        sessionExpiredLock.unlock()

        Task { [weak self] in
            let isExpired = await verificationTask.value
            guard let self else { return }
            self.sessionExpiredLock.lock()
            self.sessionVerificationTask = nil
            self.sessionExpiredLock.unlock()

            if isExpired {
                self.postSessionExpiredIfAllowed()
            } else {
                Logger.network.info("🔒 [Network] Ignoring isolated 401 because profile check did not return 401")
            }
        }
    }

    private func postSessionExpiredIfAllowed() {
        sessionExpiredLock.lock()
        let now = Date()
        let shouldNotify = lastSessionExpiredNotice.map {
            now.timeIntervalSince($0) > Self.sessionExpiredNoticeInterval
        } ?? true
        if shouldNotify { lastSessionExpiredNotice = now }
        sessionExpiredLock.unlock()

        guard shouldNotify else { return }
        Logger.network.warning("🔒 [Network] Server rejected the stored token (401)")
        Task { @MainActor in
            NotificationCenter.default.post(name: .authSessionExpired, object: nil)
        }
    }
}

extension NetworkManager {
    /// The server answers 403 with `{"code": "plan_limit_reached", "limit": "bookmarks" | "categories"}`
    /// when a free account would exceed its plan (see API_DOCS.md). Mapped to the same error the
    /// app's own limit checks use, so the existing upgrade messaging applies.
    static func planLimitError(from data: Data) -> UsageLimitError? {
        guard let response = try? JSONDecoder().decode(ServerErrorResponse.self, from: data),
              response.code == "plan_limit_reached" else { return nil }
        switch response.limit {
        case "categories": return .categoryLimitReached
        case "bookmarks": return .bookmarkLimitReached
        default: return .proFeatureRequired
        }
    }

    static func podcastForbiddenError(from data: Data) -> ServerForbiddenError? {
        guard let response = try? JSONDecoder().decode(ServerErrorResponse.self, from: data),
              let code = response.code?.trimmingCharacters(in: .whitespacesAndNewlines),
              !code.isEmpty else { return nil }
        return ServerForbiddenError(
            code: code,
            message: response.message.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }
}

struct ServerForbiddenError: LocalizedError, Equatable, Sendable {
    let code: String
    let message: String

    var errorDescription: String? {
        message.isEmpty ? NetworkError.forbidden.errorDescription : message
    }
}

struct ServerErrorResponse: Decodable {
    let message: String
    /// Machine-readable error code, e.g. `plan_limit_reached`.
    let code: String?
    /// For `plan_limit_reached`: which limit was hit (`bookmarks` or `categories`).
    let limit: String?

    private enum CodingKeys: String, CodingKey {
        case message, code, limit
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent(String.self, forKey: .message) ?? ""
        code = try container.decodeIfPresent(String.self, forKey: .code)
        limit = try container.decodeIfPresent(String.self, forKey: .limit)
    }
}

// MARK: - Network Logger

/// Represents a single network request log
struct NetworkLog: Identifiable, Sendable {
    let id: UUID
    let url: String
    let method: String
    let requestHeaders: [String: String]?
    let requestBody: String?
    let statusCode: Int?
    let responseHeaders: [String: String]?
    let responseBody: String?
    let error: String?
    let duration: TimeInterval
    let date: Date
    
    var statusColor: Color {
        if let code = statusCode {
            switch code {
            case 200...299: return .green
            case 300...399: return .yellow
            case 400...599: return .red
            default: return .gray
            }
        }
        return error != nil ? .red : .gray
    }
}

/// Singleton logger to store network requests
actor NetworkLogger {
    static let shared = NetworkLogger()
    
    private(set) var logs: [NetworkLog] = []
    
    private init() {}
    
    nonisolated func log(
        url: String,
        method: String,
        requestHeaders: [String: String]?,
        requestBody: Data?,
        response: URLResponse?,
        responseBody: Data?,
        error: Error?,
        duration: TimeInterval
    ) {
        #if DEBUG
        Task {
            await addLog(
                url: url,
                method: method,
                requestHeaders: requestHeaders,
                requestBody: requestBody,
                response: response,
                responseBody: responseBody,
                error: error,
                duration: duration
            )
        }
        #endif
    }

    #if DEBUG
    private func addLog(
        url: String,
        method: String,
        requestHeaders: [String: String]?,
        requestBody: Data?,
        response: URLResponse?,
        responseBody: Data?,
        error: Error?,
        duration: TimeInterval
    ) {
        let statusCode = (response as? HTTPURLResponse)?.statusCode
        let responseHeaders = (response as? HTTPURLResponse)?.allHeaderFields as? [String: String]
        
        let newLog = NetworkLog(
            id: UUID(),
            url: NetworkLogRedactor.redactURL(url),
            method: method,
            requestHeaders: NetworkLogRedactor.redactHeaders(requestHeaders),
            requestBody: NetworkLogRedactor.redactBody(requestBody),
            statusCode: statusCode,
            responseHeaders: NetworkLogRedactor.redactHeaders(responseHeaders),
            responseBody: NetworkLogRedactor.redactBody(responseBody),
            error: error?.localizedDescription,
            duration: duration,
            date: Date()
        )
        
        logs.insert(newLog, at: 0)
        
        // Limit logs to keep memory sane
        if logs.count > 50 {
            logs.removeLast()
        }
    }
    #endif
    
    func clear() {
        logs.removeAll()
    }
    
    func getLogs() -> [NetworkLog] {
        return logs
    }
}

#if DEBUG
enum NetworkLogRedactor {
    private static let sensitiveHeaderNames: Set<String> = [
        "authorization", "cookie", "set-cookie", "proxy-authorization", "x-api-key"
    ]

    private static let sensitiveBodyKeys: Set<String> = [
        "access_token", "api_key", "authorization", "client_secret", "code",
        "id_token", "nonce", "password", "refresh_token", "token"
    ]

    private static let maximumBodyBytes = 16_384
    private static let redactedValue = "<redacted>"

    static func redactHeaders(_ headers: [String: String]?) -> [String: String]? {
        guard let headers else { return nil }
        return headers.reduce(into: [:]) { result, item in
            result[item.key] = sensitiveHeaderNames.contains(item.key.lowercased())
                ? redactedValue
                : item.value
        }
    }

    static func redactURL(_ value: String) -> String {
        guard var components = URLComponents(string: value),
              let queryItems = components.queryItems else {
            return value
        }

        components.queryItems = queryItems.map { item in
            isSensitiveKey(item.name)
                ? URLQueryItem(name: item.name, value: redactedValue)
                : item
        }
        return components.string ?? value
    }

    static func redactBody(_ data: Data?) -> String? {
        guard let data else { return nil }
        guard data.count <= maximumBodyBytes else {
            return "<body omitted: \(data.count) bytes>"
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) else {
            return "<non-JSON body omitted: \(data.count) bytes>"
        }

        let redactedObject = redactJSON(object)
        guard JSONSerialization.isValidJSONObject(redactedObject),
              let redactedData = try? JSONSerialization.data(
                withJSONObject: redactedObject,
                options: [.prettyPrinted, .sortedKeys]
              ) else {
            return "<body omitted: \(data.count) bytes>"
        }
        return String(data: redactedData, encoding: .utf8)
    }

    private static func redactJSON(_ value: Any) -> Any {
        if let dictionary = value as? [String: Any] {
            return dictionary.reduce(into: [String: Any]()) { result, item in
                result[item.key] = isSensitiveKey(item.key)
                    ? redactedValue
                    : redactJSON(item.value)
            }
        }
        if let array = value as? [Any] {
            return array.map(redactJSON)
        }
        return value
    }

    private static func isSensitiveKey(_ key: String) -> Bool {
        let normalized = key.lowercased().replacingOccurrences(of: "-", with: "_")
        return sensitiveBodyKeys.contains(normalized)
    }
}
#endif
