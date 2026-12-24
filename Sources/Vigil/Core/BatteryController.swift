import BatteryPrivate
import Foundation
import Observation

/// Manages charging: the charge limit, one-time full charges, discharging and heat protection.
///
/// macOS enforces the limit itself, so it also holds while the Mac sleeps. Vigil remembers the
/// charging settings it found and restores them when it quits or stops managing charging.
@MainActor @Observable
final class BatteryController {
    private let prefs: Preferences
    private let service = ChargeLimitService()

    private(set) var level: Int?
    private(set) var details: SystemMonitor.BatteryDetails?
    private(set) var onAdapterPower = false
    private(set) var lidClosed = false

    /// `nil` until macOS has been asked.
    private(set) var isSupported: Bool?
    private(set) var helper = BatteryHelper.Status.missing
    private(set) var isHelperBusy = false
    private(set) var isApplying = false
    private(set) var isChargingToFull = false
    private(set) var heatHold: Int?
    /// Level a running discharge stops at.
    private(set) var dischargeTarget: Int?

    @ObservationIgnored var onNotice: (String) -> Void = { _ in }
    @ObservationIgnored var onAdapterChange: () -> Void = {}

    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var adapterHold = AdapterHold()
    @ObservationIgnored private var applied: ChargeLimitService.State?
    @ObservationIgnored private var applyTask: Task<Void, Never>?
    @ObservationIgnored private var checkTask: Task<Void, Never>?
    @ObservationIgnored private var nextAttempt = Date.distantPast
    @ObservationIgnored private var nextCheck = Date.distantPast
    @ObservationIgnored private var mismatches = 0
    @ObservationIgnored private var fullChargeStarted = Date.distantPast
    @ObservationIgnored private var dischargeInput: Pipe?
    @ObservationIgnored private var dischargeTask: Task<Void, Never>?

    init(prefs: Preferences) { self.prefs = prefs }

    // MARK: Derived state

    /// Lowest limit this Mac can use right now.
    var minimumLimit: Int { helper == .installed && ChargeLimitService.supportsLowLimits ? 50 : 80 }
    var isDischarging: Bool { dischargeTarget != nil }
    var countsAsPluggedIn: Bool { adapterHold.countsAsPluggedIn(now: .now) }
    var isManaging: Bool { isSupported == true && prefs.manageCharging }

    var canChargeToFull: Bool {
        isManaging && onAdapterPower && prefs.chargeLimit < 100 && (level ?? 100) < 100
    }

    var canDischarge: Bool {
        isManaging && helper == .installed && onAdapterPower && !lidClosed && (level ?? 0) > prefs.chargeLimit
    }

    private var policy: ChargePolicy {
        ChargePolicy(managed: isManaging, limit: max(prefs.chargeLimit, minimumLimit),
                     chargingToFull: isChargingToFull, heatHold: heatHold)
    }

    // MARK: Saved macOS settings

    private static let previousLimitKey = "charging.previousLimit"
    private static let previousOptimizedKey = "charging.previousOptimized"
    private static let ownsAdapterKey = "charging.ownsAdapter"

    /// What macOS used before Vigil changed it. Saved, so a relaunch after a crash can restore it.
    private(set) var previous: ChargeLimitService.State? {
        get {
            let d = UserDefaults.standard
            guard let limit = d.object(forKey: Self.previousLimitKey) as? Int else { return nil }
            return .init(limit: limit, optimized: d.bool(forKey: Self.previousOptimizedKey))
        }
        set {
            let d = UserDefaults.standard
            d.set(newValue?.limit, forKey: Self.previousLimitKey)
            d.set(newValue?.optimized, forKey: Self.previousOptimizedKey)
            d.synchronize()
        }
    }

    // MARK: Lifecycle

    func start() {
        Task {
            helper = await BatteryHelper.status()
            await recoverAdapter()
            isSupported = ((try? await service.read()) ?? nil) != nil
            isRunning = true
            reconcile()
        }
    }

    /// Restores adapter power and the charging settings macOS had before.
    func shutdown() async {
        guard isRunning else { return }
        isRunning = false
        await stopDischarge()
        checkTask?.cancel()
        await applyTask?.value
        if let previous, (try? await service.apply(previous)) != nil { self.previous = nil }
    }

