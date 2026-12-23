import Foundation
import CryptoKit
import Combine

/// QR sign-in for the browser extension.
///
/// The extension shows `socialbookmark://pair?id=<pair_id>&k=<P-256 public key, base64url>`.
/// This (signed-in) app approves the session; the extension then receives its own API token.
/// When the user allows it, the E2E key is wrapped for the extension with
/// ECDH(P-256) + HKDF-SHA256 + AES-GCM, so the server never sees it.
/// Server side: `POST /auth/pair/{id}/approve`; extension side: `chrome-extension/lib/pair.js`.
struct BrowserPairingRequest: Identifiable, Equatable {
    /// `pair_id` exactly as in the QR code (also the HKDF salt, so keep its spelling).
    let id: String
    /// Uncompressed P-256 public key (x9.63, 65 bytes) of the extension.
    let extensionPublicKey: Data

    static let hkdfInfo = Data("SocialBookmark-Pair-v1".utf8)

    init?(url: URL) {
        guard url.scheme?.lowercased() == "socialbookmark",
              url.host?.lowercased() == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let id = items.first(where: { $0.name == "id" })?.value,
              UUID(uuidString: id) != nil,
              let k = items.first(where: { $0.name == "k" })?.value,
              let key = Data(base64URLEncoded: k),
              (try? P256.KeyAgreement.PublicKey(x963Representation: key)) != nil
        else { return nil }
        self.id = id
        self.extensionPublicKey = key
    }

    init?(string: String) {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }
}

struct BrowserPairingInfo: Decodable, Equatable {
    let deviceName: String

    private enum CodingKeys: String, CodingKey { case deviceName = "device_name" }
}

enum BrowserPairingError: LocalizedError, Equatable {
    case notSignedIn
    case expired
    case mismatch
    case server(String)

    var errorDescription: String? {
        let lm = LanguageManager.shared
        switch self {
        case .notSignedIn: return lm.localized("browser_pair.error.not_signed_in")
        case .expired: return lm.localized("browser_pair.error.expired")
        case .mismatch: return lm.localized("browser_pair.error.mismatch")
        case .server(let message): return message
        }
    }
}

/// A browser signed in through QR pairing (its own API token on the server).
struct ConnectedBrowser: Decodable, Identifiable, Equatable {
    let id: Int
    let name: String
    let connectedAt: Date?
    let lastUsedAt: Date?

    private enum CodingKeys: String, CodingKey {
        case id, name
        case connectedAt = "connected_at"
        case lastUsedAt = "last_used_at"
    }

    init(id: Int, name: String, connectedAt: Date?, lastUsedAt: Date?) {
        self.id = id
        self.name = name
        self.connectedAt = connectedAt
        self.lastUsedAt = lastUsedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        connectedAt = Self.date(try c.decodeIfPresent(String.self, forKey: .connectedAt))
        lastUsedAt = Self.date(try c.decodeIfPresent(String.self, forKey: .lastUsedAt))
    }

    private static func date(_ value: String?) -> Date? {
        guard let value else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: value) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: value)
    }
}

enum BrowserPairingService {
    /// Browsers currently signed in to this account through QR pairing.
    static func connectedBrowsers() async throws -> [ConnectedBrowser] {
        struct Response: Decodable { let browsers: [ConnectedBrowser] }
        let data = try await send("GET", "/auth/browsers")
        return try JSONDecoder().decode(Response.self, from: data).browsers
    }

    /// Signs the browser out by deleting its token. Already removed counts as success.
    static func removeBrowser(id: Int) async throws {
        do {
            _ = try await send("DELETE", "/auth/browsers/\(id)")
        } catch BrowserPairingError.expired {
            return
        }
    }

    /// Details of the pending session (shown before approving).
    static func fetchInfo(for request: BrowserPairingRequest) async throws -> BrowserPairingInfo {
        let data = try await send("GET", "/auth/pair/\(request.id)")
        return try JSONDecoder().decode(BrowserPairingInfo.self, from: data)
    }

    /// Approves the session. `includeEncryptionKey` sends the E2E key, wrapped for this extension only.
    @MainActor
    static func approve(_ request: BrowserPairingRequest, includeEncryptionKey: Bool) async throws {
        var body: [String: String] = ["extension_public_key": request.extensionPublicKey.base64EncodedString()]

        if includeEncryptionKey, let key = EncryptionService.shared.loadExistingKey() {
            let raw = key.withUnsafeBytes { Data($0) }
            let wrapped = try wrap(raw, for: request)
            body["ios_public_key"] = wrapped.iosPublicKey.base64EncodedString()
            body["encrypted_key"] = wrapped.sealed.base64EncodedString()
        }

        _ = try await send("POST", "/auth/pair/\(request.id)/approve", body: body)
    }

    /// ECDH with a fresh ephemeral key → HKDF-SHA256(salt: pair_id) → AES-GCM. `sealed` is nonce | ciphertext | tag.
    static func wrap(_ secret: Data, for request: BrowserPairingRequest) throws -> (iosPublicKey: Data, sealed: Data) {
        let extensionKey = try P256.KeyAgreement.PublicKey(x963Representation: request.extensionPublicKey)
        let ephemeral = P256.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: extensionKey)
        let wrappingKey = shared.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(request.id.utf8),
            sharedInfo: BrowserPairingRequest.hkdfInfo,
            outputByteCount: 32
        )
        guard let sealed = try AES.GCM.seal(secret, using: wrappingKey).combined else {
            throw BrowserPairingError.server("seal_failed")
        }
        return (ephemeral.publicKey.x963Representation, sealed)
    }

    private static func send(_ method: String, _ path: String, body: [String: String]? = nil) async throws -> Data {
        guard let token = AuthTokenStore.token else { throw BrowserPairingError.notSignedIn }
        guard let url = URL(string: APIConstants.baseURLString + path) else { throw NetworkError.invalidURL }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200...299: return data
        case 401: throw BrowserPairingError.notSignedIn
        case 404, 410: throw BrowserPairingError.expired
        case 409: throw BrowserPairingError.mismatch
        default:
            let message = (try? JSONDecoder().decode(ServerErrorResponse.self, from: data))?.message
            throw BrowserPairingError.server(message?.isEmpty == false ? message! : "HTTP \(status)")
        }
    }
}

/// Opens the approval sheet when the app is launched from a pairing link (e.g. scanned with the Camera app).
@MainActor
final class BrowserPairingCoordinator: ObservableObject {
    static let shared = BrowserPairingCoordinator()
    @Published var pending: BrowserPairingRequest?

    /// Returns true when the URL was a pairing link.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard let request = BrowserPairingRequest(url: url) else { return false }
        pending = request
        return true
    }
}

extension Data {
    /// Decodes base64url (RFC 4648 §5), padding optional.
    init?(base64URLEncoded value: String) {
        var b64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b64.count % 4 != 0 { b64 += "=" }
        self.init(base64Encoded: b64)
    }
}
