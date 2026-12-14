import CurfewCore
import EyeProtectorCore
import Foundation
import Synchronization

/// The root half of Curfew: owns the clock, the config, the state file and
/// the challenge, and draws nothing.
///
/// Everything here is behind one lock rather than an actor, because the
/// socket arrives on its own thread and the tick is a bare `Thread` with a
/// sleep in it — the same deliberately dumb shape as Eye Protector's
/// main-thread watchdog. A daemon that needs a concurrency runtime to answer
/// "is the shield up" has already lost.
final class CurfewDaemon: Sendable {
    private struct Box {
        /// The config in force: the disk config, or the frozen one during a lockdown.
        var config: CurfewConfig
        var diskConfig: CurfewConfig
        var configModifiedAt: Date?
        var frozenConfig: FrozenConfig?
        /// The snapshot file may not match `frozenConfig` and needs writing or removing.
        var isFrozenConfigFileDirty = true
        var hasFrozenConfigWriteFailed = false
        var state: CurfewState
        var persisted: CurfewState
        var persistedAt: Date
        var challenge: Challenge?
        var lastDecision: ShieldDecision?
        var isUnlockSaveFailing = false
        var hasStateWriteFailed = false
    }

    /// `lastSeen` is what makes a wound-back clock visible, so it is worth
    /// writing down regularly even when nothing else has changed. Thirty
    /// seconds is the resolution of that detection and the cost is one small
    /// file write a minute.
    private static let persistInterval: TimeInterval = 30
    private static let superviseEvery = 5

    private let paths: Paths
    private let stateStore: StateStore
    private let configStore: ConfigStore
    private let frozenConfigStore: FrozenConfigStore
    private let log: EventLog
    private let supervisor: AgentSupervisor
    /// Only the launchd-run daemon restarts itself; a hand-run one has nothing to bring it back.
    private let binaryWatcher: BinaryWatcher?
    private let box: Mutex<Box>
    // Only used inside the tick's box lock.
    private nonisolated(unsafe) let sleepBlocker = SleepBlocker()

    init(paths: Paths = .current) {
        self.paths = paths
        stateStore = StateStore(path: paths.state)
        configStore = ConfigStore(path: paths.config)
        frozenConfigStore = FrozenConfigStore(path: paths.frozenConfig)
        log = EventLog(path: paths.events)
        supervisor = AgentSupervisor(paths: paths)
        let eventLog = log
        binaryWatcher = paths.supervisesAgent ? BinaryWatcher(logMessage: { eventLog.record($0) }) : nil

        let now = Date()
        let diskAcceptance = configStore.loadAccepted(keeping: .default, now: now)
        let diskConfig = diskAcceptance.config
        let resolution = LockdownPolicy.resolveStartupConfig(
            frozenConfigFile: frozenConfigStore.read(), diskConfig: diskConfig, now: now)
        let state = stateStore.load(now: now)
        box = Mutex(
            Box(
                config: resolution.config,
                diskConfig: diskConfig,
                configModifiedAt: configStore.modifiedAt(),
                frozenConfig: resolution.frozenConfig,
                state: state,
                persisted: state,
                persistedAt: now,
                challenge: nil,
                lastDecision: nil
            )
        )
    }

    func run() -> Never {
        prepare()

        do {
            try ControlSocketServer(path: paths.socket) { [self] request in
                handle(request)
            }.start()
        } catch {
            // Without the socket the agent cannot be told anything — and an
            // agent that cannot reach the daemon shields unconditionally, so
            // exiting here is both honest and safe. launchd will retry.
            log.record("socket failed: \(error)")
            exit(EXIT_FAILURE)
        }

        startTicking()
        while true { Thread.sleep(forTimeInterval: 3600) }
    }

    /// Everything `run()` does before it has anything to listen on, split out
    /// so that a standalone process can have the daemon without the socket.
    func prepare() {
        prepareDirectories()
        log.record("daemon started (pid \(getpid()))")
        if configStore.loadAccepted(keeping: .default, now: Date()).isRejected {
            logRejectedConfigOnce()
        }
        if let frozenConfig = box.withLock({ $0.frozenConfig }) {
            log.record("config frozen until \(LockdownPolicy.formatLockdownEnd(frozenConfig.until))")
        }
    }

    /// The one-second tick on its own thread, so that a caller that has
    /// other work to do — the standalone app has a run loop — is not blocked.
    func startTicking() {
        let thread = Thread { [self] in
            var counter = 0
            while true {
                tick(now: Date())
                if counter % Self.superviseEvery == 0 {
                    supervisor.ensureAgentIsLoaded()
                    restartIfBinaryChanged()
                }
                counter &+= 1
                Thread.sleep(forTimeInterval: 1)
            }
        }
        thread.name = "curfew.tick"
        thread.start()
    }

