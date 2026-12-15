/// Computes what Vigil may hold from the current environment and user settings.
///
/// - A keep-awake session holds a power assertion while the lid is open (on AC or,
///   unless on-power-only is set, on battery). Closing the lid sleeps the Mac unless
///   headless mode takes over.
/// - Headless mode works without a session, on AC only: Vigil disables lid sleep ahead
///   of time, and once no other display is left (lid closed, no external monitor) it
///   connects the virtual display and disconnects the built-in panel.
struct SleepPolicy {
    var sessionActive: Bool
    var onACPower: Bool
    var lidClosed: Bool?
    var hasExternalDisplay: Bool
    var onlyOnPower: Bool
    var headlessEnabled: Bool

    var shouldHoldAwake: Bool {
        sessionActive && (onACPower || (!onlyOnPower && lidClosed != true))
    }

    /// Arm on AC before the lid closes, while macOS still allows Vigil to run.
    var shouldDisableSleep: Bool {
        headlessEnabled && onACPower && lidClosed != nil
    }

    var shouldConnectVirtualDisplay: Bool {
        shouldDisableSleep && lidClosed == true && !hasExternalDisplay
    }
}
