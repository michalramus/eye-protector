/// Loads up to `count` due cards, or nothing on any failure or timeout.
public func loadFlashcards(
    client: AnkiConnectClient,
    deck: String,
    count: Int,
    timeout: Duration = AnkiConnectClient.loadTimeout
) async -> [AnkiCard] {
    await withTaskGroup(of: [AnkiCard].self) { group in
        group.addTask {
            let dueCardIds = (try? await client.findCards(deck: deck)) ?? []
            let reviewCardIds = Array(dueCardIds.prefix(max(0, count)))
            guard !reviewCardIds.isEmpty else { return [] }
            return (try? await client.fetchCardsInfo(cardIds: reviewCardIds)) ?? []
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return []
        }
        let firstResult = await group.next() ?? []
        group.cancelAll()
        return firstResult
    }
}
