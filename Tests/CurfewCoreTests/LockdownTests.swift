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
    #expect(policy.isLockdownActive(now: date(17, 18)))
}

@Test("Two hours and a minute before night start there is no lockdown")
func noLockdownBeforeLead() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(17, 17, 59)) == nil)
    #expect(!policy.isLockdownActive(now: date(17, 17, 59)))
}

@Test("During the night the lockdown runs until the night ends, whatever grace is running")
func lockdownDuringNight() {
    let policy = makeLockdownPolicy()
    #expect(policy.getLockdownEnd(now: date(17, 22)) == date(18, 11))
    #expect(policy.getLockdownEnd(now: date(18, 3)) == date(18, 11))
}