    /// Called on every monitoring tick.
    func update(level: Int?, onAdapterPower: Bool, lidClosed: Bool) {
        if self.level != level { self.level = level }
        if self.onAdapterPower != onAdapterPower { self.onAdapterPower = onAdapterPower }
        if self.lidClosed != lidClosed { self.lidClosed = lidClosed }
        let details = SystemMonitor.batteryDetails()
        if self.details != details { self.details = details }
        guard isRunning else { return }

        if isChargingToFull, !countsAsPluggedIn,
           !onAdapterPower || Date.now.timeIntervalSince(fullChargeStarted) > 24 * 3600 {
            isChargingToFull = false
        }
        // The helper also watches the lid; this covers a missed check.
        if isDischarging && (lidClosed || !isManaging) { dischargeInput?.closeWriting() }

        let hold = ChargePolicy.heatHold(
            current: heatHold, enabled: isManaging && prefs.heatProtection && helper == .installed && ChargeLimitService.supportsLowLimits,
            temperature: details?.temperature, threshold: Double(prefs.heatThreshold),
            level: level ?? 0, isCharging: details?.isCharging ?? false)
        if hold != heatHold { heatHold = hold }
        reconcile()
    }

    // MARK: Actions

    func settingsChanged() {
        nextAttempt = .distantPast
        if !prefs.manageCharging { isChargingToFull = false }
        reconcile()
    }

    func setManaged(_ on: Bool) {
        prefs.manageCharging = on
        settingsChanged()
    }

    func setLimit(_ limit: Int) {
        prefs.chargeLimit = min(100, max(minimumLimit, limit))
        isChargingToFull = false
        if isDischarging { Task { await stopDischarge() } }
        settingsChanged()
    }

    /// Charges to 100% and stays there until the Mac is unplugged, for 24 hours at most.
    func setChargingToFull(_ on: Bool) {
        isChargingToFull = on
        fullChargeStarted = .now
        if on && isDischarging { Task { await stopDischarge() } }
        settingsChanged()
    }

    func toggleDischarge() {
        if isDischarging { Task { await stopDischarge() } } else { startDischarge() }
    }

    // MARK: Charge limit

    private func reconcile() {
        guard isRunning, isSupported == true, applyTask == nil, .now >= nextAttempt else { return }
        if let target = policy.target {
            if applied?.limit != target { apply(target) } else { checkForOutsideChange() }
        } else if previous != nil {
            stopManaging()
        }
    }

    private func apply(_ target: Int) {
        isApplying = true
        applyTask = Task {
            do {
                if previous == nil { previous = try await service.read() }
                let optimized = (previous?.optimized ?? false) && !ChargePolicy.needsOptimizedChargingOff(target: target)
                let state = ChargeLimitService.State(limit: target, optimized: optimized)
                try await service.apply(state)
                applied = state
            } catch { retryLater(error) }
            finishApplying()
        }
    }

    private func stopManaging() {
        guard let previous else { return }
        isApplying = true
        applyTask = Task {
            do {
                try await service.apply(previous)
                self.previous = nil
                applied = nil
            } catch { retryLater(error) }
            finishApplying()
        }
    }

    private func retryLater(_ error: Error) {
        applied = nil
        nextAttempt = .now.addingTimeInterval(60)
        onNotice((error as? ChargeLimitService.Failure)?.message ?? "Charge limit: \(error.localizedDescription)")
    }

    private func finishApplying() {
        applyTask = nil
        isApplying = false
        mismatches = 0
        nextCheck = .now.addingTimeInterval(30)
        reconcile()
    }

    /// A limit someone set in System Settings wins: Vigil stops managing charging.
    private func checkForOutsideChange() {
        guard checkTask == nil, .now >= nextCheck else { return }
        nextCheck = .now.addingTimeInterval(30)
        checkTask = Task {
            let current = (try? await service.read()) ?? nil
            checkTask = nil
            guard isRunning, applyTask == nil, let current, let applied else { return }
            // macOS can lift a limit by itself for a while, so only a different limit counts.
            mismatches = current.limit != applied.limit && current.limit < 100 ? mismatches + 1 : 0
            guard mismatches >= 2 else { return }
            mismatches = 0
            prefs.manageCharging = false
            isChargingToFull = false
            previous = .init(limit: current.limit, optimized: previous?.optimized ?? current.optimized)
            onNotice("The charge limit was changed to \(current.limit)% outside Vigil, so Vigil stopped managing it.")
            reconcile()
        }
    }

    // MARK: Discharge