    /// Saves the state and exits so launchd starts the new binary.
    /// A running unlock delay or cooldown is not saved and starts over.
    private func restartIfBinaryChanged() {
        guard binaryWatcher?.hasBinaryChanged() == true else { return }
        log.record("binary changed, restarting")
        saveStateBeforeRestart()
        exit(EXIT_SUCCESS)
    }

    private func saveStateBeforeRestart() {
        box.withLock { box in
            do {
                try stateStore.save(box.state)
            } catch {
                log.record("state write failed: \(error)")
            }
        }
    }

    private func prepareDirectories() {
        try? FileManager.default.createDirectory(
            atPath: paths.supportDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o755]
        )
        try? configStore.writeIfMissing(.default)
    }

    // MARK: - The tick

    private func tick(now: Date) {
        box.withLock { box in
            reloadConfigIfChanged(&box, now: now)
            applyLockdown(&box, now: now)

            let policy = Self.policy(for: box.config)
            let awakeUptime = ProcessInfo.processInfo.systemUptime
            let delayEnd = advance(&box, policy: policy, now: now, awakeUptime: awakeUptime)
            let decision = policy.decide(box.state, now: now, awakeUptime: awakeUptime)

            issueOrRetireChallenge(&box, decision: decision)
            announce(&box, decision: decision, delayEnd: delayEnd)
            sleepBlocker.set(keepAwake: Self.shouldKeepAwake(decision))
            if !box.isUnlockSaveFailing {
                persistIfDue(&box, now: now)
            }
        }
    }

    private static func shouldKeepAwake(_ decision: ShieldDecision) -> Bool {
        switch decision {
        case .delaying(let remaining):
            SleepPolicy.shouldKeepAwake(delayRemaining: remaining, cooldownRemaining: nil)
        case .cooling(_, let remaining):
            SleepPolicy.shouldKeepAwake(delayRemaining: nil, cooldownRemaining: remaining)
        default:
            false
        }
    }

    private static func policy(for config: CurfewConfig) -> CurfewPolicy {
        CurfewPolicy(schedule: Schedule(config: config))
    }

    /// Reads the disk config when its file changed. During a lockdown the change waits.
    /// A config with no free time is rejected and the previous one stays.
    private func reloadConfigIfChanged(_ box: inout Box, now: Date) {
        let modified = configStore.modifiedAt()
        guard modified != box.configModifiedAt else { return }
        box.configModifiedAt = modified

        let diskAcceptance = configStore.loadAccepted(keeping: box.diskConfig, now: now)
        if diskAcceptance.isRejected {
            logRejectedConfigOnce()
        }
        let diskConfig = diskAcceptance.config
        guard diskConfig != box.diskConfig else { return }
        box.diskConfig = diskConfig
        if let frozenConfig = box.frozenConfig, frozenConfig.config != diskConfig {
            log.record("config change ignored (lockdown)")
        }
    }

    /// Logs the rejection once per config file change, also across restarts.
    private func logRejectedConfigOnce() {
        guard RejectedConfigMarker(path: paths.rejectedConfigMarker).isNew(modifiedAt: configStore.modifiedAt()) else {
            return
        }
        log.record("config rejected (no free time)")
    }

    /// Freezes or unfreezes the config as the lockdown begins or ends, and puts the result in force.
    private func applyLockdown(_ box: inout Box, now: Date) {
        let resolution = LockdownPolicy.resolveConfig(
            frozenConfig: box.frozenConfig, inForceConfig: box.config, diskConfig: box.diskConfig, now: now)

        if resolution.frozenConfig != box.frozenConfig {
            if let frozenConfig = resolution.frozenConfig {
                log.record("config frozen until \(LockdownPolicy.formatLockdownEnd(frozenConfig.until))")
                // A disk edit that landed just as the lockdown began.
                if box.frozenConfig == nil, frozenConfig.config != box.diskConfig {
                    log.record("config change ignored (lockdown)")
                }
            } else {
                log.record("config unfrozen")
            }
            box.frozenConfig = resolution.frozenConfig
            box.isFrozenConfigFileDirty = true
        }
        persistFrozenConfigIfDirty(&box)

        guard resolution.config != box.config else { return }
        box.config = resolution.config
        log.record("config reloaded: night \(resolution.config.nightStart.text)-\(resolution.config.nightEnd.text)")
    }

    /// Writes or removes the snapshot file, retrying on the next tick when that fails.
    private func persistFrozenConfigIfDirty(_ box: inout Box) {
        guard box.isFrozenConfigFileDirty else { return }
        do {
            if let frozenConfig = box.frozenConfig {
                try frozenConfigStore.save(frozenConfig)
            } else {
                try frozenConfigStore.remove()
            }
            box.isFrozenConfigFileDirty = false
            box.hasFrozenConfigWriteFailed = false
        } catch {
            if !box.hasFrozenConfigWriteFailed {
                log.record("frozen config write failed: \(error)")
            }
            box.hasFrozenConfigWriteFailed = true
        }
    }

    /// One challenge per episode of the shield being up.
    ///
    /// Not one per request: re-rolling the string every second would make the
    /// first fifty characters you typed wrong, and re-rolling it per
    /// connection would let a client shop for a short one.
    private func issueOrRetireChallenge(_ box: inout Box, decision: ShieldDecision) {
        if case .shielded = decision {
            if box.challenge == nil {
                box.challenge = .random(length: box.config.challengeLength)
            }
        } else {
            box.challenge = nil
        }
    }

    private func announce(_ box: inout Box, decision: ShieldDecision, delayEnd: DelayEnd? = nil) {
        defer { box.lastDecision = decision }
        if let line = ShieldDecision.makeAnnouncement(from: box.lastDecision, to: decision, delayEnd: delayEnd) {
            log.record(line)
        }
    }

    /// Folds the clock into the state and returns how a delay ended, if one did.
    /// A finished delay is saved first; if that fails the old state stays and the shield stays up.
    private func advance(
        _ box: inout Box,
        policy: CurfewPolicy,
        now: Date,
        awakeUptime: TimeInterval
    ) -> DelayEnd? {
        let observedState = policy.observing(box.state, now: now, awakeUptime: awakeUptime)

        guard observedState.unlockCount != box.state.unlockCount, let unlockedUntilDate = observedState.unlockedUntil else {
            box.state = observedState
            guard observedState.pendingDelay == nil else { return nil }
            defer { box.isUnlockSaveFailing = false }
            return box.isUnlockSaveFailing ? .unlockLost : nil
        }

        guard saveUnlock(&box, observedState, now: now, shouldLogFailure: !box.isUnlockSaveFailing) else {
            box.isUnlockSaveFailing = true
            box.state.lastSeen = observedState.lastSeen
            return nil
        }

        box.isUnlockSaveFailing = false
        box.state = observedState
        log.record("delay finished, unlocked until \(CurfewPolicy.formatShortTime(unlockedUntilDate)) (#\(observedState.unlockCount))")
        return .finished
    }

    /// Saves a state that carries a new unlock; false means the shield must stay up.
    private func saveUnlock(_ box: inout Box, _ unlockedState: CurfewState, now: Date, shouldLogFailure: Bool) -> Bool {
        do {
            try stateStore.save(unlockedState)
        } catch {
            if shouldLogFailure {
                log.record("unlock not recorded: \(error)")
            }
            box.hasStateWriteFailed = true
            return false
        }
        box.hasStateWriteFailed = false
        markPersisted(&box, unlockedState, now: now)
        return true
    }

    private func markPersisted(_ box: inout Box, _ savedState: CurfewState, now: Date) {
        box.persisted = savedState
        box.persistedAt = now
    }

    private func persistIfDue(_ box: inout Box, now: Date) {
        let changed = box.state != box.persisted
        let stale = now.timeIntervalSince(box.persistedAt) >= Self.persistInterval
        guard changed || stale else { return }

        do {
            try stateStore.save(box.state)
            markPersisted(&box, box.state, now: now)
            box.hasStateWriteFailed = false
        } catch {
            if !box.hasStateWriteFailed {
                log.record("state write failed: \(error)")
            }
            box.hasStateWriteFailed = true
        }
    }

    // MARK: - The socket

    func handle(_ request: CurfewRequest) -> CurfewResponse {
        let now = Date()
        let awakeUptime = ProcessInfo.processInfo.systemUptime
        return box.withLock { box in
            let policy = Self.policy(for: box.config)
            let decision = policy.decide(box.state, now: now, awakeUptime: awakeUptime)
            issueOrRetireChallenge(&box, decision: decision)

            switch request {
            case .status:
                return .status(status(box, policy: policy, decision: decision, now: now))
            case .submit(let text):
                let outcome = submit(text, &box, policy: policy, now: now, awakeUptime: awakeUptime)
                let decisionAfterSubmit = policy.decide(box.state, now: now, awakeUptime: awakeUptime)
                issueOrRetireChallenge(&box, decision: decisionAfterSubmit)
                return .submitted(outcome, status: status(box, policy: policy, decision: decisionAfterSubmit, now: now))
            case .lockdownStatus:
                // Resolved afresh so a lockdown that ended or extended since the tick is seen.
                let resolution = LockdownPolicy.resolveConfig(
                    frozenConfig: box.frozenConfig, inForceConfig: box.config, diskConfig: box.diskConfig, now: now)
                return .lockdown(until: resolution.frozenConfig?.until)
            }
        }
    }

    private func status(
        _ box: Box,
        policy: CurfewPolicy,
        decision: ShieldDecision,
        now: Date
    ) -> CurfewStatus {
        let period = policy.schedule.period(at: now)
        let grace = policy.schedule.grace(for: period)
        let journalDirectory = resolveJournalDirectory(box.config)
        let hasSaveFailed = box.isUnlockSaveFailing || box.hasStateWriteFailed || box.hasFrozenConfigWriteFailed
        let lockdownUntil = box.frozenConfig?.until

        func makeShieldedStatus(cause: ShieldCause, challenge: String?, delayRemaining: TimeInterval?, cooldownRemaining: TimeInterval? = nil)
            -> CurfewStatus
        {
            CurfewStatus(
                shield: true,
                cause: cause,
                period: period,
                challenge: challenge,
                delayRemaining: delayRemaining,
                cooldownRemaining: cooldownRemaining,
                unlockDelay: box.config.unlockDelay,
                hasSaveFailed: hasSaveFailed,
                lockdownUntil: lockdownUntil,
                grace: grace,
                unlockCount: box.state.unlockCount,
                now: now,
                journalDirectory: journalDirectory
            )
        }

        switch decision {
        case .shielded(let reason):
            return makeShieldedStatus(cause: Self.cause(for: reason), challenge: box.challenge?.text, delayRemaining: nil)
        case .delaying(let remaining):
            return makeShieldedStatus(cause: Self.cause(for: .schedule(period)), challenge: nil, delayRemaining: remaining)
        case .cooling(_, let remaining):
            return makeShieldedStatus(
                cause: Self.cause(for: .schedule(period)), challenge: nil, delayRemaining: nil, cooldownRemaining: remaining)
        case .warning(let raisesAt):
            return CurfewStatus(
                shield: false,
                period: period,
                warning: true,
                raisesAt: raisesAt,
                hasSaveFailed: hasSaveFailed,
                lockdownUntil: lockdownUntil,
                grace: grace,
                unlockCount: box.state.unlockCount,
                now: now,
                journalDirectory: journalDirectory
            )
        case .clear(let nextRise):
            return CurfewStatus(
                shield: false,
                period: period,
                raisesAt: nextRise,
                hasSaveFailed: hasSaveFailed,
                lockdownUntil: lockdownUntil,
                grace: grace,
                unlockCount: box.state.unlockCount,
                now: now,
                journalDirectory: journalDirectory
            )
        }
    }

    /// The configured journal folder, with `~` expanded to the console user's home.
    private func resolveJournalDirectory(_ config: CurfewConfig) -> String? {
        guard let path = config.journalDirectory, !path.isEmpty else { return nil }
        var home = NSHomeDirectory()
        if !paths.inUserMode, let uid = AgentSupervisor.consoleUID(),
            let entry = getpwuid(uid), let directory = entry.pointee.pw_dir
        {
            home = String(cString: directory)
        }
        return JournalPath.expandTilde(path, home: home)
    }

    private func submit(
        _ text: String,
        _ box: inout Box,
        policy: CurfewPolicy,
        now: Date,
        awakeUptime: TimeInterval
    ) -> SubmitOutcome {
        let result = policy.submit(
            text,
            challenge: box.challenge?.text,
            state: box.state,
            now: now,
            awakeUptime: awakeUptime
        )

        // Saved before the shield may drop.
        if result.state.unlockCount != box.state.unlockCount,
            !saveUnlock(&box, result.state, now: now, shouldLogFailure: true)
        {
            return .rejected(reason: "The state file could not be written.")
        }

        box.state = result.state
        switch result.outcome {
        case .unlocked(let unlockedUntilDate):
            box.challenge = nil
            log.record("unlocked until \(CurfewPolicy.formatShortTime(unlockedUntilDate)) (#\(result.state.unlockCount))")
        case .delayStarted(let remaining):
            box.challenge = nil
            // Logs the delay now so a delay that ends between ticks is not missed.
            announce(&box, decision: .delaying(remaining: remaining))
        case .rejected:
            break
        }
        return result.outcome
    }

    // MARK: - Words

    private static func cause(for reason: ShieldReason) -> ShieldCause {
        switch reason {
        case .schedule(.weekend): .weekend
        case .schedule: .night
        case .clockRolledBack: .clockRolledBack
        }
    }
}
