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

private func makePolicy(cooldown: TimeInterval = 300) -> CurfewPolicy {
    CurfewPolicy(schedule: Schedule(config: CurfewConfig(challengeCooldown: cooldown), calendar: calendar))
}

// 2026-11-17 is a Tuesday. Night grace is 20 minutes.
private let night = date(17, 22)
private let graceEnd = night.addingTimeInterval(20 * 60)

/// A state whose grace was bought at `night` and has just ended, after one observation.
private func makeEndedGraceState(policy: CurfewPolicy, awakeUptime: TimeInterval = 5000) -> CurfewState {
    let unlockedState = policy.unlocked(CurfewState(lastSeen: night), now: night)
    return policy.observing(unlockedState, now: graceEnd, awakeUptime: awakeUptime)
}

@Test("When a grace ends the shield returns with a cooldown and no challenge")
func graceEndStartsCooldown() {
    let policy = makePolicy()
    let state = makeEndedGraceState(policy: policy)
    #expect(policy.decide(state, now: graceEnd, awakeUptime: 5000) == .cooling(reason: .schedule(.night), remaining: 300))
}

@Test("After the cooldown on the awake clock the shield offers the challenge")
func cooldownEndsWithChallenge() {
    let policy = makePolicy()
    let state = makeEndedGraceState(policy: policy)
    let during = policy.observing(state, now: graceEnd.addingTimeInterval(299), awakeUptime: 5299)
    #expect(policy.decide(during, now: graceEnd.addingTimeInterval(299), awakeUptime: 5299) == .cooling(reason: .schedule(.night), remaining: 1))
    let afterNow = graceEnd.addingTimeInterval(300)
    let after = policy.observing(during, now: afterNow, awakeUptime: 5300)
    #expect(policy.decide(after, now: afterNow, awakeUptime: 5300) == .shielded(.schedule(.night)))
}

@Test("Sleep does not advance the cooldown")
func sleepPausesCooldown() {
    let policy = makePolicy()
    let state = makeEndedGraceState(policy: policy)
    let wake = graceEnd.addingTimeInterval(3600)
    let woken = policy.observing(state, now: wake, awakeUptime: 5010)
    #expect(policy.decide(woken, now: wake, awakeUptime: 5010) == .cooling(reason: .schedule(.night), remaining: 290))
}

@Test("The first shield of a night has no cooldown")
func firstShieldHasNoCooldown() {
    let policy = makePolicy()
    let state = policy.observing(CurfewState(lastSeen: night), now: night, awakeUptime: 5000)
    #expect(policy.decide(state, now: night, awakeUptime: 5000) == .shielded(.schedule(.night)))
}

@Test("A restart in the cooldown starts it over in full")
func restartRestartsCooldown() throws {
    let policy = makePolicy()
    var state = makeEndedGraceState(policy: policy)
    state = policy.observing(state, now: graceEnd.addingTimeInterval(200), awakeUptime: 5200)
    let data = try CurfewCoding.encoder.encode(state)
    var restarted = try CurfewCoding.decoder.decode(CurfewState.self, from: data)
    let restartNow = graceEnd.addingTimeInterval(210)
    #expect(policy.decide(restarted, now: restartNow, awakeUptime: 3) == .cooling(reason: .schedule(.night), remaining: 300))
    restarted = policy.observing(restarted, now: restartNow, awakeUptime: 3)
    #expect(policy.decide(restarted, now: restartNow, awakeUptime: 100) == .cooling(reason: .schedule(.night), remaining: 203))
}

@Test("A cooldown of zero offers the challenge as soon as the grace ends")
func zeroCooldownIsOldBehaviour() {
    let policy = makePolicy(cooldown: 0)
    let state = makeEndedGraceState(policy: policy)
    #expect(policy.decide(state, now: graceEnd, awakeUptime: 5000) == .shielded(.schedule(.night)))
}

@Test("A period ending during the cooldown clears the shield and drops the cooldown")
func periodEndClearsCooldown() {
    let policy = makePolicy()
    var state = makeEndedGraceState(policy: policy)
    let morning = date(18, 11)
    state = policy.observing(state, now: morning, awakeUptime: 5100)
    #expect(state.cooldown == nil)
    if case .clear = policy.decide(state, now: morning, awakeUptime: 5100) {} else { Issue.record("not clear") }
}

@Test("A submit during the cooldown is rejected and changes nothing")
func submitDuringCooldownRejected() {
    let policy = makePolicy()
    let state = makeEndedGraceState(policy: policy)
    let result = policy.submit("abc", challenge: "abc", state: state, now: graceEnd, awakeUptime: 5000)
    #expect(result.outcome == .rejected(reason: "The string is not available yet."))
    #expect(result.state == state)
}

@Test("A clock rollback drops the cooldown and keeps the shield up")
func rollbackDropsCooldown() {
    let policy = makePolicy()
    let state = makeEndedGraceState(policy: policy)
    let wound = policy.observing(state, now: graceEnd.addingTimeInterval(-3600), awakeUptime: 5001)
    #expect(wound.cooldown == nil)
    #expect(policy.decide(wound, now: graceEnd.addingTimeInterval(-3600), awakeUptime: 5001) == .shielded(.clockRolledBack))
}

@Test("A new grace in the same period ends in a new cooldown")
func secondGraceGetsCooldown() {
    let policy = makePolicy()
    var state = makeEndedGraceState(policy: policy)
    let later = graceEnd.addingTimeInterval(400)
    state = policy.observing(state, now: later, awakeUptime: 5400)
    state = policy.unlocked(state, now: later)
    #expect(state.cooldown == nil)
    let secondEnd = later.addingTimeInterval(20 * 60)
    state = policy.observing(state, now: secondEnd, awakeUptime: 6600)
    #expect(policy.decide(state, now: secondEnd, awakeUptime: 6600) == .cooling(reason: .schedule(.night), remaining: 300))
}

@Test("Reloading the config mid-cooldown does not change the running cooldown")
func configChangeKeepsRunningCooldown() {
    let state = makeEndedGraceState(policy: makePolicy())
    let reloaded = makePolicy(cooldown: 60)
    #expect(reloaded.decide(state, now: graceEnd.addingTimeInterval(100), awakeUptime: 5100) == .cooling(reason: .schedule(.night), remaining: 200))
}

@Test("A state file without the cooldown marker still decodes")
func oldStateDecodes() throws {
    let state = CurfewState(lastSeen: night)
    let data = try CurfewCoding.encoder.encode(state)
    var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    object.removeValue(forKey: "gracedPeriodEndsAt")
    let stripped = try JSONSerialization.data(withJSONObject: object)
    #expect(try CurfewCoding.decoder.decode(CurfewState.self, from: stripped).gracedPeriodEndsAt == nil)
}
