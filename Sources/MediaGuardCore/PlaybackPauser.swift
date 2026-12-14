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
    case giveUp
}

/// Decides when to press the play/pause key during one shield episode.
public struct PlaybackPauser: Sendable {
    private enum Stage: Sendable {
        case idle
        case waiting(keyAllowedAt: Date)
        case verifying(verifyAt: Date, playingAtKey: Set<PlayingProcess>)
        /// Output kept running after the key; a browser may do that for a while after pausing.
        /// Only a quiet stretch followed by steady playing counts as a new start.
        case watching(quietSince: Date?, isRestartArmed: Bool, playingCheckCount: Int)
        case gaveUp
    }

    /// How long the MediaRemote pause gets before the key is tried.
    private let mediaRemoteGrace: TimeInterval
    /// How long after a key the output is checked again.
    private let verifyDelay: TimeInterval
    /// How long output must stay quiet before playing again counts as a new start.
    private let restartQuietTime: TimeInterval = 3
    /// How many checks in a row must see playing before a new start gets the key.
    private let restartPlayingCheckCount = 2
    /// The shield apps and system processes that may make sound without being media; see the README.
    public static let ignoredBundleIDs: Set<String> = [
        "com.michalramus.eyeprotector",
        "com.michalramus.curfew",
        "systemsoundserverd",
        "com.apple.PowerChime",
        "com.apple.accessibility.heard",
        "com.apple.CoreSpeech",
        "com.apple.audio.Core-Audio-Driver-Service.helper",
    ]

    private var stage = Stage.idle
    /// This app's process, whose own sound never counts.
    private let ownPID: Int32?

    public init(
        ownPID: Int32? = nil,
        mediaRemoteGrace: TimeInterval = 1, verifyDelay: TimeInterval = 1.5
    ) {
        self.ownPID = ownPID
        self.mediaRemoteGrace = mediaRemoteGrace
        self.verifyDelay = verifyDelay
    }

    public mutating func begin(at now: Date) {
        stage = .waiting(keyAllowedAt: now.addingTimeInterval(mediaRemoteGrace))
    }

    public mutating func end() {
        stage = .idle
    }

    /// Takes what CoreAudio reports as playing now and returns what to do with the key.
    public mutating func check(
        playing reportedProcesses: Set<PlayingProcess>, at now: Date, canPostKeys: Bool
    ) -> PlaybackPauserAction {
        guard canPostKeys else { return .none }
        let playing = reportedProcesses.filter { $0.pid != ownPID && !Self.ignoredBundleIDs.contains($0.bundleID) }
        switch stage {
        case .idle, .gaveUp:
            return .none
        case .watching(let quietSince, let isRestartArmed, let playingCheckCount):
            guard !playing.isEmpty else {
                let quietStart = quietSince ?? now
                stage = .watching(
                    quietSince: quietStart,
                    isRestartArmed: now.timeIntervalSince(quietStart) >= restartQuietTime,
                    playingCheckCount: 0)
                return .none
            }
            guard isRestartArmed else {
                stage = .watching(quietSince: nil, isRestartArmed: false, playingCheckCount: 0)
                return .none
            }
            guard playingCheckCount + 1 >= restartPlayingCheckCount else {
                stage = .watching(quietSince: nil, isRestartArmed: true, playingCheckCount: playingCheckCount + 1)
                return .none
            }
            return sendKey(playing: playing, at: now)
        case .waiting(let keyAllowedAt):
            guard now >= keyAllowedAt, !playing.isEmpty else { return .none }
            return sendKey(playing: playing, at: now)
        case .verifying(let verifyAt, let playingAtKey):
            guard now >= verifyAt else { return .none }
            // The key started something that was quiet, so press it again to stop that.
            guard playing.isSubset(of: playingAtKey) else {
                stage = .gaveUp
                return .sendMediaKey
            }
            guard !playing.isEmpty else { return waitForNewPlayback(at: now) }
            stage = .watching(quietSince: nil, isRestartArmed: false, playingCheckCount: 0)
            return .none
        }
    }

    /// The pause worked; playback started again later in the episode gets the key again.
    private mutating func waitForNewPlayback(at now: Date) -> PlaybackPauserAction {
        stage = .waiting(keyAllowedAt: now.addingTimeInterval(mediaRemoteGrace))
        return .none
    }

    /// Presses the key and waits to see what it did.
    private mutating func sendKey(playing: Set<PlayingProcess>, at now: Date) -> PlaybackPauserAction {
        stage = .verifying(verifyAt: now.addingTimeInterval(verifyDelay), playingAtKey: playing)
        return .sendMediaKey
    }
}
