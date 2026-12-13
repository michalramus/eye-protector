import Testing

@testable import CurfewCore

@Test("Exits after the limit of mismatches in a row")
func exitsAfterLimit() {
    var counter = DaemonMismatchCounter(limit: 3)
    #expect(counter.observe(isMismatch: true) == false)
    #expect(counter.observe(isMismatch: true) == false)
    #expect(counter.observe(isMismatch: true) == true)
}

@Test("A good poll resets the count")
func goodPollResetsCount() {
    var counter = DaemonMismatchCounter(limit: 3)
    #expect(counter.observe(isMismatch: true) == false)
    #expect(counter.observe(isMismatch: true) == false)
    #expect(counter.observe(isMismatch: false) == false)
    #expect(counter.observe(isMismatch: true) == false)
    #expect(counter.observe(isMismatch: true) == false)
}

@Test("Good polls never exit")
func goodPollsNeverExit() {
    var counter = DaemonMismatchCounter(limit: 3)
    for _ in 0..<10 { #expect(counter.observe(isMismatch: false) == false) }
}
