import XCTest
@testable import Social_Bookmark

final class Auth401Tests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "Auth401Tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(false, forKey: APIConstants.Keys.sessionIsAnonymous)
        Auth401StubURLProtocol.reset()
    }

    override func tearDown() {
        Auth401StubURLProtocol.reset()
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    private func makeNetworkManager() -> NetworkManager {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Auth401StubURLProtocol.self]
        let session = URLSession(configuration: config)
        return NetworkManager(
            session: session,
            onProForbidden: {},
            defaults: defaults,
            tokenProvider: { "test-token-123" }
        )
    }

    func testUpload401WithProfile200DoesNotPostSessionExpired() async {
        let manager = makeNetworkManager()

        let exp = expectation(forNotification: .authSessionExpired, object: nil)
        exp.isInverted = true

        Auth401StubURLProtocol.handler = { request in
            let url = request.url!
            if url.path.hasSuffix(APIConstants.Endpoints.profile) {
                return (200, ["Content-Type": "application/json"], Data(#"{"id":"1"}"#.utf8))
            }
            return (401, ["Content-Type": "application/json"], Data(#"{"message":"Unauthenticated."}"#.utf8))
        }

        do {
            let _: MediaUploadResponse = try await manager.upload(
                endpoint: APIConstants.Endpoints.upload,
                files: [.init(data: Data("img".utf8), fileName: "a.jpg", mimeType: "image/jpeg", fieldName: "file")],
                additionalFields: ["type": "image"]
            )
            XCTFail("Expected NetworkError.unauthorized")
        } catch NetworkError.unauthorized {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        await fulfillment(of: [exp], timeout: 0.4)

        let profileRequests = Auth401StubURLProtocol.recordedRequests.filter {
            $0.url?.path.hasSuffix(APIConstants.Endpoints.profile) == true
        }
        XCTAssertEqual(profileRequests.count, 1)
        XCTAssertEqual(profileRequests.first?.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(profileRequests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer test-token-123")
    }

    func testUpload401WithProfile401PostsSessionExpired() async {
        let manager = makeNetworkManager()

        let exp = expectation(forNotification: .authSessionExpired, object: nil)
        exp.expectedFulfillmentCount = 1

        Auth401StubURLProtocol.handler = { _ in
            return (401, ["Content-Type": "application/json"], Data(#"{"message":"Unauthenticated."}"#.utf8))
        }

        do {
            let _: MediaUploadResponse = try await manager.upload(
                endpoint: APIConstants.Endpoints.upload,
                files: [.init(data: Data("img".utf8), fileName: "a.jpg", mimeType: "image/jpeg", fieldName: "file")],
                additionalFields: ["type": "image"]
            )
            XCTFail("Expected NetworkError.unauthorized")
        } catch NetworkError.unauthorized {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        await fulfillment(of: [exp], timeout: 1.0)
    }

    func testConcurrent401sShareSingleProfileVerification() async {
        let manager = makeNetworkManager()

        let exp = expectation(forNotification: .authSessionExpired, object: nil)
        exp.expectedFulfillmentCount = 1

        Auth401StubURLProtocol.handler = { request in
            if request.url?.path.hasSuffix(APIConstants.Endpoints.profile) == true {
                Thread.sleep(forTimeInterval: 0.15)
            }
            return (401, ["Content-Type": "application/json"], Data(#"{"message":"Unauthenticated."}"#.utf8))
        }

        async let first: Void = {
            do {
                let _: EmptyResponse = try await manager.request(endpoint: APIConstants.Endpoints.bookmarks)
            } catch {}
        }()
        async let second: Void = {
            do {
                let _: EmptyResponse = try await manager.request(endpoint: APIConstants.Endpoints.categories)
            } catch {}
        }()
        _ = await (first, second)

        await fulfillment(of: [exp], timeout: 1.5)

        let profileRequests = Auth401StubURLProtocol.recordedRequests.filter {
            $0.url?.path.hasSuffix(APIConstants.Endpoints.profile) == true
        }
        XCTAssertEqual(profileRequests.count, 1)
    }

    func testUploadSendsAcceptJsonAndTypeField() async throws {
        let manager = makeNetworkManager()

        Auth401StubURLProtocol.handler = { _ in
            let json = #"{"url":"https://example.com/storage/bookmarks/images/test.jpg","disk_path":"bookmarks/images/test.jpg"}"#
            return (200, ["Content-Type": "application/json"], Data(json.utf8))
        }

        let response: MediaUploadResponse = try await manager.upload(
            endpoint: APIConstants.Endpoints.upload,
            files: [.init(data: Data("img".utf8), fileName: "a.jpg", mimeType: "image/jpeg", fieldName: "file")],
            additionalFields: ["type": "image"]
        )

        XCTAssertEqual(response.url, "https://example.com/storage/bookmarks/images/test.jpg")

        let request = try XCTUnwrap(Auth401StubURLProtocol.recordedRequests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        let bodyData = Auth401StubURLProtocol.recordedBodies.first ?? Data()
        let bodyString = String(decoding: bodyData, as: UTF8.self)
        XCTAssertTrue(bodyString.contains("name=\"type\"\r\n\r\nimage\r\n"), "Multipart body missing type=image field")
    }

    func testUploadRejectsHTMLResponse() async {
        let manager = makeNetworkManager()

        Auth401StubURLProtocol.handler = { _ in
            return (200, ["Content-Type": "text/html; charset=UTF-8"], Data("<html></html>".utf8))
        }

        do {
            let _: MediaUploadResponse = try await manager.upload(
                endpoint: APIConstants.Endpoints.upload,
                files: [.init(data: Data("img".utf8), fileName: "a.jpg", mimeType: "image/jpeg", fieldName: "file")],
                additionalFields: ["type": "image"]
            )
            XCTFail("Expected NetworkError.unexpectedStatusCode")
        } catch NetworkError.unexpectedStatusCode(let code) {
            XCTAssertEqual(code, 200)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }
}

private final class Auth401StubURLProtocol: URLProtocol {
    private static let lock = NSLock()
    static var handler: ((URLRequest) -> (Int, [String: String], Data))?
    static var recordedRequests: [URLRequest] = []
    static var recordedBodies: [Data] = []

    static func reset() {
        lock.lock()
        handler = nil
        recordedRequests = []
        recordedBodies = []
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(from: request)
        Self.lock.lock()
        Self.recordedRequests.append(request)
        Self.recordedBodies.append(body)
        let currentHandler = Self.handler
        Self.lock.unlock()

        let (status, headers, data) = currentHandler?(request) ?? (500, [:], Data())
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func readBody(from request: URLRequest) -> Data {
        if let httpBody = request.httpBody {
            return httpBody
        }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }
}
