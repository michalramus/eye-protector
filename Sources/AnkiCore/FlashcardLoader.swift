import Foundation

/// Loads up to `count` due cards, or nothing on any failure or timeout.
/// Returns at the timeout even if the transport ignores cancellation.
public func loadFlashcards(
    client: AnkiConnectClient,
    deck: String,
    count: Int,
    timeout: Duration = AnkiConnectClient.loadTimeout
) async -> [AnkiCard] {
    let race = FirstResultRace()
    return await withCheckedContinuation { continuation in
        let loadTask = Task {
            let dueCardIds = (try? await client.findCards(deck: deck)) ?? []
            let reviewCardIds = Array(dueCardIds.prefix(max(0, count)))
            guard !reviewCardIds.isEmpty else { return [AnkiCard]() }
            return (try? await client.fetchCardsInfo(cardIds: reviewCardIds)) ?? []
        }
        Task {
            let loadedCards = await loadTask.value
            if race.claim() { continuation.resume(returning: loadedCards) }
        }
        Task {
            try? await Task.sleep(for: timeout)
            if race.claim() {
                loadTask.cancel()
                continuation.resume(returning: [])
            }
        }
    }
}

/// Lets exactly one of the competing tasks deliver the result.
private final class FirstResultRace: @unchecked Sendable {
    private let lock = NSLock()
    private var isClaimed = false

    func claim() -> Bool {
        lock.withLock {
            defer { isClaimed = true }
            return !isClaimed
        }
    }
}
