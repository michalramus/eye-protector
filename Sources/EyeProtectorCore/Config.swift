import Foundation

/// The user-configurable values. Out-of-range values are clamped on the way in
/// rather than rejected, so no caller can hold a `Config` that the cycle engine
/// would have to defend itself against.
public struct Config: Equatable, Sendable {
    /// 1 minute to 3 hours. The short minimum is deliberate: it makes the whole
    /// cycle exercisable by hand in seconds.
    public static let sessionBounds: ClosedRange<TimeInterval> = 60...(180 * 60)
    public static let breakBounds: ClosedRange<TimeInterval> = 5...600
    public static let defaultWarningLead: TimeInterval = 30
    public static let ankiCardCountBounds: ClosedRange<Int> = 1...10

    public let sessionLength: TimeInterval
    public let breakLength: TimeInterval
    /// The Warning lead as asked for, before clamping to the Session length.
    public let requestedWarningLead: TimeInterval
    public let warningEnabled: Bool
    public let launchAtLogin: Bool
    public let ankiEnabled: Bool
    /// Empty means cards from every deck.
    public let ankiDeck: String
    public let ankiCardCount: Int

    /// How long before a Session ends the Warning appears. Clamped to the
    /// Session length so it can never fall before the Session began.
    public var warningLead: TimeInterval {
        min(max(0, requestedWarningLead), sessionLength)
    }

    public init(
        sessionLength: TimeInterval = 30 * 60,
        breakLength: TimeInterval = 30,
        warningLead: TimeInterval = Config.defaultWarningLead,
        warningEnabled: Bool = true,
        launchAtLogin: Bool = false,
        ankiEnabled: Bool = false,
        ankiDeck: String = "",
        ankiCardCount: Int = 2
    ) {
        self.sessionLength = sessionLength.clamped(to: Self.sessionBounds)
        self.breakLength = breakLength.clamped(to: Self.breakBounds)
        self.requestedWarningLead = warningLead.isFinite
            ? warningLead.clamped(to: 0...Self.sessionBounds.upperBound)
            : Self.defaultWarningLead
        self.warningEnabled = warningEnabled
        self.launchAtLogin = launchAtLogin
        self.ankiEnabled = ankiEnabled
        self.ankiDeck = ankiDeck
        self.ankiCardCount = ankiCardCount.clamped(to: Self.ankiCardCountBounds)
    }

    /// A copy with the cycle settings replaced; Anki settings are replaced only when given.
    public func replacing(
        sessionLength: TimeInterval,
        breakLength: TimeInterval,
        warningEnabled: Bool,
        launchAtLogin: Bool,
        ankiEnabled: Bool? = nil,
        ankiDeck: String? = nil,
        ankiCardCount: Int? = nil
    ) -> Config {
        Config(
            sessionLength: sessionLength,
            breakLength: breakLength,
            warningLead: requestedWarningLead,
            warningEnabled: warningEnabled,
            launchAtLogin: launchAtLogin,
            ankiEnabled: ankiEnabled ?? self.ankiEnabled,
            ankiDeck: ankiDeck ?? self.ankiDeck,
            ankiCardCount: ankiCardCount ?? self.ankiCardCount
        )
    }

    public static let `default` = Config()
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        // A NaN is not equal to itself and falls to the lower bound.
        guard self == self else { return range.lowerBound }
        return Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
