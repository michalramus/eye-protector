import IOKit.pwr_mgt

/// Holds one power assertion that stops idle sleep of the Mac and the display.
/// Closing the lid still sleeps; the assertion goes when released or the process exits.
final class SleepBlocker {
    private var assertionID = IOPMAssertionID(kIOPMNullAssertionID)
    private var isHolding = false

    /// Creates the assertion only when not held and releases it only when held.
    func set(keepAwake: Bool) {
        if keepAwake, !isHolding {
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Curfew countdown" as CFString,
                &assertionID
            )
            isHolding = result == kIOReturnSuccess
        } else if !keepAwake, isHolding {
            IOPMAssertionRelease(assertionID)
            assertionID = IOPMAssertionID(kIOPMNullAssertionID)
            isHolding = false
        }
    }
}
