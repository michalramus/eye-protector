import Foundation

/// When uninstalling and config changes are locked: from a fixed lead before
/// the shield rises until the blocked stretch ends.
public struct LockdownPolicy: Sendable {
    /// How long before the shield rises the lockdown starts. Fixed, not config.
    public static let lead: TimeInterval = 2 * 3600

    public let schedule: Schedule

    public init(schedule: Schedule) {
        self.schedule = schedule
    }

    /// When the lockdown running at `now` ends, or nil when none is running.
    /// Ignores grace: an unlock does not end the lockdown.
    /// A blocked stretch with no fall in sight ends at `distantFuture`.
    public func getLockdownEnd(now: Date) -> Date? {
        if schedule.period(at: now) != .free {
            return schedule.nextShieldFall(after: now) ?? .distantFuture
        }
        guard let shieldRise = schedule.nextShieldRise(after: now),
            shieldRise.timeIntervalSince(now) <= Self.lead
        else { return nil }
        return schedule.nextShieldFall(after: shieldRise) ?? .distantFuture
    }

    public func isLockdownActive(now: Date) -> Bool {
        getLockdownEnd(now: now) != nil
    }
}
