import Foundation
import Testing

@testable import CurfewCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return calendar
}()

private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func makeLockdownPolicy(_ config: CurfewConfig = .default) -> LockdownPolicy {
    LockdownPolicy(schedule: Schedule(config: config, calendar: calendar))
}

// 2026-11-17 is a Tuesday, 11-20 Friday, 11-23 Monday.

@Test("Two hours before night start the lockdown is on until the night ends")
func lockdownStartsTwoHoursBeforeNight() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(17, 18)) == date(18, 11))
}

@Test("Two hours and a minute before night start there is no lockdown")
func noLockdownBeforeLead() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(17, 17, 59)) == nil)
}

@Test("During the night the lockdown runs until the night ends, whatever grace is running")
func lockdownDuringNight() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(17, 22)) == date(18, 11))
    #expect(policy.getLockdownEnd(now: date(18, 3)) == date(18, 11))
}

@Test("Friday night runs into the weekend and the lockdown lasts until Monday's shield fall")
func lockdownFridayIntoWeekend() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(20, 18)) == date(23, 11))
    #expect(policy.getLockdownEnd(now: date(22, 12)) == date(23, 11))
}

@Test("After the shield falls there is no lockdown")
func noLockdownAfterShieldFall() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(18, 11)) == nil)
    #expect(policy.getLockdownEnd(now: date(23, 11)) == nil)
}

@Test("A config with no blocked periods never locks down")
func noLockdownWithoutBlockedPeriods() {
    let time = TimeOfDay(hour: 20, minute: 0)
    let policy = makeLockdownPolicy(CurfewConfig(nightStart: time, nightEnd: time, weekendDays: []))
    #expect(policy.getLockdownEnd(now: date(17, 19)) == nil)
    #expect(policy.getLockdownEnd(now: date(21, 12)) == nil)
}

@Test("A schedule that never falls locks down with no end")
func lockdownWithoutShieldFall() {
    let policy = makeLockdownPolicy(CurfewConfig(weekendDays: Set(1...7)))
    #expect(policy.getLockdownEnd(now: date(17, 12)) == .distantFuture)
}

// MARK: - Frozen config

private let laterNightConfig = CurfewConfig(nightStart: TimeOfDay(hour: 23, minute: 0))

@Test("Entering the lockdown freezes the disk config until the lockdown ends")
func enteringLockdownFreezesConfig() {
    let resolution = LockdownPolicy.resolveConfig(
        frozenConfig: nil, inForceConfig: .default, diskConfig: .default, now: date(17, 18), calendar: calendar)
    #expect(resolution.config == .default)
    #expect(resolution.frozenConfig == FrozenConfig(config: .default, until: date(18, 11)))
}

@Test("While frozen, a disk config that shrinks the window is ignored, also after a restart")
func frozenConfigWinsOverDisk() {
    let frozenConfig = FrozenConfig(config: .default, until: date(18, 11))
    // 19:00 is outside the later night's lead, so only the frozen config keeps the lockdown on.
    let resolution = LockdownPolicy.resolveConfig(
        frozenConfig: frozenConfig, inForceConfig: .default, diskConfig: laterNightConfig, now: date(17, 19), calendar: calendar)
    #expect(resolution.config == .default)
    #expect(resolution.frozenConfig == frozenConfig)
}

@Test("A disk edit landing as the lockdown begins is ignored: the config in force freezes")
func lockdownStartFreezesConfigInForce() {
    // 18:00 is inside the default lead but outside the later night's.
    let resolution = LockdownPolicy.resolveConfig(
        frozenConfig: nil, inForceConfig: .default, diskConfig: laterNightConfig, now: date(17, 18), calendar: calendar)
    #expect(resolution == ConfigResolution(
        config: .default, frozenConfig: FrozenConfig(config: .default, until: date(18, 11))))
}

@Test("When the lockdown ends the disk config applies and the snapshot is dropped")
func lockdownEndUnfreezes() {
    let frozenConfig = FrozenConfig(config: .default, until: date(18, 11))
    let resolution = LockdownPolicy.resolveConfig(
        frozenConfig: frozenConfig, inForceConfig: .default, diskConfig: laterNightConfig, now: date(18, 11), calendar: calendar)
    #expect(resolution == ConfigResolution(config: laterNightConfig, frozenConfig: nil))
}

@Test("A short gap after the lockdown is free: the frozen config is dropped at the shield fall")
func shortGapUnfreezes() {
    let shortGapConfig = CurfewConfig(nightStart: TimeOfDay(hour: 12, minute: 0))
    let frozenConfig = FrozenConfig(config: shortGapConfig, until: date(18, 11))
    let resolution = LockdownPolicy.resolveConfig(
        frozenConfig: frozenConfig, inForceConfig: shortGapConfig, diskConfig: .default, now: date(18, 11), calendar: calendar)
    #expect(resolution == ConfigResolution(config: .default, frozenConfig: nil))
}

