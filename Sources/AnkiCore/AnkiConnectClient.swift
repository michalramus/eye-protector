import Foundation

/// Sends one raw AnkiConnect request body and returns the raw response body.
public protocol AnkiTransport: Sendable {
    func send(_ body: Data) async throws -> Data
}

/// Typed client for the AnkiConnect actions the flashcard flow needs.
public struct AnkiConnectClient: Sendable {
    private let transport: any AnkiTransport

    public init(transport: any AnkiTransport) {
        self.transport = transport
    }

    /// Ids of the due cards in the deck; an empty deck name means all decks.
    public func findCards(deck: String) async throws -> [Int] {
        try await call("findCards", params: ["query": Self.makeDueQuery(deck: deck)])
    }

    /// Rendered question, answer and styling for the given cards.
    public func fetchCardsInfo(cardIds: [Int]) async throws -> [AnkiCard] {
        try await call("cardsInfo", params: ["cards": cardIds])
    }

    private static func makeDueQuery(deck: String) -> String {
        guard !deck.isEmpty else { return "is:due" }
        let escapedDeck = deck
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "deck:\"\(escapedDeck)\" is:due"
    }

    private func call<Result: Decodable>(_ action: String, params: [String: Any]) async throws -> Result {
        let replyData = try await sendRequest(action, params: params)
        guard let reply = try? JSONDecoder().decode(Reply<Result>.self, from: replyData) else {
            throw AnkiError.invalidResponse
        }
        if let message = reply.error { throw AnkiError.anki(message) }
        guard let result = reply.result else { throw AnkiError.invalidResponse }
        return result
    }

    private func sendRequest(_ action: String, params: [String: Any]) async throws -> Data {
        let body = try JSONSerialization.data(
            withJSONObject: ["action": action, "version": 6, "params": params] as [String: Any]
        )
        do {
            return try await transport.send(body)
        } catch {
            throw AnkiError.transport
        }
    }

    private struct Reply<Result: Decodable>: Decodable {
        let result: Result?
        let error: String?
    }
}

/// Why an AnkiConnect call failed.
public enum AnkiError: Error, Equatable, Sendable {
    /// Anki or the add-on could not be reached, or timed out.
    case transport
    /// AnkiConnect answered with this error message.
    case anki(String)
    /// The reply was not the expected JSON shape.
    case invalidResponse
}
