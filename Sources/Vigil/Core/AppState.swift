import AppKit
import IOKit.ps
import Observation
import ServiceManagement

/// The app's single source of truth: owns the keep-awake session and coordinates
/// closed-lid mode, the virtual display and system monitoring.
@MainActor @Observable
final class AppState {
    static let shared = AppState()

    let prefs = Preferences()
    let lid = ClosedLidController()
    let display = VirtualDisplayManager()
    let updates = UpdateChecker()

    // Session
    private(set) var isActive = false
    private(set) var sessionStart: Date?
    private(set) var sessionEnd: Date?
    /// Duration the running session was started with; 0 = indefinitely.
    private(set) var sessionMinutes: Int?

    // Environment
    private(set) var battery: SystemMonitor.Battery?
    private(set) var lidClosed: Bool?
    private(set) var screenSharingOn = false
    private(set) var remoteLoginOn = false
    private(set) var hostName: String?

    /// Short message shown in the menu panel.
    var notice: String?

    @ObservationIgnored private var assertion: PowerAssertion?
    @ObservationIgnored private var expiryTimer: Timer?
    @ObservationIgnored private var monitorTimer: Timer?
    @ObservationIgnored private var headlessChecks = 0
    @ObservationIgnored private var displayCreateFailed = false

    @ObservationIgnored private var closedLidApplied = false
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    /// Test hook: overrides the real battery reading.
    @ObservationIgnored var simulatedBattery: SystemMonitor.Battery?

    var hasLid: Bool { lidClosed != nil }

    /// A session is running but on hold because the Mac is on battery.
    var isPausedOnBattery: Bool {
        isActive && prefs.onlyOnPower && (battery?.onBattery ?? false)
    }

    /// The Mac is actually being kept awake right now.
    var isHolding: Bool { isActive && !isPausedOnBattery }

    // MARK: Lifecycle

