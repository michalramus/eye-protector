import Foundation

/// The default output device's mute and volume as read now; nil where the device lacks it.
public struct OutputReading: Equatable, Sendable {
    public var isMuted: Bool?
    /// False for a mute that can be read but not changed.
    public var canSetMute: Bool
    /// Nil also when the volume cannot be changed.
    public var volume: Float?

    public init(isMuted: Bool?, canSetMute: Bool = true, volume: Float?) {
        self.isMuted = isMuted
        self.canSetMute = canSetMute
        self.volume = volume
    }
}

/// One thing to do to the media or the output device.
public enum MediaGuardAction: Codable, Equatable, Sendable {
    case pause
    case mute
    case unmute
    case setVolume(Float)

    /// True for actions that make the output quieter.
    public var isSilencing: Bool {
        self == .mute || self == .setVolume(0)
    }
}

/// Shared record of which apps hold the shield and what to restore after the last one.
public struct MediaGuardRecord: Codable, Equatable, Sendable {
    /// Process id of each app holding the shield, by app name.
    public private(set) var holders: [String: Int32] = [:]
    /// What gives the output back after the last holder; nil when it was silent before we touched it.
    public private(set) var restore: MediaGuardAction?
    /// The one holder allowed to press the play/pause key, so two apps never toggle twice.
    public private(set) var keySender: String?

    public init() {}

    /// True when this holder is the one that presses the play/pause key.
    public func canSendKeys(_ holder: String) -> Bool {
        keySender == holder
    }

    init(restore: MediaGuardAction?) {
        self.restore = restore
    }

    /// Registers a holder and returns what silences the machine.
    /// A holder allowed to post keys becomes key sender when there is none yet.
    public mutating func hold(
        _ holder: String, pid: Int32, output: OutputReading, hasKeyPermission: Bool = true
    ) -> [MediaGuardAction] {
        holders[holder] = pid
        if hasKeyPermission { keySender = keySender ?? holder }
        return [.pause] + silence(output)
    }

    /// Re-registers a holder and returns what silences the machine again.
    /// Pauses only when the output had to be silenced again or a pause is due.
    public mutating func recheck(
        _ holder: String, pid: Int32, output: OutputReading, isPauseDue: Bool
    ) -> [MediaGuardAction] {
        holders[holder] = pid
        let silenceActions = silence(output)
        return silenceActions.isEmpty && !isPauseDue ? [] : [.pause] + silenceActions
    }

    /// Mutes output that is still audible, remembering how to undo the first mute.
    private mutating func silence(_ output: OutputReading) -> [MediaGuardAction] {
        if output.isMuted == true { return [] }
        if output.isMuted == false, output.canSetMute {
            restore = restore ?? .unmute
            return [.mute]
        }
        // A device whose mute cannot be set is silenced by its volume instead.
        if let volume = output.volume, volume > 0 {
            restore = restore ?? .setVolume(volume)
            return [.setVolume(0)]
        }
        return []
    }

    /// Drops holders whose process is gone and returns what restores the output if none is left.
    public mutating func dropHolders(isAlive: (Int32) -> Bool) -> [MediaGuardAction] {
        holders = holders.filter { isAlive($0.value) }
        return restoreIfUnheld()
    }

    /// Removes a holder and returns what restores the output once no holder is left.
    public mutating func release(_ holder: String) -> [MediaGuardAction] {
        holders[holder] = nil
        return restoreIfUnheld()
    }

    /// Hands back the restore once, when nobody holds the shield any more.
    private mutating func restoreIfUnheld() -> [MediaGuardAction] {
        if let keySender, holders[keySender] == nil { self.keySender = nil }
        guard holders.isEmpty, let restore else { return [] }
        self.restore = nil
        return [restore]
    }
}
