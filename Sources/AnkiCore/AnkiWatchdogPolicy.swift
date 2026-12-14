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

    public init(
        isEnabled: Bool, isOverlayActive: Bool, isAnkiRunning: Bool,
        ankiUptime: TimeInterval, isPingOK: Bool, now: Date
    ) {
        self.isEnabled = isEnabled
        self.isOverlayActive = isOverlayActive
        self.isAnkiRunning = isAnkiRunning
        self.ankiUptime = ankiUptime
        self.isPingOK = isPingOK
        self.now = now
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
    public static let launchInterval: TimeInterval = 60

    /// Failed pings in a row that make Anki count as stuck.
    public static let failureLimit = 2
    /// How long Anki must have run before it may be restarted.
    public static let startupGrace: TimeInterval = 60

    /// Least time between two restarts.
    public static let restartCooldown: TimeInterval = 300

    private var lastLaunchTime: Date?
    private var lastRestartTime: Date?
    private var failedPingCount = 0

    public init() {}

    public mutating func decide(_ observation: AnkiWatchdogObservation) -> AnkiWatchdogAction {
        guard observation.isEnabled, observation.isOverlayActive else {
            failedPingCount = 0
            return .none
        }
        if !observation.isAnkiRunning {
            failedPingCount = 0
            if let lastLaunchTime, observation.now.timeIntervalSince(lastLaunchTime) < Self.launchInterval {
                return .none
            }
            lastLaunchTime = observation.now
            return .launch
        }
        if observation.isPingOK {
            failedPingCount = 0
            return .none
        }
        failedPingCount += 1
        let isCoolingDown = lastRestartTime.map {
            observation.now.timeIntervalSince($0) < Self.restartCooldown
        } ?? false
        if failedPingCount >= Self.failureLimit, observation.ankiUptime >= Self.startupGrace, !isCoolingDown {
            failedPingCount = 0
            lastRestartTime = observation.now
            lastLaunchTime = observation.now
            return .restart
        }
        return .none
    }
}
