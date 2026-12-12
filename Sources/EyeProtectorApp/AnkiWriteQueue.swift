import AnkiCore
import os

/// Sends grades and the final sync to Anki one after another, off the main thread.
@MainActor
final class AnkiWriteQueue {
    private nonisolated static let logger = Logger(subsystem: "eye-protector", category: "anki")

    private let client: AnkiConnectClient
    private var lastWrite: Task<Void, Never>?

    init(client: AnkiConnectClient) {
        self.client = client
    }

    func enqueueAnswer(_ answer: AnkiAnswer) {
        enqueue { client in
            do { try await client.answerCards([answer]) } catch {
                Self.logger.error("Anki answer failed: \(String(describing: error))")
            }
        }
    }

    func enqueueSync() {
        enqueue { client in
            do { try await client.sync() } catch {
                Self.logger.error("Anki sync failed: \(String(describing: error))")
            }
        }
    }

    private func enqueue(_ work: @escaping @Sendable (AnkiConnectClient) async -> Void) {
        let previousWrite = lastWrite
        let client = client
        lastWrite = Task.detached {
            await previousWrite?.value
            await work(client)
        }
    }
}
