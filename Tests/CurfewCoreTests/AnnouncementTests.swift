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

@Test("A delay that finished into a still-shielded decision adds no line")
func staysQuietAfterFinishedDelayIntoShield() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 0), to: nightShield, delayEnd: .finished) == nil)
}

@Test("A finished delay whose save failed and whose period then ended is a lost unlock")
func announcesLostUnlock() {
    #expect(ShieldDecision.makeAnnouncement(from: .delaying(remaining: 0), to: clearDecision, delayEnd: .unlockLost) == "unlock lost (state not written)")
}

@Test("A cooldown counts as the shield being up")
func coolingIsShieldUp() {
    #expect(ShieldDecision.cooling(reason: .schedule(.night), remaining: 10).isShieldUp)
}

@Test("A cooldown starting after a grace is announced once")
func announcesCooldownStart() {
    #expect(ShieldDecision.makeAnnouncement(from: .clear(nextRise: nil), to: .cooling(reason: .schedule(.night), remaining: 300)) == "shield up (night), cooldown started")
    #expect(ShieldDecision.makeAnnouncement(from: .warning(raisesAt: Date()), to: .cooling(reason: .schedule(.night), remaining: 300)) == "shield up (night), cooldown started")
    #expect(ShieldDecision.makeAnnouncement(from: .cooling(reason: .schedule(.night), remaining: 5), to: .cooling(reason: .schedule(.night), remaining: 4)) == nil)
}

@Test("A cooldown ending in the challenge is announced")
func announcesCooldownFinish() {
    #expect(ShieldDecision.makeAnnouncement(from: .cooling(reason: .schedule(.night), remaining: 0), to: nightShield) == "cooldown finished")
}

@Test("A period ending in the cooldown is a shield down")
func announcesShieldDownInCooldown() {
    #expect(ShieldDecision.makeAnnouncement(from: .cooling(reason: .schedule(.night), remaining: 9), to: clearDecision) == "shield down")
}

@Test("A rollback ending the cooldown is not announced as finished")
func announcesCooldownCancelledByRollback() {
    let rolledBack = ShieldDecision.shielded(.clockRolledBack)
    #expect(ShieldDecision.makeAnnouncement(from: .cooling(reason: .schedule(.night), remaining: 9), to: rolledBack) == "cooldown cancelled (clock rolled back)")
}
