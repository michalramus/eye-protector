import Foundation

/// Posts requests to the local AnkiConnect server.
public struct URLSessionAnkiTransport: AnkiTransport {
    public static let defaultEndpoint = URL(string: "http://127.0.0.1:8765")!

    private let endpoint: URL
    private let session: URLSession

    public init(
        endpoint: URL = URLSessionAnkiTransport.defaultEndpoint,
        session: URLSession = .shared
    ) {
        self.endpoint = endpoint
        self.session = session
    }

    public func send(_ body: Data, timeout: Duration) async throws -> Data {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout.seconds)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
            (200..<300).contains(httpResponse.statusCode)
        else { throw URLError(.badServerResponse) }
        return data
    }
}

private extension Duration {
    var seconds: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
