import XCTest
@testable import Social_Bookmark

@MainActor
final class LinkedInIntegrationTests: XCTestCase {
    private var session: URLSession!
    private var service: LinkedInService!

    override func setUp() {
        super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        session = URLSession(configuration: configuration)
        service = LinkedInService(session: session)
        MockURLProtocol.requestHandler = nil
    }

    override func tearDown() {
        session.invalidateAndCancel()
        session = nil
        service = nil
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testParsesOpenGraphMetadata() async throws {
        let html = """
        <html>
          <head>
            <meta property="og:title" content="Ada Lovelace on LinkedIn: Reliable systems">
            <meta property="og:description" content="A practical note about reliable systems.">
            <meta property="og:image" content="https://images.example.com/post.jpg">
          </head>
        </html>
        """
        MockURLProtocol.respond(statusCode: 200, body: html)

        let post = try await service.fetchPost(from: "https://www.linkedin.com/posts/ada_reliable-systems")

        XCTAssertEqual(post.title, "Ada Lovelace on LinkedIn: Reliable systems")
        XCTAssertEqual(post.content, "A practical note about reliable systems.")
        XCTAssertEqual(post.authorName, "Ada Lovelace")
        XCTAssertEqual(post.imageURL?.absoluteString, "https://images.example.com/post.jpg")
        XCTAssertFalse(post.isPartial)
    }

    func testAuthwallReturnsUsefulPartialPost() async throws {
        let html = """
        <html>
          <head><meta property="og:title" content="Protected LinkedIn Post"></head>
          <body class="authwall">Sign in to LinkedIn</body>
        </html>
        """
        MockURLProtocol.respond(statusCode: 200, body: html)

        let post = try await service.fetchPost(from: "https://www.linkedin.com/posts/grace-hopper_example")

        XCTAssertEqual(post.title, "Protected LinkedIn Post")
        XCTAssertEqual(post.authorName, "Grace Hopper")
        XCTAssertTrue(post.isPartial)
        XCTAssertEqual(post.errorType, .authRequired)
        XCTAssertTrue(post.hasError)
    }

    func testBotDetectionReturnsPartialPostInsteadOfFailing() async throws {
        MockURLProtocol.respond(statusCode: 999, body: "")

        let post = try await service.fetchPost(from: "https://www.linkedin.com/posts/alan-turing_example")

        XCTAssertEqual(post.authorName, "Alan Turing")
        XCTAssertTrue(post.isPartial)
        XCTAssertEqual(post.errorType, .botDetected)
    }

    func testHTTPErrorIsPropagated() async {
        MockURLProtocol.respond(statusCode: 503, body: "Unavailable")

        do {
            _ = try await service.fetchPost(from: "https://www.linkedin.com/posts/example_post")
            XCTFail("Expected an HTTP error")
        } catch let error as LinkedInService.LinkedInError {
            XCTAssertEqual(error, .httpError(503))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testLinkedInURLDetection() {
        XCTAssertTrue(service.isLinkedInURL("https://www.linkedin.com/posts/example"))
        XCTAssertTrue(service.isLinkedInURL("https://www.linkedin.com/feed/update/urn:li:activity:1"))
        XCTAssertTrue(service.isLinkedInURL("https://www.linkedin.com/pulse/example"))
        XCTAssertTrue(service.isLinkedInURL("https://www.linkedin.com/in/example"))
        XCTAssertTrue(service.isLinkedInURL("https://lnkd.in/example"))
        XCTAssertFalse(service.isLinkedInURL("https://www.example.com"))
    }
}

private final class MockURLProtocol: URLProtocol {
    nonisolated(unsafe) static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func respond(statusCode: Int, body: String) {
        requestHandler = { request in
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["Content-Type": "text/html; charset=utf-8"]
            )!
            return (response, Data(body.utf8))
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
