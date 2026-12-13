import Foundation
import Testing

@testable import MediaGuardCore

private func makeStorePath() -> String {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    return directory.appendingPathComponent("media-guard.json").path
}

private let playing = OutputReading(isMuted: false, volume: 0.5)

@Test("A hold saved before a crash is restored after relaunch")
func holdSurvivesRelaunch() throws {
    let storePath = makeStorePath()
    _ = try MediaGuardStore(path: storePath).update { $0.hold("curfew", pid: 10, output: playing) }
    let restoreActions = try MediaGuardStore(path: storePath).update { $0.release("curfew") }
    #expect(restoreActions == [.unmute])
}
