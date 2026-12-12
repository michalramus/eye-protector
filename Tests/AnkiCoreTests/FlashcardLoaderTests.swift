import Foundation
import Testing

@testable import AnkiCore

private func makeCardsInfoReply(count: Int) -> Result<Data, Error> {
    let cards = (1...count).map {
        #"{"cardId":\#($0),"question":"q\#($0)","answer":"a\#($0)","css":"c","deckName":"D"}"#
    }
    return makeReply(#"{"result":[\#(cards.joined(separator: ","))],"error":null}"#)
}

@Test("Loader returns the first N due cards")
func loaderReturnsLimitedCards() async {
    let transport = FakeTransport(replies: [
        makeReply(#"{"result":[1,2,3],"error":null}"#),
        makeCardsInfoReply(count: 2),
    ])
    let cards = await loadFlashcards(client: AnkiConnectClient(transport: transport), deck: "D", count: 2)

    #expect(cards.map(\.cardId) == [1, 2])
    let infoParams = parseJSON(transport.requestBodies[1])["params"] as? [String: Any]
    #expect(infoParams?["cards"] as? [Int] == [1, 2])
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
