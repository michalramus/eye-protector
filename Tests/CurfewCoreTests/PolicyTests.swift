import Foundation
import Testing

@testable import CurfewCore

// MARK: - Fixtures

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return calendar
}()

private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private let policy = CurfewPolicy(schedule: Schedule(config: .default, calendar: calendar))

// 2026-11-16 is a Monday, 11-17 Tuesday, 11-21 Saturday.
private let free = date(2026, 11, 17, 12, 0)
private let night = date(2026, 11, 17, 22, 0)
private let weekend = date(2026, 11, 21, 14, 0)

private func state(
    unlockedUntil: Date? = nil,
    lastSeen: Date,
    clockRolledBack: Bool = false
) -> CurfewState {
    CurfewState(unlockedUntil: unlockedUntil, lastSeen: lastSeen, clockRolledBack: clockRolledBack)
}

// MARK: - Deciding

@Test("With no grace, a night instant is shielded as night")
func nightWithoutGrace() {
    #expect(policy.decide(state(lastSeen: night), now: night, awakeUptime: 1000) == .shielded(.schedule(.night)))
}

@Test("With no grace, a weekend instant is shielded as weekend")
func weekendWithoutGrace() {
    #expect(policy.decide(state(lastSeen: weekend), now: weekend, awakeUptime: 1000) == .shielded(.schedule(.weekend)))
}

@Test("Grace with more than the warning lead left is clear until it runs out")
func graceWithTimeLeft() {
    let until = night.addingTimeInterval(600)
    let decision = policy.decide(state(unlockedUntil: until, lastSeen: night), now: night, awakeUptime: 1000)
    #expect(decision == .clear(nextRise: until))
}

@Test("Grace inside the warning lead warns that the shield rises when it ends")
func graceInsideWarningLead() {
    let until = night.addingTimeInterval(60)
    let decision = policy.decide(state(unlockedUntil: until, lastSeen: night), now: night, awakeUptime: 1000)
    #expect(decision == .warning(raisesAt: until))
}

@Test("Expired grace is shielded again")
func expiredGrace() {
    let until = night.addingTimeInterval(-1)
    let decision = policy.decide(state(unlockedUntil: until, lastSeen: night), now: night, awakeUptime: 1000)
    #expect(decision == .shielded(.schedule(.night)))
}

@Test("Well before the rise a free instant is clear until it")
func freeWellBeforeRise() {
    let decision = policy.decide(state(lastSeen: free), now: free, awakeUptime: 1000)
    #expect(decision == .clear(nextRise: date(2026, 11, 17, 20, 0)))
}

@Test("Inside the warning lead a free instant warns of the rise")
func freeInsideWarningLead() {
    let now = date(2026, 11, 17, 19, 59)
    let decision = policy.decide(state(lastSeen: now), now: now, awakeUptime: 1000)
    #expect(decision == .warning(raisesAt: date(2026, 11, 17, 20, 0)))
}

// MARK: - Unlocking

@Test("Unlocking at night grants exactly the night grace and counts the unlock")
func unlockAtNight() {
    let unlocked = policy.unlocked(state(lastSeen: night), now: night)
    #expect(unlocked.unlockedUntil == night.addingTimeInterval(20 * 60))
    #expect(unlocked.unlockCount == 1)
}

@Test("Unlocking at the weekend grants exactly the weekend grace and counts the unlock")
func unlockAtWeekend() {
    let unlocked = policy.unlocked(state(lastSeen: weekend), now: weekend)
    #expect(unlocked.unlockedUntil == weekend.addingTimeInterval(30 * 60))
    #expect(unlocked.unlockCount == 1)
}

@Test("Unlock counts accumulate")
func unlockCountAccumulates() {
    let first = policy.unlocked(state(lastSeen: night), now: night)
    let second = policy.unlocked(first, now: night.addingTimeInterval(30 * 60))
    #expect(second.unlockCount == 2)
}

// MARK: - Clock tampering

@Test("A clock wound back past the tolerance sets the flag, drops grace and keeps lastSeen")
func clockRollback() {
    let seen = date(2026, 11, 17, 22, 0)
    let before = state(unlockedUntil: seen.addingTimeInterval(600), lastSeen: seen)
    let now = seen.addingTimeInterval(-(CurfewPolicy.clockTolerance + 1))

    let after = policy.observing(before, now: now, awakeUptime: 1000)

    #expect(after.clockRolledBack)
    #expect(after.unlockedUntil == nil)
    #expect(after.lastSeen == seen)
}

@Test("A rolled-back clock is shielded even at a free instant")
func rollbackShieldsFreeInstant() {
    let seen = date(2026, 11, 17, 22, 0)
    // Wound back ten hours into the free afternoon.
    let now = date(2026, 11, 17, 12, 0)
    let after = policy.observing(state(lastSeen: seen), now: now, awakeUptime: 1000)
    #expect(policy.decide(after, now: now, awakeUptime: 1000) == .shielded(.clockRolledBack))
}

