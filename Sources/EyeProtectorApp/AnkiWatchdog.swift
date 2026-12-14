import AnkiCore
import AppKit
import Foundation
import os

/// Keeps Anki and AnkiConnect up while the overlay is showing and flashcards are on.
///
/// The loop runs off the main thread; `update` is cheap and safe to call from it.
final class AnkiWatchdog: @unchecked Sendable {
    private static let logger = Logger(subsystem: "eye-protector", category: "anki")
    private static let ankiBundleId = "net.ankiweb.anki"
    private static let pingInterval: Duration = .seconds(5)
    private static let quitTimeout: Duration = .seconds(120)
    private static let quitPollInterval: Duration = .milliseconds(500)

    private let client: AnkiConnectClient
    private let lock = NSLock()
    private var isEnabled = false
    private var isOverlayActive = false
    private var isLoopRunning = false

    init(client: AnkiConnectClient) {
        self.client = client
    }

    /// Starts the loop when it is wanted; the loop ends itself when it is not.
    func update(isEnabled: Bool, isOverlayActive: Bool) {
        let shouldStartLoop = lock.withLock {
            self.isEnabled = isEnabled
            self.isOverlayActive = isOverlayActive
            guard isEnabled, isOverlayActive, !isLoopRunning else { return false }
            isLoopRunning = true
            return true
        }
        guard shouldStartLoop else { return }
        Task.detached(priority: .utility) { [self] in await runLoop() }
    }

    private func isWanted() -> Bool {
        lock.withLock { isEnabled && isOverlayActive }
    }

    private func runLoop() async {
        var policy = AnkiWatchdogPolicy()
        Self.logger.info("watchdog started")
        while isWanted() {
            let runningAnki = Self.findRunningAnki()
            var isPingOK = false
            if runningAnki != nil {
                isPingOK = (try? await client.ping()) != nil
            }
            let ankiUptime = runningAnki?.launchDate.map { Date().timeIntervalSince($0) } ?? 0
            let action = policy.decide(
                AnkiWatchdogObservation(
                    isEnabled: true,
                    isOverlayActive: true,
                    isAnkiRunning: runningAnki != nil,
                    ankiUptime: ankiUptime,
                    isPingOK: isPingOK,
                    now: Date()
                )
            )
            switch action {
            case .none:
                break
            case .launch:
                Self.logger.info("anki not running, launching in background")
                await Self.launchAnki()
            case .restart:
                Self.logger.info("anki running \(Int(ankiUptime))s without AnkiConnect, restarting")
                await Self.restartAnki()
            }
            try? await Task.sleep(for: Self.pingInterval)
        }
        // Re-checked under the lock so an update during the last sleep is not lost.
        let shouldRestartLoop = lock.withLock {
            isLoopRunning = isEnabled && isOverlayActive
            return isLoopRunning
        }
        Self.logger.info("watchdog stopped")
        if shouldRestartLoop {
            Task.detached(priority: .utility) { [self] in await runLoop() }
        }
    }

    private static func findRunningAnki() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: ankiBundleId).first
    }

    /// Opens Anki hidden and without taking focus.
    private static func launchAnki() async {
        guard let ankiUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ankiBundleId) else {
            logger.error("anki app not found")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: ankiUrl, configuration: configuration)
        } catch {
            logger.error("anki launch failed: \(error.localizedDescription)")
        }
    }

    /// Quits Anki gracefully, kills it after the timeout, then launches it again.
    private static func restartAnki() async {
        if let runningAnki = findRunningAnki() {
            runningAnki.terminate()
            let quitDeadline = ContinuousClock.now + quitTimeout
            while !runningAnki.isTerminated, ContinuousClock.now < quitDeadline {
                try? await Task.sleep(for: quitPollInterval)
            }
            if !runningAnki.isTerminated {
                logger.error("anki did not quit in time, force terminating")
                runningAnki.forceTerminate()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        await launchAnki()
    }
}
