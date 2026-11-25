import AppKit
import SwiftUI
import EyeProtectorCore

/// The menu bar is only actually visible during a Session — Lockout hides it
/// while the Overlay is up — so this is the Session-time face of the app:
/// time remaining, today's tallies, and the way to settings.
@MainActor
final class MenuBarController {
    private let item: NSStatusItem
    private let popover = NSPopover()

    init(settings: SettingsModel) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(
            systemSymbolName: "eye",
            accessibilityDescription: "Eye Protector"
        )
        item.button?.imagePosition = .imageLeading
        item.button?.target = self
        item.button?.action = #selector(togglePopover)

        popover.behavior = .transient
        let host = NSHostingController(rootView: SettingsView(model: settings))
        // Popover follows the content's size, which grows with the challenge.
        host.sizingOptions = .preferredContentSize
        popover.contentViewController = host

        settings.onChallengeActiveChange = { [weak popover] isActive in
            // A transient popover closes on the first click elsewhere, which
            // would throw away a part-typed challenge.
            popover?.behavior = isActive ? .applicationDefined : .transient
        }
    }

    func update(state: CycleState) {
        item.button?.title = Self.title(for: state)
    }

    private static func title(for state: CycleState) -> String {
        switch state {
        case .session(let endsAt), .warning(let endsAt):
            let remaining = max(0, endsAt.timeIntervalSinceNow)
            return String(
                format: " %d:%02d",
                Int(remaining) / 60,
                Int(remaining) % 60
            )
        case .idle, .break:
            // Hidden behind Lockout anyway, but keep it honest if it shows.
            return ""
        }
    }

    @objc private func togglePopover() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
