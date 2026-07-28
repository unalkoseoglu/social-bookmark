//
//  AISummaryService.swift
//  Social Bookmark
//
//  Cihaz-içi (Apple Foundation Models) AI özet servisi.
//  Bulut (Claude) sağlayıcısı ileride aynı `AISummarizer` protokolüne
//  ikinci bir implementasyon olarak eklenir; UI değişmez.
//

import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Sonuç modeli

/// AI özetinin yapılandırılmış çıktısı.
struct AISummaryResult {
    let summary: String
    let keyPoints: [String]
    let suggestedTags: [String]
}

// MARK: - Hatalar

enum AISummaryError: LocalizedError {
    /// Cihaz/OS bu özelliği desteklemiyor ya da model indirilmemiş.
    case unavailable
    /// Özetlenecek yeterli içerik yok.
    case notEnoughContent
    /// Model üretim sırasında başarısız oldu.
    case generationFailed(String)

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return LanguageManager.shared.localized("ai.error.unavailable")
        case .notEnoughContent:
            return LanguageManager.shared.localized("ai.error.too_short")
        case .generationFailed:
            return LanguageManager.shared.localized("ai.error.failed")
        }
    }
}

// MARK: - Protokol (bulut sağlayıcı buraya takılacak)

protocol AISummarizer {
    /// Bu cihazda/OS'ta özet üretilebilir mi?
    var isAvailable: Bool { get }
    /// Verilen metni özetler. Çıktı, metnin diliyle aynı dilde üretilir.
    func summarize(text: String) async throws -> AISummaryResult
}

// MARK: - Sağlayıcı fabrikası

enum AISummaryProvider {
    /// Uygun sağlayıcıyı döndürür. Şimdilik cihaz-içi; ileride uzun içerik
    /// için bir `CloudAISummarizer` (Claude) döndürülebilir.
    static func make() -> AISummarizer {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return OnDeviceAISummarizer()
        }
        #endif
        return UnavailableAISummarizer()
    }

    /// UI, "Özetle" butonunu göstermeden önce erişilebilirliği kontrol eder.
    static var isAvailable: Bool {
        make().isAvailable
    }
}

// MARK: - Fallback (desteklenmeyen cihaz/OS)

struct UnavailableAISummarizer: AISummarizer {
    var isAvailable: Bool { false }
    func summarize(text: String) async throws -> AISummaryResult {
        throw AISummaryError.unavailable
    }
}

// MARK: - Cihaz-içi sağlayıcı (Apple Foundation Models)

#if canImport(FoundationModels)
@available(iOS 26.0, *)
struct OnDeviceAISummarizer: AISummarizer {

    /// Cihaz-içi modelin ~4096 token bağlam bütçesi için güvenli girdi sınırı.
    /// Daha uzun içerik baştan kırpılır (ileride buluta yönlendirilir).
    private let maxInputCharacters = 6000

    var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability {
            return true
        }
        return false
    }

    func summarize(text: String) async throws -> AISummaryResult {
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
