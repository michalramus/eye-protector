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
    /// How long the MediaRemote pause gets before the key is tried.
    private let mediaRemoteGrace: TimeInterval
    private var hasSentKey = false
    private var keyAllowedAt: Date?

    public init(mediaRemoteGrace: TimeInterval = 1) {
        self.mediaRemoteGrace = mediaRemoteGrace
    }

    public mutating func begin(at now: Date) {
        keyAllowedAt = now.addingTimeInterval(mediaRemoteGrace)
    }

    public mutating func check(playing: Set<PlayingProcess>, at now: Date, canPostKeys: Bool) -> PlaybackPauserAction {
        guard let keyAllowedAt, now >= keyAllowedAt else { return .none }
        guard canPostKeys, !playing.isEmpty, !hasSentKey else { return .none }
        hasSentKey = true
        return .sendMediaKey
    }
}
