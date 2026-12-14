import AnkiCore
import AppKit
import EyeProtectorCore
import os
import ShieldUI

/// The adapter between the pure `CycleEngine` and the machine: it supplies the
/// clock, turns system notifications into events, and performs the effects the
/// engine returns.
@MainActor
final class CycleController {
    private(set) var engine: CycleEngine
    private let overlay: OverlayController
    private let lockout: Lockout
    private let store: SettingsStore
    private let hud = WarningHUD()
    private let nets: SafetyNets
    private let mediaGuard = MediaGuard(holder: "eye-protector")
    private let ankiWatchdog = AnkiWatchdog(client: CycleController.ankiClient, activity: CycleController.ankiActivity)

    private nonisolated static let logger = Logger(subsystem: "eye-protector", category: "anki")
    private static let ankiActivity = AnkiActivity()
    private static let ankiClient = AnkiConnectClient(transport: URLSessionAnkiTransport())

    private var ticker: Timer?
    private var deadMan: Timer?
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []

    /// Called after every event so the menu bar can redraw. Set in step 5.
    var onChange: () -> Void = {}

    init(
        overlay: OverlayController,
        // Curfew outranks this app: yield rather than fight it for activation.
        lockout: Lockout = Lockout(yieldingTo: ["com.michalramus.curfew"]),
        store: SettingsStore = SettingsStore(),
        nets: SafetyNets = .lenient,
        now: Date = Date()
    ) {
        self.overlay = overlay
        self.lockout = lockout
        self.nets = nets
        self.store = store
        self.engine = CycleEngine(
            now: now,
            config: store.config,
            counters: store.loadCounters()
        )

        let ankiClient = Self.ankiClient
        let ankiQueue = AnkiWriteQueue(client: ankiClient, activity: Self.ankiActivity) { failure in
            Self.logger.error("Anki write failed: \(String(describing: failure))")
        }
        let review = FlashcardReviewModel(
            loadCards: { deck, count in
                await loadFlashcards(client: ankiClient, deck: deck, count: count)
            },
            submitAnswer: { answer in ankiQueue.enqueueAnswer(answer) },
            syncAnki: { ankiQueue.enqueueSync() },
            startSession: { [weak self] in self?.send(.startPressed) },
            fetchNote: { noteId in try await ankiClient.fetchNote(noteId: noteId) },
            saveNoteFields: { noteId, fields in
                try await ankiClient.updateNoteFields(noteId: noteId, fields: fields)
            },
            reloadCard: { cardId in
                try await reloadCardWithImages(client: ankiClient, cardId: cardId)
            }
        )
        overlay.model.review = review
        overlay.model.onStart = { [weak self] in
            guard let self else { return }
            let config = engine.config
            review.begin(isEnabled: config.ankiEnabled, deck: config.ankiDeck, count: config.ankiCardCount)
            if review.phase != .idle { overlay.makeMainWindowKey() }
        }
        // Both of these fire only after the retype challenge has been
        // completed; the Overlay owns that interaction.
        overlay.model.onSkip = { [weak self] in self?.send(.escapeCompleted) }
        overlay.model.onQuit = { NSApp.terminate(nil) }
    }

    isolated deinit {
        for observer in observers {
            observer.center.removeObserver(observer.token)
        }
    }

