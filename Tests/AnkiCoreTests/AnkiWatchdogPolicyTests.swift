import Foundation
import Testing

@testable import AnkiCore

private let startTime = Date(timeIntervalSinceReferenceDate: 1_000_000)

private func makeObservation(
    isEnabled: Bool = true,
    isOverlayActive: Bool = true,
    isAnkiRunning: Bool = true,
    ankiUptime: TimeInterval = 600,
    isPingOK: Bool = false,
    secondsAfterStart: TimeInterval = 0,
    secondsSinceActivity: TimeInterval? = nil
) -> AnkiWatchdogObservation {
    AnkiWatchdogObservation(
        isEnabled: isEnabled,
        isOverlayActive: isOverlayActive,
        isAnkiRunning: isAnkiRunning,
        ankiUptime: ankiUptime,
        isPingOK: isPingOK,
        now: startTime.addingTimeInterval(secondsAfterStart),
        lastActivityTime: secondsSinceActivity.map { startTime.addingTimeInterval(secondsAfterStart - $0) }
    )
}

@Test("A disabled watchdog does nothing")
func disabledDoesNothing() {
    var policy = AnkiWatchdogPolicy()

    let action = policy.decide(makeObservation(isEnabled: false, isAnkiRunning: false))

    #expect(action == .none)
}

@Test("Anki not running launches it")
func notRunningLaunches() {
    var policy = AnkiWatchdogPolicy()

    let action = policy.decide(makeObservation(isAnkiRunning: false))

    #expect(action == .launch)
}

@Test("No overlay up, such as during a session, does nothing")
func inactiveOverlayDoesNothing() {
    var policy = AnkiWatchdogPolicy()

    let action = policy.decide(makeObservation(isOverlayActive: false, isAnkiRunning: false))

    #expect(action == .none)
}

@Test("A launch is not repeated within 60 s but is after")
func launchIsRateLimited() {
    var policy = AnkiWatchdogPolicy()

    let firstAction = policy.decide(makeObservation(isAnkiRunning: false))
    let earlyAction = policy.decide(makeObservation(isAnkiRunning: false, secondsAfterStart: 59))
    let lateAction = policy.decide(makeObservation(isAnkiRunning: false, secondsAfterStart: 60))

    #expect(firstAction == .launch)
    #expect(earlyAction == .none)
    #expect(lateAction == .launch)
}

@Test("Pings failing for 30 s restart Anki that has run for 60 s")
func continuousFailuresRestart() {
    var policy = AnkiWatchdogPolicy()

    let firstAction = policy.decide(makeObservation(ankiUptime: 60))
    let earlyAction = policy.decide(makeObservation(ankiUptime: 89, secondsAfterStart: 29))
    let lateAction = policy.decide(makeObservation(ankiUptime: 90, secondsAfterStart: 30))

    #expect(firstAction == .none)
    #expect(earlyAction == .none)
    #expect(lateAction == .restart)
}

@Test("No restart within 90 s of our own Anki activity")
func activityBlocksRestart() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    let busyAction = policy.decide(makeObservation(secondsAfterStart: 40, secondsSinceActivity: 89))
    let quietAction = policy.decide(makeObservation(secondsAfterStart: 45, secondsSinceActivity: 90))

    #expect(busyAction == .none)
    #expect(quietAction == .restart)
}

@Test("A good ping resets the failure count")
func successResetsFailures() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    let goodAction = policy.decide(makeObservation(isPingOK: true, secondsAfterStart: 20))
    let failedAction = policy.decide(makeObservation(secondsAfterStart: 40))

    #expect(goodAction == .none)
    #expect(failedAction == .none)
}

@Test("Failures with Anki younger than 60 s do not restart it, even many")
func youngAnkiIsNotRestarted() {
    var policy = AnkiWatchdogPolicy()

    let actions = (0..<5).map {
        policy.decide(makeObservation(ankiUptime: 30 + Double($0) * 7, secondsAfterStart: Double($0) * 10))
    }

    #expect(actions.allSatisfy { $0 == .none })
}

@Test("A restart starts fresh: failures restart from zero and the cooldown is 5 min")
func restartCooldown() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    let restartAction = policy.decide(makeObservation(secondsAfterStart: 30))
    // Anki relaunched: old enough again, still failing.
    let afterFirstFailure = policy.decide(makeObservation(secondsAfterStart: 100))
    let duringCooldown = policy.decide(makeObservation(secondsAfterStart: 140))
    let afterCooldown = policy.decide(makeObservation(secondsAfterStart: 330))

    #expect(restartAction == .restart)
    #expect(afterFirstFailure == .none)
    #expect(duringCooldown == .none)
    #expect(afterCooldown == .restart)
}

