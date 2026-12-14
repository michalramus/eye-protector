import Foundation

/// Decides when the Mac must be kept from idle sleep.
public enum SleepPolicy {
    /// True while the unlock delay or the challenge cooldown still has time left.
    public static func shouldKeepAwake(delayRemaining: TimeInterval?, cooldownRemaining: TimeInterval?) -> Bool {
        (delayRemaining ?? 0) > 0 || (cooldownRemaining ?? 0) > 0
    }
}
