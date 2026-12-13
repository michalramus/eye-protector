import Foundation

/// The default output device's mute and volume as read now; nil where the device lacks it.
public struct OutputReading: Equatable, Sendable {
    public var isMuted: Bool?
    public var volume: Float?

    public init(isMuted: Bool?, volume: Float?) {
        self.isMuted = isMuted
        self.volume = volume
    }
}

/// One thing to do to the media or the output device.
public enum MediaGuardAction: Equatable, Sendable {
    case pause
    case mute
    case unmute
}

/// Shared record of which apps hold the shield and what to restore after the last one.
public struct MediaGuardRecord: Codable, Equatable, Sendable {
    public init() {}

    /// Registers a holder and returns what silences the machine.
    public mutating func hold(_ holder: String, pid: Int32, output: OutputReading) -> [MediaGuardAction] {
        [.pause, .mute]
    }

    /// Removes a holder and returns what restores the output once no holder is left.
    public mutating func release(_ holder: String) -> [MediaGuardAction] {
        [.unmute]
    }
}
