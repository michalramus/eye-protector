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
    public private(set) var session: FlashcardSession?
    private var totalCardCount = 0

    /// "1/2" style position of the card being shown.
    public var progressText: String {
        guard let session else { return "" }
        return "\(min(session.answers.count + 1, totalCardCount))/\(totalCardCount)"
    }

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
            guard !Task.isCancelled else { return }
            finishLoading(with: cards)
        }
    }

    /// Lets tests wait for the load to settle.
    func waitForLoad() async {
        await loadTask?.value
    }

    /// Leaves the review without starting a session; only grades already given are submitted.
    public func abandon() {
        guard phase != .idle else { return }
        loadTask?.cancel()
        loadTask = nil
        let givenAnswers = session?.answers ?? []
        session = nil
        phase = .idle
        if !givenAnswers.isEmpty { submitAnswers(givenAnswers) }
    }

    private func finishLoading(with cards: [AnkiCard]) {
        guard phase == .loading else { return }
        guard !cards.isEmpty else {
            phase = .idle
            startSession()
            return
        }
        totalCardCount = cards.count
        session = FlashcardSession(cards: cards)
        phase = .reviewing
    }

    public func revealAnswer() {
        guard phase == .reviewing else { return }
        session?.revealAnswer()
    }

    public func grade(ease: Int) {
        guard phase == .reviewing, var nextSession = session else { return }
        nextSession.grade(ease: ease)
        session = nextSession
        guard nextSession.state == .finished else { return }
        submitAnswers(nextSession.answers)
        session = nil
        phase = .idle
        startSession()
    }
}
