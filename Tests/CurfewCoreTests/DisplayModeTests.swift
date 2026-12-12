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

@Test("The countdown rounds the remaining seconds up")
func countdownRoundsUp() {
    #expect(status(delayRemaining: 0.4).displayMode == .countdown("Unlocking in 00:01"))
    #expect(status(delayRemaining: 300).displayMode == .countdown("Unlocking in 05:00"))
    #expect(status(delayRemaining: 0).displayMode == .countdown("Unlocking in 00:00"))
}

private func detailStatus(unlockDelay: TimeInterval, delayRemaining: TimeInterval? = nil, cause: ShieldCause = .night) -> CurfewStatus {
    CurfewStatus(
        shield: true,
        cause: cause,
        period: .night,
        challenge: delayRemaining == nil ? "abc" : nil,
        delayRemaining: delayRemaining,
        unlockDelay: unlockDelay,
        grace: 1200,
        unlockCount: 2,
        now: Date(timeIntervalSince1970: 1_800_000_000)
    )
}

@Test("The detail text mentions the delay before the grace")
func detailMentionsDelay() {
    #expect(detailStatus(unlockDelay: 300).detail == "Typing the string below starts a 5-minute countdown, then buys 20 minutes. Bought so far: 2.")
}

@Test("With no delay the detail text is the plain one")
func detailWithoutDelay() {
    #expect(detailStatus(unlockDelay: 0).detail == "Typing the string below buys 20 minutes. Bought so far: 2.")
}

@Test("A delay that is not whole minutes is told in seconds")
func detailDelayInSeconds() {
    #expect(detailStatus(unlockDelay: 90).detail.hasPrefix("Typing the string below starts a 90-second countdown, then"))
}

@Test("While counting down the detail says it pauses in sleep")
func detailWhileCounting() {
    #expect(detailStatus(unlockDelay: 300, delayRemaining: 100).detail == "The unlock is counting down. It pauses while the Mac sleeps.")
}

@Test("Clock rollback and unreachable keep their own detail")
func detailSpecialCauses() {
    #expect(detailStatus(unlockDelay: 300, cause: .clockRolledBack).detail.hasPrefix("The system clock went backwards."))
    #expect(detailStatus(unlockDelay: 300, cause: .daemonUnreachable).detail.hasPrefix("The curfew daemon is not answering"))
}

@Test("A failed state write is told instead of a silent countdown")
func detailWhenSaveFailed() {
    var failedStatus = detailStatus(unlockDelay: 300, delayRemaining: 0)
    failedStatus.hasSaveFailed = true
    #expect(failedStatus.detail == "The unlock is counting down. It pauses while the Mac sleeps. The state file could not be written; retrying.")
}

@Test("A failed state write keeps the typing instructions")
func detailKeepsInstructionsOnSaveFailure() {
    var failedStatus = detailStatus(unlockDelay: 300)
    failedStatus.hasSaveFailed = true
    #expect(failedStatus.detail == "Typing the string below starts a 5-minute countdown, then buys 20 minutes. Bought so far: 2. The state file could not be written; retrying.")
}

@Test("The delay text rounds seconds up like the countdown")
func detailDelayRoundsUp() {
    #expect(detailStatus(unlockDelay: 0.4).detail.hasPrefix("Typing the string below starts a 1-second countdown"))
    #expect(detailStatus(unlockDelay: 59.5).detail.hasPrefix("Typing the string below starts a 1-minute countdown"))
}

@Test("A status from an older daemon without hasSaveFailed decodes as unknown")
func statusWithoutSaveFailedDecodes() throws {
    let data = try CurfewCoding.encoder.encode(detailStatus(unlockDelay: 300))
    var fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    fields.removeValue(forKey: "hasSaveFailed")
    let olderData = try JSONSerialization.data(withJSONObject: fields)
    #expect(try CurfewCoding.decoder.decode(CurfewStatus.self, from: olderData).hasSaveFailed == nil)
}

private func coolingStatus(cooldownRemaining: TimeInterval, hasSaveFailed: Bool? = nil) -> CurfewStatus {
    CurfewStatus(
        shield: true,
        cause: .night,
        period: .night,
        cooldownRemaining: cooldownRemaining,
        hasSaveFailed: hasSaveFailed,
        grace: 1200,
        unlockCount: 2,
        now: Date(timeIntervalSince1970: 1_800_000_000)
    )
}

@Test("A cooldown shows its countdown and no challenge")
func cooldownMode() {
    #expect(coolingStatus(cooldownRemaining: 252).displayMode == .cooldown("Challenge available in 04:12"))
    #expect(coolingStatus(cooldownRemaining: 0.4).displayMode == .cooldown("Challenge available in 00:01"))
}

@Test("The cooldown detail says the string comes later and that sleep pauses it")
func cooldownDetail() {
    #expect(coolingStatus(cooldownRemaining: 100).detail == "The shield is back. The string to type appears when the countdown ends. It pauses while the Mac sleeps.")
    #expect(coolingStatus(cooldownRemaining: 100, hasSaveFailed: true).detail.hasSuffix(" The state file could not be written; retrying."))
}

@Test("The shared minutes and seconds formatter rounds up and clamps at zero")
func formatsMinutesSeconds() {
    #expect(CurfewStatus.formatMinutesSeconds(remaining: 252) == "04:12")
    #expect(CurfewStatus.formatMinutesSeconds(remaining: 0.4) == "00:01")
    #expect(CurfewStatus.formatMinutesSeconds(remaining: -3) == "00:00")
}