@Test("After a restart Anki gets the 60 s grace again")
func graceAppliesAfterRestart() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    _ = policy.decide(makeObservation(secondsAfterStart: 30))
    let actions = (0..<4).map {
        policy.decide(makeObservation(ankiUptime: Double($0) * 10, secondsAfterStart: 400 + Double($0) * 10))
    }

    #expect(actions.allSatisfy { $0 == .none })
}

@Test("Failures do not carry over while the watchdog is off or Anki is closed")
func failuresResetWhenInactive() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    _ = policy.decide(makeObservation(isOverlayActive: false, secondsAfterStart: 20))
    let action = policy.decide(makeObservation(secondsAfterStart: 40))

    #expect(action == .none)
}

@Test("After two restarts without a good ping it gives up until Anki responds")
func givesUpAfterTwoUselessRestarts() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    let firstRestart = policy.decide(makeObservation(secondsAfterStart: 30))
    _ = policy.decide(makeObservation(secondsAfterStart: 100))
    let secondRestart = policy.decide(makeObservation(secondsAfterStart: 330))
    _ = policy.decide(makeObservation(secondsAfterStart: 400))
    let thirdAttempt = policy.decide(makeObservation(secondsAfterStart: 700))
    let isGivingUp = policy.isGivingUp
    _ = policy.decide(makeObservation(isPingOK: true, secondsAfterStart: 710))
    _ = policy.decide(makeObservation(secondsAfterStart: 800))
    let afterRecovery = policy.decide(makeObservation(secondsAfterStart: 840))

    #expect(firstRestart == .restart)
    #expect(secondRestart == .restart)
    #expect(thirdAttempt == .none)
    #expect(isGivingUp)
    #expect(!policy.isGivingUp)
    #expect(afterRecovery == .restart)
}

@Test("Failed launches back off 120 s, 240 s, up to 30 min; a good launch resets")
func launchFailureBacksOff() {
    var policy = AnkiWatchdogPolicy()
    func launchAction(at seconds: TimeInterval) -> AnkiWatchdogAction {
        policy.decide(makeObservation(isAnkiRunning: false, secondsAfterStart: seconds))
    }

    #expect(launchAction(at: 0) == .launch)
    policy.recordLaunchFailure()
    #expect(policy.launchInterval == 120)
    #expect(launchAction(at: 119) == .none)
    #expect(launchAction(at: 120) == .launch)
    policy.recordLaunchFailure()
    #expect(policy.launchInterval == 240)
    #expect(launchAction(at: 359) == .none)
    #expect(launchAction(at: 360) == .launch)
    for _ in 0..<10 { policy.recordLaunchFailure() }
    #expect(policy.launchInterval == 1800)
    policy.recordLaunchSuccess()
    #expect(policy.launchInterval == 60)
}

@Test("Pings come every 5 s until one succeeds, then every 30 s")
func pingCadence() {
    var policy = AnkiWatchdogPolicy()
    #expect(policy.pingDelay == 5)

    _ = policy.decide(makeObservation(isPingOK: true))
    #expect(policy.pingDelay == 30)

    _ = policy.decide(makeObservation(isPingOK: false, secondsAfterStart: 30))
    #expect(policy.pingDelay == 5)

    _ = policy.decide(makeObservation(isPingOK: true, secondsAfterStart: 35))
    _ = policy.decide(makeObservation(isAnkiRunning: false, secondsAfterStart: 40))
    #expect(policy.pingDelay == 5)
}

@Test("The cooldown and the pending failure survive the overlay going away; an inactive check never acts")
func inactiveCheckKeepsCooldown() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    let restartAction = policy.decide(makeObservation(secondsAfterStart: 30))
    let inactiveAction = policy.decide(makeObservation(isOverlayActive: false, secondsAfterStart: 40))
    _ = policy.decide(makeObservation(secondsAfterStart: 50))
    let cooldownAction = policy.decide(makeObservation(secondsAfterStart: 100))

    #expect(restartAction == .restart)
    #expect(inactiveAction == .none)
    #expect(cooldownAction == .none)
}
