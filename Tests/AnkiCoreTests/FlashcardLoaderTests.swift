import Foundation
import Testing

@testable import AnkiCore

private func makeCardsInfoReply(count: Int) -> Result<Data, Error> {
    let cards = (1...count).map {
        #"{"cardId":\#($0),"question":"q\#($0)","answer":"a\#($0)","css":"c","deckName":"D"}"#
    }
    return makeReply(#"{"result":[\#(cards.joined(separator: ","))],"error":null}"#)
}

@Test("Loader returns N of the due cards")
func loaderReturnsLimitedCards() async {
    let transport = FakeTransport(replies: [
        makeReply(#"{"result":[1,2,3],"error":null}"#),
        makeCardsInfoReply(count: 2),
    ])
    let cards = await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 2)

    #expect(cards.count == 2)
    let infoParams = parseJSON(transport.requestBodies[1])["params"] as? [String: Any]
    let requestedCardIds = infoParams?["cards"] as? [Int] ?? []
    #expect(requestedCardIds.count == 2)
    #expect(Set(requestedCardIds).isSubset(of: [1, 2, 3]))
}

@Test("Loader returns nothing when no cards are due")
func loaderNoDueCards() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[],"error":null}"#)])
    let cards = await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 2)
    #expect(cards.isEmpty)
    #expect(transport.requestBodies.count == 1)
}

@Test("Loader returns nothing when the transport fails")
func loaderTransportFailure() async {
    struct Refused: Error {}
    let transport = FakeTransport(replies: [.failure(Refused())])
    let cards = await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 2)
    #expect(cards.isEmpty)
}

@Test("Loader returns nothing when Anki reports an error")
func loaderAnkiError() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":null,"error":"boom"}"#)])
    let cards = await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 2)
    #expect(cards.isEmpty)
}

private struct HangingTransport: AnkiTransport {
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        try await Task.sleep(for: .seconds(30))
        return Data()
    }
}

@Test("Loader gives up after the timeout")
func loaderTimesOut() async {
    let started = ContinuousClock.now
    let cards = await loadFlashcards(
        client: AnkiConnectClient(transport: HangingTransport()),
        deck: "D",
        count: 2,
        timeout: .milliseconds(100)
    )
    #expect(cards.isEmpty)
    #expect(ContinuousClock.now - started < .seconds(5))
}

private struct StubbornTransport: AnkiTransport {
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        // Ignores cancellation: a plain blocking sleep wrapped in a continuation.
        await withCheckedContinuation { continuation in
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { continuation.resume() }
        }
        return Data()
    }
}

@Test("Loader returns promptly even if the transport ignores cancellation")
func loaderTimesOutDespiteStubbornTransport() async {
    let started = ContinuousClock.now
    let cards = await loadFlashcards(
        client: AnkiConnectClient(transport: StubbornTransport()),
        deck: "D",
        count: 2,
        timeout: .milliseconds(100)
    )
    #expect(cards.isEmpty)
    #expect(ContinuousClock.now - started < .seconds(1))
}

@Test("Cancelling the caller makes the loader return promptly with nothing")
func loaderHonoursCallerCancellation() async {
    let started = ContinuousClock.now
    let loading = Task {
        await loadFlashcards(
            client: AnkiConnectClient(transport: HangingTransport()), deck: "D", count: 2,
            timeout: .seconds(20))
    }
    try? await Task.sleep(for: .milliseconds(50))
    loading.cancel()
    let cards = await loading.value
    #expect(cards.isEmpty)
    #expect(ContinuousClock.now - started < .seconds(2))
}

private struct SeededGenerator: RandomNumberGenerator, Sendable {
    var state: UInt64

    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state
    }
}