@Test("A backwards jump within the tolerance is ignored and lastSeen does not move back")
func smallBackwardsJump() {
    let seen = date(2026, 11, 17, 22, 0)
    let before = state(unlockedUntil: seen.addingTimeInterval(600), lastSeen: seen)
    let now = seen.addingTimeInterval(-(CurfewPolicy.clockTolerance - 1))

    let after = policy.observing(before, now: now, awakeUptime: 1000)

    #expect(!after.clockRolledBack)
    #expect(after.unlockedUntil == before.unlockedUntil)
    #expect(after.lastSeen == seen)
}

@Test("Once the clock catches up with lastSeen the flag clears and decisions resume")
func clockCatchesUp() {
    let seen = date(2026, 11, 17, 22, 0)
    let rolled = state(lastSeen: seen, clockRolledBack: true)

    // Still behind: stays flagged.
    let behind = policy.observing(rolled, now: seen.addingTimeInterval(-60), awakeUptime: 1000)
    #expect(behind.clockRolledBack)

    let caughtUp = policy.observing(rolled, now: seen, awakeUptime: 1000)
    #expect(!caughtUp.clockRolledBack)
    #expect(policy.decide(caughtUp, now: seen, awakeUptime: 1000) == .shielded(.schedule(.night)))
}

@Test("lastSeen only ever moves forward")
func lastSeenMovesForward() {
    let seen = date(2026, 11, 17, 22, 0)
    let later = seen.addingTimeInterval(60)
    #expect(policy.observing(state(lastSeen: seen), now: later, awakeUptime: 1000).lastSeen == later)
}

// MARK: - Fresh state

@Test("A fresh state has no grace, so a blocked instant is shielded")
func freshStateFailsClosed() {
    let fresh = CurfewPolicy.freshState(now: night)
    #expect(fresh.unlockedUntil == nil)
    #expect(fresh.lastSeen == night)
    #expect(policy.decide(fresh, now: night, awakeUptime: 1000) == .shielded(.schedule(.night)))
    #expect(policy.decide(CurfewPolicy.freshState(now: weekend), now: weekend, awakeUptime: 1000) == .shielded(.schedule(.weekend)))
}

// MARK: - Unlock delay

@Test("A passed challenge starts a delay and the shield stays up")
func challengeStartsDelay() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    #expect(delayedState.unlockedUntil == nil)
    #expect(delayedState.unlockCount == 0)
    #expect(policy.decide(delayedState, now: night, awakeUptime: 1000) == .delaying(remaining: 300))
    #expect(policy.decide(delayedState, now: night, awakeUptime: 1100) == .delaying(remaining: 200))
}

@Test("When the delay ends, grace starts from that moment")
func delayEndStartsGrace() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let delayEndTime = night.addingTimeInterval(300)
    let observedState = policy.observing(delayedState, now: delayEndTime, awakeUptime: 1300)
    #expect(observedState.unlockedUntil == delayEndTime.addingTimeInterval(20 * 60))
    #expect(observedState.unlockCount == 1)
    #expect(observedState.delayEndsAtUptime == nil)
    #expect(policy.decide(observedState, now: delayEndTime, awakeUptime: 1300) == .clear(nextRise: delayEndTime.addingTimeInterval(20 * 60)))
}

@Test("Wall time passing while the awake clock stands still does not end the delay")
func sleepDoesNotFinishDelay() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let afterSleepTime = night.addingTimeInterval(3600)
    let observedState = policy.observing(delayedState, now: afterSleepTime, awakeUptime: 1010)
    #expect(observedState.unlockedUntil == nil)
    #expect(policy.decide(observedState, now: afterSleepTime, awakeUptime: 1010) == .delaying(remaining: 290))
}

@Test("A zero delay unlocks at once")
func zeroDelayUnlocksAtOnce() {
    let instantPolicy = CurfewPolicy(schedule: Schedule(config: CurfewConfig(unlockDelay: 0), calendar: calendar))
    let instantState = instantPolicy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    #expect(instantState.unlockedUntil == night.addingTimeInterval(20 * 60))
    #expect(instantState.unlockCount == 1)
    #expect(instantState.delayEndsAtUptime == nil)
}

@Test("A delay running when the period ends is dropped")
func periodEndDropsDelay() {
    let beforeDawnTime = date(2026, 11, 18, 10, 59)
    let delayedState = policy.requestUnlock(state(lastSeen: beforeDawnTime), now: beforeDawnTime, awakeUptime: 1000)
    let afterDawnTime = date(2026, 11, 18, 11, 1)
    let observedState = policy.observing(delayedState, now: afterDawnTime, awakeUptime: 1120)
    #expect(observedState.delayEndsAtUptime == nil)
    #expect(observedState.unlockCount == 0)
    guard case .clear = policy.decide(observedState, now: afterDawnTime, awakeUptime: 1120) else {
        Issue.record("expected clear")
        return
    }
}

