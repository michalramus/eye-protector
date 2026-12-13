import CurfewCore
import Darwin
import Foundation

/// Notices that the app on disk was replaced while this process kept running the old code.
final class BinaryWatcher: @unchecked Sendable {
    private let path: String
    private var detector: BinaryChangeDetector

    /// Nil when the running binary cannot be found, so there is nothing to compare with.
    init?(path: String? = Bundle.main.executablePath) {
        guard let path, let startupIdentity = Self.readIdentity(atPath: path) else { return nil }
        self.path = path
        detector = BinaryChangeDetector(startupIdentity: startupIdentity)
    }

    /// True once the file at the path is a new, executable, unchanging binary.
    func hasBinaryChanged() -> Bool {
        detector.observe(Self.readIdentity(atPath: path))
    }

    /// The file behind the path, or nil while it is missing or not executable.
    private static func readIdentity(atPath path: String) -> BinaryIdentity? {
        var info = stat()
        guard stat(path, &info) == 0, access(path, X_OK) == 0 else { return nil }
        let modifiedAt = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9
        return BinaryIdentity(inode: UInt64(info.st_ino), modifiedAt: modifiedAt, size: Int64(info.st_size))
    }
}
