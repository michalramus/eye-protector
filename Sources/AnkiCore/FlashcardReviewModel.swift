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

    private let loadCards: @Sendable (String, Int) async -> [AnkiCard]
    private let submitAnswer: @MainActor (AnkiAnswer) -> Void
    private let syncAnki: @MainActor () -> Void
    private let startSession: @MainActor () -> Void

    public init(
        loadCards: @escaping @Sendable (String, Int) async -> [AnkiCard],
        submitAnswer: @escaping @MainActor (AnkiAnswer) -> Void,
        syncAnki: @escaping @MainActor () -> Void,
        startSession: @escaping @MainActor () -> Void
    ) {
        self.loadCards = loadCards
        self.submitAnswer = submitAnswer
        self.syncAnki = syncAnki
        self.startSession = startSession
    }

    private var loadTask: Task<Void, Never>?

    public func begin(isEnabled: Bool, deck: String, count: Int) {
        guard phase == .idle else { return }
        guard isEnabled else {
            startSession()
            return
        }
        phase = .loading
        loadTask = Task { [loadCards] in
            let cards = await loadCards(deck, count)
            finishLoading(with: cards)
        }
    }

    /// Lets tests wait for the load to settle.
    func waitForLoad() async {
        await loadTask?.value
    }

    private func finishLoading(with cards: [AnkiCard]) {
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
        let previousAnswerCount = nextSession.answers.count
        nextSession.grade(ease: ease)
        session = nextSession
        if let givenAnswer = nextSession.answers.last,
            nextSession.answers.count > previousAnswerCount
        {
            submitAnswer(givenAnswer)
        }
        guard nextSession.state == .finished else { return }
        syncAnki()
        session = nil
        phase = .idle
        startSession()
    }
}