    private func startDischarge() {
        guard canDischarge, dischargeTask == nil else { return }
        let target = max(prefs.chargeLimit, 50)
        isChargingToFull = false
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        process.arguments = ["-n", BatteryHelper.path, "discharge", String(target)]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        // Set before power drops, so headless mode never sees an unplugged Mac.
        UserDefaults.standard.set(true, forKey: Self.ownsAdapterKey)
        adapterHold = AdapterHold(isDischarging: true)
        dischargeTarget = target
        dischargeInput = input
        dischargeTask = Task {
            let result = await withCheckedContinuation { (continuation: CheckedContinuation<Shell.Result, Never>) in
                process.terminationHandler = { p in
                    let o = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    let e = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    continuation.resume(returning: .init(status: p.terminationStatus, output: o, error: e))
                }
                do { try process.run() } catch {
                    continuation.resume(returning: .init(status: -1, output: "", error: error.localizedDescription))
                }
            }
            adapterHold = AdapterHold(endedAt: .now)
            dischargeTarget = nil
            dischargeInput = nil
            dischargeTask = nil
            if !result.succeeded {
                onNotice(BatteryHelper.message(for: result, fallback: "Vigil couldn't discharge the battery."))
            } else if result.output.contains("ended lid") {
                onNotice("Discharging stopped because the lid closed.")
            }
            await recoverAdapter()
            onAdapterChange()
        }
        onAdapterChange()
    }

    private func stopDischarge() async {
        dischargeInput?.closeWriting()
        await dischargeTask?.value
    }

    /// Makes sure adapter power is back after a discharge, including one cut short by a crash.
    private func recoverAdapter() async {
        guard UserDefaults.standard.bool(forKey: Self.ownsAdapterKey) else { return }
        var state: UInt8 = 0
        if VGLSMCReadByte("CHIE", &state), state != 0 {
            let result = await BatteryHelper.run("adapter-on")
            guard result.succeeded else {
                onNotice("Adapter power is still off. Reinstall the battery helper in Settings → Battery, or restart your Mac.")
                return
            }
        }
        UserDefaults.standard.set(false, forKey: Self.ownsAdapterKey)
    }

    // MARK: Helper

    func refreshHelper() async { helper = await BatteryHelper.status() }

    func installHelper() async -> ClosedLidController.Failure? {
        await changeHelper { await BatteryHelper.install() }
    }

    func removeHelper() async -> ClosedLidController.Failure? {
        await stopDischarge()
        // Without the helper, macOS only accepts 80% and up.
        if prefs.chargeLimit < 80 { setLimit(80) }
        heatHold = nil
        reconcile()
        await applyTask?.value
        return await changeHelper { await BatteryHelper.remove() }
    }

    private func changeHelper(_ change: () async -> ClosedLidController.Failure?) async -> ClosedLidController.Failure? {
        guard !isHelperBusy else { return .failed("Vigil is already updating the battery helper.") }
        isHelperBusy = true
        defer { isHelperBusy = false }
        let failure = await change()
        helper = await BatteryHelper.status()
        settingsChanged()
        return failure
    }

    // MARK: Status

    var statusText: String {
        guard let level else { return "No battery" }
        if let dischargeTarget { return "Discharging to \(dischargeTarget)%" }
        if !onAdapterPower { return countsAsPluggedIn ? "Reconnecting power…" : "On battery" }
        if let heatHold, level >= heatHold { return "Charging paused · battery is warm" }
        if details?.isCharging == true {
            if isChargingToFull { return "Charging to 100% once" }
            return isManaging ? "Charging to \(prefs.chargeLimit)%" : "Charging"
        }
        if isChargingToFull { return level >= 100 ? "Full · limit returns when unplugged" : "Waiting for macOS to charge" }
        if isManaging && level > prefs.chargeLimit {
            // macOS stops drawing from the adapter by itself above the limit.
            return (details?.adapterPower ?? .infinity) < 2 ? "On battery until \(prefs.chargeLimit)%" : "Above the \(prefs.chargeLimit)% limit"
        }
        if isManaging && level >= prefs.chargeLimit - 1 { return "Holding at \(level)%" }
        return level >= 100 ? "Fully charged" : "Not charging"
    }

    /// Fills in state for the panel snapshots without touching the system.
    func preview(helper: BatteryHelper.Status) {
        isSupported = true
        self.helper = helper
    }
}

private extension Pipe {
    /// The helper restores adapter power when this end closes.
    func closeWriting() { try? fileHandleForWriting.close() }
}
