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
    secondsAfterStart: TimeInterval = 0
) -> AnkiWatchdogObservation {
    AnkiWatchdogObservation(
        isEnabled: isEnabled,
        isOverlayActive: isOverlayActive,
        isAnkiRunning: isAnkiRunning,
        ankiUptime: ankiUptime,
        isPingOK: isPingOK,
        now: startTime.addingTimeInterval(secondsAfterStart)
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

@Test("Two failed pings restart Anki that has run for 60 s, one does not")
func twoFailuresRestart() {
    var policy = AnkiWatchdogPolicy()

    let firstAction = policy.decide(makeObservation(ankiUptime: 60))
    let secondAction = policy.decide(makeObservation(ankiUptime: 65, secondsAfterStart: 5))

    #expect(firstAction == .none)
    #expect(secondAction == .restart)
}

@Test("A good ping resets the failure count")
func successResetsFailures() {
    var policy = AnkiWatchdogPolicy()

    _ = policy.decide(makeObservation())
    let goodAction = policy.decide(makeObservation(isPingOK: true, secondsAfterStart: 5))
    let failedAction = policy.decide(makeObservation(secondsAfterStart: 10))

    #expect(goodAction == .none)
    #expect(failedAction == .none)
}

@Test("Failures with Anki younger than 60 s do not restart it, even many")
func youngAnkiIsNotRestarted() {
    var policy = AnkiWatchdogPolicy()

    let actions = (0..<5).map {
        policy.decide(makeObservation(ankiUptime: 59, secondsAfterStart: Double($0) * 5))
    }

    #expect(actions.allSatisfy { $0 == .none })
}
