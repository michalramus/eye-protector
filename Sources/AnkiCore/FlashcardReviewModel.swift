import Observation

/// Drives the optional flashcard review that runs before a session starts.
@MainActor
@Observable
public final class FlashcardReviewModel {
    public enum Phase: Equatable {
        case idle
        case loading
        case reviewing
    }

    public private(set) var phase: Phase = .idle

    private let loadCards: @Sendable () async -> [AnkiCard]
    private let submitAnswers: @MainActor ([AnkiAnswer]) -> Void
    private let startSession: @MainActor () -> Void

    public init(
        loadCards: @escaping @Sendable () async -> [AnkiCard],
        submitAnswers: @escaping @MainActor ([AnkiAnswer]) -> Void,
        startSession: @escaping @MainActor () -> Void
    ) {
        self.loadCards = loadCards
        self.submitAnswers = submitAnswers
        self.startSession = startSession
    }

    private var loadTask: Task<Void, Never>?

    public func begin(isEnabled: Bool) {
        guard phase == .idle else { return }
        guard isEnabled else {
            startSession()
            return
        }
        phase = .loading
        loadTask = Task { [loadCards] in
            let cards = await loadCards()
            finishLoading(with: cards)
        }
    }

    /// Lets tests wait for the load to settle.
    func waitForLoad() async {
        await loadTask?.value
    }

    private func finishLoading(with cards: [AnkiCard]) {
        phase = .idle
        startSession()
    }
}
