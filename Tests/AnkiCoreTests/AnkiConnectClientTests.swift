import Foundation
import Testing

@testable import AnkiCore

/// Records every request body and replies with queued responses.
final class FakeTransport: AnkiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var queuedReplies: [Result<Data, Error>]
    private var sentBodies: [Data] = []
    private var sentTimeouts: [Duration] = []

    init(replies: [Result<Data, Error>] = []) {
        queuedReplies = replies
    }

    var requestBodies: [Data] {
        lock.withLock { sentBodies }
    }

    var requestTimeouts: [Duration] {
        lock.withLock { sentTimeouts }
    }

    func send(_ body: Data, timeout: Duration) async throws -> Data {
        let reply = lock.withLock { () -> Result<Data, Error> in
            sentBodies.append(body)
            sentTimeouts.append(timeout)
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

private func sendFindCards(deck: String) async throws -> String? {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[],"error":null}"#)])
    _ = try await AnkiConnectClient(transport: transport).findCards(deck: deck)
    let params = parseJSON(transport.requestBodies[0])["params"] as? [String: Any]
    return params?["query"] as? String
}

@Test("Quotes in the deck name are escaped")
func findCardsEscapesQuotes() async throws {
    #expect(try await sendFindCards(deck: #"My "best" deck"#) == #"deck:"My \"best\" deck" is:due"#)
}

@Test("An empty deck name queries all due cards")
func findCardsEmptyDeck() async throws {
    #expect(try await sendFindCards(deck: "") == "is:due")
}

@Test("A non-null error in the reply becomes a typed Anki error")
func replyErrorIsTyped() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":null,"error":"collection is not available"}"#)])
    let client = AnkiConnectClient(transport: transport)
    await #expect(throws: AnkiError.anki("collection is not available")) {
        try await client.findCards(deck: "")
    }
}

@Test("A transport failure becomes a typed transport error")
func transportFailureIsTyped() async {
    struct Refused: Error {}
    let client = AnkiConnectClient(transport: FakeTransport(replies: [.failure(Refused())]))
    await #expect(throws: AnkiError.transport) {
        try await client.findCards(deck: "")
    }
}

@Test("A malformed reply becomes a typed invalid-response error")
func malformedReplyIsTyped() async {
    let client = AnkiConnectClient(transport: FakeTransport(replies: [makeReply("not json")]))
    await #expect(throws: AnkiError.invalidResponse) {
        try await client.findCards(deck: "")
    }
}

@Test("cardsInfo requests the cards and decodes the fields it needs")
func cardsInfoDecodes() async throws {
    let reply = """
    {"result":[{"cardId":7,"question":"<b>Q</b>","answer":"<b>A</b>","css":".card{}",\
    "deckName":"Spanish","note":55,"fields":{"Front":{"value":"x","order":0}},"ord":0}],"error":null}
    """
    let transport = FakeTransport(replies: [makeReply(reply)])
    let client = AnkiConnectClient(transport: transport)

    let cards = try await client.fetchCardsInfo(cardIds: [7])

    #expect(cards == [AnkiCard(cardId: 7, question: "<b>Q</b>", answer: "<b>A</b>", css: ".card{}", deckName: "Spanish", noteId: 55)])
    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "cardsInfo")
    #expect(request["version"] as? Int == 6)
    let params = request["params"] as? [String: Any]
    #expect(params?["cards"] as? [Int] == [7])
}

@Test("answerCards sends card ids with ease values")
func answerCardsRequest() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[true,true],"error":null}"#)])
    let client = AnkiConnectClient(transport: transport)

    try await client.answerCards([AnkiAnswer(cardId: 5, ease: 3), AnkiAnswer(cardId: 6, ease: 1)])

    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "answerCards")
    #expect(request["version"] as? Int == 6)
    let params = request["params"] as? [String: Any]
    let answers = params?["answers"] as? [[String: Int]]
    #expect(answers == [["cardId": 5, "ease": 3], ["cardId": 6, "ease": 1]])
}

@Test("sync sends a version 6 request and accepts a null result")
func syncRequest() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":null,"error":null}"#)])
    let client = AnkiConnectClient(transport: transport)

    try await client.sync()

    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "sync")
    #expect(request["version"] as? Int == 6)
}

@Test("answerCards surfaces an Anki error")
func answerCardsError() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":null,"error":"unsupported action"}"#)])
    let client = AnkiConnectClient(transport: transport)
    await #expect(throws: AnkiError.anki("unsupported action")) {
        try await client.answerCards([AnkiAnswer(cardId: 1, ease: 3)])
    }
}

@Test("Search wildcards in the deck name are escaped")
func findCardsEscapesWildcards() async throws {
    #expect(try await sendFindCards(deck: "a*b_c") == #"deck:"a\*b\_c" is:due"#)
}