@Test("A frozen config survives the snapshot file")
func frozenConfigRoundTrips() throws {
    let frozenConfig = FrozenConfig(config: laterNightConfig, until: date(18, 11))
    let data = try CurfewCoding.encoder.encode(frozenConfig)
    #expect(try CurfewCoding.decoder.decode(FrozenConfig.self, from: data) == frozenConfig)
}

// MARK: - Uninstall without the daemon

private func makeConfigFile(_ config: CurfewConfig) -> StoredFile {
    .contents(try! CurfewCoding.encoder.encode(config))
}

@Test("Outside the lockdown uninstall is allowed")
func uninstallAllowedOutsideLockdown() {
    let decision = LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: makeConfigFile(.default), now: date(17, 12), calendar: calendar)
    #expect(decision == .allowed)
}

@Test("Inside the lockdown uninstall is locked until it ends")
func uninstallLockedInsideLockdown() {
    let decision = LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: makeConfigFile(.default), now: date(17, 18), calendar: calendar)
    #expect(decision == .locked(until: date(18, 11)))
}

@Test("A frozen snapshot locks uninstall even when the disk config would allow it")
func uninstallUsesFrozenSnapshot() throws {
    let snapshotData = try CurfewCoding.encoder.encode(FrozenConfig(config: .default, until: date(18, 11)))
    let decision = LockdownPolicy.decideUninstall(
        frozenConfigFile: .contents(snapshotData), configFile: makeConfigFile(laterNightConfig),
        now: date(17, 19), calendar: calendar)
    #expect(decision == .locked(until: date(18, 11)))
}

@Test("A missing config.json counts as the default config, as in the daemon")
func uninstallMissingConfigUsesDefault() {
    #expect(LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: .missing, now: date(17, 12), calendar: calendar) == .allowed)
    #expect(LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: .missing, now: date(17, 18), calendar: calendar)
        == .locked(until: date(18, 11)))
}

@Test("An unreadable or corrupt file refuses uninstall")
func uninstallFailsClosed() {
    let corruptFile = StoredFile.contents(Data("{not json".utf8))
    let validFile = makeConfigFile(.default)
    let noon = date(17, 12)
    for configFile in [StoredFile.unreadable, corruptFile] {
        #expect(LockdownPolicy.decideUninstall(
            frozenConfigFile: .missing, configFile: configFile, now: noon, calendar: calendar) == .undecidable)
    }
    for frozenConfigFile in [StoredFile.unreadable, corruptFile] {
        #expect(LockdownPolicy.decideUninstall(
            frozenConfigFile: frozenConfigFile, configFile: validFile, now: noon, calendar: calendar) == .undecidable)
    }
}

@Test("A lockdown end reads as a short time, or as no end")
func lockdownEndText() {
    let lockdownEnd = date(18, 11)
    #expect(LockdownPolicy.formatLockdownEnd(lockdownEnd) == CurfewPolicy.formatShortTime(lockdownEnd))
    #expect(LockdownPolicy.formatLockdownEnd(.distantFuture) == "no end")
}

@Test("The refusal names when the lockdown ends, or that it does not")
func refusalText() {
    let lockdownEnd = date(18, 11)
    #expect(LockdownPolicy.makeRefusalText(until: lockdownEnd)
        == "Uninstall is locked until \(CurfewPolicy.formatShortTime(lockdownEnd)).")
    #expect(LockdownPolicy.makeRefusalText(until: .distantFuture)
        == "Uninstall is locked: the blocked period has no end.")
}

// MARK: - Daemon start

private let earlierNightConfig = CurfewConfig(nightStart: TimeOfDay(hour: 19, minute: 0))

@Test("A corrupt snapshot inside a lockdown freezes the default config, not the disk edit")
func startupCorruptSnapshotFailsClosed() {
    let corruptFile = StoredFile.contents(Data("{not json".utf8))
    for frozenConfigFile in [corruptFile, .unreadable] {
        // 17:00 is inside the earlier night's lead only; 18:00 inside the default's only.
        #expect(LockdownPolicy.resolveStartupConfig(
            frozenConfigFile: frozenConfigFile, diskConfig: earlierNightConfig, now: date(17, 17), calendar: calendar)
            == ConfigResolution(config: .default, frozenConfig: FrozenConfig(config: .default, until: date(18, 11))))
        #expect(LockdownPolicy.resolveStartupConfig(
            frozenConfigFile: frozenConfigFile, diskConfig: laterNightConfig, now: date(17, 18), calendar: calendar)
            == ConfigResolution(config: .default, frozenConfig: FrozenConfig(config: .default, until: date(18, 11))))
    }
}

