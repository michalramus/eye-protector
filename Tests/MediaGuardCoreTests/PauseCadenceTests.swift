import Foundation
import Testing

@testable import MediaGuardCore

@Test("A pause is due at first, then not again until the interval has passed")
func pauseDueAfterInterval() {
    let start = Date(timeIntervalSince1970: 1000)
    var pauseCadence = PauseCadence(interval: 30)
    #expect(pauseCadence.isDue(at: start))
    pauseCadence.markPaused(at: start)
    #expect(!pauseCadence.isDue(at: start.addingTimeInterval(29)))
    #expect(pauseCadence.isDue(at: start.addingTimeInterval(30)))
}
