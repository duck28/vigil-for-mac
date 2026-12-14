import Foundation
import IOKit.pwr_mgt

/// RAII wrapper around an IOKit power assertion. The assertion is held for the
/// lifetime of the object and released on deinit.
final class PowerAssertion {
    enum Kind: String {
        /// Keeps the display (and therefore the system) awake.
        case display = "PreventUserIdleDisplaySleep"
        /// Keeps the system awake but lets the display turn off.
        case system = "PreventUserIdleSystemSleep"
    }

    let kind: Kind

    private var id: IOPMAssertionID = IOPMAssertionID(0)

    init?(_ kind: Kind, reason: String) {
        self.kind = kind
        let result = IOPMAssertionCreateWithName(
            kind.rawValue as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason as CFString,
            &id
        )
        guard result == kIOReturnSuccess else { return nil }
    }

    deinit { IOPMAssertionRelease(id) }
}
