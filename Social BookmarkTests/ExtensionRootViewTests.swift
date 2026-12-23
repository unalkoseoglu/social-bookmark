import XCTest
@testable import Social_Bookmark

final class ExtensionRootViewTests: XCTestCase {
    func testShareExtensionBookmarkLimitStringsExistInAllLanguages() {
        let keys = [
            "extension.error.limit_title",
            "extension.error.bookmark_limit",
            "extension.limit.open_app_pro",
            "extension.limit.queued_feedback"
        ]
        let languages = ["tr", "en", "de", "ar", "ko", "zh-Hans", "zh-Hant"]

        for lang in languages {
            guard let path = Bundle(for: Self.self).path(forResource: lang, ofType: "lproj")
                    ?? Bundle.main.path(forResource: lang, ofType: "lproj"),
                  let bundle = Bundle(path: path) else {
                XCTFail("Missing lproj bundle for \(lang)")
                continue
            }

            for key in keys {
                let value = bundle.localizedString(forKey: key, value: "∅", table: "ShareExtension")
                XCTAssertNotEqual(value, "∅", "\(lang): missing \(key) in ShareExtension.strings")
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(lang): empty \(key)")
            }
        }
    }

    func testTurkishBookmarkLimitMessageMatchesRequirement() {
        guard let path = Bundle(for: Self.self).path(forResource: "tr", ofType: "lproj")
                ?? Bundle.main.path(forResource: "tr", ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            XCTFail("Missing tr.lproj bundle")
            return
        }

        let value = bundle.localizedString(forKey: "extension.error.bookmark_limit", value: "∅", table: "ShareExtension")
        XCTAssertEqual(value, "Ücretsiz planda en fazla 50 kayıt. Pro'ya geç ya da uygulamadan eski kayıtları sil.")
    }
}
