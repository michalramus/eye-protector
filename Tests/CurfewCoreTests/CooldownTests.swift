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
    #expect(policy.decide(state, now: graceEnd, awakeUptime: 5000) == .cooling(remaining: 300))
}
