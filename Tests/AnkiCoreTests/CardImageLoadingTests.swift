import Foundation
import Testing

@testable import AnkiCore

private let sampleCard = AnkiCard(
    cardId: 1, question: #"<img src="q.png">"#, answer: #"<img src="a.gif">"#, css: "c", deckName: "D")

private func makeMediaReply(_ text: String) -> Result<Data, Error> {
    makeReply(#"{"result":"\#(Data(text.utf8).base64EncodedString())","error":null}"#)
}

@Test("Inlines the images of the question and the answer")
func inlinesQuestionAndAnswerImages() async {
    let transport = FakeTransport(replies: [makeMediaReply("one"), makeMediaReply("two")])
    let inlinedCard = await inlineCardImages(sampleCard, client: AnkiConnectClient(transport: transport))

    #expect(inlinedCard.question == #"<img src="data:image/png;base64,\#(Data("one".utf8).base64EncodedString())">"#)
    #expect(inlinedCard.answer == #"<img src="data:image/gif;base64,\#(Data("two".utf8).base64EncodedString())">"#)
    #expect(inlinedCard.cardId == 1 && inlinedCard.css == "c" && inlinedCard.deckName == "D")
}

@Test("Images beyond the byte cap stay as they are")
func capsInlinedBytes() async {
    let transport = FakeTransport(replies: [makeMediaReply("abc"), makeMediaReply("def")])
    let inlinedCard = await inlineCardImages(
        sampleCard, client: AnkiConnectClient(transport: transport), maxTotalBytes: 5)

    #expect(inlinedCard.question.contains("data:image/png"))
    #expect(inlinedCard.answer == sampleCard.answer)
}

@Test("A missing file or a failed request leaves that image as it is")
func keepsImagesThatCannotBeFetched() async {
    struct Refused: Error {}
    let transport = FakeTransport(replies: [makeReply(#"{"result":false,"error":null}"#), .failure(Refused())])
    let inlinedCard = await inlineCardImages(sampleCard, client: AnkiConnectClient(transport: transport))
    #expect(inlinedCard == sampleCard)
}

@Test("Each filename is fetched once and unknown types are not fetched")
func fetchesEachImageOnce() async {
    let card = AnkiCard(
        cardId: 1, question: #"<img src="q.png"><img src="doc.pdf">"#, answer: #"<img src="q.png">"#,
        css: "", deckName: "D")
    let transport = FakeTransport(replies: [makeMediaReply("one")])
    let inlinedCard = await inlineCardImages(card, client: AnkiConnectClient(transport: transport))

    #expect(transport.requestBodies.count == 1)
    #expect(inlinedCard.answer.contains("data:image/png"))
}

@Test("No more media requests once the byte cap is used up")
func stopsFetchingAtCap() async {
    let card = AnkiCard(
        cardId: 1, question: #"<img src="a.png"><img src="b.png"><img src="c.png">"#, answer: "", css: "", deckName: "D")
    let transport = FakeTransport(replies: [makeMediaReply("abc"), makeMediaReply("def"), makeMediaReply("ghi")])
    _ = await inlineCardImages(card, client: AnkiConnectClient(transport: transport), maxTotalBytes: 3)
    #expect(transport.requestBodies.count == 1)
}

/// Fails every request as cancelled.
private struct CancelledTransport: AnkiTransport {
    let requests: FakeTransport
    func send(_ body: Data, timeout: Duration) async throws -> Data {
        _ = try await requests.send(body, timeout: timeout)
        throw CancellationError()
    }
}

@Test("A cancelled media request stops the image loop")
func stopsOnCancelledRequest() async {
    let card = AnkiCard(
        cardId: 1, question: #"<img src="a.png"><img src="b.png">"#, answer: "", css: "", deckName: "D")
    let recorder = FakeTransport()
    let client = AnkiConnectClient(transport: CancelledTransport(requests: recorder))
    _ = await inlineCardImages(card, client: client)
    #expect(recorder.requestBodies.count == 1)
}

@Test("A cancelled task sends no media requests")
func stopsWhenTaskIsCancelled() async {
    let recorder = FakeTransport()
    let client = AnkiConnectClient(transport: recorder)
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await inlineCardImages(sampleCard, client: client)
    }
    _ = await task.value
    #expect(recorder.requestBodies.isEmpty)
}

@Test("A missing raw name falls back to the percent-decoded name")
func fallsBackToPercentDecodedName() async {
    let card = AnkiCard(cardId: 1, question: #"<img src="my%20cat.png">"#, answer: "", css: "", deckName: "D")
    let transport = FakeTransport(replies: [makeReply(#"{"result":false,"error":null}"#), makeMediaReply("hi")])
    let inlinedCard = await inlineCardImages(card, client: AnkiConnectClient(transport: transport))

    let filenames = transport.requestBodies.map { (parseJSON($0)["params"] as? [String: Any])?["filename"] as? String }
    #expect(filenames == ["my%20cat.png", "my cat.png"])
    #expect(inlinedCard.question.contains("data:image/png;base64,aGk="))
}

@Test("A literal percent name that exists is used without the fallback")
func usesLiteralPercentName() async {
    let card = AnkiCard(cardId: 1, question: #"<img src="a%41.png">"#, answer: "", css: "", deckName: "D")
    let transport = FakeTransport(replies: [makeMediaReply("hi")])
    let inlinedCard = await inlineCardImages(card, client: AnkiConnectClient(transport: transport))
    #expect(transport.requestBodies.count == 1)
    #expect(inlinedCard.question.contains("data:image/png"))
}
