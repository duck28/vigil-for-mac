import AppKit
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

    var hasLid: Bool { lidClosed != nil }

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
        tick()
        refreshRemoteAccess()
    }

    func prepareForTermination() async {
        assertion = nil
        display.destroy()
        if prefs.closedLidEnabled { await lid.setSleepDisabled(false) }
    }

    // MARK: Session

    /// Starts (or restarts) a session. `minutes == 0` means indefinitely.
    func start(minutes: Int) {
        guard acquireAssertion() else {
            notice = "macOS refused the keep-awake request."
            return
        }
        isActive = true
        sessionStart = .now
        sessionMinutes = minutes
        sessionEnd = minutes > 0 ? Date.now.addingTimeInterval(TimeInterval(minutes * 60)) : nil
        scheduleExpiry()
        if prefs.closedLidEnabled { applyClosedLid(true) }
    }

    func stop() {
        assertion = nil
        expiryTimer?.invalidate()
        expiryTimer = nil
        isActive = false
        sessionStart = nil
        sessionEnd = nil
        sessionMinutes = nil
        if prefs.closedLidEnabled { applyClosedLid(false) }
    }

    func toggle() {
        isActive ? stop() : start(minutes: prefs.defaultMinutes)
    }

    /// Re-applies the assertion type after the display-sleep preference changes.
    func displaySleepPreferenceChanged() {
        if isActive { _ = acquireAssertion() }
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
        } else if isActive {
            applyClosedLid(enabled)
        }
    }

    private func applyClosedLid(_ disabled: Bool) {
        Task {
            switch await lid.setSleepDisabled(disabled) {
            case nil:
                break
            case .cancelled:
                if disabled { prefs.closedLidEnabled = false }
            case .failed(let message):
                if disabled { prefs.closedLidEnabled = false }
                notice = message.isEmpty ? "Couldn't change closed-lid mode." : message
            }
        }
    }

    // MARK: Virtual display

    func setVirtualDisplay(_ on: Bool) {
        if on { createDisplay(automatic: false) } else { display.destroy() }
    }

    /// Recreates a running display after resolution settings change.
    func displaySettingsChanged() {
        if display.isActive { createDisplay(automatic: display.createdAutomatically) }
    }

    private func createDisplay(automatic: Bool) {
        do {
            try display.create(preset: prefs.displayPreset, hiDPI: prefs.displayHiDPI,
                               refreshRate: prefs.displayRefreshRate, automatic: automatic)
        } catch {
            notice = error.localizedDescription
        }
    }

    // MARK: Monitoring

    private func tick() {
        battery = SystemMonitor.battery()
        lidClosed = SystemMonitor.isLidClosed()

        if let end = sessionEnd, Date.now >= end { stop() }

        if isActive, prefs.endOnLowBattery, let battery, battery.onBattery,
           battery.level <= prefs.lowBatteryThreshold {
            stop()
            notice = "Session ended: battery at \(battery.level)%."
        }

        // Lid-close automation for the virtual display.
        if prefs.displayAutoOnLidClose, let closed = lidClosed {
            if closed && !display.isActive {
                let ownID: Set<CGDirectDisplayID> = display.displayID.map { [$0] } ?? []
                let hasExternal = SystemMonitor.externalDisplayCount(excluding: ownID) > 0
                if !(prefs.displayAutoOnlyWithoutExternal && hasExternal) {
                    createDisplay(automatic: true)
                }
            } else if !closed && display.createdAutomatically {
                display.destroy()
            }
        }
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
