import Foundation

extension ShieldDecision {
    /// Whether the shield is on screen. A running unlock delay keeps it up.
    public var isShieldUp: Bool {
        switch self {
        case .shielded, .delaying: true
        case .clear, .warning: false
        }
    }

    /// The event-log line for a change of decision, or nil when nothing worth logging happened.
    public static func makeAnnouncement(
        from previous: ShieldDecision?,
        to decision: ShieldDecision,
        hasDelayFinished: Bool = false
    ) -> String? {
        let wasUp = previous?.isShieldUp ?? false
        let wasDelaying = if case .delaying? = previous { true } else { false }

        switch decision {
        case .delaying:
            return wasDelaying ? nil : "delay started"
        case .shielded(let reason):
            if wasDelaying { return "delay cancelled (\(reason.text))" }
            return wasUp ? nil : "shield up (\(reason.text))"
        case .clear, .warning:
            if wasDelaying && !hasDelayFinished { return "delay cancelled (period ended)" }
            return wasUp ? "shield down" : nil
        }
    }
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
