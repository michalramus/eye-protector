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
        case watching(AfterKey)
        case gaveUp
    }

    /// What is known since the last key.
    /// Output may keep running after the key; a browser may do that for a while after pausing.
    private struct AfterKey: Sendable {
        var keySentAt: Date
        var mediaAppsAtKey: Set<String>
        var quietSince: Date?
        /// True once output was quiet long enough that playing again counts as a new start.
        var isRestartArmed = false
        var playingSince: Date?
    }

    /// How long the MediaRemote pause gets before output starts to count.
    private let mediaRemoteGrace: TimeInterval
    /// How long after a key a media app that starts playing is taken as woken by it.
    private let undoWindow: TimeInterval = 10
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
        getMediaAppID(bundleID) != nil
    }

    /// The media app a bundle id belongs to, with helpers named by their family; nil for other apps.
    static func getMediaAppID(_ bundleID: String) -> String? {
        if mediaBundleIDs.contains(bundleID) { return bundleID }
        return mediaBundleIDFamilies.first { bundleID == $0 || bundleID.hasPrefix($0 + ".") }
    }

    /// The media apps behind the playing processes, so helper processes coming and going do not count.
    private static func getMediaAppIDs(_ playingProcesses: Set<PlayingProcess>) -> Set<String> {
        Set(playingProcesses.compactMap { getMediaAppID($0.bundleID) })
    }

    private var stage = Stage.idle

    public init(mediaRemoteGrace: TimeInterval = 1) {
        self.mediaRemoteGrace = mediaRemoteGrace
    }

    public mutating func begin(at now: Date) {
        stage = .waiting(keyAllowedAt: now.addingTimeInterval(mediaRemoteGrace), playingSince: nil)
    }

    public mutating func end() {
        stage = .idle
    }

    /// False when a check could not lead to a key, so reading CoreAudio can be skipped.
    public func isCheckDue(at now: Date) -> Bool {
        switch stage {
        case .idle, .gaveUp: false
        case .waiting(let keyAllowedAt, _): now >= keyAllowedAt
        case .watching: true
        }
    }

    /// Takes what CoreAudio reports as playing now and returns what to do with the key.
    /// `canPostKeys` is asked only when a key is about to be sent; without it nothing changes.
    public mutating func check(
        playing reportedProcesses: Set<PlayingProcess>, at now: Date, canPostKeys: () -> Bool
    ) -> PlaybackPauserAction {
        let playingMediaProcesses = reportedProcesses.filter { Self.isMediaApp($0.bundleID) }
        switch stage {
        case .idle, .gaveUp:
            return .none
        case .watching(var afterKey):
            // A media app that was quiet started soon after the key, so press again to stop it.
            let playingMediaApps = Self.getMediaAppIDs(playingMediaProcesses)
            if now.timeIntervalSince(afterKey.keySentAt) <= undoWindow, !playingMediaApps.isSubset(of: afterKey.mediaAppsAtKey) {
                guard canPostKeys() else { return .none }
                stage = .gaveUp
                return .sendMediaKey
            }
            guard !playingMediaProcesses.isEmpty else {
                let quietStart = afterKey.quietSince ?? now
                afterKey.quietSince = quietStart
                afterKey.isRestartArmed = now.timeIntervalSince(quietStart) >= restartQuietTime
                afterKey.playingSince = nil
                stage = .watching(afterKey)
                return .none
            }
            afterKey.quietSince = nil
            guard afterKey.isRestartArmed else {
                stage = .watching(afterKey)
                return .none
            }
            let playingStart = afterKey.playingSince ?? now
            guard now.timeIntervalSince(playingStart) >= steadyPlayingTime else {
                afterKey.playingSince = playingStart
                stage = .watching(afterKey)
                return .none
            }
            return sendKey(playingMediaProcesses: playingMediaProcesses, at: now, canPostKeys: canPostKeys)
        case .waiting(let keyAllowedAt, let playingSince):
            guard now >= keyAllowedAt else { return .none }
            guard !playingMediaProcesses.isEmpty else {
                stage = .waiting(keyAllowedAt: keyAllowedAt, playingSince: nil)
                return .none
            }
            let playingStart = playingSince ?? now
            guard now.timeIntervalSince(playingStart) >= steadyPlayingTime else {
                stage = .waiting(keyAllowedAt: keyAllowedAt, playingSince: playingStart)
                return .none
            }
            return sendKey(playingMediaProcesses: playingMediaProcesses, at: now, canPostKeys: canPostKeys)
        }
    }

    /// Presses the key and watches what it did.
    private mutating func sendKey(
        playingMediaProcesses: Set<PlayingProcess>, at now: Date, canPostKeys: () -> Bool
    ) -> PlaybackPauserAction {
        guard canPostKeys() else { return .none }
        stage = .watching(AfterKey(keySentAt: now, mediaAppsAtKey: Self.getMediaAppIDs(playingMediaProcesses)))
        return .sendMediaKey
    }
}
