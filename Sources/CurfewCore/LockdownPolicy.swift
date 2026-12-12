import Foundation

/// When uninstalling and config changes are locked: from a fixed lead before
/// the shield rises until the blocked stretch ends.
public struct LockdownPolicy: Sendable {
    public let schedule: Schedule

    public init(schedule: Schedule) {
        self.schedule = schedule
    }

    /// When the lockdown running at `now` ends, or nil when none is running.
    public func getLockdownEnd(now: Date) -> Date? {
        guard let shieldRise = schedule.nextShieldRise(after: now) else { return nil }
        return schedule.nextShieldFall(after: shieldRise)
    }

    public func isLockdownActive(now: Date) -> Bool {
        getLockdownEnd(now: now) != nil
    }
}
