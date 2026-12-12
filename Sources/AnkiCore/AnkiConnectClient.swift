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

    /// Records the grades in Anki. Needs a recent AnkiConnect with `answerCards`.
    public func answerCards(_ answers: [AnkiAnswer]) async throws {
        let answerParams = answers.map { ["cardId": $0.cardId, "ease": $0.ease] }
        let recordedFlags: [Bool] = try await call("answerCards", params: ["answers": answerParams])
        let unrecordedCardIds = zip(answers, recordedFlags).filter { !$0.1 }.map(\.0.cardId)
        if !unrecordedCardIds.isEmpty { throw AnkiError.cardsNotRecorded(unrecordedCardIds) }
    }

    /// Asks Anki to sync the collection.
    public func sync() async throws {
        let _: Ignored = try await call("sync", params: [:])
    }

    private static func makeDueQuery(deck: String) -> String {
        guard !deck.isEmpty else { return "is:due" }
        let escapedDeck = deck
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "_", with: "\\_")
        return "deck:\"\(escapedDeck)\" is:due"
    }

    private func call<Result: Decodable>(_ action: String, params: [String: Any]) async throws -> Result {
        let replyData = try await sendRequest(action, params: params)
        guard let reply = try? JSONDecoder().decode(Reply<Result>.self, from: replyData) else {
            throw AnkiError.invalidResponse
        }
        if let message = reply.error { throw AnkiError.anki(message) }
        if let result = reply.result { return result }
        if let ignored = Ignored() as? Result { return ignored }
        throw AnkiError.invalidResponse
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

    /// Stands for a result the caller does not read, so any value or null is fine.
    private struct Ignored: Decodable {
        init() {}
        init(from decoder: Decoder) throws {}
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
    /// Anki did not record the grades of these cards.
    case cardsNotRecorded([Int])
    /// The reply was not the expected JSON shape.
    case invalidResponse
}
