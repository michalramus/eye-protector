/// Sends grades and syncs to Anki one after another, off the caller's thread.
/// A sync is skipped when the latest answer failed because Anki was unreachable or the call was cancelled.
public final class AnkiWriteQueue: Sendable {
    private enum Command: Sendable {
        case answer(AnkiAnswer)
        case sync
    }

    private let commands: AsyncStream<Command>.Continuation
    private let worker: Task<Void, Never>
    private let activity: AnkiActivity

    public init(
        client: AnkiConnectClient, activity: AnkiActivity = AnkiActivity(),
        onFailure: @escaping @Sendable (AnkiError) -> Void) {
        let (stream, continuation) = AsyncStream<Command>.makeStream()
        commands = continuation
        self.activity = activity
        worker = Task.detached {
            var isAnkiUnreachable = false
            for await command in stream {
                defer { activity.markNow() }
                switch command {
                case .answer(let answer):
                    do {
                        try await client.answerCards([answer])
                        isAnkiUnreachable = false
                    } catch {
                        let failure = error as? AnkiError ?? .transport
                        onFailure(failure)
                        isAnkiUnreachable = failure == .transport || failure == .cancelled
                    }
                case .sync:
                    if isAnkiUnreachable {
                        isAnkiUnreachable = false
                        continue
                    }
                    do { try await client.sync() } catch {
                        onFailure(error as? AnkiError ?? .transport)
                    }
                }
            }
        }
    }

    public func enqueueAnswer(_ answer: AnkiAnswer) {
        activity.markNow()
        commands.yield(.answer(answer))
    }

    public func enqueueSync() {
        activity.markNow()
        commands.yield(.sync)
    }

    /// Waits until everything queued so far is sent; no more commands are accepted.
    func finish() async {
        commands.finish()
        await worker.value
    }
}
