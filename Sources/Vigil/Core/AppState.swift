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
    private let clamshellDisplay = ClamshellDisplayController()
    let updates = UpdateChecker()
    let charging: BatteryController
    private let manageSystemSleep: Bool

    init(manageSystemSleep: Bool = true) {
        self.manageSystemSleep = manageSystemSleep
        charging = BatteryController(prefs: prefs)
    }

    // Session
    private(set) var isActive = false
    private(set) var sessionStart: Date?
    private(set) var sessionEnd: Date?
    /// Duration the running session was started with; 0 = indefinitely.
    private(set) var sessionMinutes: Int?

    // Environment
    private(set) var battery: SystemMonitor.Battery?
    private(set) var lidClosed: Bool?
    private(set) var onACPower = false
    private(set) var hasExternalDisplay = false
    private(set) var screenSharingOn = false
    private(set) var remoteLoginOn = false
    private(set) var hostName: String?

    /// Short message shown in the menu panel.
    var notice: String?

    @ObservationIgnored private var assertion: PowerAssertion?
    @ObservationIgnored private var expiryTimer: Timer?
    @ObservationIgnored private var monitorTimer: Timer?
    @ObservationIgnored private var displayCreateFailed = false

    @ObservationIgnored private var lidOperation: Task<Void, Never>?
    @ObservationIgnored private var nextLidAttempt = Date.distantPast
    @ObservationIgnored private var recovering = false
    @ObservationIgnored private var terminating = false
    @ObservationIgnored private var sleepRequested = false
    @ObservationIgnored private var sleepAfterHeadlessSession = false
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var screenObserver: NSObjectProtocol?
    @ObservationIgnored private var powerSource: CFRunLoopSource?
    /// Test hook: overrides the real battery reading.
    @ObservationIgnored var simulatedBattery: SystemMonitor.Battery?

    var hasLid: Bool { lidClosed != nil }

    /// A session is running but on hold because the Mac is on battery.
    var isPausedOnBattery: Bool {
        isActive && !onACPower && (prefs.onlyOnPower || lidClosed == true)
    }

    /// The Mac is actually being kept awake right now, by a session or by headless mode.
    var isHolding: Bool { policy.shouldHoldAwake || isHeadlessArmed }

    /// Headless mode has disabled lid sleep, so closing the lid keeps the Mac running.
    var isHeadlessArmed: Bool { policy.shouldDisableSleep && lid.sleepDisabled }

    private var policy: SleepPolicy {
        SleepPolicy(sessionActive: isActive && !terminating, onACPower: onACPower,
                    lidClosed: lidClosed, hasExternalDisplay: hasExternalDisplay,
                    onlyOnPower: prefs.onlyOnPower,
                    headlessEnabled: prefs.displayMode == .automatic && !terminating)
    }

    // MARK: Lifecycle

    func launch() {
        charging.onNotice = { [weak self] in self?.notice = $0 }
        charging.onAdapterChange = { [weak self] in self?.tick() }
        charging.start()
        display.onTermination = { [weak self] in
            self?.clamshellDisplay.restore()
            self?.tick()
        }
        recovering = true
        Task {
            let recovery = await lid.setSleepDisabled(false)
            recovering = false
            guard !terminating else { return }
            if let recovery {
                reportLidFailure(recovery)
                nextLidAttempt = .now.addingTimeInterval(10)
            }
            if prefs.startSessionAtLaunch && recovery == nil { start(minutes: prefs.defaultMinutes) }
            tick()
        }
        let timer = Timer(timeInterval: 2, repeats: true) { _ in
            Task { @MainActor in AppState.shared.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        monitorTimer = timer
        powerSource = IOPSNotificationCreateRunLoopSource({ _ in
            Task { @MainActor in AppState.shared.tick() }
        }, nil)?.takeRetainedValue()
        if let powerSource { CFRunLoopAddSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                await AppState.shared.lid.refresh()
                AppState.shared.tick()
            }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in AppState.shared.tick() }
        }
        tick()
        refreshRemoteAccess()
        repairLaunchAtLogin()
        updates.startAutomaticChecks(enabled: prefs.checkForUpdates)
    }

    func prepareForTermination() async -> Bool {
        let wasControllingLidSleep = lid.ownsDisableSleep || display.isActive
        terminating = true
        stop()
        await lidOperation?.value
        if lid.ownsDisableSleep, let failure = await lid.setSleepDisabled(false, allowRestorePrompt: true) {
            reportLidFailure(failure)
            terminating = false
            return false
        }
        await charging.shutdown()
        monitorTimer?.invalidate()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        readEnvironment()
        if wasControllingLidSleep && lidClosed == true && (!onACPower || !hasExternalDisplay) {
            _ = await Shell.run("/usr/bin/pmset", ["sleepnow"])
        }
        return true
    }

    // MARK: Session

    /// Starts (or restarts) a session. `minutes == 0` means indefinitely.
    func start(minutes: Int) {
        readEnvironment()
        isActive = true
        sleepRequested = false
        nextLidAttempt = .distantPast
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

    func displaySleepPreferenceChanged() { reconcilePower() }

    func powerPreferenceChanged() { tick() }

    func lidHelperChanged() {
        nextLidAttempt = .distantPast
        tick()
    }

    private func reconcilePower() {
        let current = policy
        if !current.shouldConnectVirtualDisplay || !lid.sleepDisabled || recovering {
            disconnectVirtualDisplay()
            displayCreateFailed = false
        } else {
            if !display.isActive && !displayCreateFailed { createDisplay() }
            if !clamshellDisplay.reconcile(virtualDisplayID: display.displayID) {
                notice = "macOS could not switch to the virtual display alone."
            }
        }

        if current.shouldHoldAwake {
            // Honor display-sleep settings in clamshell without holding a display assertion.
            let kind: PowerAssertion.Kind = prefs.allowDisplaySleep || lidClosed == true ? .system : .display
            if assertion?.kind != kind {
                assertion = PowerAssertion(kind, reason: "Vigil keep-awake session")
                if assertion == nil { notice = "macOS refused the keep-awake request." }
            }
        } else {
            assertion = nil
        }

        guard manageSystemSleep, !recovering, !terminating, lidOperation == nil, !lid.isBusy else { return }
        let disable = current.shouldDisableSleep
        if disable { sleepAfterHeadlessSession = false }
        if !disable && lid.ownsDisableSleep && lidClosed == true && !hasExternalDisplay {
            sleepAfterHeadlessSession = true
        }
        if disable ? !lid.sleepDisabled : lid.ownsDisableSleep {
            guard .now >= nextLidAttempt else { return }
            lidOperation = Task {
                let failure = await lid.setSleepDisabled(disable) {
                    readEnvironment()
                    return policy.shouldDisableSleep
                }
                lidOperation = nil
                nextLidAttempt = failure == nil ? .distantPast : .now.addingTimeInterval(10)
                if let failure { reportLidFailure(failure) }
                tick()
            }
            return
        }

        // Releasing the global override after lid closure may not replay the lid event.
        let closedOnBattery = isActive && !onACPower && lidClosed == true
        if lidClosed != true || (onACPower && !sleepAfterHeadlessSession) { sleepRequested = false }
        if lidClosed != true || hasExternalDisplay { sleepAfterHeadlessSession = false }
        guard !lid.sleepDisabled, !sleepRequested, !disable, lidClosed == true,
              closedOnBattery || sleepAfterHeadlessSession else { return }
        sleepRequested = true
        sleepAfterHeadlessSession = false
        lidOperation = Task {
            readEnvironment()
            let shouldSleep = !onACPower || (!closedOnBattery && !hasExternalDisplay)
            if !terminating && lidClosed == true && !policy.shouldDisableSleep && shouldSleep {
                let result = await Shell.run("/usr/bin/pmset", ["sleepnow"])
                if !result.succeeded { notice = "macOS didn't accept the sleep request." }
            } else {
                sleepRequested = false
            }
            lidOperation = nil
            tick()
        }
    }

    private func reportLidFailure(_ failure: ClosedLidController.Failure) {
        switch failure {
        case .cancelled: notice = "Vigil still needs permission to restore normal sleep."
        case .failed(let message): notice = message
        }
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        guard let end = sessionEnd else { return }
        let timer = Timer(fire: end, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    // MARK: Headless mode (virtual display)

    func setDisplayMode(_ mode: VirtualDisplayMode) {
        prefs.displayMode = mode
        displayCreateFailed = false
        nextLidAttempt = .distantPast
        tick()
    }

    /// Recreates a running display after resolution settings change.
    func displaySettingsChanged() {
        disconnectVirtualDisplay()
        displayCreateFailed = false
        tick()
    }

    private func disconnectVirtualDisplay() {
        if !clamshellDisplay.restore() {
            notice = "Vigil could not restore the built-in display. Quit Vigil to reset its display configuration."
        }
        display.destroy()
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

    private func readEnvironment() {
        battery = simulatedBattery ?? SystemMonitor.battery()
        let adapterPower = simulatedBattery.map { !$0.onBattery } ?? SystemMonitor.isOnACPower()
        // A discharge that Vigil started isn't the same as unplugging.
        onACPower = adapterPower || charging.countsAsPluggedIn
        lidClosed = SystemMonitor.isLidClosed()
        charging.update(level: battery?.level, onAdapterPower: adapterPower, lidClosed: lidClosed == true)
        let own: Set<CGDirectDisplayID> = display.displayID.map { [$0] } ?? []
        hasExternalDisplay = SystemMonitor.externalDisplayCount(excluding: own) > 0
    }

    func tick() {
        readEnvironment()

        if let end = sessionEnd, Date.now >= end { stop() }

        if isActive, !onACPower, !prefs.onlyOnPower, prefs.endOnLowBattery, let battery,
           battery.level <= prefs.lowBatteryThreshold {
            stop()
            notice = "Session ended: battery at \(battery.level)%."
        }

        reconcilePower()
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

    private static let loginItemPathKey = "launchAtLogin.registeredPath"

    /// Only installed copies may own the login item, so a build run from a
    /// source folder can't make the next login start an outdated Vigil.
    private var isInstalledCopy: Bool {
        let path = Bundle.main.bundlePath
        return path.hasPrefix("/Applications/") || path.hasPrefix(NSHomeDirectory() + "/Applications/")
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            UserDefaults.standard.set(enabled ? Bundle.main.bundlePath : nil, forKey: Self.loginItemPathKey)
        } catch {
            notice = "Couldn't update Login Items: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// The login item keeps the path it was registered from. Re-register when
    /// this installed copy isn't the one recorded, e.g. after a move or reinstall.
    private func repairLaunchAtLogin() {
        let service = SMAppService.mainApp
        let path = Bundle.main.bundlePath
        let recorded = UserDefaults.standard.string(forKey: Self.loginItemPathKey)
        // A copy at another path sees the login item as notFound; the recorded path says it was on.
        let wasEnabled = service.status == .enabled || (service.status == .notFound && recorded != nil)
        guard wasEnabled, isInstalledCopy, recorded != path else { return }
        do {
            try? service.unregister()
            try service.register()
            UserDefaults.standard.set(path, forKey: Self.loginItemPathKey)
        } catch {
            notice = "Couldn't update Login Items: \(error.localizedDescription)"
        }
        launchAtLogin = service.status == .enabled
    }
}
