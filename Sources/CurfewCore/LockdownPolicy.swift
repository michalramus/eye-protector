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
        guard now >= shieldRise.addingTimeInterval(-getLead(before: shieldRise)) else { return nil }
        return schedule.nextShieldFall(after: shieldRise) ?? .distantFuture
    }

    /// The gap before `shieldRise` less the free time it keeps, between none and `maxLead`.
    private func getLead(before shieldRise: Date) -> TimeInterval {
        guard let shieldFall = schedule.previousShieldFall(before: shieldRise, within: Self.maxLead + Self.minFreeTime)
        else { return Self.maxLead }
        let gap = shieldRise.timeIntervalSince(shieldFall)
        return min(max(gap - Self.minFreeTime, 0), Self.maxLead)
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

extension LockdownPolicy {
    /// Takes a loaded disk config, or keeps `previousConfig` when the loaded one has no free time.
    public static func acceptDiskConfig(
        _ loadedConfig: CurfewConfig,
        keeping previousConfig: CurfewConfig,
        now: Date,
        calendar: Calendar = .current
    ) -> DiskConfigAcceptance {
        if hasFreeTime(loadedConfig, now: now, calendar: calendar) {
            return DiskConfigAcceptance(config: loadedConfig, isRejected: false)
        }
        return DiskConfigAcceptance(config: previousConfig, isRejected: true)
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
        if let frozenConfig, now < frozenConfig.until {
            return ConfigResolution(config: frozenConfig.config, frozenConfig: frozenConfig)
        }
        return freeze(frozenConfig?.config ?? inForceConfig, now: now, calendar: calendar)
            ?? freeze(diskConfig, now: now, calendar: calendar)
            ?? ConfigResolution(config: diskConfig, frozenConfig: nil)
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
}

extension LockdownPolicy {
    /// Whether uninstall may go ahead, judged from the files alone.
    /// A missing config is the default, and so is one with no free time; a file that cannot be read or decoded refuses.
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
            frozenConfig = decodedConfig
        }
        let diskConfig: CurfewConfig
        switch configFile {
        case .missing:
            diskConfig = .default
        case .unreadable:
            return .undecidable
        case .contents(let configData):
            guard let decodedConfig = try? CurfewCoding.decoder.decode(CurfewConfig.self, from: configData) else {
                return .undecidable
            }
            diskConfig = acceptDiskConfig(decodedConfig, keeping: .default, now: now, calendar: calendar).config
        }
        let resolution = resolveConfig(
            frozenConfig: frozenConfig, inForceConfig: frozenConfig?.config ?? diskConfig, diskConfig: diskConfig,
            now: now, calendar: calendar)
        return resolution.frozenConfig.map { .locked(until: $0.until) } ?? .allowed
    }
}

extension LockdownPolicy {
    /// Picks the config in force when the daemon starts, from the snapshot file and the disk config.
    /// A disk config with no free time counts as the default.
    /// A snapshot that cannot be read freezes the default config while either config has a lockdown.
    public static func resolveStartupConfig(
        frozenConfigFile: StoredFile,
        diskConfig loadedConfig: CurfewConfig,
        now: Date,
        calendar: Calendar = .current
    ) -> ConfigResolution {
        let diskConfig = acceptDiskConfig(loadedConfig, keeping: .default, now: now, calendar: calendar).config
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
            frozenConfig = decodedConfig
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
