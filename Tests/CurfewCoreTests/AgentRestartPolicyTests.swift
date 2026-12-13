import Testing

@testable import CurfewCore

@Test("A protocol mismatch restarts even with the shield up")
func mismatchRestartsWithShieldUp() {
    #expect(AgentRestartPolicy.shouldRestart(isBinaryChanged: false, isProtocolMismatched: true, isShieldUp: true))
}

@Test("A changed binary waits while the shield is up")
func changedBinaryWaitsForShield() {
    #expect(!AgentRestartPolicy.shouldRestart(isBinaryChanged: true, isProtocolMismatched: false, isShieldUp: true))
    #expect(AgentRestartPolicy.shouldRestart(isBinaryChanged: true, isProtocolMismatched: false, isShieldUp: false))
}

@Test("Nothing changed means no restart")
func nothingChangedNoRestart() {
    #expect(!AgentRestartPolicy.shouldRestart(isBinaryChanged: false, isProtocolMismatched: false, isShieldUp: false))
}
