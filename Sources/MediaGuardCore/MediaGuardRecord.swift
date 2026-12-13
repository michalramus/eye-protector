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

/// How to give the output back once no holder is left.
public enum OutputRestore: Codable, Equatable, Sendable {
    case unmute
}

/// Shared record of which apps hold the shield and what to restore after the last one.
public struct MediaGuardRecord: Codable, Equatable, Sendable {
    /// Process id of each app holding the shield, by app name.
    public private(set) var holders: [String: Int32] = [:]
    /// Nil when the output was silent before we touched it.
    public private(set) var restore: OutputRestore?

    public init() {}

    /// Registers a holder and returns what silences the machine.
    public mutating func hold(_ holder: String, pid: Int32, output: OutputReading) -> [MediaGuardAction] {
        holders[holder] = pid
        return silence(output)
    }

    /// Returns what silences the machine again while anyone holds the shield.
    public mutating func recheck(output: OutputReading) -> [MediaGuardAction] {
        guard !holders.isEmpty else { return [] }
        return silence(output)
    }

    /// Pauses, and mutes output that is still audible, remembering how to undo the first mute.
    private mutating func silence(_ output: OutputReading) -> [MediaGuardAction] {
        guard output.isMuted == false else { return [.pause] }
        restore = restore ?? .unmute
        return [.pause, .mute]
    }

    /// Removes a holder and returns what restores the output once no holder is left.
    public mutating func release(_ holder: String) -> [MediaGuardAction] {
        holders[holder] = nil
        guard holders.isEmpty, let restore else { return [] }
        self.restore = nil
        switch restore {
        case .unmute: return [.unmute]
        }
    }
}
