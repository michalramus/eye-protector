import Foundation
import Testing

@testable import CurfewCore

private let nightShield = ShieldDecision.shielded(.schedule(.night))
private let clearDecision = ShieldDecision.clear(nextRise: nil)

@Test("Delaying counts as the shield being up")
func delayingIsShieldUp() {
    #expect(ShieldDecision.delaying(remaining: 10).isShieldUp)
    #expect(nightShield.isShieldUp)
    #expect(!clearDecision.isShieldUp)
    #expect(!ShieldDecision.warning(raisesAt: Date()).isShieldUp)
}

@Test("The shield rising is announced with its reason")
func announcesShieldUp() {
    #expect(ShieldDecision.makeAnnouncement(from: clearDecision, to: nightShield) == "shield up (night)")
    #expect(ShieldDecision.makeAnnouncement(from: nil, to: nightShield) == "shield up (night)")
}

@Test("A delay starting is announced and is not a shield change")
func announcesDelayStart() {
    #expect(ShieldDecision.makeAnnouncement(from: nightShield, to: .delaying(remaining: 300)) == "delay started")
}

@Test("A delay counting down says nothing")
func staysQuietWhileDelaying() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 5), to: .delaying(remaining: 4)) == nil)
}

@Test("The shield going down after a delay is announced once")
func announcesShieldDownAfterDelay() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 0), to: clearDecision, delayEnd: .finished) == "shield down")
}

@Test("A first look at a clear screen says nothing")
func staysQuietOnFirstClear() {
    #expect(ShieldDecision.makeAnnouncement(from: nil, to: clearDecision) == nil)
}

@Test("Clear to warning says nothing")
func staysQuietClearToWarning() {
    #expect(ShieldDecision.makeAnnouncement(from: clearDecision, to: .warning(raisesAt: Date())) == nil)
}

@Test("A delay that ends in a shield, not in a clear, is a cancel and not a shield rising")
func announcesDelayCancelled() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 5), to: .shielded(.clockRolledBack)) == "delay cancelled (clock rolled back)")
}

@Test("A delay that vanishes without finishing is a cancel because the period ended")
func announcesDelayCancelledByPeriodEnd() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 50), to: clearDecision) == "delay cancelled (period ended)")
}

@Test("A delay that finished and then met a shield is shield up, not a cancel")
func announcesShieldUpAfterFinishedDelay() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 0), to: nightShield, delayEnd: .finished) == "shield up (night)")
}

@Test("A finished delay whose save failed and whose period then ended is a lost unlock")
func announcesLostUnlock() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 0), to: clearDecision, delayEnd: .unlockLost) == "unlock lost (state not written)")
}
