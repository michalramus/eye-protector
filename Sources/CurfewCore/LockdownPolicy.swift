import Foundation

/// When uninstalling and config changes are locked: from a lead before the
/// shield rises until the blocked stretch ends.
public struct LockdownPolicy: Sendable {
    /// The longest lead before the shield rises. Fixed, not config.
    public static let maxLead: TimeInterval = 2 * 3600
    /// How much of the free gap before a rise always stays outside the lockdown. Fixed, not config.
    public static let minFreeTime: TimeInterval = 30 * 60

    public let schedule: Schedule

    public init(schedule: Schedule) {
        self.schedule = schedule
    }

    /// When the lockdown running at `now` ends, or nil when none is running.
    /// Ignores grace: an unlock does not end the lockdown.
    /// A blocked stretch with no fall in sight ends at `distantFuture`.
    public func getLockdownEnd(now: Date) -> Date? {
        if schedule.period(at: now) != .free {
            return schedule.nextShieldFall(after: now) ?? .distantFuture
        }
        guard let shieldRise = schedule.nextShieldRise(after: now, within: Self.maxLead) else { return nil }
        // The first minutes of the free gap stay outside the lockdown.
        guard schedule.isFreeThroughout(lastSeconds: Self.minFreeTime, before: now) else { return nil }
        return schedule.nextShieldFall(after: shieldRise) ?? .distantFuture
    }

    /// A lockdown end as "Tue 11:00", or "no end".
    public static func formatLockdownEnd(_ lockdownEnd: Date) -> String {
        lockdownEnd == .distantFuture ? "no end" : CurfewPolicy.formatShortTime(lockdownEnd)
    }

    /// The message `--uninstall` prints while locked.
    public static func makeRefusalText(until lockdownEnd: Date) -> String {
        guard lockdownEnd != .distantFuture else {
            return "Uninstall is locked: the blocked period has no end."
        }
        return "Uninstall is locked until \(formatLockdownEnd(lockdownEnd))."
    }
}

extension LockdownPolicy {
    /// Whether the config leaves any free time, so a lockdown can end.
    public static func hasFreeTime(_ config: CurfewConfig, now: Date, calendar: Calendar = .current) -> Bool {
        let schedule = Schedule(config: config, calendar: calendar)
        return schedule.period(at: now) == .free || schedule.nextShieldFall(after: now) != nil
    }
}

/// The disk config to use, and whether the loaded one was turned down.
public struct DiskConfigAcceptance: Equatable, Sendable {
    public var config: CurfewConfig
    public var isRejected: Bool
}

/// What a config file amounts to.
public enum ConfigFileAcceptance: Equatable, Sendable {
    /// A valid config with free time; a missing file is the default.
    case accepted(CurfewConfig)
    case rejectedNoFreeTime
    /// The file cannot be read or decoded.
    case unusable
}

extension LockdownPolicy {
    /// Judges a config file: the one place a config is checked for free time.
    public static func acceptConfigFile(
        _ configFile: StoredFile,
        now: Date,
        calendar: Calendar = .current
    ) -> ConfigFileAcceptance {
        let config: CurfewConfig
        switch configFile {
        case .missing:
            return .accepted(.default)
        case .unreadable:
            return .unusable
        case .contents(let configData):
            guard let decodedConfig = try? CurfewCoding.decoder.decode(CurfewConfig.self, from: configData) else {
                return .unusable
            }
            config = decodedConfig
        }
        return hasFreeTime(config, now: now, calendar: calendar) ? .accepted(config) : .rejectedNoFreeTime
    }

    /// The disk config to use: the file's, the previous one when the file has no free time,
    /// or the default when the file is unusable.
    public static func resolveDiskConfig(
        _ configFile: StoredFile,
        keeping previousConfig: CurfewConfig,
        now: Date,
        calendar: Calendar = .current
    ) -> DiskConfigAcceptance {
        switch acceptConfigFile(configFile, now: now, calendar: calendar) {
        case .accepted(let config): DiskConfigAcceptance(config: config, isRejected: false)
        case .rejectedNoFreeTime: DiskConfigAcceptance(config: previousConfig, isRejected: true)
        case .unusable: DiskConfigAcceptance(config: .default, isRejected: false)
        }
    }
}

extension LockdownPolicy {
    /// Whether a snapshot file holds a lockdown that never ends.
    public static func isUnendingSnapshot(_ frozenConfigFile: StoredFile) -> Bool {
        guard case .contents(let snapshotData) = frozenConfigFile,
            let frozenConfig = try? CurfewCoding.decoder.decode(FrozenConfig.self, from: snapshotData)
        else { return false }
        return frozenConfig.until == .distantFuture
    }
}

/// The config held fixed during a lockdown, and when the lockdown ends.
public struct FrozenConfig: Codable, Equatable, Sendable {
    public var config: CurfewConfig
    public var until: Date

    public init(config: CurfewConfig, until: Date) {
        self.config = config
        self.until = until
    }
}

/// The config in force and the snapshot to keep.
public struct ConfigResolution: Equatable, Sendable {
    public var config: CurfewConfig
    public var frozenConfig: FrozenConfig?
}

