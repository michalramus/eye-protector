/// Sends the grades, then syncs. Failures are returned, never thrown.
@discardableResult
public func submitGrades(_ answers: [AnkiAnswer], client: AnkiConnectClient) async -> [AnkiError] {
    guard !answers.isEmpty else { return [] }
    var failures: [AnkiError] = []
    do {
        try await client.answerCards(answers)
    } catch {
        let failure = error as? AnkiError ?? .transport
        failures.append(failure)
        if failure == .transport || failure == .cancelled { return failures }
    }
    do {
        try await client.sync()
    } catch {
        failures.append(error as? AnkiError ?? .transport)
    }
    return failures
}
