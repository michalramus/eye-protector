import Foundation
import Testing

@testable import CurfewCore

private func status(
    shield: Bool = true,
    challenge: String? = nil,
    delayRemaining: TimeInterval? = nil
) -> CurfewStatus {
    CurfewStatus(
        shield: shield,
        cause: .night,
        period: .night,
        challenge: challenge,
        delayRemaining: delayRemaining,
        grace: 1200,
        unlockCount: 0,
        now: Date(timeIntervalSince1970: 1_800_000_000)
    )
}

@Test("A shield with a challenge shows the challenge")
func challengeMode() {
    #expect(status(challenge: "abc").displayMode == .challenge("abc"))
}

@Test("A running delay shows the countdown and no challenge")
func countdownMode() {
    #expect(status(challenge: "abc", delayRemaining: 252).displayMode == .countdown("Unlocking in 04:12"))
}

@Test("A shield with neither challenge nor delay shows only the message")
func blockedMode() {
    #expect(status().displayMode == .blocked)
}

@Test("No shield shows nothing")
func clearMode() {
    #expect(status(shield: false).displayMode == .clear)
}

@Test("The countdown rounds up so it never reads 00:00 before the shield drops")
func countdownRoundsUp() {
    #expect(status(delayRemaining: 0.4).displayMode == .countdown("Unlocking in 00:01"))
    #expect(status(delayRemaining: 300).displayMode == .countdown("Unlocking in 05:00"))
    #expect(status(delayRemaining: 0).displayMode == .countdown("Unlocking in 00:00"))
}
