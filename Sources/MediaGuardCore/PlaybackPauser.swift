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
    private var hasSentKey = false

    public init() {}

    public mutating func begin(at now: Date) {}

    public mutating func check(playing: Set<PlayingProcess>, at now: Date, canPostKeys: Bool) -> PlaybackPauserAction {
        guard canPostKeys, !playing.isEmpty, !hasSentKey else { return .none }
        hasSentKey = true
        return .sendMediaKey
    }
}
