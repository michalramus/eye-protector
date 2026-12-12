import Foundation
import Testing

@testable import AnkiCore

/// Records every request body and replies with queued responses.
final class FakeTransport: AnkiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queuedReplies: [Result<Data, Error>]
    private var sentBodies: [Data] = []

    init(replies: [Result<Data, Error>] = []) {
        queuedReplies = replies
    }

    var requestBodies: [Data] {
        lock.withLock { sentBodies }
    }

    func send(_ body: Data) async throws -> Data {
        let reply = lock.withLock { () -> Result<Data, Error> in
            sentBodies.append(body)
            return queuedReplies.isEmpty ? .success(Data()) : queuedReplies.removeFirst()
        }
        return try reply.get()
    }
}

func makeReply(_ json: String) -> Result<Data, Error> {
    .success(Data(json.utf8))
}

func parseJSON(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

@Test("findCards sends a version 6 request for due cards of the deck")
func findCardsRequest() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[1,2],"error":null}"#)])
    let client = AnkiConnectClient(transport: transport)

    let dueCardIds = try await client.findCards(deck: "Spanish")

    #expect(dueCardIds == [1, 2])
    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "findCards")
    #expect(request["version"] as? Int == 6)
    let params = request["params"] as? [String: Any]
    #expect(params?["query"] as? String == #"deck:"Spanish" is:due"#)
}
