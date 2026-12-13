import CurfewCore
import Darwin
import Foundation
import Security

/// Notices that the app on disk was replaced while this process kept running the old code.
final class BinaryWatcher: @unchecked Sendable {
    private let path: String
    private let bundleURL: URL
    private let logMessage: @Sendable (String) -> Void
    private var detector: BinaryChangeDetector
    private var checkedIdentity: BinaryIdentity?
    private var isCheckedBundleValid = false

    /// Nil when the running binary cannot be found, so there is nothing to compare with.
    init?(
        path: String? = Bundle.main.executablePath,
        bundleURL: URL = Bundle.main.bundleURL,
        logMessage: @escaping @Sendable (String) -> Void
    ) {
        guard let path, let startupIdentity = Self.readIdentity(atPath: path) else { return nil }
        self.path = path
        self.bundleURL = bundleURL
        self.logMessage = logMessage
        detector = BinaryChangeDetector(startupIdentity: startupIdentity)
    }

    /// True once the file is a new, executable, unchanging binary inside a validly signed bundle.
    func hasBinaryChanged() -> Bool {
        let latestIdentity = Self.readIdentity(atPath: path)
        guard detector.observe(latestIdentity), let latestIdentity else { return false }

        if latestIdentity != checkedIdentity {
            checkedIdentity = latestIdentity
            isCheckedBundleValid = Self.isBundleSignatureValid(at: bundleURL)
            if !isCheckedBundleValid {
                logMessage("binary changed but the bundle signature is not valid; waiting")
            }
        }
        return isCheckedBundleValid
    }

    /// The file behind the path, or nil while it is missing or not executable.
    private static func readIdentity(atPath path: String) -> BinaryIdentity? {
        var info = stat()
        guard stat(path, &info) == 0, access(path, X_OK) == 0 else { return nil }
        let modifiedAt = TimeInterval(info.st_mtimespec.tv_sec) + TimeInterval(info.st_mtimespec.tv_nsec) / 1e9
        return BinaryIdentity(inode: UInt64(info.st_ino), modifiedAt: modifiedAt, size: Int64(info.st_size))
    }

    /// Any intact signature passes, ad-hoc included; a half-copied bundle does not.
    private static func isBundleSignatureValid(at url: URL) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: 0), nil) == errSecSuccess
    }
}
