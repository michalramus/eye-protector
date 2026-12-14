import AnkiCore
import AppKit
import Foundation
import os
import Synchronization

/// Keeps Anki and AnkiConnect up while the overlay is showing and flashcards are on.
///
/// The loop runs off the main thread; `update` is cheap and safe to call from it.
final class AnkiWatchdog: Sendable {
    private struct State {
        var isEnabled = false
        var isOverlayActive = false
        var isLoopRunning = false
        var policy = AnkiWatchdogPolicy()
        var hasLoggedGivingUp = false
        /// The Anki process seen first and when, for when macOS gives no launch date.
        var firstSeenAnki: (processId: pid_t, time: Date)?
    }

    private static let logger = Logger(subsystem: "eye-protector", category: "anki")
    private static let ankiBundleId = "net.ankiweb.anki"
    private static let quitTimeout: Duration = .seconds(120)
    private static let quitPollInterval: Duration = .milliseconds(500)

    private let client: AnkiConnectClient
    private let activity: AnkiActivity
    private let state = Mutex(State())

    init(client: AnkiConnectClient, activity: AnkiActivity) {
        self.client = client
        self.activity = activity
    }

    /// Starts the loop when it is wanted; the loop ends itself when it is not.
    func update(isEnabled: Bool, isOverlayActive: Bool) {
        let shouldStartLoop = state.withLock { state in
            state.isEnabled = isEnabled
            state.isOverlayActive = isOverlayActive
            guard isEnabled, isOverlayActive, !state.isLoopRunning else { return false }
            state.isLoopRunning = true
            return true
        }
        guard shouldStartLoop else { return }
        startLoop()
    }

    private func startLoop() {
        Task.detached(priority: .utility) { [self] in await runLoop() }
    }

    private func isWanted() -> Bool {
        state.withLock { $0.isEnabled && $0.isOverlayActive }
    }

    private func runLoop() async {
        Self.logger.info("watchdog started")
        while isWanted() {
            let runningAnki = Self.findRunningAnki()
            var isPingOK = false
            if runningAnki != nil {
                isPingOK = (try? await client.ping()) != nil
            }
            let ankiUptime = measureUptime(of: runningAnki)
            // Flags are read now, after the ping, so a change during it is honoured.
            let (action, pingDelay) = decide(
                isAnkiRunning: runningAnki != nil, ankiUptime: ankiUptime, isPingOK: isPingOK)
            switch action {
            case .none:
                break
            case .launch:
                Self.logger.info("anki not running, launching")
                await launchAndRecord()
            case .restart:
                Self.logger.info("anki running \(Int(ankiUptime))s without AnkiConnect, restarting")
                await restartAnki()
                await launchAndRecord()
            }
            try? await Task.sleep(for: .seconds(pingDelay))
        }
        // Clears pending failures so they do not carry into the next time the overlay is up.
        state.withLock { state in
            _ = state.policy.decide(
                AnkiWatchdogObservation(
                    isEnabled: false, isOverlayActive: false, isAnkiRunning: false,
                    ankiUptime: 0, isPingOK: false, now: Date()))
        }
        // Re-checked under the lock so an update during the last sleep is not lost.
        let shouldRestartLoop = state.withLock { state in
            state.isLoopRunning = state.isEnabled && state.isOverlayActive
            return state.isLoopRunning
        }
        Self.logger.info("watchdog stopped")
        if shouldRestartLoop { startLoop() }
    }

    private func decide(
        isAnkiRunning: Bool, ankiUptime: TimeInterval, isPingOK: Bool
    ) -> (AnkiWatchdogAction, pingDelay: TimeInterval) {
        let lastActivityTime = activity.lastTime
        let (action, pingDelay, isNewGiveUp) = state.withLock { state in
            let action = state.policy.decide(
                AnkiWatchdogObservation(
                    isEnabled: state.isEnabled,
                    isOverlayActive: state.isOverlayActive,
                    isAnkiRunning: isAnkiRunning,
                    ankiUptime: ankiUptime,
                    isPingOK: isPingOK,
                    now: Date(),
                    lastActivityTime: lastActivityTime
                )
            )
            let isNewGiveUp = state.policy.isGivingUp && !state.hasLoggedGivingUp
            state.hasLoggedGivingUp = state.policy.isGivingUp
            return (action, state.policy.pingDelay, isNewGiveUp)
        }
        if isNewGiveUp { Self.logger.error("restarts did not help, giving up until Anki responds") }
        return (action, pingDelay)
    }

    /// Seconds Anki has run; uses when this watchdog first saw it if macOS has no launch date.
    private func measureUptime(of runningAnki: NSRunningApplication?) -> TimeInterval {
        guard let runningAnki else { return 0 }
        if let launchDate = runningAnki.launchDate {
            return Date().timeIntervalSince(launchDate)
        }
        let processId = runningAnki.processIdentifier
        return state.withLock { state in
            if let firstSeenAnki = state.firstSeenAnki, firstSeenAnki.processId == processId {
                return Date().timeIntervalSince(firstSeenAnki.time)
            }
            state.firstSeenAnki = (processId, Date())
            return 0
        }
    }

    /// Launches Anki and tells the policy whether it worked, so failures back off.
    private func launchAndRecord() async {
        guard isWanted() else { return }
        let isLaunched = await Self.launchAnki()
        let nextLaunchInterval = state.withLock { state in
            if isLaunched {
                state.policy.recordLaunchSuccess()
            } else {
                state.policy.recordLaunchFailure()
            }
            return state.policy.launchInterval
        }
        if !isLaunched { Self.logger.error("anki launch failed, next try in \(Int(nextLaunchInterval))s") }
    }

    private static func findRunningAnki() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: ankiBundleId).first
    }

    /// Opens Anki without taking focus.
    private static func launchAnki() async -> Bool {
        guard let ankiUrl = NSWorkspace.shared.urlForApplication(withBundleIdentifier: ankiBundleId) else {
            logger.error("anki app not found")
            return false
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        do {
            _ = try await NSWorkspace.shared.openApplication(at: ankiUrl, configuration: configuration)
            return true
        } catch {
            logger.error("anki launch error: \(error.localizedDescription)")
            return false
        }
    }

    /// Quits Anki gracefully and kills it after the timeout.
    /// Stops waiting, and never force-kills, once the overlay is gone.
    private func restartAnki() async {
        if let runningAnki = Self.findRunningAnki() {
            runningAnki.terminate()
            let quitDeadline = ContinuousClock.now + Self.quitTimeout
            while !runningAnki.isTerminated, ContinuousClock.now < quitDeadline, isWanted() {
                try? await Task.sleep(for: Self.quitPollInterval)
            }
            if !runningAnki.isTerminated, isWanted() {
                Self.logger.error("anki did not quit in time, force terminating")
                runningAnki.forceTerminate()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
