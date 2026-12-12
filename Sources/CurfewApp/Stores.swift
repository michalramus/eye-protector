import CurfewCore
import Foundation

/// The state file, owned by root and read back fail-closed.
///
/// Anything that goes wrong here — missing file, truncated JSON, a schema
/// from a future version — produces a state with no grace in it. Deleting the
/// file is therefore a way to lock yourself out and never a way in, which is
/// the only direction an error in this app is allowed to point.
struct StateStore: Sendable {
    let path: String

    func load(now: Date) -> CurfewState {
        guard
            let data = FileManager.default.contents(atPath: path),
            let state = try? CurfewCoding.decoder.decode(CurfewState.self, from: data)
        else {
            return CurfewPolicy.freshState(now: now)
        }
        return state
    }

    func save(_ state: CurfewState) throws {
        let data = try CurfewCoding.encoder.encode(state)
        // Atomic: the replacement is a rename, so a crash mid-write leaves
        // the previous state rather than half of this one.
        try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: path
        )
    }
}

/// The config file, owned by root and edited with `sudo` on purpose.
///
/// A config that fails to parse falls back to the default curfew rather than
/// to no curfew: a stray comma must not be a night off.
struct ConfigStore: Sendable {
    let path: String

    func load() -> CurfewConfig {
        guard
            let data = FileManager.default.contents(atPath: path),
            let config = try? CurfewCoding.decoder.decode(CurfewConfig.self, from: data)
        else {
            return .default
        }
        return config
    }

    func read() -> StoredFile {
        readStoredFile(atPath: path)
    }

    func modifiedAt() -> Date? {
        try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
    }

    func writeIfMissing(_ config: CurfewConfig) throws {
        guard !FileManager.default.fileExists(atPath: path) else { return }
        let encoder = CurfewCoding.encoder
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(config).write(to: URL(fileURLWithPath: path), options: [.atomic])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o644],
            ofItemAtPath: path
        )
    }
}

/// The config snapshot taken when a lockdown begins, owned by root.
///
/// A missing or corrupt snapshot reads as none, and the daemon falls back to
/// the disk config.
struct FrozenConfigStore: Sendable {
    let path: String

    func load() -> FrozenConfig? {
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        return try? CurfewCoding.decoder.decode(FrozenConfig.self, from: data)
    }

    func read() -> StoredFile {
        readStoredFile(atPath: path)
    }

    func save(_ frozenConfig: FrozenConfig) throws {
        let data = try CurfewCoding.encoder.encode(frozenConfig)
        try data.write(to: URL(fileURLWithPath: path), options: [.atomic])
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: path
        )
    }

    func remove() throws {
        guard FileManager.default.fileExists(atPath: path) else { return }
        try FileManager.default.removeItem(atPath: path)
    }
}

/// Reads a whole file, telling a missing file apart from one that cannot be read.
private func readStoredFile(atPath path: String) -> StoredFile {
    guard FileManager.default.fileExists(atPath: path) else { return .missing }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return .unreadable }
    return .contents(data)
}

/// An append-only record of what the curfew did.
///
/// Kept because the only honest way to find out whether this app helps is to
/// look at how often it was paid off, and memory is a poor witness at 02:00.
struct EventLog: Sendable {
    let path: String

    func record(_ message: String) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        guard let data = "\(stamp) \(message)\n".data(using: .utf8) else { return }

        if let handle = FileHandle(forWritingAtPath: path) {
            defer { try? handle.close() }
            try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: URL(fileURLWithPath: path))
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o644],
                ofItemAtPath: path
            )
        }
    }
}
