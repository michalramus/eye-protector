import Testing

@testable import MediaGuardCore

private let playing = OutputReading(isMuted: false, volume: 0.5)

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
    #expect(record.recheck(output: playing) == [.pause, .mute])
}

@Test("Re-check with no holder does nothing")
func recheckWithoutHolder() {
    var record = MediaGuardRecord()
    #expect(record.recheck(output: playing) == [])
}

@Test("Output without mute drops volume to zero and restores it")
func volumeFallback() {
    var record = MediaGuardRecord()
    #expect(record.hold("curfew", pid: 10, output: OutputReading(isMuted: nil, volume: 0.4)) == [.pause, .setVolume(0)])
    #expect(record.recheck(output: OutputReading(isMuted: nil, volume: 0.7)) == [.pause, .setVolume(0)])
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
