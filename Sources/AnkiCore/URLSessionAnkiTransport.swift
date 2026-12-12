import Foundation

/// Posts requests to the local AnkiConnect server.
public struct URLSessionAnkiTransport: AnkiTransport {
    public static let defaultEndpoint = URL(string: "http://127.0.0.1:8765")!

    private let endpoint: URL
    private let session: URLSession
    private let timeout: TimeInterval

    public init(
        endpoint: URL = URLSessionAnkiTransport.defaultEndpoint,
        timeout: TimeInterval = 3,
        session: URLSession = .shared
    ) {
        self.endpoint = endpoint
        self.timeout = timeout
        self.session = session
    }

    public func send(_ body: Data) async throws -> Data {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (data, _) = try await session.data(for: request)
        return data
    }
}
