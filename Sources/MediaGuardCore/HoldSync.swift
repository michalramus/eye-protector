import Foundation

/// Which hold this app wants and which one the record has, so a failed save is retried.
public struct HoldSync: Sendable {
    /// Nil until the shield state is first known.
    public private(set) var isHoldWanted: Bool?
    /// Nil until a save succeeded.
    public private(set) var isHoldSaved: Bool?

    public init() {}

    public mutating func want(_ holding: Bool) {
        isHoldWanted = holding
    }

    public mutating func markSaved(_ holding: Bool) {
        isHoldSaved = holding
    }

    public var needsSave: Bool {
        isHoldWanted != nil && isHoldWanted != isHoldSaved
    }
}
