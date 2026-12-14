import Foundation
import Testing

@testable import AnkiCore

private let okReply = makeReply(#"{"result":null,"error":null}"#)
private let recordedReply = makeReply(#"{"result":[true],"error":null}"#)

private func readAction(_ body: Data) -> String? {
    parseJSON(body)["action"] as? String
}

private final class FailureLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [AnkiError] = []
    var failures: [AnkiError] { lock.withLock { recorded } }
    func record(_ failure: AnkiError) { lock.withLock { recorded.append(failure) } }
}

private func makeQueue(replies: [Result<Data, Error>], log: FailureLog) -> (AnkiWriteQueue, FakeTransport) {
    let transport = FakeTransport(replies: replies)
    let queue = AnkiWriteQueue(client: AnkiConnectClient(transport: transport)) { log.record($0) }
    return (queue, transport)
}

@Test("Answers go out in order, then sync")
func queueSendsAnswersThenSync() async {
    let log = FailureLog()
    let (queue, transport) = makeQueue(replies: [recordedReply, recordedReply, okReply], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    queue.enqueueAnswer(AnkiAnswer(cardId: 2, ease: 1))
    queue.enqueueSync()
    await queue.finish()

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "answerCards", "sync"])
    #expect(log.failures.isEmpty)
}

@Test("A transport failure on an answer skips the next sync")
func queueSkipsSyncAfterTransportFailure() async {
    struct Refused: Error {}
    let log = FailureLog()
    let (queue, transport) = makeQueue(replies: [.failure(Refused())], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    queue.enqueueSync()
    await queue.finish()

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards"])
    #expect(log.failures == [.transport])
}

@Test("A cancelled answer skips the next sync")
func queueSkipsSyncAfterCancellation() async {
    let log = FailureLog()
    let (queue, transport) = makeQueue(replies: [.failure(CancellationError())], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    queue.enqueueSync()
    await queue.finish()

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards"])
    #expect(log.failures == [.cancelled])
}

@Test("An Anki error on an answer still syncs")
func queueSyncsAfterAnkiError() async {
    let log = FailureLog()
    let (queue, transport) = makeQueue(
        replies: [makeReply(#"{"result":null,"error":"nope"}"#), okReply], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    queue.enqueueSync()
    await queue.finish()

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "sync"])
    #expect(log.failures == [.anki("nope")])
}

@Test("A card Anki did not record is reported and sync still runs")
func queueSyncsAfterUnrecordedCard() async {
    let log = FailureLog()
    let (queue, transport) = makeQueue(
        replies: [makeReply(#"{"result":[false],"error":null}"#), okReply], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 6, ease: 1))
    queue.enqueueSync()
    await queue.finish()

    #expect(log.failures == [.cardsNotRecorded([6])])
    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "sync"])
}

@Test("A sync failure is reported")
func queueReportsSyncFailure() async {
    let log = FailureLog()
    let (queue, _) = makeQueue(
        replies: [makeReply(#"{"result":null,"error":"sync failed"}"#)], log: log)

    queue.enqueueSync()
    await queue.finish()

    #expect(log.failures == [.anki("sync failed")])
}

@Test("The skipped sync does not carry over to the next review")
func queueSkipIsOneShot() async {
    struct Refused: Error {}
    let log = FailureLog()
    let (queue, transport) = makeQueue(replies: [.failure(Refused()), recordedReply, okReply], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    queue.enqueueSync()
    queue.enqueueAnswer(AnkiAnswer(cardId: 2, ease: 3))
    queue.enqueueSync()
    await queue.finish()

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "answerCards", "sync"])
}

@Test("An early transport failure does not skip sync after a later success")
func queueSyncsAfterLaterSuccess() async {
    struct Refused: Error {}
    let log = FailureLog()
    let (queue, transport) = makeQueue(replies: [.failure(Refused()), recordedReply, okReply], log: log)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    queue.enqueueAnswer(AnkiAnswer(cardId: 2, ease: 3))
    queue.enqueueSync()
    await queue.finish()

    #expect(transport.requestBodies.compactMap(readAction) == ["answerCards", "answerCards", "sync"])
}

@Test("The queue records when it last had Anki work")
func queueRecordsActivity() async {
    let activity = AnkiActivity()
    let transport = FakeTransport(replies: [recordedReply, okReply])
    let queue = AnkiWriteQueue(client: AnkiConnectClient(transport: transport), activity: activity) { _ in }
    #expect(activity.lastTime == nil)

    queue.enqueueAnswer(AnkiAnswer(cardId: 1, ease: 3))
    #expect(activity.lastTime != nil)
    let enqueuedTime = activity.lastTime
    queue.enqueueSync()
    await queue.finish()

    #expect(activity.lastTime! >= enqueuedTime!)
}
