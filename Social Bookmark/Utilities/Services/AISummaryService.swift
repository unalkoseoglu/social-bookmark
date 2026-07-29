//
//  AISummaryService.swift
//  Social Bookmark
//
//  AI özet servisi — iki katmanlı:
//   • OnDeviceAISummarizer  → Apple Foundation Models (iOS 26+). Kısa içerik
//     (tweet/reddit). Ücretsiz, gizli, offline, sıfır API maliyeti.
//   • CloudAISummarizer     → backend üzerinden Claude. Uzun içerik (makale,
//     YouTube, PDF) — backend içeriği çıkarır (readability/transcript) ve özetler.
//  RoutingAISummarizer ikisini birleştirir ve içerik uzunluğuna/URL'ye göre seçer.
//

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Sonuç modeli

struct AISummaryResult {
    let summary: String
    let keyPoints: [String]
    let suggestedTags: [String]
}

// MARK: - Hatalar

enum AISummaryError: LocalizedError {
    case unavailable
    case notEnoughContent
    case quotaExceeded
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return LanguageManager.shared.localized("ai.error.unavailable")
        case .notEnoughContent:
            return LanguageManager.shared.localized("ai.error.too_short")
        case .quotaExceeded:
            return LanguageManager.shared.localized("ai.error.quota")
        case .generationFailed:
            return LanguageManager.shared.localized("ai.error.failed")
        }
    }
}

// MARK: - Protokol

protocol AISummarizer {
    /// Bu sağlayıcı şu an kullanılabilir mi?
    var isAvailable: Bool { get }
    /// Metni (ve varsa kaynağın URL'ini) özetler. Çıktı içerikle aynı dilde üretilir.
    func summarize(text: String, url: String?) async throws -> AISummaryResult
}

// MARK: - Sağlayıcı fabrikası

enum AISummaryProvider {
    /// Cihaz-içi + bulut yönlendiricisini döndürür. Cihaz-içi yoksa yalnızca bulut.
    static func make() -> AISummarizer {
        let cloud = CloudAISummarizer()
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return RoutingAISummarizer(onDevice: OnDeviceAISummarizer(), cloud: cloud)
        }
        #endif
        return cloud
    }

    /// UI, "Özetle" butonunu göstermeden önce erişilebilirliği kontrol eder.
    static var isAvailable: Bool {
        make().isAvailable
    }

    /// Yalnızca cihaz-içi sağlayıcı (otomatik özet için — asla buluta gitmez, sıfır maliyet).
    static func onDeviceOnly() -> AISummarizer? {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let summarizer = OnDeviceAISummarizer()
            return summarizer.isAvailable ? summarizer : nil
        }
        #endif
        return nil
    }
}

// MARK: - Yönlendirici (on-device + cloud)

struct RoutingAISummarizer: AISummarizer {
    let onDevice: AISummarizer
    let cloud: AISummarizer

    /// Cihaz-içi modelin güvenli girdi sınırı (~4096 token bütçesi).
    private let onDeviceMaxChars = 6000
    /// Bu eşiğin altındaki metin + bir URL varsa gerçek içerik URL'nin arkasındadır
    /// → backend çıkarımı için buluta yönlendir.
    private let thinContentThreshold = 400

    var isAvailable: Bool {
        onDevice.isAvailable || cloud.isAvailable
    }

    func summarize(text: String, url: String?) async throws -> AISummaryResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasURL = !(url?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

        let tooLongForOnDevice = trimmed.count > onDeviceMaxChars
        let thinLocalContentWithURL = hasURL && trimmed.count < thinContentThreshold
        let preferCloud = tooLongForOnDevice || thinLocalContentWithURL

        // 1) Bulut tercih ediliyor ve erişilebilir → bulut
        if preferCloud && cloud.isAvailable {
            return try await cloud.summarize(text: trimmed, url: url)
        }

        // 2) Cihaz-içi uygun → cihaz-içi (bedava, gizli). İçerik yetersizse buluta düş.
        if onDevice.isAvailable {
            do {
                return try await onDevice.summarize(text: trimmed, url: url)
            } catch AISummaryError.notEnoughContent where cloud.isAvailable {
                return try await cloud.summarize(text: trimmed, url: url)
            }
        }

        // 3) Son çare: bulut
        if cloud.isAvailable {
            return try await cloud.summarize(text: trimmed, url: url)
        }

        throw AISummaryError.unavailable
    }
}

// MARK: - Bulut sağlayıcı (backend → Claude)

struct CloudAISummarizer: AISummarizer {

    /// Oturum açık mı? (backend çağrısı için token gerekir)
    var isAvailable: Bool {
        let defaults = UserDefaults(suiteName: APIConstants.appGroupId) ?? .standard
        return defaults.string(forKey: APIConstants.Keys.token) != nil
    }

