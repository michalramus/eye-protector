import Foundation
import Testing

@testable import MediaGuardCore

private let episodeStart = Date(timeIntervalSince1970: 1000)
private let browser = PlayingProcess(pid: 100, bundleID: "org.mozilla.firefox")
private let music = PlayingProcess(pid: 200, bundleID: "com.spotify.client")

/// Feeds the pauser one check per entry, at that many seconds after `episodeStart`.
private func runChecks(
    _ pauser: inout PlaybackPauser, _ timeline: [(Double, Set<PlayingProcess>)], canPostKeys: Bool = true
) -> [PlaybackPauserAction] {
    timeline.map { second, playingProcesses in
        pauser.check(playing: playingProcesses, at: episodeStart.addingTimeInterval(second), canPostKeys: { canPostKeys })
    }
}

/// A pauser that has just pressed the key at 4 s for the browser.
private func makePauserAfterKey() -> PlaybackPauser {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = runChecks(&pauser, [(1, [browser]), (4, [browser])])
    #expect(actions == [.none, .sendMediaKey])
    return pauser
}

@Test("Output seen once, or with a quiet check between, gets no key")
func briefOutputGetsNoKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = runChecks(&pauser, [(1, [browser]), (2.5, []), (4, [browser]), (5.5, [browser])])
    #expect(actions == [.none, .none, .none, .none])
}

@Test("Output on two checks in a row spanning 3 s gets the key")
func steadyOutputGetsKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = runChecks(&pauser, [(1, [browser]), (2.5, [browser]), (4, [browser])])
    #expect(actions == [.none, .none, .sendMediaKey])
}

@Test("Nothing playing sends no key")
func nothingPlayingSendsNoKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(runChecks(&pauser, [(1, []), (4, []), (7, [])]) == [.none, .none, .none])
}

@Test("Without permission to post events no key is sent")
func noPermissionNoKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let timeline = (1...10).map { (Double($0), Set([browser])) }
    #expect(runChecks(&pauser, timeline, canPostKeys: false).allSatisfy { $0 == .none })
}

@Test("Permission is asked only when a key is about to be sent")
func permissionAskedOnlyForKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    var permissionAskCount = 0
    let canPostKeys = {
        permissionAskCount += 1
        return true
    }
    _ = pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: canPostKeys)
    _ = pauser.check(playing: [], at: episodeStart.addingTimeInterval(2.5), canPostKeys: canPostKeys)
    #expect(permissionAskCount == 0)
}

@Test("A check is due only during an episode, after the MediaRemote second, until it gives up")
func checkDueOnlyWhileUseful() {
    var pauser = PlaybackPauser()
    #expect(!pauser.isCheckDue(at: episodeStart))
    pauser.begin(at: episodeStart)
    #expect(!pauser.isCheckDue(at: episodeStart.addingTimeInterval(0.5)))
    #expect(pauser.isCheckDue(at: episodeStart.addingTimeInterval(1)))
    _ = runChecks(&pauser, [(1, [browser]), (4, [browser]), (5.5, [browser, music])])
    #expect(!pauser.isCheckDue(at: episodeStart.addingTimeInterval(7)))
}

@Test("Output before the MediaRemote pause had its second does not count")
func outputBeforeGraceDoesNotCount() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = runChecks(&pauser, [(0.5, [browser]), (3.5, [browser]), (6.5, [browser])])
    #expect(actions == [.none, .none, .sendMediaKey])
}

@Test("Playback that stopped after the key gets no more keys")
func stoppedAfterKeyIsDone() {
    var pauser = makePauserAfterKey()
    let timeline = (6...25).map { (Double($0), Set<PlayingProcess>()) }
    #expect(runChecks(&pauser, timeline).allSatisfy { $0 == .none })
}

@Test("Output still running after the key gets no second key")
func stillPlayingGetsNoSecondKey() {
    var pauser = makePauserAfterKey()
    let timeline = [5.5, 7, 8.5, 10, 13, 16].map { ($0, Set([browser])) }
    #expect(runChecks(&pauser, timeline).allSatisfy { $0 == .none })
}

@Test("After a pause that worked, only a steady restart after a quiet gap gets the key")
func restartedPlaybackPausedAgain() {
    var pauser = makePauserAfterKey()
    let timeline: [(Double, Set<PlayingProcess>)] = [
        (5.5, []), (6, [browser]), (7.5, [browser]), (8, []), (11, []), (14, [browser]), (17, [browser]),
    ]
    #expect(runChecks(&pauser, timeline) == [.none, .none, .none, .none, .none, .none, .sendMediaKey])
}

@Test("Output that went quiet for 3 s, then plays steadily for 3 s, gets the key again")
func genuineRestartAfterQuietGetsKey() {
    var pauser = makePauserAfterKey()
    let timeline: [(Double, Set<PlayingProcess>)] = [
        (5.5, [browser]), (7, []), (10, []), (13, [browser]), (16, [browser]),
    ]
    #expect(runChecks(&pauser, timeline) == [.none, .none, .none, .none, .sendMediaKey])
}

