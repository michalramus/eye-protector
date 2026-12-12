import Foundation
import Testing

@testable import AnkiCore

private final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var statusCode = 200

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: Self.statusCode, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("{}".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func makeTransport(statusCode: Int) -> URLSessionAnkiTransport {
    StubURLProtocol.statusCode = statusCode
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubURLProtocol.self]
    return URLSessionAnkiTransport(session: URLSession(configuration: configuration))
}

@Suite(.serialized)
struct URLSessionAnkiTransportTests {
    @Test("A 2xx reply returns its body")
    func successReturnsBody() async throws {
        let body = try await makeTransport(statusCode: 200).send(Data(), timeout: .seconds(1))
        #expect(body == Data("{}".utf8))
    }

    @Test("A non-2xx reply is a transport failure")
    func nonSuccessThrows() async {
        let transport = makeTransport(statusCode: 500)
        await #expect(throws: (any Error).self) {
            try await transport.send(Data(), timeout: .seconds(1))
        }
    }
}
