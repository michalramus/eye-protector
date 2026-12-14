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

    private var lastLaunchTime: Date?

    public init() {}

    public mutating func decide(_ observation: AnkiWatchdogObservation) -> AnkiWatchdogAction {
        guard observation.isEnabled, observation.isOverlayActive else { return .none }
        if !observation.isAnkiRunning {
            if let lastLaunchTime, observation.now.timeIntervalSince(lastLaunchTime) < Self.launchInterval {
                return .none
            }
            lastLaunchTime = observation.now
            return .launch
        }
        return .none
    }
}
