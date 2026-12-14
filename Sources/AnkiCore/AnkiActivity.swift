import Foundation
import Synchronization

/// When this app last sent Anki a write or sync.
public final class AnkiActivity: Sendable {
    private let lastTimeBox = Mutex<Date?>(nil)

    public init() {}

    public var lastTime: Date? { lastTimeBox.withLock { $0 } }

    public func markNow() {
        lastTimeBox.withLock { $0 = Date() }
    }
}
