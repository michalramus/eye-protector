import Foundation

/// How often a re-check sends pause when nothing else needed fixing.
public struct PauseCadence: Sendable {
    private let interval: TimeInterval
    private var lastPausedAt: Date?

    public init(interval: TimeInterval) {
        self.interval = interval
    }

    public func isDue(at now: Date) -> Bool {
        guard let lastPausedAt else { return true }
        return now.timeIntervalSince(lastPausedAt) >= interval
    }

    public mutating func markPaused(at now: Date) {
        lastPausedAt = now
    }
}
