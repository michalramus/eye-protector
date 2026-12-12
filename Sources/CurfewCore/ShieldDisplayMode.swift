import Foundation

/// What the agent puts on screen for a status.
public enum ShieldDisplayMode: Equatable, Sendable {
    case clear
    /// The shield with the string to type.
    case challenge(String)
    /// The shield with the unlock countdown text, nothing to type.
    case countdown(String)
    /// The shield with nothing to type and nothing counting down.
    case blocked
}

extension CurfewStatus {
    public var displayMode: ShieldDisplayMode {
        guard shield else { return .clear }
        if let delayRemaining {
            let seconds = Int(max(0, delayRemaining).rounded(.up))
            return .countdown(String(format: "Unlocking in %02d:%02d", seconds / 60, seconds % 60))
        }
        if let challenge { return .challenge(challenge) }
        return .blocked
    }
}
