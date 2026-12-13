import AppKit
import CurfewCore
import EyeProtectorCore
import Foundation
import ShieldUI

/// The user-session half of Curfew: a screen with no opinions.
///
/// It asks the daemon what to show, shows it, and reports what was typed. It
/// never decides that the shield can come down — not even when it cannot
/// reach the daemon, which is the case it most wants to.
@MainActor
final class CurfewAgent: NSObject, NSApplicationDelegate {
    private let client: any CurfewControl
    private let shield = ShieldController()
    private let mediaGuard = MediaGuard(holder: "curfew")
    private var ticker: Timer?
    private var requestInFlight = false
    /// False for the standalone app, which nothing would start again.
    private let isRestartedByLaunchd: Bool
    private let binaryWatcher: BinaryWatcher?
    private var isShieldUp = false
    private var mismatchCounter = DaemonMismatchCounter()
    private var tickCount = 0
    /// The challenge currently on screen, so that a poll every second does
    /// not throw away what is being typed.
    private var shownChallenge: String?

    init(control: any CurfewControl, isRestartedByLaunchd: Bool = false) {
        client = control
        self.isRestartedByLaunchd = isRestartedByLaunchd
        binaryWatcher = isRestartedByLaunchd ? BinaryWatcher(logMessage: { NSLog("curfew agent: %@", $0) }) : nil
    }

    convenience init(paths: Paths = .current) {
        self.init(control: ControlSocketClient(path: paths.socket), isRestartedByLaunchd: paths.supervisesAgent)
    }

    static func run(
        control: any CurfewControl = ControlSocketClient(path: Paths.current.socket),
        isRestartedByLaunchd: Bool = Paths.current.supervisesAgent
    ) -> Never {
        let app = NSApplication.shared
        let agent = CurfewAgent(control: control, isRestartedByLaunchd: isRestartedByLaunchd)
        app.delegate = agent
        // NSApplication does not retain its delegate.
        objc_setAssociatedObject(app, "curfew.agent", agent, .OBJC_ASSOCIATION_RETAIN)
        app.setActivationPolicy(.accessory)
        app.run()
        exit(EXIT_SUCCESS)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainThreadWatchdog.shared.start(stallLimit: ShieldController.nets.mainThreadStallLimit)
        poll()

        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                MainThreadWatchdog.shared.beat()
                self?.poll()
                self?.restartIfBinaryChanged()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        mediaGuard.releaseNow()
    }

    /// Every fifth tick checks the binary on disk; the exit waits for the shield to be down.
    private func restartIfBinaryChanged() {
        tickCount += 1
        guard isRestartedByLaunchd, tickCount % 5 == 0, let binaryWatcher else { return }
        let shouldRestart = AgentRestartPolicy.shouldRestart(
            isBinaryChanged: binaryWatcher.hasBinaryChanged(), isProtocolMismatched: false, isShieldUp: isShieldUp)
        if shouldRestart { exitForRestart("binary changed, restarting") }
    }

    private func exitForRestart(_ reason: String) {
        NSLog("curfew agent: %@", reason)
        mediaGuard.releaseNow()
        exit(EXIT_SUCCESS)
    }

    // MARK: - Talking to the daemon

    private func poll() {
        guard !requestInFlight else { return }
        requestInFlight = true
        let client = self.client

        DispatchQueue.global(qos: .utility).async {
            let status: CurfewStatus
            var isMismatch = false
            do {
                if case .status(let fresh) = try client.send(.status) {
                    status = fresh
                    isMismatch = fresh.isDaemonNewerThanAgent
                } else {
                    status = .unreachable(now: Date())
                }
            } catch {
                // Fail closed. A daemon that cannot be reached is a curfew
                // that cannot be lifted, never one that has been lifted.
                status = .unreachable(now: Date())
                // An answer this agent cannot read means the daemon is newer.
                if case SocketError.malformedResponse = error { isMismatch = true }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.requestInFlight = false
                    self.apply(status)
                    self.exitIfDaemonMismatched(isMismatch)
                }
            }
        }
    }

    /// Exits after a few polls the agent cannot understand, so launchd starts the current binary.
    private func exitIfDaemonMismatched(_ isMismatch: Bool) {
        guard isRestartedByLaunchd, mismatchCounter.observe(isMismatch: isMismatch) else { return }
        let shouldRestart = AgentRestartPolicy.shouldRestart(
            isBinaryChanged: false, isProtocolMismatched: true, isShieldUp: isShieldUp)
        if shouldRestart { exitForRestart("daemon protocol mismatch, restarting") }
    }

    private func submit(_ text: String) {
        let client = self.client
        DispatchQueue.global(qos: .userInitiated).async {
            let response = try? client.send(.submit(text: text))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.handle(response)
                }
            }
        }
    }

    private func handle(_ response: CurfewResponse?) {
        guard case .submitted(let outcome, let status)? = response else {
            clearShownChallenge()
            shield.model.note = "The daemon did not answer. Trying again."
            poll()
            return
        }

        clearShownChallenge()
        apply(status)
        if case .rejected(let reason) = outcome {
            shield.model.note = reason
        }
    }

    // MARK: - Showing it

    private func apply(_ status: CurfewStatus) {
        isShieldUp = status.shield
        mediaGuard.setShieldUp(status.shield)
        guard status.shield else {
            clearShownChallenge()
            shield.dismiss()

            if status.warning, let raisesAt = status.raisesAt {
                shield.showWarning(remaining: raisesAt.timeIntervalSince(status.now))
            } else {
                shield.hideWarning()
            }
            return
        }

        // An unreachable daemon names no folder; keep the journal as it is.
        if status.cause != .daemonUnreachable {
            shield.model.setJournalDirectory(status.journalDirectory)
        }
        shield.model.headline = Self.headline(for: status)
        shield.model.detail = status.detail

        switch status.displayMode {
        case .challenge(let text):
            shield.model.countdown = nil
            if shownChallenge != text || shield.model.challenge == nil {
                shownChallenge = text
                shield.model.challenge = ChallengeModel(
                    prompt: "Type this exactly. It cannot be pasted.",
                    challenge: Challenge(text: text)
                ) { [weak self] in
                    self?.submit(text)
                }
            }
        case .countdown(let text), .cooldown(let text):
            clearShownChallenge()
            shield.model.countdown = text
        case .blocked, .clear:
            clearShownChallenge()
        }

        shield.hideWarning()
        shield.present()
    }

    /// Empties the challenge, countdown and note, and forgets which challenge was shown.
    private func clearShownChallenge() {
        shownChallenge = nil
        shield.model.challenge = nil
        shield.model.countdown = nil
        shield.model.note = nil
    }

    private static func headline(for status: CurfewStatus) -> String {
        switch status.cause {
        case .night: "Night curfew"
        case .weekend: "Weekend"
        case .clockRolledBack: "Clock moved back"
        case .daemonUnreachable: "Curfew unavailable"
        case nil: "Curfew"
        }
    }
}
