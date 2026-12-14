import Foundation

/// Sends one raw AnkiConnect request body and returns the raw response body.
public protocol AnkiTransport: Sendable {
    func send(_ body: Data, timeout: Duration) async throws -> Data
}

/// Typed client for the AnkiConnect actions the flashcard flow needs.
public struct AnkiConnectClient: Sendable {
    /// How long loading cards may take before the flow skips flashcards.
    public static let loadTimeout: Duration = .seconds(3)
    /// How long a watchdog ping may take.
    public static let pingTimeout: Duration = .seconds(5)
    /// How long recording grades may take.
    public static let writeTimeout: Duration = .seconds(15)
    /// How long a sync may take.
    public static let syncTimeout: Duration = .seconds(60)

    private let transport: any AnkiTransport

    public init(transport: any AnkiTransport) {
        self.transport = transport
    }

    /// Succeeds when AnkiConnect answers the cheap `version` action.
    public func ping() async throws {
        let _: Int = try await call("version", params: [:], timeout: Self.pingTimeout)
    }

    /// Ids of the due cards in the deck; an empty deck name means all decks.
    public func findCards(deck: String) async throws -> [Int] {
        try await call("findCards", params: ["query": Self.makeDueQuery(deck: deck)])
    }

    /// Rendered question, answer and styling for the given cards.
    public func fetchCardsInfo(cardIds: [Int]) async throws -> [AnkiCard] {
        let cardEntries: [LenientCard] = try await call("cardsInfo", params: ["cards": cardIds])
        let cards = cardEntries.compactMap(\.card)
        if cards.isEmpty && !cardIds.isEmpty { throw AnkiError.invalidResponse }
        return cards
    }

    /// Bytes of a file in Anki's media folder, or nil when the file does not exist.
    public func retrieveMediaFile(filename: String) async throws -> Data? {
        let mediaContent: MediaContent = try await call("retrieveMediaFile", params: ["filename": filename])
        return mediaContent.fileData
    }

    /// Records the grades in Anki. Needs a recent AnkiConnect with `answerCards`.
    public func answerCards(_ answers: [AnkiAnswer]) async throws {
        let answerParams = answers.map { ["cardId": $0.cardId, "ease": $0.ease] }
        let recordedFlags: [Bool] = try await call(
            "answerCards", params: ["answers": answerParams], timeout: Self.writeTimeout)
        let unrecordedCardIds = answers.enumerated()
            .filter { !(recordedFlags.indices.contains($0.offset) && recordedFlags[$0.offset]) }
            .map(\.element.cardId)
        if !unrecordedCardIds.isEmpty { throw AnkiError.cardsNotRecorded(unrecordedCardIds) }
    }

    /// Asks Anki to sync the collection.
    public func sync() async throws {
        try await callIgnoringResult("sync", params: [:], timeout: Self.syncTimeout)
    }

    private static func makeDueQuery(deck: String) -> String {
        let trimmedDeck = deck.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedDeck.isEmpty else { return "is:due" }
        let escapedDeck = trimmedDeck
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
            .replacingOccurrences(of: "_", with: "\\_")
        return "deck:\"\(escapedDeck)\" is:due"
    }

    private func call<Result: Decodable>(_ action: String, params: [String: Any], timeout: Duration = AnkiConnectClient.loadTimeout) async throws -> Result {
        let replyData = try await sendRequest(action, params: params, timeout: timeout)
        guard let reply = try? JSONDecoder().decode(Reply<Result>.self, from: replyData) else {
            throw AnkiError.invalidResponse
        }
        if let message = reply.error { throw AnkiError.anki(message) }
        guard let result = reply.result else { throw AnkiError.invalidResponse }
        return result
    }

    private func callIgnoringResult(_ action: String, params: [String: Any], timeout: Duration) async throws {
        let replyData = try await sendRequest(action, params: params, timeout: timeout)
        guard let reply = try? JSONDecoder().decode(ErrorOnlyReply.self, from: replyData) else {
            throw AnkiError.invalidResponse
        }
        if let message = reply.error { throw AnkiError.anki(message) }
    }

    private func sendRequest(_ action: String, params: [String: Any], timeout: Duration) async throws -> Data {
        let body = try JSONSerialization.data(
            withJSONObject: ["action": action, "version": 6, "params": params] as [String: Any]
        )
        do {
            return try await transport.send(body, timeout: timeout)
        } catch is CancellationError {
            throw AnkiError.cancelled
        } catch let error as URLError where error.code == .cancelled {
            throw AnkiError.cancelled
        } catch {
            throw AnkiError.transport
        }
    }

    /// A card entry that is nil when it cannot be decoded, such as `{}` for a deleted card.
    private struct LenientCard: Decodable {
        let card: AnkiCard?

        init(from decoder: Decoder) throws {
            card = try? AnkiCard(from: decoder)
        }
    }

    /// The base64 text of a media file, or `false` when the file is missing.
    private struct MediaContent: Decodable {
        let fileData: Data?

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let base64Text = try? container.decode(String.self) {
                guard let decodedData = Data(base64Encoded: base64Text) else { throw AnkiError.invalidResponse }
                fileData = decodedData
            } else if (try? container.decode(Bool.self)) == false {
                fileData = nil
            } else {
                throw AnkiError.invalidResponse
            }
        }
    }

    private struct ErrorOnlyReply: Decodable {
        let error: String?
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
    /// The calling task was cancelled.
    case cancelled
    /// AnkiConnect answered with this error message.
    case anki(String)
    /// Anki did not record the grades of these cards.
    case cardsNotRecorded([Int])
    /// The reply was not the expected JSON shape.
    case invalidResponse
}

extension AnkiConnectClient {
    /// The note with its current raw field values.
    public func fetchNote(noteId: Int) async throws -> AnkiNote {
        let noteEntries: [LenientNote] = try await call("notesInfo", params: ["notes": [noteId]])
        guard let note = noteEntries.first?.note else { throw AnkiError.invalidResponse }
        return note
    }

    /// Replaces the given fields of the note; other fields stay as they are.
    public func updateNoteFields(noteId: Int, fields: [String: String]) async throws {
        try await callIgnoringResult(
            "updateNoteFields",
            params: ["note": ["id": noteId, "fields": fields] as [String: Any]],
            timeout: Self.writeTimeout)
    }

    /// A note entry that is nil when it cannot be decoded, such as `{}` for a missing note.
    private struct LenientNote: Decodable {
        let note: AnkiNote?

        private struct RawField: Decodable {
            let value: String
            let order: Int
        }

        private struct RawNote: Decodable {
            let noteId: Int
            let modelName: String
            let fields: [String: RawField]
        }

        init(from decoder: Decoder) throws {
            guard let rawNote = try? RawNote(from: decoder) else {
                note = nil
                return
            }
            let orderedFields = rawNote.fields
                .sorted { ($0.value.order, $0.key) < ($1.value.order, $1.key) }
                .map { AnkiNoteField(name: $0.key, value: $0.value.value) }
            note = AnkiNote(noteId: rawNote.noteId, modelName: rawNote.modelName, fields: orderedFields)
        }
    }
}
