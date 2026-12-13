import Foundation
import Testing

@testable import MediaGuardCore

private func makeStorePath() -> String {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return directory.appendingPathComponent("media-guard.json").path
}

private let playing = OutputReading(isMuted: false, volume: 0.5)
private let muted = OutputReading(isMuted: true, volume: 0.5)

@Test("A hold saved before a crash is restored after relaunch")
func holdSurvivesRelaunch() throws {
    let storePath = makeStorePath()
    _ = try MediaGuardStore(path: storePath).update { $0.hold("curfew", pid: 10, output: playing) }
    let restoreActions = try MediaGuardStore(path: storePath).update { $0.release("curfew") }
    #expect(restoreActions == [.unmute])
}

@Test("The file is removed once nothing is held or owed")
func emptyRecordRemovesFile() throws {
    let store = MediaGuardStore(path: makeStorePath())
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    #expect(store.hasRecord)
    _ = try store.update { $0.release("curfew") }
    #expect(!store.hasRecord)
}

/// Counts writes, and fails them when asked.
private final class WriteLog: @unchecked Sendable {
    private let lock = NSLock()
    private var writeCountValue = 0
    let isFailing: Bool

    init(isFailing: Bool = false) {
        self.isFailing = isFailing
    }

    var writeCount: Int { lock.withLock { writeCountValue } }

    func write(_ data: Data, to fileURL: URL) throws {
        lock.withLock { writeCountValue += 1 }
        if isFailing { throw CocoaError(.fileWriteNoPermission) }
        try data.write(to: fileURL, options: .atomic)
    }
}

@Test("An unchanged record is not written again")
func unchangedRecordNotRewritten() throws {
    let writeLog = WriteLog()
    let store = MediaGuardStore(path: makeStorePath(), writeData: writeLog.write)
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    _ = try store.update { $0.recheck("curfew", pid: 10, output: muted, isPauseDue: false) }
    #expect(writeLog.writeCount == 1)
}

@Test("A failed write pauses but does not mute")
func failedWriteDoesNotMute() {
    let store = MediaGuardStore(path: makeStorePath(), writeData: WriteLog(isFailing: true).write)
    var executedActions: [MediaGuardAction] = []
    #expect(throws: (any Error).self) {
        try store.perform({ $0.hold("curfew", pid: 10, output: playing) }, execute: { executedActions.append($0) })
    }
    #expect(executedActions == [.pause])
}

@Test("Actions run after the record is written")
func actionsRunAfterWrite() throws {
    let store = MediaGuardStore(path: makeStorePath())
    var hadRecordAtMute = false
    try store.perform({ $0.hold("curfew", pid: 10, output: playing) }, execute: { action in
        if action == .mute { hadRecordAtMute = store.hasRecord }
    })
    #expect(hadRecordAtMute)
}

@Test("An unreadable record still gives the sound back")
func unreadableRecordUnmutes() throws {
    let storePath = makeStorePath()
    let store = MediaGuardStore(path: storePath)
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    try Data("not json".utf8).write(to: URL(fileURLWithPath: storePath))
    #expect(try store.update { $0.release("eye-protector") } == [.unmute])
    #expect(!store.hasRecord)
}

@Test("A lock held elsewhere gives up after the timeout")
func lockTimesOut() throws {
    let storePath = makeStorePath()
    let store = MediaGuardStore(path: storePath, lockTimeout: 0.1)
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    let otherDescriptor = open(storePath + ".lock", O_RDWR)
    defer { close(otherDescriptor) }
    #expect(flock(otherDescriptor, LOCK_EX) == 0)
    #expect(throws: (any Error).self) {
        try store.update { $0.release("curfew") }
    }
}

@Test("The record can be read without taking the lock")
func readWithoutLock() throws {
    let store = MediaGuardStore(path: makeStorePath())
    _ = try store.update { $0.hold("curfew", pid: 10, output: playing) }
    #expect(store.readRecord().holders == ["curfew": 10])
}
