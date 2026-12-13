import Foundation

/// When the agent may exit to be relaunched on a newer binary.
public enum AgentRestartPolicy {
    /// A stale protocol restarts at once; a changed binary waits until the shield is down.
    public static func shouldRestart(isBinaryChanged: Bool, isProtocolMismatched: Bool, isShieldUp: Bool) -> Bool {
        isProtocolMismatched || (isBinaryChanged && !isShieldUp)
    }
}
