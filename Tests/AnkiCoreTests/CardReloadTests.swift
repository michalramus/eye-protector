import Foundation
import Testing

@testable import AnkiCore

private let cardReply = #"""
{"result":[{"cardId":7,"question":"<img src=\"a.png\">","answer":"a","css":"","deckName":"D","note":55}],"error":null}
"""#

/// Answers cardsInfo at once and never answers anything else.
private struct HangingMediaTransport: AnkiTransport {
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        let action = parseJSON(body)["action"] as? String
        if action == "cardsInfo" { return Data(cardReply.utf8) }
        try await Task.sleep(for: .seconds(30))
        return Data()
    }
}

@Test("Reloading returns the fresh card of the given id")
func reloadReturnsFreshCard() async throws {
    let reply = #"{"result":[{"cardId":7,"question":"q","answer":"a","css":"c","deckName":"D","note":55}],"error":null}"#
    let transport = FakeTransport(replies: [makeReply(reply)])

    let card = try await reloadCardWithImages(client: AnkiConnectClient(transport: transport), cardId: 7)

    #expect(card == AnkiCard(cardId: 7, question: "q", answer: "a", css: "c", deckName: "D", noteId: 55))
    let params = parseJSON(transport.requestBodies[0])["params"] as? [String: Any]
    #expect(params?["cards"] as? [Int] == [7])
}

@Test("Reloading fails when Anki cannot be reached")
func reloadFailsOnTransportError() async {
    struct Refused: Error {}
    let client = AnkiConnectClient(transport: FakeTransport(replies: [.failure(Refused())]))
    await #expect(throws: AnkiError.transport) { try await reloadCardWithImages(client: client, cardId: 7) }
}

@Test("Reloading gives the card without images when the pictures are too slow")
func reloadTimesOutWithoutImages() async throws {
    let started = ContinuousClock.now

    let card = try await reloadCardWithImages(
        client: AnkiConnectClient(transport: HangingMediaTransport()), cardId: 7, timeout: .milliseconds(200))

    #expect(card.question == #"<img src="a.png">"#)
    #expect(card.noteId == 55)
    #expect(ContinuousClock.now - started < .seconds(5))
}
