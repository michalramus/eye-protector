import Foundation

/// What the watchdog saw on one check.
public struct AnkiWatchdogObservation: Equatable, Sendable {
    public var isEnabled: Bool
    public var isOverlayActive: Bool
    public var isAnkiRunning: Bool
    /// Seconds since Anki launched; ignored when Anki is not running.
    public var ankiUptime: TimeInterval
    public var isPingOK: Bool
    public var now: Date
    /// When this app last sent Anki a write or sync, if ever.
    public var lastActivityTime: Date?

    public init(
        isEnabled: Bool, isOverlayActive: Bool, isAnkiRunning: Bool,
        ankiUptime: TimeInterval, isPingOK: Bool, now: Date, lastActivityTime: Date? = nil
    ) {
        self.isEnabled = isEnabled
        self.isOverlayActive = isOverlayActive
        self.isAnkiRunning = isAnkiRunning
        self.ankiUptime = ankiUptime
        self.isPingOK = isPingOK
        self.now = now
        self.lastActivityTime = lastActivityTime
    }
}

/// What the watchdog should do about Anki.
public enum AnkiWatchdogAction: Equatable, Sendable {
    case none
    case launch
    case restart
}

/// Decides when to launch or restart Anki so AnkiConnect is up.
public struct AnkiWatchdogPolicy: Sendable {
    /// Least time between two launches.
    public static let baseLaunchInterval: TimeInterval = 60
    /// Longest wait after launches keep failing.
    public static let maxLaunchInterval: TimeInterval = 1800

    /// How long pings must fail without a break before Anki counts as stuck.
    public static let failureDuration: TimeInterval = 30
    /// Quiet time needed after our own writes and syncs, which can make Anki slow to answer.
    public static let activityQuietTime: TimeInterval = 90
    /// How long Anki must have run before it may be restarted.
    public static let startupGrace: TimeInterval = 60

    /// Least time between two restarts.
    public static let restartCooldown: TimeInterval = 300

    private var lastLaunchTime: Date?
    private var lastRestartTime: Date?
    /// Restarts in a row that did not bring a good ping back.
    public static let restartAttemptLimit = 2

    private var isAnkiHealthy = false
    private var launchFailureCount = 0
    private var failingSinceTime: Date?
    private var uselessRestartCount = 0

    /// True once restarts stopped helping; a good ping ends it.
    public var isGivingUp: Bool { uselessRestartCount >= Self.restartAttemptLimit }

    public init() {}

    /// Least time before the next launch; grows while launches fail.
    public var launchInterval: TimeInterval {
        min(Self.baseLaunchInterval * pow(2, Double(launchFailureCount)), Self.maxLaunchInterval)
    }

    /// Call when a launch the policy asked for did not work.
    public mutating func recordLaunchFailure() {
        launchFailureCount = min(launchFailureCount + 1, 20)
    }

    /// Call when a launch the policy asked for worked.
    public mutating func recordLaunchSuccess() {
        launchFailureCount = 0
    }

    /// Seconds to wait before the next check: short while Anki is unhealthy or unknown.
    public var pingDelay: TimeInterval { isAnkiHealthy ? 30 : 5 }

    public mutating func decide(_ observation: AnkiWatchdogObservation) -> AnkiWatchdogAction {
        isAnkiHealthy = observation.isEnabled && observation.isOverlayActive
            && observation.isAnkiRunning && observation.isPingOK
        guard observation.isEnabled, observation.isOverlayActive else {
            failingSinceTime = nil
            return .none
        }
        if !observation.isAnkiRunning {
            failingSinceTime = nil
            if let lastLaunchTime, observation.now.timeIntervalSince(lastLaunchTime) < launchInterval {
                return .none
            }
            lastLaunchTime = observation.now
            return .launch
        }
        if observation.isPingOK {
            uselessRestartCount = 0
            failingSinceTime = nil
            return .none
        }
        let firstFailureTime = failingSinceTime ?? observation.now
        failingSinceTime = firstFailureTime
        let isCoolingDown = lastRestartTime.map {
            observation.now.timeIntervalSince($0) < Self.restartCooldown
        } ?? false
        let isQuiet = observation.lastActivityTime.map {
            observation.now.timeIntervalSince($0) >= Self.activityQuietTime
        } ?? true
        let hasFailedLongEnough = observation.now.timeIntervalSince(firstFailureTime) >= Self.failureDuration
        if hasFailedLongEnough, observation.ankiUptime >= Self.startupGrace, isQuiet, !isCoolingDown, !isGivingUp {
            failingSinceTime = nil
            lastRestartTime = observation.now
            uselessRestartCount += 1
            lastLaunchTime = observation.now
            return .restart
        }
        return .none
    }
}