@Test("Sync gets a long timeout, other calls the short load timeout")
func requestTimeouts() async throws {
    let transport = FakeTransport(replies: [
        makeReply(#"{"result":[],"error":null}"#),
        makeReply(#"{"result":null,"error":null}"#),
    ])
    let client = AnkiConnectClient(transport: transport)
    _ = try await client.findCards(deck: "")
    try await client.sync()
    #expect(transport.requestTimeouts == [AnkiConnectClient.loadTimeout, AnkiConnectClient.syncTimeout])
    #expect(AnkiConnectClient.loadTimeout == .seconds(3))
    #expect(AnkiConnectClient.syncTimeout > AnkiConnectClient.loadTimeout)
}

@Test("Cancellation is its own error, not a transport failure")
func cancellationIsDistinct() async {
    for cancellation in [CancellationError() as Error, URLError(.cancelled)] {
        let client = AnkiConnectClient(transport: FakeTransport(replies: [.failure(cancellation)]))
        await #expect(throws: AnkiError.cancelled) {
            try await client.findCards(deck: "")
        }
    }
}

@Test("answerCards uses the write timeout")
func answerCardsTimeout() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[true],"error":null}"#)])
    try await AnkiConnectClient(transport: transport).answerCards([AnkiAnswer(cardId: 1, ease: 3)])
    #expect(transport.requestTimeouts == [AnkiConnectClient.writeTimeout])
    #expect(AnkiConnectClient.writeTimeout == .seconds(15))
}

@Test("cardsInfo skips entries that cannot be decoded")
func cardsInfoSkipsBrokenEntries() async throws {
    let reply = """
    {"result":[{},{"cardId":7,"question":"Q","answer":"A","css":"","deckName":"D"}],"error":null}
    """
    let client = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(reply)]))
    let cards = try await client.fetchCardsInfo(cardIds: [6, 7])
    #expect(cards.map(\.cardId) == [7])
}

@Test("A deck name is trimmed before the query is built")
func findCardsTrimsDeck() async throws {
    #expect(try await sendFindCards(deck: "  Spanish \n") == #"deck:"Spanish" is:due"#)
    #expect(try await sendFindCards(deck: "   ") == "is:due")
}

@Test("cardsInfo where every entry is broken is an invalid response")
func cardsInfoAllBrokenIsInvalid() async {
    let client = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(#"{"result":[{},{}],"error":null}"#)]))
    await #expect(throws: AnkiError.invalidResponse) {
        try await client.fetchCardsInfo(cardIds: [1, 2])
    }
}

@Test("retrieveMediaFile sends the filename and decodes the base64 result")
func retrieveMediaFileDecodes() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":"aGVsbG8=","error":null}"#)])
    let client = AnkiConnectClient(transport: transport)

    let fileData = try await client.retrieveMediaFile(filename: "cat.png")

    #expect(fileData == Data("hello".utf8))
    let request = parseJSON(transport.requestBodies[0])
    #expect(request["action"] as? String == "retrieveMediaFile")
    #expect(request["version"] as? Int == 6)
    let params = request["params"] as? [String: Any]
    #expect(params?["filename"] as? String == "cat.png")
}

@Test("retrieveMediaFile returns nil when the file is missing")
func retrieveMediaFileMissing() async throws {
    let client = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(#"{"result":false,"error":null}"#)]))
    #expect(try await client.retrieveMediaFile(filename: "gone.png") == nil)
}

@Test("retrieveMediaFile surfaces an Anki error and bad base64")
func retrieveMediaFileErrors() async {
    let errorClient = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(#"{"result":null,"error":"nope"}"#)]))
    await #expect(throws: AnkiError.anki("nope")) { try await errorClient.retrieveMediaFile(filename: "a.png") }
    let garbageClient = AnkiConnectClient(transport: FakeTransport(replies: [makeReply(#"{"result":"!!!","error":null}"#)]))
    await #expect(throws: AnkiError.invalidResponse) { try await garbageClient.retrieveMediaFile(filename: "a.png") }
}

@Test("ping sends a version 6 version request with the ping timeout")
func pingRequest() async throws {
    let transport = FakeTransport(replies: [makeReply(#"{"result":6,"error":null}"#)])
    let client = AnkiConnectClient(transport: transport)

    try await client.ping()

    let request = parseJSON(try #require(transport.requestBodies.first))
    #expect(request["action"] as? String == "version")
    #expect(request["version"] as? Int == 6)
    #expect(transport.requestTimeouts == [.seconds(5)])
}

@Test("ping fails when the transport fails")
func pingTransportFailure() async {
    let transport = FakeTransport(replies: [.failure(URLError(.cannotConnectToHost))])
    let client = AnkiConnectClient(transport: transport)

    await #expect(throws: AnkiError.transport) { try await client.ping() }
}
