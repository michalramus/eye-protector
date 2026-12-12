import Foundation

/// Everything the curfew remembers between one run of the process and the
/// next — which is the part that makes killing the process pointless.
///
/// The opposite choice to Eye Protector's ADR 0002. There, forgetting on
/// restart was the feature; here it would be the bypass: unlock, kill, and the
/// evening is yours. The daemon owns this file, runs as root, and the user it
/// polices cannot write it.
public struct CurfewState: Codable, Equatable, Sendable {
    /// When the current grace runs out. Absent means the shield is due now if
    /// the schedule says so.
    public var unlockedUntil: Date?

    /// The latest instant the daemon has ever observed. Only ever moves
    /// forward, so that winding the system clock back is visible rather than
    /// being free extra grace.
    public var lastSeen: Date

    /// Set when the clock jumped backwards and cleared once real time has
    /// caught up with `lastSeen` again.
    public var clockRolledBack: Bool

    public var unlockCount: Int

    /// When the blocked period ends in which the latest grace was bought.
    /// While it is in the future, the shield coming back after that grace waits out a cooldown.
    public var gracedPeriodEndsAt: Date?

    /// The unlock delay that is running, if any.
    /// Not persisted: lost on restart.
    public var pendingDelay: PendingDelay?

    /// Where the challenge cooldown stands, on the awake clock.
    /// Not persisted: lost on restart, which starts the cooldown over.
    public var cooldown: CooldownPhase?

    private enum CodingKeys: String, CodingKey {
        case unlockedUntil
        case gracedPeriodEndsAt
        case lastSeen
        case clockRolledBack
        case unlockCount
    }

    public init(
        unlockedUntil: Date? = nil,
        lastSeen: Date,
        clockRolledBack: Bool = false,
        unlockCount: Int = 0,
        gracedPeriodEndsAt: Date? = nil,
        pendingDelay: PendingDelay? = nil,
        cooldown: CooldownPhase? = nil
    ) {
        self.gracedPeriodEndsAt = gracedPeriodEndsAt
        self.cooldown = cooldown
        self.pendingDelay = pendingDelay
        self.unlockedUntil = unlockedUntil
        self.lastSeen = lastSeen
        self.clockRolledBack = clockRolledBack
        self.unlockCount = unlockCount
    }
}

public struct PendingDelay: Equatable, Sendable {
    /// When the delay ends, on the awake clock.
    public var endsAtUptime: TimeInterval

    /// When the blocked period the delay started in ends.
    public var periodEndsAt: Date?
}

public enum CooldownPhase: Equatable, Sendable {
    /// The cooldown ends at this instant of the awake clock.
    case running(endsAtUptime: TimeInterval)
    case finished
}

/// What a submit did to the state, and what the agent is told about it.
public struct SubmitResult: Equatable, Sendable {
    public var state: CurfewState
    public var outcome: SubmitOutcome
}

public enum ShieldReason: Equatable, Sendable {
    case schedule(CurfewPeriod)
    /// The system clock went backwards. Treated as a blocked period in its own
    /// right: the alternative is that the cheapest bypass in the whole design
    /// is the date setting.
    case clockRolledBack
}

public enum ShieldDecision: Equatable, Sendable {
    /// Nothing to show. `nextRise` is when that changes, if it is known.
    case clear(nextRise: Date?)
    /// The shield is about to rise and the user should be told.
    case warning(raisesAt: Date)
    case shielded(ShieldReason)
    /// The unlock delay is running and the shield stays up.
    case delaying(remaining: TimeInterval)
    /// A grace ended and the challenge is not offered yet.
    case cooling(reason: ShieldReason, remaining: TimeInterval)
}

/// The curfew rules, as a pure function of state, config and the clock.
///
/// Holds no file handles, no windows and no timers, so the awkward cases —
/// midnight, Sunday 23:59, a clock wound back an hour — are all reachable from
/// a test rather than only from a Saturday night.
public struct CurfewPolicy: Sendable {
    /// How far the clock may move backwards before it is read as tampering.
    /// Generous enough for an NTP correction, far short of the hour that
    /// moving a curfew would need.
    public static let clockTolerance: TimeInterval = 300

    public let schedule: Schedule

    public init(schedule: Schedule) {
        self.schedule = schedule
    }

    public var config: CurfewConfig { schedule.config }

    /// Folds an observation of the clock into the state. Called on every tick
    /// by the daemon, before `decide`.
    ///
    /// `awakeUptime` is a clock that stands still while the machine sleeps.
    public func observing(
        _ state: CurfewState,
        now: Date,
        awakeUptime: TimeInterval
    ) -> CurfewState {
        var updated = state

        if now < state.lastSeen.addingTimeInterval(-Self.clockTolerance) {
            updated.clockRolledBack = true
            // The grace that was running when the clock moved goes with it.
            // Without this, winding back an hour is an hour of free time.
            updated.unlockedUntil = nil
            updated.pendingDelay = nil
            updated.cooldown = nil
        } else if state.clockRolledBack, now >= state.lastSeen {
            updated.clockRolledBack = false
        }

        if let pendingDelay = updated.pendingDelay {
            if schedule.period(at: now) == .free || pendingDelay.periodEndsAt.map({ now >= $0 }) == true {
                updated.pendingDelay = nil
            } else if awakeUptime >= pendingDelay.endsAtUptime {
                updated = unlocked(updated, now: now)
            }
        }

        updated = observingCooldown(updated, now: now, awakeUptime: awakeUptime)
        updated.lastSeen = max(state.lastSeen, now)
        return updated
    }