    func start(trigger: LaunchTrigger) {
        MainThreadWatchdog.shared.start(stallLimit: nets.mainThreadStallLimit)
        observeSleepAndWake()
        send(.appLaunched(trigger))

        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // Proof of life for the watchdog, before anything that could
                // itself be the thing that wedges.
                MainThreadWatchdog.shared.beat()
                self?.send(.tick)
            }
        }
    }

    var config: Config {
        get { engine.config }
        set {
            store.config = newValue
            send(.settingsChanged(newValue))
        }
    }

    func send(_ event: CycleEvent) {
        let effects = engine.handle(event, at: Date())
        for effect in effects {
            apply(effect)
        }
        refreshOverlayPhase()
        updateMediaGuard()
        updateAnkiWatchdog()
        updateDeadMansSwitch()
        onChange()
    }

    /// Releases the media guard before the app quits.
    func releaseMediaGuard() {
        mediaGuard.releaseNow()
    }

    /// Pauses and mutes during a Break only; Idle keeps its sound.
    private func updateMediaGuard() {
        let isBreak = if case .break = engine.state { true } else { false }
        mediaGuard.setShieldUp(isBreak)
    }

    /// Watches Anki while the overlay is up in Break or Idle, not during a Session.
    private func updateAnkiWatchdog() {
        let isOverlayActive =
            switch engine.state {
            case .idle, .break: true
            case .warning, .session: false
            }
        ankiWatchdog.update(isEnabled: engine.config.ankiEnabled, isOverlayActive: isOverlayActive)
    }

    private func apply(_ effect: CycleEffect) {
        switch effect {
        case .presentOverlay:
            // Windows first, Lockout second: the Overlay has to already be on
            // every Space before the user can be prevented from leaving.
            overlay.present()
            lockout.engage()

        case .dismissOverlay:
            lockout.disengage()
            overlay.dismiss()

        case .presentWarning:
            hud.present()

        case .dismissWarning:
            hud.dismiss()

        case .persistCounters(let counters):
            store.save(counters)
        }
    }

    /// Assigns only on change. This runs four times a second, `@Published`
    /// republishes on assignment whether or not the value differs, and the
    /// Overlay is full-screen on every Display — so an unguarded assignment
    /// re-renders all of it continuously for as long as the user sits Idle.
    private func refreshOverlayPhase() {
        switch engine.state {
        case .idle:
            overlay.model.abandonSkipChallenge()
            setOverlayPhase(.idle)

        case .break(let endsAt, let escapable):
            // The remaining time genuinely changes every tick; this one is
            // meant to republish, that is the countdown.
            setOverlayPhase(
                .break(remaining: endsAt.timeIntervalSinceNow, escapable: escapable)
            )

        case .warning(let endsAt):
            hud.model.remaining = endsAt.timeIntervalSinceNow

        case .session:
            break
        }
    }

    private func setOverlayPhase(_ phase: OverlayPhase) {
        guard overlay.model.phase != phase else { return }
        overlay.model.phase = phase
    }

    /// The guarantee from ADR 0004: the user reaches Idle — where Start is one
    /// click away — no later than `nets.graceAfterBreak` after a Break was due
    /// to end, whatever state the engine has got itself into. Idle is still
    /// locked; what the net restores is the ability to act, not the desktop.
    private func updateDeadMansSwitch() {
        guard case .break(let endsAt, _) = engine.state else {
            deadMan?.invalidate()
            deadMan = nil
            return
        }
        guard deadMan == nil else { return }

        let fireIn = max(1, endsAt.addingTimeInterval(nets.graceAfterBreak).timeIntervalSinceNow)
        deadMan = Timer.scheduledTimer(withTimeInterval: fireIn, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.forceIdle() }
        }
    }

    private func forceIdle() {
        deadMan = nil
        guard case .break(let endsAt, _) = engine.state else { return }

        // Sleep can push the Break's end out from under an already-scheduled
        // timer; in that case re-arm rather than cutting the Break short.
        guard Date() >= endsAt.addingTimeInterval(nets.graceAfterBreak) else {
            updateDeadMansSwitch()
            return
        }

        // Rebuilt rather than transitioned: a safety net that calls back into
        // the thing it is protecting against is not a safety net.
        engine = CycleEngine(
            now: Date(),
            config: engine.config,
            counters: engine.counters,
            escapePolicy: engine.escapePolicy
        )
        hud.dismiss()
        overlay.present()
        lockout.engage()
        refreshOverlayPhase()
        updateMediaGuard()
        updateAnkiWatchdog()
        onChange()
    }

    /// The three ways the user genuinely stops looking at the screen, each as
    /// a matched pair so that a "back" from one source cannot cancel an
    /// "away" from another.
    ///
    /// Display sleep is deliberately absent. `screensDidSleep` is driven by
    /// the system idle timer, so observing it would pause the Session clock
    /// for a user who simply is not typing — which is exactly what the design
    /// rules out: watching a video is still screen time.
    private static let awayAndBack: [(away: NSNotification.Name, back: NSNotification.Name)] = [
        (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
        (
            NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.sessionDidBecomeActiveNotification
        ),
    ]

    private func observeSleepAndWake() {
        let workspace = NSWorkspace.shared.notificationCenter

        for pair in Self.awayAndBack {
            observe(pair.away, on: workspace, as: .machineSlept)
            observe(pair.back, on: workspace, as: .machineWoke)
        }

        // Screen lock has no `NSWorkspace` equivalent.
        let distributed = DistributedNotificationCenter.default()
        observe(.init("com.apple.screenIsLocked"), on: distributed, as: .machineSlept)
        observe(.init("com.apple.screenIsUnlocked"), on: distributed, as: .machineWoke)
    }

    private func observe(
        _ name: NSNotification.Name,
        on center: NotificationCenter,
        as event: CycleEvent
    ) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.send(event) }
        }
        observers.append((center, token))
    }
}
