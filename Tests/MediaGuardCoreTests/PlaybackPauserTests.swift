import Foundation
import Testing

@testable import MediaGuardCore

private let episodeStart = Date(timeIntervalSince1970: 1000)
private let browser = PlayingProcess(pid: 100, bundleID: "org.mozilla.firefox")

@Test("Nothing playing sends no key")
func nothingPlayingSendsNoKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let action = pauser.check(playing: [], at: episodeStart.addingTimeInterval(1), canPostKeys: true)
    #expect(action == .none)
}

@Test("Something playing sends the key once")
func playingSendsKeyOnce() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1.5), canPostKeys: true) == .none)
}

@Test("Without permission to post events no key is sent")
func noPermissionNoKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    for second in 1...10 {
        let action = pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(Double(second)), canPostKeys: false)
        #expect(action == .none)
    }
}

@Test("The key waits a second after the shield comes up, for the MediaRemote pause")
func keyWaitsForMediaRemotePause() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(0.5), canPostKeys: true) == .none)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
}

@Test("Playback that stopped after the key gets no more keys")
func stoppedAfterKeyIsDone() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
    for second in 3...20 {
        let action = pauser.check(playing: [], at: episodeStart.addingTimeInterval(Double(second)), canPostKeys: true)
        #expect(action == .none)
    }
}

@Test("After a pause that worked, only a steady restart after a quiet gap gets the key")
func restartedPlaybackPausedAgain() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let timeline = [(1, true), (2.5, false), (3, true), (4.5, true), (5, false), (8, false), (11, true), (14, true)]
    let actions = timeline.map { second, isBrowserPlaying in
        pauser.check(
            playing: isBrowserPlaying ? [browser] : [], at: episodeStart.addingTimeInterval(second), canPostKeys: true)
    }
    #expect(actions == [.sendMediaKey, .none, .none, .none, .none, .none, .none, .sendMediaKey])
}

@Test("Output still running after the key gets no second key")
func stillPlayingGetsNoSecondKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = [1, 2.5, 4, 5.5, 7, 10, 13].map {
        pauser.check(playing: [browser], at: episodeStart.addingTimeInterval($0), canPostKeys: true)
    }
    #expect(actions == [.sendMediaKey, .none, .none, .none, .none, .none, .none])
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
    #expect(pauser.check(playing: nonMediaProcesses, at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .none)
}

@Test("A notification sound after the key is no reason to undo it")
func nonMediaSoundAfterKeyIsNotUndone() {
    let notification = PlayingProcess(pid: 400, bundleID: "com.apple.mail")
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
    #expect(pauser.check(playing: [notification], at: episodeStart.addingTimeInterval(2.5), canPostKeys: true) == .none)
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
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
    pauser.end()
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(5), canPostKeys: true) == .none)
    let nextStart = episodeStart.addingTimeInterval(100)
    pauser.begin(at: nextStart)
    #expect(pauser.check(playing: [browser], at: nextStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
}

@Test("Output that went quiet for 3 s, then plays on two checks in a row, gets the key again")
func genuineRestartAfterQuietGetsKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let actions = [(1, true), (2.5, true), (4, false), (7, false), (10, true), (13, true)].map { second, isBrowserPlaying in
        pauser.check(
            playing: isBrowserPlaying ? [browser] : [], at: episodeStart.addingTimeInterval(second), canPostKeys: true)
    }
    #expect(actions == [.sendMediaKey, .none, .none, .none, .none, .sendMediaKey])
}

@Test("A short quiet gap or a single playing check after the key gets no key")
func shortQuietOrSinglePlayingCheckGetsNoKey() {
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    let timeline = [
        (1, true), (2.5, true), (4, false), (5, true), (6, true), (7, true),
        (8, false), (11, false), (12, true), (13, false), (14, true),
    ]
    let actions = timeline.map { second, isBrowserPlaying in
        pauser.check(
            playing: isBrowserPlaying ? [browser] : [], at: episodeStart.addingTimeInterval(second), canPostKeys: true)
    }
    #expect(actions == [.sendMediaKey] + Array(repeating: .none, count: timeline.count - 1))
}

@Test("A process that starts playing after the key gets the key again to undo it, then give up")
func newPlaybackAfterKeyIsUndone() {
    let music = PlayingProcess(pid: 200, bundleID: "com.spotify.client")
    var pauser = PlaybackPauser()
    pauser.begin(at: episodeStart)
    #expect(pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(1), canPostKeys: true) == .sendMediaKey)
    #expect(pauser.check(playing: [browser, music], at: episodeStart.addingTimeInterval(2.5), canPostKeys: true) == .sendMediaKey)
    for second in 4...20 {
        let action = pauser.check(playing: [browser], at: episodeStart.addingTimeInterval(Double(second)), canPostKeys: true)
        #expect(action == .none)
    }
}
