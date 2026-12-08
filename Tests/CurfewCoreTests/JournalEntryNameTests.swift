import Foundation
import Testing

@testable import CurfewCore

@Test("The default entry name holds the date and weekday")
func makesDefaultName() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 12))!
    #expect(JournalEntryName.makeDefault(for: date, calendar: calendar) == "2026.12.08 Tuesday - ")
}

@Test("The given time zone decides the day")
func usesGivenTimeZone() {
    let date = Date(timeIntervalSince1970: 1_796_774_400 - 3600)  // 2026-12-08 23:00 UTC
    let calendar = Calendar(identifier: .gregorian)
    let warsaw = TimeZone(identifier: "Europe/Warsaw")!
    #expect(JournalEntryName.makeDefault(for: date, calendar: calendar, timeZone: warsaw) == "2026.12.09 Wednesday - ")
}
