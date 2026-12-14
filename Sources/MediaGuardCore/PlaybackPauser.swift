import Foundation

/// A process that CoreAudio reports as sending sound to the output.
public struct PlayingProcess: Hashable, Sendable {
    public var pid: Int32
    public var bundleID: String

    public init(pid: Int32, bundleID: String) {
        self.pid = pid
        self.bundleID = bundleID
    }
}

/// What the media guard does with the play/pause key after a check.
public enum PlaybackPauserAction: Equatable, Sendable {
    case none
    case sendMediaKey
}

/// Decides when to press the play/pause key during one shield episode.
public struct PlaybackPauser: Sendable {
    private enum Stage: Sendable {
        case idle
        case waiting(keyAllowedAt: Date, playingSince: Date?)
        case verifying(verifyAt: Date, playingAtKey: Set<PlayingProcess>)
        /// Output kept running after the key; a browser may do that for a while after pausing.
        /// Only a quiet stretch followed by steady playing counts as a new start.
        case watching(quietSince: Date?, isRestartArmed: Bool, playingSince: Date?)
        case gaveUp
    }

    /// How long the MediaRemote pause gets before output starts to count.
    private let mediaRemoteGrace: TimeInterval
    /// How long after a key the output is checked again.
    private let verifyDelay: TimeInterval
    /// How long output must stay quiet before playing again counts as a new start.
    private let restartQuietTime: TimeInterval = 3
    /// How long checks in a row must see output before it gets the key.
    private let steadyPlayingTime: TimeInterval = 3
    /// Browser, music and video apps whose sound counts as playing; see the README.
    public static let mediaBundleIDs: Set<String> = [
        "org.mozilla.firefox",
        "com.apple.Safari",
        "com.apple.Music",
        "com.apple.TV",
        "org.videolan.vlc",
        "com.colliderli.iina",
    ]

    /// Media apps whose sound may come from a helper process named under their bundle id.
    public static let mediaBundleIDFamilies: Set<String> = [
        "com.google.Chrome",
        "com.brave.Browser",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "com.spotify.client",
    ]

    /// True for a bundle id on the media lists, or a helper of one of the families.
    public static func isMediaApp(_ bundleID: String) -> Bool {
        if mediaBundleIDs.contains(bundleID) { return true }
        return mediaBundleIDFamilies.contains { bundleID == $0 || bundleID.hasPrefix($0 + ".") }
    }

    private var stage = Stage.idle

    public init(mediaRemoteGrace: TimeInterval = 1, verifyDelay: TimeInterval = 1.5) {
        self.mediaRemoteGrace = mediaRemoteGrace
        self.verifyDelay = verifyDelay
    }

    public mutating func begin(at now: Date) {
        stage = .waiting(keyAllowedAt: now.addingTimeInterval(mediaRemoteGrace), playingSince: nil)
    }

    public mutating func end() {
        stage = .idle
    }

    /// Takes what CoreAudio reports as playing now and returns what to do with the key.
    public mutating func check(
        playing reportedProcesses: Set<PlayingProcess>, at now: Date, canPostKeys: Bool
    ) -> PlaybackPauserAction {
        guard canPostKeys else { return .none }
        let playing = reportedProcesses.filter { Self.isMediaApp($0.bundleID) }
        switch stage {
        case .idle, .gaveUp:
            return .none
        case .watching(let quietSince, let isRestartArmed, let playingSince):
            guard !playing.isEmpty else {
                let quietStart = quietSince ?? now
                stage = .watching(
                    quietSince: quietStart,
                    isRestartArmed: now.timeIntervalSince(quietStart) >= restartQuietTime,
                    playingSince: nil)
                return .none
            }
            guard isRestartArmed else {
                stage = .watching(quietSince: nil, isRestartArmed: false, playingSince: nil)
                return .none
            }
            let playingStart = playingSince ?? now
            guard now.timeIntervalSince(playingStart) >= steadyPlayingTime else {
                stage = .watching(quietSince: nil, isRestartArmed: true, playingSince: playingStart)
                return .none
            }
            return sendKey(playing: playing, at: now)
        case .waiting(let keyAllowedAt, let playingSince):
            guard now >= keyAllowedAt else { return .none }
            guard !playing.isEmpty else {
                stage = .waiting(keyAllowedAt: keyAllowedAt, playingSince: nil)
                return .none
            }
            let playingStart = playingSince ?? now
            guard now.timeIntervalSince(playingStart) >= steadyPlayingTime else {
                stage = .waiting(keyAllowedAt: keyAllowedAt, playingSince: playingStart)
                return .none
            }
            return sendKey(playing: playing, at: now)
        case .verifying(let verifyAt, let playingAtKey):
            guard now >= verifyAt else { return .none }
            // The key started something that was quiet, so press it again to stop that.
            guard playing.isSubset(of: playingAtKey) else {
                stage = .gaveUp
                return .sendMediaKey
            }
            stage = .watching(quietSince: playing.isEmpty ? now : nil, isRestartArmed: false, playingSince: nil)
            return .none
        }
    }

    /// Presses the key and waits to see what it did.
    private mutating func sendKey(playing: Set<PlayingProcess>, at now: Date) -> PlaybackPauserAction {
        stage = .verifying(verifyAt: now.addingTimeInterval(verifyDelay), playingAtKey: playing)
        return .sendMediaKey
    }
}
