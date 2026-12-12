import AppKit
import ShieldUI
import SwiftUI

/// Owns one `OverlayWindow` per Display, all showing the same model.
///
/// The spike settled that a Space swipe is not blocked — it simply lands on a
/// Space that already has the Overlay. That only holds if every window exists
/// *before* Lockout engages, so windows are built up front rather than lazily.
@MainActor
final class OverlayController {
    let model = OverlayModel()

    private var windows: [OverlayWindow] = []
    private var builtFor: [String] = []
    private(set) var isPresented = false
    private var screenObserver: (any NSObjectProtocol)?

    init() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        }
    }

    isolated deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
    }

    func present() {
        if builtFor != ScreenArrangement.signature {
            rebuild()
        }
        for window in windows {
            window.orderFrontRegardless()
        }
        windows.first?.makeKey()
        isPresented = true
    }

    func makeMainWindowKey() {
        windows.first?.makeKey()
    }

    func dismiss() {
        isPresented = false
        for window in windows {
            window.orderOut(nil)
        }
    }

    /// A Display attached or removed mid-Break rebuilds the Overlays, so a
    /// newly connected screen never shows a gap.
    private func screensChanged() {
        // While hidden there is nothing to fix up: the next `present()` sees a
        // stale signature and rebuilds before showing anything.
        guard isPresented else { return }
        present()
    }

    private func rebuild() {
        for window in windows {
            window.orderOut(nil)
        }
        builtFor = ScreenArrangement.signature
        windows = NSScreen.screens.enumerated().map { index, screen in
            let window = OverlayWindow(screen: screen)
            // The first screen's window shows the flashcard review.
            if index != 0 {
                // Keyboard shortcuts of the review only work from the main display's window.
                window.canBecomeKeyHandler = { [model] in
                    MainActor.assumeIsolated { model.review?.phase ?? .idle == .idle }
                }
            }
            let host = NSHostingView(
                rootView: OverlayView(model: model, isMainDisplay: index == 0)
            )
            // A hosting view that is a window's contentView pushes its
            // content's size limits onto the window. The retype challenge has
            // a very tall minimum height — a hundred characters wrapped one
            // per line — so with this left on, showing it resizes the Overlay
            // window past the screen and the panel ends up above the top edge:
            // a black screen with nothing on it. The Overlay is sized by the
            // Display, never by what it is showing.
            //
            // `install` now puts this view one level down, which should mean
            // the extrema never reach the window at all. Kept anyway: the
            // failure it prevents is a black screen, and one line is a cheap
            // price for not having to be right about that.
            host.sizingOptions = []
            window.install(content: host)
            return window
        }
    }
}
