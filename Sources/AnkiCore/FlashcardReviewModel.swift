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
    /// The open note editor; nil when the card is shown for review.
    public private(set) var editor: CardEditModel?
    public var isEditing: Bool { editor != nil }
    private var totalCardCount = 0
    private var editSerial = 0
    private var siblingRefreshTask: Task<Void, Never>?

    /// "1/2" style position of the card being shown.
    public var progressText: String {
        guard let session else { return "" }
        return "\(min(session.answers.count + 1, totalCardCount))/\(totalCardCount)"
    }

    private let loadCards: @Sendable (String, Int) async -> [AnkiCard]
    private let submitAnswer: @MainActor (AnkiAnswer) -> Void
    private let syncAnki: @MainActor () -> Void
    private let startSession: @MainActor () -> Void
    private let fetchNote: @Sendable (Int) async throws -> AnkiNote
    private let saveNoteFields: @Sendable (Int, [String: String]) async throws -> Void
    private let reloadCard: @Sendable (Int) async throws -> AnkiCard

    public init(
        loadCards: @escaping @Sendable (String, Int) async -> [AnkiCard],
        submitAnswer: @escaping @MainActor (AnkiAnswer) -> Void,
        syncAnki: @escaping @MainActor () -> Void,
        startSession: @escaping @MainActor () -> Void,
        fetchNote: @escaping @Sendable (Int) async throws -> AnkiNote = { _ in throw AnkiError.transport },
        saveNoteFields: @escaping @Sendable (Int, [String: String]) async throws -> Void = { _, _ in
            throw AnkiError.transport
        },
        reloadCard: @escaping @Sendable (Int) async throws -> AnkiCard = { _ in throw AnkiError.transport }
    ) {
        self.loadCards = loadCards
        self.submitAnswer = submitAnswer
        self.syncAnki = syncAnki
        self.startSession = startSession
        self.fetchNote = fetchNote
        self.saveNoteFields = saveNoteFields
        self.reloadCard = reloadCard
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

    /// Opens the note editor for the card on screen.
    public func startEditing() {
        guard phase == .reviewing, editor == nil else { return }
        let shownCard: AnkiCard
        switch session?.state {
        case .showingQuestion(let card), .showingAnswer(let card): shownCard = card
        default: return
        }
        guard shownCard.noteId != 0 else { return }
        editSerial += 1
        let openedEditSerial = editSerial
        editor = CardEditModel(
            cardId: shownCard.cardId,
            noteId: shownCard.noteId,
            fetchNote: fetchNote,
            saveFields: saveNoteFields,
            reloadCard: reloadCard,
            onSaved: { [weak self] editedCard in
                self?.session?.replaceCurrentCard(with: editedCard)
                self?.closeEditor(ifSerial: openedEditSerial)
                self?.refreshQueuedCards(ofNoteId: editedCard.noteId)
            },
            onCancelled: { [weak self] in self?.closeEditor(ifSerial: openedEditSerial) }
        )
    }

    private func closeEditor(ifSerial closingEditSerial: Int) {
        if editSerial == closingEditSerial { editor = nil }
    }

    /// Reloads the waiting cards of the edited note so they show the new text.
    private func refreshQueuedCards(ofNoteId noteId: Int) {
        guard noteId != 0, let queuedCardIds = session?.getQueuedCardIds(forNoteId: noteId),
            !queuedCardIds.isEmpty
        else { return }
        siblingRefreshTask?.cancel()
        siblingRefreshTask = Task { [reloadCard] in
            for queuedCardId in queuedCardIds {
                guard let reloadedCard = try? await reloadCard(queuedCardId), !Task.isCancelled else { continue }
                session?.replaceQueuedCard(with: reloadedCard)
            }
        }
    }

    /// Lets tests wait for the queued cards to refresh.
    func waitForSiblingRefresh() async {
        await siblingRefreshTask?.value
    }

    public func revealAnswer() {
        guard phase == .reviewing, !isEditing else { return }
        session?.revealAnswer()
    }

    public func grade(ease: Int) {
        guard phase == .reviewing, !isEditing, var nextSession = session else { return }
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
