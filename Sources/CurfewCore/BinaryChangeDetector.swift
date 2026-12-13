import Foundation

/// What identifies an executable file on disk; a replaced file gets a new inode.
public struct BinaryIdentity: Equatable, Sendable {
    public var inode: UInt64
    public var modifiedAt: TimeInterval
    public var size: Int64

    public init(inode: UInt64, modifiedAt: TimeInterval, size: Int64) {
        self.inode = inode
        self.modifiedAt = modifiedAt
        self.size = size
    }
}

/// Decides when the binary on disk has changed for good and the process should restart.
public struct BinaryChangeDetector: Sendable {
    private let startupIdentity: BinaryIdentity
    private var pendingIdentity: BinaryIdentity?

    public init(startupIdentity: BinaryIdentity) {
        self.startupIdentity = startupIdentity
    }

    /// Feeds one check; true means restart now. A missing file counts as no answer.
    public mutating func observe(_ latestIdentity: BinaryIdentity?) -> Bool {
        guard let latestIdentity, latestIdentity != startupIdentity else {
            pendingIdentity = nil
            return false
        }
        defer { pendingIdentity = latestIdentity }
        return pendingIdentity == latestIdentity
    }
}