@Test("A corrupt snapshot outside any lockdown is dropped and the disk config applies")
func startupCorruptSnapshotOutsideLockdown() {
    #expect(LockdownPolicy.resolveStartupConfig(
        frozenConfigFile: .contents(Data("{not json".utf8)), diskConfig: laterNightConfig, now: date(17, 12),
        calendar: calendar) == ConfigResolution(config: laterNightConfig, frozenConfig: nil))
}

@Test("A restart inside the lockdown uses the snapshot, and a missing one freezes the disk config")
func startupUsesSnapshot() throws {
    let frozenConfig = FrozenConfig(config: .default, until: date(18, 11))
    let snapshotFile = StoredFile.contents(try CurfewCoding.encoder.encode(frozenConfig))
    #expect(LockdownPolicy.resolveStartupConfig(
        frozenConfigFile: snapshotFile, diskConfig: laterNightConfig, now: date(17, 19), calendar: calendar)
        == ConfigResolution(config: .default, frozenConfig: frozenConfig))
    #expect(LockdownPolicy.resolveStartupConfig(
        frozenConfigFile: .missing, diskConfig: .default, now: date(17, 19), calendar: calendar)
        == ConfigResolution(config: .default, frozenConfig: frozenConfig))
}

// MARK: - Lead fits the gap

private let oneHourGapConfig = CurfewConfig(nightStart: TimeOfDay(hour: 12, minute: 0))

@Test("A one-hour gap leaves its first 30 minutes free: the lockdown starts 30 minutes before the rise")
func shortGapShortensLead() {
    let policy = makeLockdownPolicy(oneHourGapConfig)
    #expect(policy.getLockdownEnd(now: date(17, 11, 29)) == nil)
    #expect(policy.getLockdownEnd(now: date(17, 11, 30)) == date(18, 11))
}

@Test("A gap under 30 minutes is entirely free")
func tinyGapIsFree() {
    let policy = makeLockdownPolicy(CurfewConfig(nightStart: TimeOfDay(hour: 11, minute: 20)))
    #expect(policy.getLockdownEnd(now: date(17, 11, 0)) == nil)
    #expect(policy.getLockdownEnd(now: date(17, 11, 19)) == nil)
    #expect(policy.getLockdownEnd(now: date(17, 11, 20)) == date(18, 11))
}

@Test("A gap of 3 hours or of 2 hours 30 gets the full two-hour lead")
func longGapKeepsFullLead() {
    let threeHours = makeLockdownPolicy(CurfewConfig(nightStart: TimeOfDay(hour: 14, minute: 0)))
    #expect(threeHours.getLockdownEnd(now: date(17, 11, 59)) == nil)
    #expect(threeHours.getLockdownEnd(now: date(17, 12, 0)) == date(18, 11))
    let twoHalf = makeLockdownPolicy(CurfewConfig(nightStart: TimeOfDay(hour: 13, minute: 30)))
    #expect(twoHalf.getLockdownEnd(now: date(17, 11, 29)) == nil)
    #expect(twoHalf.getLockdownEnd(now: date(17, 11, 30)) == date(18, 11))
}

@Test("In a one-hour gap uninstall is allowed for the first 30 minutes and refused after")
func uninstallInShortGap() {
    let configFile = makeConfigFile(oneHourGapConfig)
    #expect(LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: configFile, now: date(17, 11, 29), calendar: calendar) == .allowed)
    #expect(LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: configFile, now: date(17, 11, 30), calendar: calendar)
        == .locked(until: date(18, 11)))
}

// MARK: - Config validation

@Test("A config with some free time has free time")
func hasFreeTimeDefault() {
    #expect(LockdownPolicy.hasFreeTime(.default, now: date(17, 12), calendar: calendar))
    #expect(LockdownPolicy.hasFreeTime(.default, now: date(17, 18), calendar: calendar))
    #expect(LockdownPolicy.hasFreeTime(.default, now: date(21, 12), calendar: calendar))
}

@Test("A config that blocks every day end to end has no free time")
func hasNoFreeTimeWhenAllBlocked() {
    let allDays = CurfewConfig(weekendDays: Set(1...7))
    #expect(!LockdownPolicy.hasFreeTime(allDays, now: date(17, 12), calendar: calendar))
    let fullNight = CurfewConfig(nightStart: TimeOfDay(hour: 0, minute: 0), nightEnd: TimeOfDay(hour: 23, minute: 59), weekendDays: [1, 7])
    #expect(LockdownPolicy.hasFreeTime(fullNight, now: date(17, 12), calendar: calendar))
}

