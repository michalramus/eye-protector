import Foundation

/// Turns a configured journal path into an absolute one.
public enum JournalPath {
    /// Replaces a leading `~` with the given home directory.
    public static func expandTilde(_ path: String, home: String) -> String {
        guard path == "~" || path.hasPrefix("~/") else { return path }
        return home + path.dropFirst()
    }
}
