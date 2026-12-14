/// Computes what Vigil may hold from the current environment and user settings.
struct SleepPolicy {
    var sessionActive: Bool
    var onACPower: Bool
    var lidClosed: Bool?
    var hasExternalDisplay: Bool
    var onlyOnPower: Bool
    var closedLidEnabled: Bool
    var virtualDisplayEnabled: Bool

    var shouldHoldAwake: Bool {
        sessionActive && (onACPower || (!onlyOnPower && lidClosed != true))
    }

    /// Arm on AC before the lid closes, while macOS still allows Vigil to run.
    var shouldDisableSleep: Bool {
        sessionActive && onACPower && lidClosed != nil &&
            (closedLidEnabled || (virtualDisplayEnabled && !hasExternalDisplay))
    }

    var shouldConnectVirtualDisplay: Bool {
        shouldDisableSleep && virtualDisplayEnabled && lidClosed == true && !hasExternalDisplay
    }
}
