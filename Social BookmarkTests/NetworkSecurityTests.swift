import XCTest
@testable import Social_Bookmark

final class NetworkSecurityTests: XCTestCase {
    func testRedactsSensitiveHeadersCaseInsensitively() {
        let headers = [
            "Authorization": "Bearer secret-token",
            "x-API-key": "secret-key",
            "Accept": "application/json"
        ]

        let redacted = NetworkLogRedactor.redactHeaders(headers)

        XCTAssertEqual(redacted?["Authorization"], "<redacted>")
        XCTAssertEqual(redacted?["x-API-key"], "<redacted>")
        XCTAssertEqual(redacted?["Accept"], "application/json")
    }

    func testRedactsSensitiveFieldsInNestedJSON() throws {
        let body = try JSONSerialization.data(withJSONObject: [
            "email": "user@example.com",
            "password": "plain-text-password",
            "session": [
                "access_token": "secret-token",
                "profile": ["name": "Test User"]
            ]
        ])

        let redacted = try XCTUnwrap(NetworkLogRedactor.redactBody(body))

        XCTAssertTrue(redacted.contains("<redacted>"))
        XCTAssertTrue(redacted.contains("user@example.com"))
        XCTAssertTrue(redacted.contains("Test User"))
        XCTAssertFalse(redacted.contains("plain-text-password"))
        XCTAssertFalse(redacted.contains("secret-token"))
    }

    func testRedactsSensitiveURLQueryItems() {
        let url = "https://example.com/callback?code=secret-code&state=visible-state"

        let redacted = NetworkLogRedactor.redactURL(url)

        XCTAssertFalse(redacted.contains("secret-code"))
        XCTAssertTrue(redacted.contains("state=visible-state"))
    }

    func testOmitsOversizedBodies() {
        let body = Data(repeating: 0x41, count: 20_000)

        let redacted = NetworkLogRedactor.redactBody(body)

        XCTAssertEqual(redacted, "<body omitted: 20000 bytes>")
    }
}
