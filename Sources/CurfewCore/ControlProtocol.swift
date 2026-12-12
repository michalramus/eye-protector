import Foundation

/// The entire conversation between the root daemon and the GUI agent.
///
/// Deliberately tiny. The agent is a screen, not a participant: it can ask
/// what to show and it can report what was typed. There is no "unlock me"
/// message, because there is nothing the agent could say that the daemon
/// would take on trust — the typed text is checked against the challenge the
/// daemon itself issued.
public enum CurfewRequest: Codable, Equatable, Sendable {
    case status
    case submit(text: String)
}

/// Why the shield is up, in a form that survives the wire.
///
/// Not `ShieldReason`: that one carries a `CurfewPeriod` and exists for the
/// policy's benefit. This one exists for the screen's, and adds the case the
/// policy cannot know about — the agent having lost the daemon.
public enum ShieldCause: String, Codable, Equatable, Sendable {
    case night
    case weekend
    case clockRolledBack
    /// The agent could not reach the daemon. Fail closed: a shield with no
    /// way to unlock it, which is recoverable only by the daemon coming back.
    case daemonUnreachable
}

public struct CurfewStatus: Codable, Equatable, Sendable {
    public var shield: Bool
    public var cause: ShieldCause?
    public var period: CurfewPeriod

    /// Present while the shield is up and no unlock delay is running. Issued by the daemon so that
    /// the string the user is typing and the string being checked are the
    /// same object, even across an agent restart mid-type.
    public var challenge: String?

    /// Whether the agent should be showing the notice that the shield is
    /// about to go up. Sent rather than derived, because the lead time is
    /// config the agent does not have.
    public var warning: Bool

    /// When the shield next goes up — either the end of the current grace or
    /// the start of the next blocked period.
    public var raisesAt: Date?

    /// Seconds of awake time left on the unlock delay, present only while it runs.
    public var delayRemaining: TimeInterval?

    /// Seconds of awake time between a passed challenge and the unlock.
    public var unlockDelay: TimeInterval

    /// The daemon could not write the state file when a delay finished, so the shield stays up and it retries.
    public var hasSaveFailed: Bool

    /// What one passed challenge buys right now.
    public var grace: TimeInterval

    public var unlockCount: Int

    /// The daemon's clock. The agent counts down against this rather than
    /// against its own, so that two processes disagreeing about the time
    /// cannot show a countdown that never reaches zero.
    public var now: Date

    /// Absolute journal folder with `~` already expanded, or nil when the
    /// journal is off.
    public var journalDirectory: String?

    public init(
        shield: Bool,
        cause: ShieldCause? = nil,
        period: CurfewPeriod,
        challenge: String? = nil,
        warning: Bool = false,
        raisesAt: Date? = nil,
        delayRemaining: TimeInterval? = nil,
        unlockDelay: TimeInterval = 0,
        hasSaveFailed: Bool = false,
        grace: TimeInterval,
        unlockCount: Int,
        now: Date,
        journalDirectory: String? = nil
    ) {
        self.shield = shield
        self.cause = cause
        self.period = period
        self.challenge = challenge
        self.warning = warning
        self.raisesAt = raisesAt
        self.delayRemaining = delayRemaining
        self.unlockDelay = unlockDelay
        self.hasSaveFailed = hasSaveFailed
        self.grace = grace
        self.unlockCount = unlockCount
        self.now = now
        self.journalDirectory = journalDirectory
    }

    private enum CodingKeys: String, CodingKey {
        case shield, cause, period, challenge, warning, raisesAt, delayRemaining
        case unlockDelay, hasSaveFailed, grace, unlockCount, now, journalDirectory
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        shield = try container.decode(Bool.self, forKey: .shield)
        cause = try container.decodeIfPresent(ShieldCause.self, forKey: .cause)
        period = try container.decode(CurfewPeriod.self, forKey: .period)
        challenge = try container.decodeIfPresent(String.self, forKey: .challenge)
        warning = try container.decode(Bool.self, forKey: .warning)
        raisesAt = try container.decodeIfPresent(Date.self, forKey: .raisesAt)
        delayRemaining = try container.decodeIfPresent(TimeInterval.self, forKey: .delayRemaining)
        unlockDelay = try container.decodeIfPresent(TimeInterval.self, forKey: .unlockDelay) ?? 0
        hasSaveFailed = try container.decodeIfPresent(Bool.self, forKey: .hasSaveFailed) ?? false
        grace = try container.decode(TimeInterval.self, forKey: .grace)
        unlockCount = try container.decode(Int.self, forKey: .unlockCount)
        now = try container.decode(Date.self, forKey: .now)
        journalDirectory = try container.decodeIfPresent(String.self, forKey: .journalDirectory)
    }

    /// What the agent shows when the daemon cannot be reached at all.
    public static func unreachable(now: Date) -> CurfewStatus {
        CurfewStatus(
            shield: true,
            cause: .daemonUnreachable,
            period: .night,
            challenge: nil,
            warning: false,
            raisesAt: nil,
            grace: 0,
            unlockCount: 0,
            now: now
        )
    }
}

public enum CurfewResponse: Codable, Equatable, Sendable {
    case status(CurfewStatus)
    case unlocked(until: Date)
    /// The challenge was right and the unlock delay has begun.
    case delayStarted(remaining: TimeInterval)
    case rejected(reason: String)
}

/// One JSON object per line, UTF-8, newline-terminated.
///
/// A line protocol rather than a length-prefixed one because the whole
/// exchange is request-response over a connection that is closed immediately
/// afterwards: there is nothing to frame that a newline does not frame.
public enum CurfewCoding {
    public static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// Caps what a single message may be. The socket is reachable by any
    /// local user, so an unbounded read is an invitation.
    public static let maximumMessageBytes = 64 * 1024
}
