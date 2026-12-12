import Foundation
import Testing

@testable import CurfewCore

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
    return calendar
}()

private let policy = CurfewPolicy(schedule: Schedule(config: .default, calendar: calendar))

// 2026-11-17 is a Tuesday.
private let night = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 22))!

private func submitWith(
    _ policy: CurfewPolicy,
    _ text: String,
    challenge: String?,
    state: CurfewState,
    now: Date,
    awakeUptime: TimeInterval
) -> SubmitResult {
    return policy.submit(text, challenge: challenge, state: state, now: now, awakeUptime: awakeUptime)
}

private func nightState() -> CurfewState {
    CurfewState(lastSeen: night)
}

@Test("A correct string at night starts the delay and the shield stays")
func correctStringStartsDelay() {
    let result = submitWith(policy, "abc", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000)
    #expect(result.response == .delayStarted(remaining: 300))
    #expect(result.state.pendingDelay != nil)
    #expect(result.state.unlockedUntil == nil)
    #expect(result.state.unlockCount == 0)
}

@Test("A wrong string is rejected and changes nothing")
func wrongStringRejected() {
    let result = submitWith(policy, "xyz", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000)
    #expect(result.response == .rejected(reason: "That is not the string on the screen."))
    #expect(result.state == nightState())
}

@Test("A submit while the delay runs is rejected and the delay is untouched")
func submitDuringDelayRejected() {
    let delayedState = submitWith(policy, "abc", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000).state
    let result = submitWith(policy, "abc", challenge: "abc", state: delayedState, now: night, awakeUptime: 1100)
    #expect(result.response == .rejected(reason: "An unlock is already counting down."))
    #expect(result.state == delayedState)
    #expect(result.state.pendingDelay == delayedState.pendingDelay)
}

@Test("A submit in a free period is rejected")
func submitWhenFreeRejected() {
    let free = calendar.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 12))!
    let result = submitWith(policy, "abc", challenge: "abc", state: CurfewState(lastSeen: free), now: free, awakeUptime: 1000)
    #expect(result.response == .rejected(reason: "The shield is not up."))
    #expect(result.state.pendingDelay == nil)
}

@Test("A submit after the clock moved back is rejected")
func submitAfterRollbackRejected() {
    let rolledBackState = CurfewState(lastSeen: night, clockRolledBack: true)
    let result = submitWith(policy, "abc", challenge: "abc", state: rolledBackState, now: night, awakeUptime: 1000)
    guard case .rejected(let reason) = result.response else {
        Issue.record("expected a rejection")
        return
    }
    #expect(reason.hasPrefix("The system clock was moved backwards."))
    #expect(result.state == rolledBackState)
}

@Test("With no delay configured a correct string unlocks at once")
func zeroDelayUnlocks() {
    let instantPolicy = CurfewPolicy(schedule: Schedule(config: CurfewConfig(unlockDelay: 0), calendar: calendar))
    let result = submitWith(instantPolicy, "abc", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000)
    #expect(result.response == .unlocked(until: night.addingTimeInterval(20 * 60)))
    #expect(result.state.unlockCount == 1)
}

@Test("A second unlock after an earlier grace has run out starts a delay")
func secondUnlockStartsDelay() {
    let expiredState = CurfewState(unlockedUntil: night.addingTimeInterval(-60), lastSeen: night, unlockCount: 1)
    let result = submitWith(policy, "abc", challenge: "abc", state: expiredState, now: night, awakeUptime: 1000)
    #expect(result.response == .delayStarted(remaining: 300))
    #expect(result.state.pendingDelay != nil)
}