@Test("A short quiet gap or a single playing check after the key gets no key")
func shortQuietOrSinglePlayingCheckGetsNoKey() {
    var pauser = makePauserAfterKey()
    let timeline: [(Double, Set<PlayingProcess>)] = [
        (5.5, [browser]), (7, []), (8, [browser]), (9, [browser]), (11, [browser]),
        (12, []), (15, []), (16, [browser]), (17, []), (18, [browser]),
    ]
    #expect(runChecks(&pauser, timeline).allSatisfy { $0 == .none })
}

@Test("Sound from apps that are not media apps does not count")
func nonMediaAppsDoNotCount() {
    let nonMediaProcesses: Set<PlayingProcess> = [
        PlayingProcess(pid: 300, bundleID: "com.michalramus.curfew"),
        PlayingProcess(pid: 301, bundleID: "systemsoundserverd"),
        PlayingProcess(pid: 302, bundleID: "com.apple.mail"),
        PlayingProcess(pid: 303, bundleID: ""),
    ]
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = runChecks(&pauser, [(1, nonMediaProcesses), (4, nonMediaProcesses), (7, nonMediaProcesses)])
    #expect(actions == [.none, .none, .none])
}

@Test("A notification sound after the key is no reason to undo it")
func nonMediaSoundAfterKeyIsNotUndone() {
    let notification = PlayingProcess(pid: 400, bundleID: "com.apple.mail")
    var pauser = makePauserAfterKey()
    #expect(runChecks(&pauser, [(5.5, [notification])]) == [.none])
}

@Test("Media apps count by exact bundle id or as a helper under it")
func mediaAppsMatchByBundleID() {
    #expect(PlaybackPauser.isMediaApp("org.mozilla.firefox"))
    #expect(PlaybackPauser.isMediaApp("com.google.Chrome.helper"))
    #expect(PlaybackPauser.isMediaApp("com.spotify.client.helper"))
    #expect(!PlaybackPauser.isMediaApp("org.mozilla.firefoxdeveloper"))
    #expect(!PlaybackPauser.isMediaApp("com.apple.Safari.SafeBrowsing.Service.x"))
}

@Test("Ending the episode stops keys; the next episode starts fresh")
func endResetsEpisode() {
    var pauser = makePauserAfterKey()
    pauser.end()
    #expect(runChecks(&pauser, [(5.5, [browser]), (20, [browser])]) == [.none, .none])
    pauser.begin(at: episodeStart.addingTimeInterval(100))
    #expect(runChecks(&pauser, [(101, [browser]), (104, [browser])]) == [.none, .sendMediaKey])
}

@Test("A new helper process of an app that was playing at the key is no reason to undo it")
func helperChurnIsNotUndone() {
    let chromeHelper = PlayingProcess(pid: 500, bundleID: "com.google.Chrome.helper")
    let nextChromeHelper = PlayingProcess(pid: 501, bundleID: "com.google.Chrome.helper")
    let chromeMain = PlayingProcess(pid: 502, bundleID: "com.google.Chrome")
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(runChecks(&pauser, [(1, [chromeHelper]), (4, [chromeHelper])]) == [.none, .sendMediaKey])
    #expect(runChecks(&pauser, [(5.5, [nextChromeHelper]), (8.5, [chromeMain])]) == [.none, .none])
}

@Test("A media app that starts slowly, within 10 s of the key, gets the undo key, then no more keys")
func slowStartAfterKeyIsUndone() {
    var pauser = makePauserAfterKey()
    #expect(runChecks(&pauser, [(5.5, [browser]), (7, []), (13, [music])]) == [.none, .none, .sendMediaKey])
    let timeline: [(Double, Set<PlayingProcess>)] = [(16, []), (19, []), (22, [browser]), (25, [browser]), (28, [browser])]
    #expect(runChecks(&pauser, timeline).allSatisfy { $0 == .none })
}

@Test("A media app that starts more than 10 s after the key is no reason to undo it")
func lateStartAfterKeyIsNotUndone() {
    var pauser = makePauserAfterKey()
    #expect(runChecks(&pauser, [(5.5, []), (15, [music])]) == [.none, .none])
}

@Test("A media app that starts playing after the key gets the key again to undo it, then no more keys")
func newPlaybackAfterKeyIsUndone() {
    var pauser = makePauserAfterKey()
    #expect(runChecks(&pauser, [(5.5, [browser, music])]) == [.sendMediaKey])
    let timeline: [(Double, Set<PlayingProcess>)] = [(7, []), (10, []), (13, [browser]), (16, [browser]), (19, [browser])]
    #expect(runChecks(&pauser, timeline).allSatisfy { $0 == .none })
}
