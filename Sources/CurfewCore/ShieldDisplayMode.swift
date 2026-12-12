import Foundation

/// What the agent puts on screen for a status.
public enum ShieldDisplayMode: Equatable, Sendable {
    case clear
    /// The shield with the string to type.
    case challenge(String)
    /// The shield with the unlock countdown text, nothing to type.
    case countdown(String)
    /// The shield with the cooldown countdown text, nothing to type.
    case cooldown(String)
    /// The shield with nothing to type and nothing counting down.
    case blocked
}

extension CurfewStatus {
    public var displayMode: ShieldDisplayMode {
        guard shield else { return .clear }
        if let delayRemaining {
            return .countdown(Self.makeCountdownText(remaining: delayRemaining))
        }
        if let cooldownRemaining {
            return .cooldown(Self.makeCooldownText(remaining: cooldownRemaining))
        }
        if let challenge { return .challenge(challenge) }
        return .blocked
    }
}

extension CurfewStatus {
    /// Remaining seconds, rounded up, as "mm:ss".
    public static func formatMinutesSeconds(remaining: TimeInterval) -> String {
        let seconds = Int(max(0, remaining).rounded(.up))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// The countdown line, with the remaining seconds rounded up.
    public static func makeCountdownText(remaining: TimeInterval) -> String {
        "Unlocking in " + formatMinutesSeconds(remaining: remaining)
    }

    /// The cooldown line, with the remaining seconds rounded up.
    public static func makeCooldownText(remaining: TimeInterval) -> String {
        "Challenge available in " + formatMinutesSeconds(remaining: remaining)
    }

    public static let coolingDownDetail =
        "The shield is back. The string to type appears when the countdown ends. It pauses while the Mac sleeps."

    public static let countingDownDetail = "The unlock is counting down. It pauses while the Mac sleeps."

    /// The sentence under the headline.
    public var detail: String {
        switch cause {
        case .daemonUnreachable:
            return "The curfew daemon is not answering, so there is nothing to type. "
                + "It is restarted automatically; this screen lifts when it is back."
        case .clockRolledBack:
            return "The system clock went backwards. The shield stays up until real time "
                + "catches up with where the clock used to be."
        default:
            let saveFailureText = hasSaveFailed == true ? " The state file could not be written; retrying." : ""
            if delayRemaining != nil {
                return Self.countingDownDetail + saveFailureText
            }
            if cooldownRemaining != nil {
                return Self.coolingDownDetail + saveFailureText
            }
            let graceMinutesText = "buys \(Int(grace / 60)) minutes. Bought so far: \(unlockCount)."
            let delaySeconds = Int((unlockDelay ?? 0).rounded(.up))
            guard delaySeconds > 0 else { return "Typing the string below " + graceMinutesText + saveFailureText }
            let delayText = delaySeconds % 60 == 0 ? "\(delaySeconds / 60)-minute" : "\(delaySeconds)-second"
            return "Typing the string below starts a \(delayText) countdown, then " + graceMinutesText + saveFailureText
        }
    }
}