extension LockdownPolicy {
    /// Picks the config in force at `now`: the disk config, frozen while a lockdown runs.
    /// The config in force is checked first, so a disk edit cannot dodge a lockdown that is starting.
    public static func resolveConfig(
        frozenConfig: FrozenConfig?,
        inForceConfig: CurfewConfig,
        diskConfig: CurfewConfig,
        now: Date,
        calendar: Calendar = .current
    ) -> ConfigResolution {
        let endingFrozenConfig = discardUnending(frozenConfig)
        if let endingFrozenConfig, now < endingFrozenConfig.until {
            return ConfigResolution(config: endingFrozenConfig.config, frozenConfig: endingFrozenConfig)
        }
        let baseConfig = endingFrozenConfig?.config ?? (frozenConfig == nil ? inForceConfig : diskConfig)
        return freeze(baseConfig, now: now, calendar: calendar)
            ?? freeze(diskConfig, now: now, calendar: calendar)
            ?? ConfigResolution(config: diskConfig, frozenConfig: nil)
    }

    /// A snapshot with no end is dropped: it comes from a config that blocks every day.
    private static func discardUnending(_ frozenConfig: FrozenConfig?) -> FrozenConfig? {
        frozenConfig?.until == .distantFuture ? nil : frozenConfig
    }

    /// The config frozen until its lockdown ends, or nil when it has no lockdown at `now`.
    private static func freeze(_ config: CurfewConfig, now: Date, calendar: Calendar) -> ConfigResolution? {
        let policy = LockdownPolicy(schedule: Schedule(config: config, calendar: calendar))
        guard let lockdownEnd = policy.getLockdownEnd(now: now) else { return nil }
        return ConfigResolution(config: config, frozenConfig: FrozenConfig(config: config, until: lockdownEnd))
    }
}

/// A file as read from disk.
public enum StoredFile: Sendable {
    case missing
    case unreadable
    case contents(Data)
}

public enum UninstallDecision: Equatable, Sendable {
    case allowed
    case locked(until: Date)
    /// The files could not be read, so uninstall is refused.
    case undecidable
    /// The config file has no free time, so the daemon's own config is unknown.
    case configRejected
}

extension LockdownPolicy {
    /// Whether uninstall may go ahead, judged from the files alone.
    /// A missing config is the default; a file with no free time, or one that cannot be read or decoded, refuses.
    public static func decideUninstall(
        frozenConfigFile: StoredFile,
        configFile: StoredFile,
        now: Date,
        calendar: Calendar = .current
    ) -> UninstallDecision {
        var frozenConfig: FrozenConfig?
        switch frozenConfigFile {
        case .missing:
            break
        case .unreadable:
            return .undecidable
        case .contents(let snapshotData):
            guard let decodedConfig = try? CurfewCoding.decoder.decode(FrozenConfig.self, from: snapshotData) else {
                return .undecidable
            }
            frozenConfig = discardUnending(decodedConfig)
        }
        let diskConfig: CurfewConfig
        switch acceptConfigFile(configFile, now: now, calendar: calendar) {
        case .accepted(let config): diskConfig = config
        case .rejectedNoFreeTime: return .configRejected
        case .unusable: return .undecidable
        }
        let resolution = resolveConfig(
            frozenConfig: frozenConfig, inForceConfig: frozenConfig?.config ?? diskConfig, diskConfig: diskConfig,
            now: now, calendar: calendar)
        return resolution.frozenConfig.map { .locked(until: $0.until) } ?? .allowed
    }
}

extension LockdownPolicy {
    /// Picks the config in force when the daemon starts, from the snapshot file and the disk config.
    /// A snapshot that cannot be read freezes the default config while either config has a lockdown.
    public static func resolveStartupConfig(
        frozenConfigFile: StoredFile,
        diskConfig: CurfewConfig,
        now: Date,
        calendar: Calendar = .current
    ) -> ConfigResolution {
        var frozenConfig: FrozenConfig?
        switch frozenConfigFile {
        case .missing:
            break
        case .unreadable:
            return resolveUnreadableSnapshot(diskConfig: diskConfig, now: now, calendar: calendar)
        case .contents(let snapshotData):
            guard let decodedConfig = try? CurfewCoding.decoder.decode(FrozenConfig.self, from: snapshotData) else {
                return resolveUnreadableSnapshot(diskConfig: diskConfig, now: now, calendar: calendar)
            }
            frozenConfig = discardUnending(decodedConfig)
        }
        return resolveConfig(
            frozenConfig: frozenConfig, inForceConfig: frozenConfig?.config ?? diskConfig, diskConfig: diskConfig,
            now: now, calendar: calendar)
    }

    /// The default config frozen until the later of the two lockdowns, or the disk config when neither runs.
    private static func resolveUnreadableSnapshot(
        diskConfig: CurfewConfig,
        now: Date,
        calendar: Calendar
    ) -> ConfigResolution {
        let lockdownEnds = [CurfewConfig.default, diskConfig].compactMap {
            LockdownPolicy(schedule: Schedule(config: $0, calendar: calendar)).getLockdownEnd(now: now)
        }
        guard let lockdownEnd = lockdownEnds.max() else {
            return ConfigResolution(config: diskConfig, frozenConfig: nil)
        }
        return ConfigResolution(config: .default, frozenConfig: FrozenConfig(config: .default, until: lockdownEnd))
    }
}
