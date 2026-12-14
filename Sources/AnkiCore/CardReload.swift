/// How long a reloaded card may wait for its pictures before it is shown without them.
public let cardReloadTimeout: Duration = .seconds(5)

/// Fetches the card again with its images inlined; at the timeout it returns the card without them.
public func reloadCardWithImages(
    client: AnkiConnectClient,
    cardId: Int,
    timeout: Duration = cardReloadTimeout
) async throws -> AnkiCard {
    guard let freshCard = try await client.fetchCardsInfo(cardIds: [cardId]).first else {
        throw AnkiError.invalidResponse
    }
    let race = FirstResultRace()
    race.setFallback([freshCard])
    let inlineTask = Task {
        race.finish(with: [await inlineCardImages(freshCard, client: client)])
    }
    let timerTask = Task {
        try? await Task.sleep(for: timeout)
        race.finishWithFallback()
    }
    return await withTaskCancellationHandler {
        let reloadedCards = await race.waitForResult()
        inlineTask.cancel()
        timerTask.cancel()
        return reloadedCards.first ?? freshCard
    } onCancel: {
        race.finish(with: [freshCard])
    }
}
