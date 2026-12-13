import Foundation

/// Counts polls in a row where the daemon speaks another protocol than this agent.
public struct DaemonMismatchCounter: Sendable {
    private let limit: Int
    private var mismatchesInRow = 0

    public init(limit: Int = 3) {
        self.limit = limit
    }

    /// Feeds one poll; true means the agent should exit and be relaunched.
    public mutating func observe(isMismatch: Bool) -> Bool {
        mismatchesInRow = isMismatch ? mismatchesInRow + 1 : 0
        return mismatchesInRow >= limit
    }
}
