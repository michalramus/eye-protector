import Foundation
import Testing

@testable import AnkiCore

private let okReply = makeReply(#"{"result":null,"error":null}"#)
private let recordedReply = makeReply(#"{"result":[true],"error":null}"#)

private func readAction(_ body: Data) -> String? {
    parseJSON(body)["action"] as? String
}

@Test("Grades are sent first, then sync")
func submitSendsGradesThenSync() async {
    let transport = FakeTransport(replies: [recordedReply, okReply])
    let client = AnkiConnectClient(transport: transport)

    let failures = await submitGrades([AnkiAnswer(cardId: 1, ease: 3)], client: client)

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "sync"])
    #expect(failures.isEmpty)
}

@Test("A sync failure is reported but does not throw")
func submitIgnoresSyncFailure() async {
    let transport = FakeTransport(replies: [recordedReply, makeReply(#"{"result":null,"error":"sync failed"}"#)])
    let failures = await submitGrades(
        [AnkiAnswer(cardId: 1, ease: 3)], client: AnkiConnectClient(transport: transport))
    #expect(failures == [.anki("sync failed")])
}

@Test("A grade failure is reported and sync is still tried")
func submitSyncsAfterGradeFailure() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":null,"error":"nope"}"#), okReply])
    let failures = await submitGrades(
        [AnkiAnswer(cardId: 1, ease: 3)], client: AnkiConnectClient(transport: transport))
    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "sync"])
    #expect(failures == [.anki("nope")])
}

@Test("No grades means nothing is sent")
func submitNothingWhenNoGrades() async {
    let transport = FakeTransport()
    let failures = await submitGrades([], client: AnkiConnectClient(transport: transport))
    #expect(transport.requestBodies.isEmpty)
    #expect(failures.isEmpty)
}

@Test("A transport failure on grades skips sync")
func submitSkipsSyncWhenUnreachable() async {
    struct Refused: Error {}
    let transport = FakeTransport(replies: [.failure(Refused())])
    let failures = await submitGrades(
        [AnkiAnswer(cardId: 1, ease: 3)], client: AnkiConnectClient(transport: transport))
    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards"])
    #expect(failures == [.transport])
}

@Test("Cards Anki did not record are reported and sync still runs")
func submitReportsUnrecordedCards() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[true,false],"error":null}"#), okReply])
    let failures = await submitGrades(
        [AnkiAnswer(cardId: 5, ease: 3), AnkiAnswer(cardId: 6, ease: 1)],
        client: AnkiConnectClient(transport: transport))
    #expect(failures == [.cardsNotRecorded([6])])
    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "sync"])
}

@Test("Cancellation stops submitting without calling sync")
func submitStopsOnCancellation() async {
    let transport = FakeTransport(replies: [.failure(CancellationError())])
    let failures = await submitGrades(
        [AnkiAnswer(cardId: 1, ease: 3)], client: AnkiConnectClient(transport: transport))
    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards"])
    #expect(failures == [.cancelled])
}

@Test("Missing result flags count as not recorded")
func submitTreatsMissingFlagsAsUnrecorded() async {
    let transport = FakeTransport(replies: [makeReply(#"{"result":[true],"error":null}"#), okReply])
    let failures = await submitGrades(
        [AnkiAnswer(cardId: 5, ease: 3), AnkiAnswer(cardId: 6, ease: 1)],
        client: AnkiConnectClient(transport: transport))
    #expect(failures == [.cardsNotRecorded([6])])
}
