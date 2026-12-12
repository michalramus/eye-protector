import Foundation

/// Loads up to `count` randomly picked due cards, or nothing on any failure, timeout or cancellation.
/// Returns at the timeout even if the transport ignores cancellation.
/// Cards are inlined with their Anki images; if that is not done by the timeout, the cards come without images.
public func loadFlashcards(
    client: AnkiConnectClient,
    deck: String,
    count: Int,
    timeout: Duration = AnkiConnectClient.loadTimeout,
    generator: some RandomNumberGenerator & Sendable = SystemRandomNumberGenerator()
) async -> [AnkiCard] {
    let race = FirstResultRace()
    let loadTask = Task {
        let dueCardIds = (try? await client.findCards(deck: deck)) ?? []
        var cardPicker = generator
        let reviewCardIds = Array(dueCardIds.shuffled(using: &cardPicker).prefix(max(0, count)))
        guard !reviewCardIds.isEmpty else { return [AnkiCard]() }
        guard let fetchedCards = try? await client.fetchCardsInfo(cardIds: reviewCardIds) else { return [] }
        race.setFallback(fetchedCards)
        var imageCards: [AnkiCard] = []
        for fetchedCard in fetchedCards {
            imageCards.append(await inlineCardImages(fetchedCard, client: client))
        }
        return imageCards
    }
    let timerTask = Task {
        try? await Task.sleep(for: timeout)
        race.finishWithFallback()
    }
    let watchTask = Task {
        race.finish(with: await loadTask.value)
    }
    return await withTaskCancellationHandler {
        let cards = await race.waitForResult()
        loadTask.cancel()
        timerTask.cancel()
        watchTask.cancel()
        return cards
    } onCancel: {
        race.finish(with: [])
    }
}

/// Delivers the first result given to `finish`, to whoever waits for it.
private final class FirstResultRace: @unchecked Sendable {
    private let lock = NSLock()
    private var fallbackCards: [AnkiCard] = []
    private var firstResult: [AnkiCard]?
    private var waiter: CheckedContinuation<[AnkiCard], Never>?

    /// The cards to deliver if the timeout hits before the final result.
    func setFallback(_ cards: [AnkiCard]) {
        lock.withLock { fallbackCards = cards }
    }

    func finishWithFallback() {
        finish(with: lock.withLock { fallbackCards })
    }

    func finish(with cards: [AnkiCard]) {
        let waitingContinuation = lock.withLock { () -> CheckedContinuation<[AnkiCard], Never>? in
            guard firstResult == nil else { return nil }
            firstResult = cards
            defer { waiter = nil }
            return waiter
        }
        waitingContinuation?.resume(returning: cards)
    }

    func waitForResult() async -> [AnkiCard] {
        await withCheckedContinuation { continuation in
            let readyResult = lock.withLock { () -> [AnkiCard]? in
                if firstResult == nil { waiter = continuation }
                return firstResult
            }
            if let readyResult { continuation.resume(returning: readyResult) }
        }
    }
}