    func launch() {
        Task {
            if prefs.startSessionAtLaunch {
                start(minutes: prefs.defaultMinutes)
            } else {
                await lid.recoverIfNeeded()
            }
        }
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in AppState.shared.tick() }
        }
        // React to plugging in / unplugging immediately rather than on the next tick.
        powerSource = IOPSNotificationCreateRunLoopSource({ _ in
            Task { @MainActor in AppState.shared.tick() }
        }, nil)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .defaultMode) }
        tick()
        refreshRemoteAccess()
        updates.startAutomaticChecks(enabled: prefs.checkForUpdates)
    }

    func prepareForTermination() async {
        assertion = nil
        display.destroy()
        if prefs.closedLidEnabled { await lid.setSleepDisabled(false) }
    }

    // MARK: Session

    /// Starts (or restarts) a session. `minutes == 0` means indefinitely.
    func start(minutes: Int) {
        battery = simulatedBattery ?? SystemMonitor.battery()
        isActive = true
        sessionStart = .now
        sessionMinutes = minutes
        sessionEnd = minutes > 0 ? Date.now.addingTimeInterval(TimeInterval(minutes * 60)) : nil
        scheduleExpiry()
        reconcilePower()
    }

    func stop() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        isActive = false
        sessionStart = nil
        sessionEnd = nil
        sessionMinutes = nil
        reconcilePower()
    }

    func toggle() {
        isActive ? stop() : start(minutes: prefs.defaultMinutes)
    }

    /// Re-applies the assertion type after the display-sleep preference changes.
    func displaySleepPreferenceChanged() {
        if assertion != nil { _ = acquireAssertion() }
    }

    func powerPreferenceChanged() { reconcilePower() }

    /// Applies the keep-awake assertion and closed-lid mode for the current state:
    /// held while a session runs, released while paused on battery or when stopped.
    private func reconcilePower() {
        let hold = isHolding
        if hold && assertion == nil && !acquireAssertion() {
            notice = "macOS refused the keep-awake request."
            stop()
            return
        }
        if !hold { assertion = nil }

        let wantClosedLid = hold && prefs.closedLidEnabled
        if wantClosedLid != closedLidApplied && !lid.isBusy {
            closedLidApplied = wantClosedLid
            // Unplugged with the lid already shut: once sleep is allowed again, actually sleep.
            applyClosedLid(wantClosedLid, sleepIfLidClosed: !wantClosedLid && isPausedOnBattery)
        }
    }

    private func acquireAssertion() -> Bool {
        assertion = nil
        assertion = PowerAssertion(prefs.allowDisplaySleep ? .system : .display,
                                   reason: "Vigil keep-awake session")
        return assertion != nil
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        guard let end = sessionEnd else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { _ in
            Task { @MainActor in AppState.shared.stop() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    // MARK: Closed-lid mode

    func setClosedLid(_ enabled: Bool) {
        prefs.closedLidEnabled = enabled
        if enabled && !isActive {
            start(minutes: prefs.defaultMinutes) // closed-lid mode only makes sense while awake
        } else {
            reconcilePower()
        }
    }

    private func applyClosedLid(_ disabled: Bool, sleepIfLidClosed: Bool = false) {
        Task {
            switch await lid.setSleepDisabled(disabled) {
            case nil:
                if sleepIfLidClosed && SystemMonitor.isLidClosed() == true {
                    _ = await Shell.run("/usr/bin/pmset", ["sleepnow"])
                }
            case .cancelled:
                if disabled { prefs.closedLidEnabled = false; closedLidApplied = false }
            case .failed(let message):
                if disabled { prefs.closedLidEnabled = false; closedLidApplied = false }
                notice = message.isEmpty ? "Couldn't change closed-lid mode." : message
            }
            reconcilePower() // pick up anything that changed while we were busy
        }
    }

    // MARK: Virtual display

    func setDisplayMode(_ mode: VirtualDisplayMode) {
        prefs.displayMode = mode
        displayCreateFailed = false
        headlessChecks = 0
        enforceDisplayMode(settle: false)
    }

    /// Recreates a running display after resolution settings change.
    func displaySettingsChanged() {
        if display.isActive { createDisplay() }
    }

    /// Whether the Mac currently has no screen of its own: lid closed (or a Mac without
    /// a lid) and no display attached other than Vigil's.
    private var isHeadless: Bool {
        let own: Set<CGDirectDisplayID> = display.displayID.map { [$0] } ?? []
        return (lidClosed ?? true) && SystemMonitor.externalDisplayCount(excluding: own) == 0
    }

    /// Brings the virtual display in line with the chosen mode. In Automatic mode it is
    /// removed the moment another display appears or the lid opens, and only added once
    /// the Mac has been headless for two consecutive checks (so a monitor that briefly
    /// drops out while waking or switching inputs doesn't trigger it).
    private func enforceDisplayMode(settle: Bool = true) {
        switch prefs.displayMode {
        case .off:
            if display.isActive { display.destroy() }
        case .always:
            if !display.isActive && !displayCreateFailed { createDisplay() }
        case .automatic:
            if isHeadless {
                headlessChecks += 1
                if !display.isActive && !displayCreateFailed && (!settle || headlessChecks >= 2) {
                    createDisplay()
                }
            } else {
                headlessChecks = 0
                displayCreateFailed = false
                if display.isActive { display.destroy() }
            }
        }
    }

    private func createDisplay() {
        do {
            try display.create(preset: prefs.displayPreset, hiDPI: prefs.displayHiDPI,
                               refreshRate: prefs.displayRefreshRate)
            displayCreateFailed = false
        } catch {
            displayCreateFailed = true
            notice = error.localizedDescription
        }
    }

    // MARK: Monitoring

    func tick() {
        battery = simulatedBattery ?? SystemMonitor.battery()
        lidClosed = SystemMonitor.isLidClosed()

        if let end = sessionEnd, Date.now >= end { stop() }

        if isActive, !prefs.onlyOnPower, prefs.endOnLowBattery, let battery, battery.onBattery,
           battery.level <= prefs.lowBatteryThreshold {
            stop()
            notice = "Session ended: battery at \(battery.level)%."
        }

        reconcilePower()

        enforceDisplayMode()
    }

    func refreshRemoteAccess() {
        Task.detached(priority: .utility) {
            let vnc = SystemMonitor.isListening(port: 5900)
            let ssh = SystemMonitor.isListening(port: 22)
            let host = SystemMonitor.localHostName()
            await MainActor.run {
                let state = AppState.shared
                state.screenSharingOn = vnc
                state.remoteLoginOn = ssh
                state.hostName = host
            }
        }
        Task { await lid.refresh() }
    }

    // MARK: Launch at login

    private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            notice = "Couldn't update Login Items: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
