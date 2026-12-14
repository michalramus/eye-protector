import Testing

@testable import CurfewCore

@Test("A running unlock delay keeps the Mac awake")
func keepsAwakeDuringDelay() {
    #expect(SleepPolicy.shouldKeepAwake(delayRemaining: 120, cooldownRemaining: nil))
}

@Test("A running cooldown keeps the Mac awake")
func keepsAwakeDuringCooldown() {
    #expect(SleepPolicy.shouldKeepAwake(delayRemaining: nil, cooldownRemaining: 30))
}

@Test("With no countdown the Mac may sleep")
func allowsSleepWithoutCountdown() {
    #expect(!SleepPolicy.shouldKeepAwake(delayRemaining: nil, cooldownRemaining: nil))
}

@Test("A countdown at zero does not keep the Mac awake")
func allowsSleepAtZero() {
    #expect(!SleepPolicy.shouldKeepAwake(delayRemaining: 0, cooldownRemaining: 0))
}