    /// Starts, finishes or drops the cooldown.
    private func observingCooldown(_ state: CurfewState, now: Date, awakeUptime: TimeInterval) -> CurfewState {
        var updated = state
        guard isCooldownApplicable(state, now: now) else {
            updated.cooldown = nil
            return updated
        }
        switch state.cooldown {
        case nil where config.challengeCooldown > 0:
            updated.cooldown = .running(endsAtUptime: awakeUptime + config.challengeCooldown)
        case .running(let endsAtUptime)? where awakeUptime >= endsAtUptime:
            updated.cooldown = .finished
        default:
            break
        }
        return updated
    }

    /// Whether the shield is up in the same blocked period as a grace that has ended.
    private func isCooldownApplicable(_ state: CurfewState, now: Date) -> Bool {
        guard !state.clockRolledBack, state.pendingDelay == nil,
            let gracedPeriodEndsAt = state.gracedPeriodEndsAt, now < gracedPeriodEndsAt,
            schedule.period(at: now) != .free
        else { return false }
        return state.unlockedUntil.map { $0 <= now } ?? true
    }

    private func cooldownRemaining(_ state: CurfewState, now: Date, awakeUptime: TimeInterval) -> TimeInterval? {
        guard isCooldownApplicable(state, now: now) else { return nil }
        switch state.cooldown {
        case nil: return config.challengeCooldown > 0 ? config.challengeCooldown : nil
        case .running(let endsAtUptime)?: return endsAtUptime > awakeUptime ? endsAtUptime - awakeUptime : nil
        case .finished?: return nil
        }
    }

    public func decide(
        _ state: CurfewState,
        now: Date,
        awakeUptime: TimeInterval
    ) -> ShieldDecision {
        if state.clockRolledBack {
            return .shielded(.clockRolledBack)
        }

        let period = schedule.period(at: now)

        if period == .free {
            guard let rise = schedule.nextShieldRise(after: now) else {
                return .clear(nextRise: nil)
            }
            return rise.timeIntervalSince(now) <= config.warningLead
                ? .warning(raisesAt: rise)
                : .clear(nextRise: rise)
        }

        guard let until = state.unlockedUntil, until > now else {
            if let pendingDelay = state.pendingDelay {
                return .delaying(remaining: max(0, pendingDelay.endsAtUptime - awakeUptime))
            }
            if let remaining = cooldownRemaining(state, now: now, awakeUptime: awakeUptime) {
                return .cooling(reason: .schedule(period), remaining: remaining)
            }
            return .shielded(.schedule(period))
        }
        return until.timeIntervalSince(now) <= config.warningLead
            ? .warning(raisesAt: until)
            : .clear(nextRise: until)
    }

    /// Starts the unlock delay, or unlocks at once when no delay is configured.
    public func requestUnlock(
        _ state: CurfewState,
        now: Date,
        awakeUptime: TimeInterval
    ) -> CurfewState {
        guard !state.clockRolledBack, schedule.period(at: now) != .free else { return state }
        if let graceEnd = state.unlockedUntil, graceEnd > now { return state }
        guard state.pendingDelay == nil else { return state }
        guard config.unlockDelay > 0 else { return unlocked(state, now: now) }
        var delayedState = state
        delayedState.pendingDelay = PendingDelay(
            endsAtUptime: awakeUptime + config.unlockDelay,
            periodEndsAt: schedule.nextShieldFall(after: now)
        )
        return delayedState
    }

    /// Judges a typed string against the challenge on the shield.
    public func submit(
        _ text: String,
        challenge: String?,
        state: CurfewState,
        now: Date,
        awakeUptime: TimeInterval
    ) -> SubmitResult {
        func reject(_ reason: String) -> SubmitResult {
            SubmitResult(state: state, outcome: .rejected(reason: reason))
        }

        switch decide(state, now: now, awakeUptime: awakeUptime) {
        case .clear, .warning:
            return reject("The shield is not up.")
        case .delaying:
            return reject("An unlock is already counting down.")
        case .cooling:
            return reject("The string is not available yet.")
        case .shielded(.clockRolledBack):
            return reject(
                "The system clock was moved backwards. "
                    + "The shield lifts once real time passes \(Self.formatShortTime(state.lastSeen))."
            )
        case .shielded:
            break
        }

        guard let challenge, challenge == text else {
            return reject("That is not the string on the screen.")
        }

        let requestedState = requestUnlock(state, now: now, awakeUptime: awakeUptime)
        if requestedState.pendingDelay != nil {
            return SubmitResult(state: requestedState, outcome: .delayStarted(remaining: config.unlockDelay))
        }
        guard requestedState.unlockCount > state.unlockCount, let unlockedUntilDate = requestedState.unlockedUntil else {
            return reject("The unlock could not be started.")
        }
        return SubmitResult(state: requestedState, outcome: .unlocked(until: unlockedUntilDate))
    }

    /// A date as "Tue 22:00", for messages and the event log.
    public static func formatShortTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE HH:mm"
        return formatter.string(from: date)
    }

    /// The state with a grace running from now.
    public func unlocked(_ state: CurfewState, now: Date) -> CurfewState {
        var updated = state
        let period = schedule.period(at: now)
        updated.unlockedUntil = now.addingTimeInterval(schedule.grace(for: period))
        updated.unlockCount += 1
        updated.pendingDelay = nil
        updated.cooldown = nil
        updated.gracedPeriodEndsAt = schedule.nextShieldFall(after: now) ?? .distantFuture
        updated.lastSeen = max(state.lastSeen, now)
        return updated
    }

    /// What a missing, unreadable or corrupt state file turns into.
    ///
    /// Fail closed, by construction: no grace, and `lastSeen` at the instant
    /// the daemon noticed. Deleting the file is therefore a way to lock
    /// yourself out, never a way in.
    public static func freshState(now: Date) -> CurfewState {
        CurfewState(unlockedUntil: nil, lastSeen: now)
    }
}
