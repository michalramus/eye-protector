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

private func nightState() -> CurfewState {
    CurfewState(lastSeen: night)
}

@Test("A correct string at night starts the delay and the shield stays")
func correctStringStartsDelay() {
    let result = policy.submitting("abc", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000)
    #expect(result.response == .delayStarted(remaining: 300))
    #expect(result.state.pendingDelay != nil)
    #expect(result.state.unlockedUntil == nil)
    #expect(result.state.unlockCount == 0)
}

@Test("A wrong string is rejected and changes nothing")
func wrongStringRejected() {
    let result = policy.submitting("xyz", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000)
    #expect(result.response == .rejected(reason: "That is not the string on the screen."))
    #expect(result.state == nightState())
}

@Test("A submit while the delay runs is rejected and the delay is untouched")
func submitDuringDelayRejected() {
    let delayedState = policy.submitting("abc", challenge: "abc", state: nightState(), now: night, awakeUptime: 1000).state
    let result = policy.submitting("abc", challenge: "abc", state: delayedState, now: night, awakeUptime: 1100)
    #expect(result.response == .rejected(reason: "An unlock is already counting down."))
    #expect(result.state == delayedState)
    #expect(result.state.pendingDelay == delayedState.pendingDelay)
}