@Test("Loader picks random due cards, not always the first ones")
func loaderPicksRandomCards() async {
    let dueCardIds = Array(1...30)
    var expectedGenerator = SeededGenerator(state: 42)
    let expectedCardIds = Array(dueCardIds.shuffled(using: &expectedGenerator).prefix(2))
    let transport = FakeTransport(replies: [
        makeReply(#"{"result":\#(dueCardIds),"error":null}"#),
        makeCardsInfoReply(count: 2),
    ])

    _ = await loadFlashcards(
        client: AnkiConnectClient(transport: transport), deck: "D", count: 2,
        generator: SeededGenerator(state: 42))

    let infoParams = parseJSON(transport.requestBodies[1])["params"] as? [String: Any]
    #expect(infoParams?["cards"] as? [Int] == expectedCardIds)
    #expect(expectedCardIds != [1, 2])
}

@Test("Loader inlines the images of the cards")
func loaderInlinesImages() async {
    let cardsReply = makeReply(#"{"result":[{"cardId":1,"question":"<img src=\"q.png\">","answer":"a","css":"c","deckName":"D"}],"error":null}"#)
    let transport = FakeTransport(replies: [makeReply(#"{"result":[1],"error":null}"#), cardsReply, makeReply(#"{"result":"aGk=","error":null}"#)])
    let cards = await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 1)
    #expect(cards.first?.question == #"<img src="data:image/png;base64,aGk=">"#)
}

/// Answers the card requests, then hangs on media requests.
private struct HangingMediaTransport: AnkiTransport {
    let cardReplies: FakeTransport
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        if parseJSON(body)["action"] as? String == "retrieveMediaFile" {
            try await Task.sleep(for: .seconds(30))
        }
        return try await cardReplies.send(body, timeout: timeout)
    }
}

@Test("Loader returns the cards without images when the media fetch times out")
func loaderKeepsCardsWhenMediaTimesOut() async {
    let cardsReply = makeReply(#"{"result":[{"cardId":1,"question":"<img src=\"q.png\">","answer":"a","css":"c","deckName":"D"}],"error":null}"#)
    let fake = FakeTransport(replies: [makeReply(#"{"result":[1],"error":null}"#), cardsReply])
    let started = ContinuousClock.now
    let cards = await loadFlashcards(
        client: AnkiConnectClient(transport: HangingMediaTransport(cardReplies: fake)),
        deck: "D", count: 1, timeout: .milliseconds(200))
    #expect(cards.map(\.question) == [#"<img src="q.png">"#])
    #expect(ContinuousClock.now - started < .seconds(5))
}

/// Answers the first media request, then hangs on later ones.
private final class HangAfterFirstMediaTransport: AnkiTransport, @unchecked Sendable {
    let cardReplies: FakeTransport
    private let lock = NSLock()
    private var mediaRequestCount = 0
    init(cardReplies: FakeTransport) { self.cardReplies = cardReplies }
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        if parseJSON(body)["action"] as? String == "retrieveMediaFile" {
            let isFirst = lock.withLock { () -> Bool in mediaRequestCount += 1; return mediaRequestCount == 1 }
            if !isFirst { try await Task.sleep(for: .seconds(30)) }
        }
        return try await cardReplies.send(body, timeout: timeout)
    }
}

@Test("A timeout keeps the cards inlined so far")
func loaderKeepsInlinedCardsOnTimeout() async {
    func makeCardJson(_ id: Int) -> String {
        #"{"cardId":\#(id),"question":"<img src=\"q.png\">","answer":"a","css":"c","deckName":"D"}"#
    }
    let fake = FakeTransport(replies: [
        makeReply(#"{"result":[1,2],"error":null}"#),
        makeReply(#"{"result":[\#(makeCardJson(1)),\#(makeCardJson(2))],"error":null}"#),
        makeReply(#"{"result":"aGk=","error":null}"#),
    ])
    let cards = await loadFlashcards(
        client: AnkiConnectClient(transport: HangAfterFirstMediaTransport(cardReplies: fake)),
        deck: "D", count: 2, timeout: .milliseconds(300))
    #expect(cards.count == 2)
    #expect(cards.filter { $0.question.contains("data:image/png") }.count == 1)
}

/// Records requests and hangs on media requests until cancelled.
private final class RecordingHangingMediaTransport: AnkiTransport, @unchecked Sendable {
    let cardReplies: FakeTransport
    private let lock = NSLock()
    private var mediaRequestCount = 0
    init(cardReplies: FakeTransport) { self.cardReplies = cardReplies }
    var mediaRequests: Int { lock.withLock { mediaRequestCount } }
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        if parseJSON(body)["action"] as? String == "retrieveMediaFile" {
            lock.withLock { mediaRequestCount += 1 }
            try await Task.sleep(for: .seconds(30))
        }
        return try await cardReplies.send(body, timeout: timeout)
    }
}

@Test("Cancelling the load stops further media requests")
func loaderStopsMediaRequestsOnCancel() async throws {
    func makeCardJson(_ id: Int) -> String {
        #"{"cardId":\#(id),"question":"<img src=\"q.png\">","answer":"a","css":"c","deckName":"D"}"#
    }
    let fake = FakeTransport(replies: [
        makeReply(#"{"result":[1,2],"error":null}"#),
        makeReply(#"{"result":[\#(makeCardJson(1)),\#(makeCardJson(2))],"error":null}"#),
    ])
    let transport = RecordingHangingMediaTransport(cardReplies: fake)
    let loadTask = Task { await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 2) }
    try await Task.sleep(for: .milliseconds(100))
    loadTask.cancel()
    _ = await loadTask.value
    try await Task.sleep(for: .milliseconds(200))
    #expect(transport.mediaRequests == 1)
}
