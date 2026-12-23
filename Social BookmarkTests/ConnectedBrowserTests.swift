import XCTest
@testable import Social_Bookmark

final class ConnectedBrowserTests: XCTestCase {
    func testDecodesServerList() throws {
        let json = """
        {"browsers":[
          {"id":12,"name":"Chrome on Mac","connected_at":"2026-12-18T21:00:00+00:00","last_used_at":"2026-12-19T08:30:00.000000Z"},
          {"id":13,"name":"Edge","connected_at":"2026-12-19T09:00:00+00:00","last_used_at":null}
        ]}
        """.data(using: .utf8)!
        struct Response: Decodable { let browsers: [ConnectedBrowser] }
        let browsers = try JSONDecoder().decode(Response.self, from: json).browsers

        XCTAssertEqual(browsers.map(\.id), [12, 13])
        XCTAssertEqual(browsers[0].name, "Chrome on Mac")
        XCTAssertNotNil(browsers[0].connectedAt)
        XCTAssertNotNil(browsers[0].lastUsedAt, "fractional seconds must parse")
        XCTAssertNil(browsers[1].lastUsedAt)
    }

    func testStringsExistInAllLanguages() {
        let keys = ["title", "empty", "footer", "remove", "remove_title", "remove_message %@", "last_used %@", "connected_at %@"]
        for lang in ["tr", "en", "de", "ar", "ko", "zh-Hans", "zh-Hant"] {
            guard let path = Bundle(for: Self.self).path(forResource: lang, ofType: "lproj")
                    ?? Bundle.main.path(forResource: lang, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { XCTFail("missing \(lang)"); continue }
            for key in keys {
                let full = "browser_pair.connected.\(key)"
                XCTAssertNotEqual(bundle.localizedString(forKey: full, value: "∅", table: nil), "∅", "\(lang): \(full)")
            }
        }
    }
}
