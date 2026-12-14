import Testing

@testable import MediaGuardCore

private let playing = OutputReading(isMuted: false, volume: 0.5)
private let muted = OutputReading(isMuted: true, volume: 0.5)

@Test("Shield up pauses and mutes")
func holdPausesAndMutes() {
    var record = MediaGuardRecord()
    #expect(record.hold("curfew", pid: 10, output: playing) == [.pause, .mute])
}

@Test("Shield down unmutes what the hold muted")
func releaseUnmutes() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: playing)
    #expect(record.release("curfew") == [.unmute])
}

@Test("Output already muted is left muted after release")
func alreadyMutedStaysMuted() {
    var record = MediaGuardRecord()
    #expect(record.hold("curfew", pid: 10, output: OutputReading(isMuted: true, volume: 0.5)) == [.pause])
    #expect(record.release("curfew") == [])
}

@Test("Two holders unmute only after both release")
func twoHoldersUnmuteAfterBoth() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: playing)
    _ = record.hold("eye-protector", pid: 20, output: OutputReading(isMuted: true, volume: 0.5))
    #expect(record.release("curfew") == [])
    #expect(record.release("eye-protector") == [.unmute])
}

@Test("Re-check pauses again and mutes output that was unmuted")
func recheckMutesAgain() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: playing)
    #expect(record.recheck("curfew", pid: 10, output: playing, isPauseDue: false) == [.pause, .mute])
}

@Test("Re-check of silent output pauses only when a pause is due")
func recheckPausesWhenDue() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: playing)
    #expect(record.recheck("curfew", pid: 10, output: muted, isPauseDue: false) == [])
    #expect(record.recheck("curfew", pid: 10, output: muted, isPauseDue: true) == [.pause])
}

@Test("Re-check registers a holder missing from the record")
func recheckRegistersHolder() {
    var record = MediaGuardRecord()
    _ = record.recheck("curfew", pid: 10, output: muted, isPauseDue: false)
    #expect(record.holders == ["curfew": 10])
}

@Test("Output without mute drops volume to zero and restores it")
func volumeFallback() {
    var record = MediaGuardRecord()
    #expect(record.hold("curfew", pid: 10, output: OutputReading(isMuted: nil, volume: 0.4)) == [.pause, .setVolume(0)])
    let louder = OutputReading(isMuted: nil, volume: 0.7)
    #expect(record.recheck("curfew", pid: 10, output: louder, isPauseDue: false) == [.pause, .setVolume(0)])
    #expect(record.release("curfew") == [.setVolume(0.4)])
}

@Test("A holder whose process died is dropped and the output restored")
func deadHolderDropped() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: playing)
    _ = record.hold("eye-protector", pid: 20, output: playing)
    #expect(record.dropHolders(isAlive: { $0 == 20 }) == [])
    #expect(record.dropHolders(isAlive: { _ in false }) == [.unmute])
    #expect(record.holders.isEmpty)
}

@Test("A read-only mute that is on is left alone")
func readOnlyMutedLeftAlone() {
    var record = MediaGuardRecord()
    let output = OutputReading(isMuted: true, canSetMute: false, volume: 0.5)
    #expect(record.hold("curfew", pid: 10, output: output) == [.pause])
    #expect(record.release("curfew") == [])
}

@Test("A read-only mute that is off falls back to volume")
func readOnlyUnmutedUsesVolume() {
    var record = MediaGuardRecord()
    let output = OutputReading(isMuted: false, canSetMute: false, volume: 0.5)
    #expect(record.hold("curfew", pid: 10, output: output) == [.pause, .setVolume(0)])
    #expect(record.release("curfew") == [.setVolume(0.5)])
}

@Test("Only the first holder sends media keys")
func firstHolderSendsKeys() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: playing)
    _ = record.hold("eye-protector", pid: 20, output: muted)
    #expect(record.canSendKeys("curfew"))
    #expect(!record.canSendKeys("eye-protector"))
}

@Test("A holder without permission to post keys does not claim, and does not block the other")
func holderWithoutPermissionDoesNotClaim() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: muted, hasKeyPermission: false)
    #expect(!record.canSendKeys("curfew"))
    _ = record.hold("eye-protector", pid: 20, output: muted, hasKeyPermission: true)
    #expect(record.canSendKeys("eye-protector"))
}

@Test("When the key sender releases or dies, the other holder only mutes until its next hold")
func keySenderNotHandedOverMidEpisode() {
    var record = MediaGuardRecord()
    _ = record.hold("curfew", pid: 10, output: muted)
    _ = record.hold("eye-protector", pid: 20, output: muted)
    _ = record.release("curfew")
    _ = record.recheck("eye-protector", pid: 20, output: muted, isPauseDue: false)
    #expect(!record.canSendKeys("curfew"))
    #expect(!record.canSendKeys("eye-protector"))

    _ = record.hold("curfew", pid: 10, output: muted)
    #expect(record.canSendKeys("curfew"))
    _ = record.dropHolders { $0 != 10 }
    _ = record.recheck("eye-protector", pid: 20, output: muted, isPauseDue: false)
    #expect(!record.canSendKeys("eye-protector"))
}
