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