@Test("A clock rollback drops the delay and the shield is up for the rollback")
func rollbackDropsDelay() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let rolledBackState = policy.observing(delayedState, now: night.addingTimeInterval(-3600), awakeUptime: 1400)
    #expect(rolledBackState.delayEndsAtUptime == nil)
    #expect(rolledBackState.unlockedUntil == nil)
    #expect(policy.decide(rolledBackState, now: night.addingTimeInterval(-3600), awakeUptime: 1400) == .shielded(.clockRolledBack))
}

@Test("A second request during the delay does not restart or shorten it")
func repeatedRequestKeepsDelay() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let repeatedState = policy.requestUnlock(delayedState, now: night.addingTimeInterval(100), awakeUptime: 1100)
    #expect(repeatedState.delayEndsAtUptime == delayedState.delayEndsAtUptime)
    #expect(repeatedState.unlockCount == 0)
}

@Test("The delay is not written to the persisted state")
func delayIsNotPersisted() throws {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let encodedState = try CurfewCoding.encoder.encode(delayedState)
    #expect(!String(decoding: encodedState, as: UTF8.self).contains("delay"))
    let restoredState = try CurfewCoding.decoder.decode(CurfewState.self, from: encodedState)
    #expect(restoredState.delayEndsAtUptime == nil)
    #expect(policy.decide(restoredState, now: night, awakeUptime: 1000) == .shielded(.schedule(.night)))
}

@Test("A config reload mid-delay does not change the reported remaining time")
func reloadKeepsRemainingDelay() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let shortPolicy = CurfewPolicy(schedule: Schedule(config: CurfewConfig(unlockDelay: 60), calendar: calendar))
    #expect(shortPolicy.decide(delayedState, now: night, awakeUptime: 1000) == .delaying(remaining: 300))
    #expect(shortPolicy.decide(delayedState, now: night, awakeUptime: 1100) == .delaying(remaining: 200))
}

@Test("Requesting an unlock outside a curfew period changes nothing")
func requestOutsidePeriodIsNoOp() {
    let freeState = state(lastSeen: free)
    #expect(policy.requestUnlock(freeState, now: free, awakeUptime: 1000) == freeState)
}

@Test("Requesting an unlock while the clock is rolled back changes nothing")
func requestWhileRolledBackIsNoOp() {
    let rolledBackState = state(lastSeen: night, clockRolledBack: true)
    #expect(policy.requestUnlock(rolledBackState, now: night, awakeUptime: 1000) == rolledBackState)
}

@Test("Requesting an unlock during a running grace changes nothing")
func requestDuringGraceIsNoOp() {
    let graceState = state(unlockedUntil: night.addingTimeInterval(600), lastSeen: night)
    #expect(policy.requestUnlock(graceState, now: night, awakeUptime: 1000) == graceState)
}

@Test("A running grace is not hidden by a leftover delay")
func graceBeatsLeftoverDelay() {
    var mixedState = state(unlockedUntil: night.addingTimeInterval(600), lastSeen: night)
    mixedState.delayEndsAtUptime = 1300
    guard case .clear = policy.decide(mixedState, now: night, awakeUptime: 1000) else {
        Issue.record("expected clear")
        return
    }
}

@Test("A running delay wins over a request after the delay is reloaded to zero")
func runningDelayBeatsZeroDelayRequest() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let instantPolicy = CurfewPolicy(schedule: Schedule(config: CurfewConfig(unlockDelay: 0), calendar: calendar))
    #expect(instantPolicy.requestUnlock(delayedState, now: night, awakeUptime: 1100) == delayedState)
}

@Test("A delay from one night is dropped when a later blocked period is observed first")
func delayDoesNotCarryIntoLaterPeriod() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let observedState = policy.observing(delayedState, now: weekend, awakeUptime: 1010)
    #expect(observedState.delayEndsAtUptime == nil)
    #expect(observedState.unlockedUntil == nil)
    #expect(policy.decide(observedState, now: weekend, awakeUptime: 1010) == .shielded(.schedule(.weekend)))
}

@Test("A delay ending in a free period after a config reload is dropped without an unlock")
func delayEndingInFreePeriodDoesNotUnlock() {
    let delayedState = policy.requestUnlock(state(lastSeen: night), now: night, awakeUptime: 1000)
    let earlyEndConfig = CurfewConfig(nightEnd: TimeOfDay(hour: 22, minute: 3))
    let reloadedPolicy = CurfewPolicy(schedule: Schedule(config: earlyEndConfig, calendar: calendar))
    let delayEndTime = night.addingTimeInterval(300)
    let observedState = reloadedPolicy.observing(delayedState, now: delayEndTime, awakeUptime: 1300)
    #expect(observedState.unlockCount == 0)
    #expect(observedState.unlockedUntil == nil)
    #expect(observedState.delayEndsAtUptime == nil)
}
