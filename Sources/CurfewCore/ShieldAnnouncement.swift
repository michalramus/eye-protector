import Foundation

extension ShieldDecision {
    /// Whether the shield is on screen. A running unlock delay keeps it up.
    public var isShieldUp: Bool {
        switch self {
        case .shielded, .delaying, .cooling: true
        case .clear, .warning: false
        }
    }

    /// The event-log line for a change of decision, or nil when nothing worth logging happened.
    public static func makeAnnouncement(
        from previousDecision: ShieldDecision?,
        to decision: ShieldDecision,
        delayEnd: DelayEnd? = nil
    ) -> String? {
        let wasUp = previousDecision?.isShieldUp ?? false
        let wasDelaying = if case .delaying? = previousDecision { true } else { false }
        let wasCooling = if case .cooling? = previousDecision { true } else { false }
        let isCancelled = wasDelaying && delayEnd == nil

        switch decision {
        case .delaying:
            return wasDelaying ? nil : "delay started"
        case .cooling(let reason, _):
            guard !wasCooling else { return nil }
            return wasUp ? "cooldown started" : "shield up (\(reason.text)), cooldown started"
        case .shielded(let reason):
            if delayEnd == .unlockLost { return "unlock lost (state not written)" }
            if delayEnd == .finished { return nil }
            if wasCooling {
                return reason == .clockRolledBack ? "cooldown cancelled (\(reason.text))" : "cooldown finished"
            }
            if isCancelled { return "delay cancelled (\(reason.text))" }
            return wasUp && !wasDelaying ? nil : "shield up (\(reason.text))"
        case .clear, .warning:
            if delayEnd == .unlockLost { return "unlock lost (state not written)" }
            if isCancelled { return "delay cancelled (period ended)" }
            return wasUp ? "shield down" : nil
        }
    }
}

/// How a delay that was running came to an end, when it did not simply get cancelled.
public enum DelayEnd: Equatable, Sendable {
    /// The delay ran out and the grace was saved.
    case finished
    /// The delay ran out, the grace could not be saved, and then the period ended.
    case unlockLost
}

extension ShieldReason {
    /// Short words for the event log.
    public var text: String {
        switch self {
        case .schedule(let period): period.rawValue
        case .clockRolledBack: "clock rolled back"
        }
    }
}