    func summarize(text: String, url: String?) async throws -> AISummaryResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasURL = !(url?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        // Ya yeterli metin ya da çıkarılabilir bir URL olmalı.
        guard trimmed.count >= 40 || hasURL else {
            throw AISummaryError.notEnoughContent
        }
        guard isAvailable else { throw AISummaryError.unavailable }

        let langCode = Locale.current.language.languageCode?.identifier
        let requestBody = CloudSummarizeRequest(
            text: trimmed.isEmpty ? nil : trimmed,
            url: hasURL ? url : nil,
            language: langCode
        )

        let bodyData: Data
        do {
            bodyData = try JSONEncoder().encode(requestBody)
        } catch {
            throw AISummaryError.generationFailed(error.localizedDescription)
        }

        do {
            let response: CloudSummarizeResponse = try await NetworkManager.shared.request(
                endpoint: APIConstants.Endpoints.aiSummarize,
                method: "POST",
                body: bodyData
            )

            let summary = response.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty else {
                throw AISummaryError.generationFailed("empty")
            }

            let keyPoints = (response.keyPoints ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let tags = (response.tags ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }

            return AISummaryResult(
                summary: summary,
                keyPoints: Array(keyPoints.prefix(5)),
                suggestedTags: Array(tags.prefix(5))
            )
        } catch let error as AISummaryError {
            throw error
        } catch let error as NetworkError {
            switch error {
            case .unauthorized:
                throw AISummaryError.unavailable
            case .forbidden:
                // Backend kota/Pro sınırını 403 ile bildirir.
                throw AISummaryError.quotaExceeded
            default:
                throw AISummaryError.generationFailed(error.localizedDescription)
            }
        } catch {
            throw AISummaryError.generationFailed(error.localizedDescription)
        }
    }
}

/// Backend istek gövdesi — sözleşme: { text, url, language }
private struct CloudSummarizeRequest: Encodable {
    let text: String?
    let url: String?
    let language: String?
}

/// Backend yanıtı — sözleşme: { summary, key_points[], tags[] }
private struct CloudSummarizeResponse: Decodable {
    let summary: String
    let keyPoints: [String]?
    let tags: [String]?

    enum CodingKeys: String, CodingKey {
        case summary
        case keyPoints = "key_points"
        case tags
    }
}

// MARK: - Cihaz-içi sağlayıcı (Apple Foundation Models)

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct OnDeviceAISummarizer: AISummarizer {

    /// Cihaz-içi modelin ~4096 token bağlam bütçesi için güvenli girdi sınırı.
    private let maxInputCharacters = 6000

    var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    func summarize(text: String, url: String?) async throws -> AISummaryResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 40 else { throw AISummaryError.notEnoughContent }
        guard isAvailable else { throw AISummaryError.unavailable }

        // Token bütçesi koruması: uzunsa baştan kırp.
        let input = trimmed.count > maxInputCharacters
            ? String(trimmed.prefix(maxInputCharacters))
            : trimmed

        let instructionsText = """
        Sen kaydedilmiş içerikleri özetleyen yardımcı bir asistansın. \
        Verilen metni kısa ve net biçimde özetle. \
        Çıktıyı DAİMA metnin yazıldığı dille aynı dilde üret. \
        Yorum katma, yalnızca içeriğe dayan.
        """

        let promptText = """
        Aşağıdaki içeriği özetle:

        \(input)
        """

        do {
            let session = LanguageModelSession {
                instructionsText
            }
            let response = try await session.respond(
                to: promptText,
                generating: GeneratedSummary.self
            )
            let content = response.content

            let summary = content.summary.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty else {
                throw AISummaryError.generationFailed("empty")
            }

            let keyPoints = content.keyPoints
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            let tags = content.tags
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }

            return AISummaryResult(
                summary: summary,
                keyPoints: Array(keyPoints.prefix(3)),
                suggestedTags: Array(tags.prefix(4))
            )
        } catch let error as AISummaryError {
            throw error
        } catch {
            throw AISummaryError.generationFailed(error.localizedDescription)
        }
    }
}

/// Cihaz-içi modelin yapılandırılmış (guided generation) çıktı şeması.
@available(iOS 26.0, *)
@Generable
struct GeneratedSummary {
    @Guide(description: "İçeriğin 2-3 cümlelik kısa özeti. İçerikle aynı dilde yaz.")
    var summary: String

    @Guide(description: "İçerikten en fazla 3 kilit nokta; her biri tek kısa satır. İçerikle aynı dilde.")
    var keyPoints: [String]

    @Guide(description: "İçeriği kategorize eden en fazla 4 kısa etiket (tek kelime, küçük harf).")
    var tags: [String]
}
#endif