private let allBlockedConfig = CurfewConfig(weekendDays: Set(1...7))

@Test("A config file is accepted when missing or valid with free time")
func acceptsConfigFile() {
    #expect(LockdownPolicy.acceptConfigFile(.missing, now: date(17, 12), calendar: calendar) == .accepted(.default))
    #expect(LockdownPolicy.acceptConfigFile(makeConfigFile(laterNightConfig), now: date(17, 12), calendar: calendar)
        == .accepted(laterNightConfig))
}

@Test("A config file with no free time is rejected")
func rejectsAllBlockedConfigFile() {
    #expect(LockdownPolicy.acceptConfigFile(makeConfigFile(allBlockedConfig), now: date(17, 12), calendar: calendar)
        == .rejectedNoFreeTime)
}

@Test("An unreadable or corrupt config file is unusable")
func corruptConfigFileIsUnusable() {
    for file in [StoredFile.unreadable, .contents(Data("{not json".utf8))] {
        #expect(LockdownPolicy.acceptConfigFile(file, now: date(17, 12), calendar: calendar) == .unusable)
    }
}

@Test("The disk config keeps the previous one when the file has no free time")
func diskConfigKeepsPreviousWhenRejected() {
    let diskAcceptance = LockdownPolicy.resolveDiskConfig(
        makeConfigFile(allBlockedConfig), keeping: laterNightConfig, now: date(17, 12), calendar: calendar)
    #expect(diskAcceptance == DiskConfigAcceptance(config: laterNightConfig, isRejected: true))
}

@Test("The disk config takes a valid file, and the default for a corrupt one")
func diskConfigTakesFileOrDefault() {
    #expect(LockdownPolicy.resolveDiskConfig(
        makeConfigFile(laterNightConfig), keeping: .default, now: date(17, 12), calendar: calendar)
        == DiskConfigAcceptance(config: laterNightConfig, isRejected: false))
    #expect(LockdownPolicy.resolveDiskConfig(
        .contents(Data("{not json".utf8)), keeping: laterNightConfig, now: date(17, 12), calendar: calendar)
        == DiskConfigAcceptance(config: .default, isRejected: false))
}

@Test("A config with no free time refuses uninstall, whatever the daemon had before")
func uninstallRefusesRejectedConfig() {
    #expect(LockdownPolicy.decideUninstall(
        frozenConfigFile: .missing, configFile: makeConfigFile(allBlockedConfig), now: date(17, 12),
        calendar: calendar) == .configRejected)
}

// MARK: - Snapshot with no end

private let unendingSnapshot = FrozenConfig(config: allBlockedConfig, until: .distantFuture)

@Test("A snapshot that never ends is dropped at startup")
func startupDropsUnendingSnapshot() throws {
    let snapshotFile = StoredFile.contents(try CurfewCoding.encoder.encode(unendingSnapshot))
    #expect(LockdownPolicy.resolveStartupConfig(
        frozenConfigFile: snapshotFile, diskConfig: .default, now: date(17, 12), calendar: calendar)
        == ConfigResolution(config: .default, frozenConfig: nil))
}

@Test("A snapshot that never ends is dropped while the daemon runs")
func resolveDropsUnendingSnapshot() {
    #expect(LockdownPolicy.resolveConfig(
        frozenConfig: unendingSnapshot, inForceConfig: allBlockedConfig, diskConfig: .default, now: date(17, 12),
        calendar: calendar) == ConfigResolution(config: .default, frozenConfig: nil))
}

@Test("A snapshot that never ends does not lock uninstall")
func uninstallDropsUnendingSnapshot() throws {
    let snapshotFile = StoredFile.contents(try CurfewCoding.encoder.encode(unendingSnapshot))
    #expect(LockdownPolicy.decideUninstall(
        frozenConfigFile: snapshotFile, configFile: makeConfigFile(.default), now: date(17, 12), calendar: calendar)
        == .allowed)
}

@Test("Only a snapshot file that never ends counts as unending")
func detectsUnendingSnapshotFile() throws {
    #expect(LockdownPolicy.isUnendingSnapshot(.contents(try CurfewCoding.encoder.encode(unendingSnapshot))))
    #expect(!LockdownPolicy.isUnendingSnapshot(
        .contents(try CurfewCoding.encoder.encode(FrozenConfig(config: .default, until: date(18, 11))))))
    #expect(!LockdownPolicy.isUnendingSnapshot(.missing))
    #expect(!LockdownPolicy.isUnendingSnapshot(.contents(Data("{not json".utf8))))
}
