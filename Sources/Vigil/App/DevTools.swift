import AppKit
import ServiceManagement
import SwiftUI

/// Developer hooks, triggered by launch arguments:
///   --selftest          exercise keep-awake + virtual display, print results, exit
///                       (VIGIL_SELFTEST_EXPIRY=1 also waits for a 1-minute session to end)
///   --login-item-status print the Launch at Login registration, exit
///   --battery-status    print battery and charge-limit state without changing it, exit
///   --battery-selftest  briefly change the macOS charge limit, restore it, print results, exit
///                       (with the helper installed, also a limit below 80% and a short discharge;
///                       VIGIL_SELFTEST_CRASH=1 kills Vigil while it discharges)
///   --snapshot <dir>    render the menu panel and Battery settings in light and dark mode to PNGs, exit
@MainActor
enum DevTools {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            Task { await selfTest(); exit(0) }
            return true
        }
        if args.contains("--login-item-status") {
            log("login item status: \(SMAppService.mainApp.status.rawValue) (0 notRegistered, 1 enabled, 2 requiresApproval, 3 notFound)")
            log("registered from: \(UserDefaults.standard.string(forKey: "launchAtLogin.registeredPath") ?? "unknown")")
            exit(0)
        }
        if args.contains("--battery-status") {
            Task { await batteryStatus(); exit(0) }
            return true
        }
        if args.contains("--battery-selftest") {
            Task { exit(await batterySelfTest() ? 0 : 1) }
            return true
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            snapshot(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        return false
    }

    private static func log(_ s: String) { FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!) }

    /// The kind of keep-awake assertion this process holds, ignoring other running copies of Vigil.
    private static func ownAssertion() async -> String? {
        let output = await Shell.run("/usr/bin/pmset", ["-g", "assertions"]).output
        let line = output.split(separator: "\n").first {
            $0.contains("pid \(getpid())(") && $0.contains("Vigil keep-awake session")
        }
        return line?.split(separator: " ").first { $0.hasPrefix("PreventUserIdle") }.map(String.init)
    }

    private static func selfTest() async {
        let state = AppState(manageSystemSleep: false)
        func displays() -> Int {
            var n: UInt32 = 0; CGGetOnlineDisplayList(0, nil, &n); return Int(n)
        }
        state.start(minutes: 1)
        log("session active: \(state.isActive), ends: \(state.sessionEnd.map { "\($0)" } ?? "never")")
        log("assertion: \(await ownAssertion() ?? "none") (allow display sleep: \(state.prefs.allowDisplaySleep))")

        // Test the display directly without modifying the closed-lid policy or pmset.
        let before = displays()
        do {
            try state.display.create(preset: state.prefs.displayPreset, hiDPI: true, refreshRate: 60)
            try? await Task.sleep(for: .seconds(2))
            let id = state.display.displayID ?? 0
            let mode = CGDisplayCopyDisplayMode(id)
            log("virtual display id: \(id), displays \(before) -> \(displays())")
            log("mode: \(mode?.width ?? 0)x\(mode?.height ?? 0) pts, \(mode?.pixelWidth ?? 0)x\(mode?.pixelHeight ?? 0) px")
        } catch {
            log(error.localizedDescription)
        }
        state.display.destroy()
        log("display released: \(!state.display.isActive)")

        // On-power-only policy: pause on battery, resume on power.
        let savedOnlyOnPower = state.prefs.onlyOnPower
        state.prefs.onlyOnPower = true
        state.simulatedBattery = .init(level: 80, onBattery: true)
        state.tick()
        log("only on power, on battery: paused \(state.isPausedOnBattery), assertion \(await ownAssertion() ?? "none")")
        state.simulatedBattery = .init(level: 80, onBattery: false)
        state.tick()
        log("only on power, on power: paused \(state.isPausedOnBattery), assertion \(await ownAssertion() ?? "none")")

        // Default: keep awake on battery, end at the low-battery threshold.
        state.prefs.onlyOnPower = false
        state.simulatedBattery = .init(level: 80, onBattery: true)
        state.tick()
        log("battery 80%: active \(state.isActive), assertion \(await ownAssertion() ?? "none")")
        state.simulatedBattery = .init(level: state.prefs.lowBatteryThreshold, onBattery: true)
        state.tick()
        log("battery \(state.prefs.lowBatteryThreshold)%: active \(state.isActive), assertion \(await ownAssertion() ?? "none")")
        state.simulatedBattery = nil
        state.prefs.onlyOnPower = savedOnlyOnPower
        state.start(minutes: 1)

        if ProcessInfo.processInfo.environment["VIGIL_SELFTEST_EXPIRY"] == "1" {
            state.start(minutes: 1)
            try? await Task.sleep(for: .seconds(62))
            log("1-minute session expired: \(!state.isActive), assertion \(await ownAssertion() ?? "none")")
        }

        state.stop()
        log("assertion released: \(await ownAssertion() == nil)")
        log("lid closed: \(SystemMonitor.isLidClosed().map { "\($0)" } ?? "no lid"), battery: \(String(describing: SystemMonitor.battery()))")
    }

    private static func batteryStatus() async {
        log("battery: \(String(describing: SystemMonitor.battery()))")
        log("details: \(String(describing: SystemMonitor.batteryDetails()))")
        do {
            log("charge limit: \(try await ChargeLimitService().read().map { "\($0)" } ?? "not supported")")
        } catch { log("charge limit: \(error.localizedDescription)") }
        log("helper: \(await BatteryHelper.status()), limits below 80%: \(ChargeLimitService.supportsLowLimits)")
    }

    /// Drives the real controller against macOS. Refuses to run beside another copy of Vigil.
    private static func batterySelfTest() async -> Bool {
        let copies = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        guard copies.allSatisfy({ $0.processIdentifier == getpid() }) else { log("Quit Vigil first."); return false }
        let service = ChargeLimitService()
        guard let current = (try? await service.read()) ?? nil else { log("charge limit: not supported"); return false }
        let state = AppState(manageSystemSleep: false)
        let prefs = state.prefs, charging = state.charging
        let saved = (prefs.manageCharging, prefs.chargeLimit)
        // After a crash, the settings to restore are the saved ones.
        let before = charging.previous ?? current
        log("before: \(current), to restore: \(before)")
        var passed = true
        charging.onNotice = { log("notice: \($0)"); passed = false }
        func expect(_ name: String, _ expected: ChargeLimitService.State) async {
            var current: ChargeLimitService.State?
            for _ in 0..<20 {
                state.tick()
                try? await Task.sleep(for: .milliseconds(250))
                current = (try? await service.read()) ?? nil
                if current == expected && !charging.isApplying { break }
            }
            let ok = current == expected
            passed = passed && ok
            log("\(ok ? "ok  " : "FAIL") \(name): \(current.map { "\($0)" } ?? "unreadable")")
        }

        prefs.manageCharging = true
        prefs.chargeLimit = 85
        charging.start()
        await expect("limit 85%", .init(limit: 85, optimized: false))
        charging.setLimit(80)
        await expect("limit 80%", .init(limit: 80, optimized: before.optimized))
        if charging.minimumLimit < 80 {
            charging.setLimit(60)
            await expect("limit 60%", .init(limit: 60, optimized: before.optimized))
        } else { log("skip limit 60%: helper not installed") }
        charging.setLimit(80)
        if SystemMonitor.isOnACPower() {
            charging.setChargingToFull(true)
            await expect("full charge once", .init(limit: 100, optimized: false))
            charging.setChargingToFull(false)
            await expect("full charge cancelled", .init(limit: 80, optimized: before.optimized))
        }
        if charging.canDischarge {
            func check(_ name: String, _ condition: () -> Bool) async {
                var ok = false
                for _ in 0..<40 where !ok {
                    state.tick()
                    ok = condition()
                    if !ok { try? await Task.sleep(for: .milliseconds(250)) }
                }
                passed = passed && ok
                log("\(ok ? "ok  " : "FAIL") \(name)")
            }
            charging.toggleDischarge()
            // macOS can keep reporting adapter power here, so measure it.
            await check("discharge draws nothing from the adapter") { (charging.details?.adapterPower ?? 99) < 2 }
            await check("headless still counts as plugged in") { charging.isDischarging && state.onACPower }
            if ProcessInfo.processInfo.environment["VIGIL_SELFTEST_CRASH"] == "1" {
                log("crashing while discharging")
                kill(getpid(), SIGKILL)
            }
            charging.toggleDischarge()
            var dropped = false
            await check("stopping restores adapter power") {
                dropped = dropped || !state.onACPower
                return !charging.isDischarging && SystemMonitor.isOnACPower()
            }
            await check("no moment on battery for headless") { !dropped }
        } else { log("skip discharge: needs the helper, adapter power, an open lid and more than 80%") }
        charging.setManaged(false)
        await expect("limit off restores macOS", before)
        charging.setManaged(true)
        await expect("limit on again", .init(limit: 80, optimized: before.optimized))
        await charging.shutdown()
        let after = (try? await service.read()) ?? nil
        passed = passed && after == before
        log("\(after == before ? "ok  " : "FAIL") quit restores macOS: \(after.map { "\($0)" } ?? "unreadable")")
        (prefs.manageCharging, prefs.chargeLimit) = saved
        return passed
    }

    private static func snapshot(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let state = AppState(manageSystemSleep: false)
        state.start(minutes: 60)
        state.charging.preview(helper: .installed)
        let manageCharging = state.prefs.manageCharging
        state.prefs.manageCharging = true
        for (name, scheme) in [("light", ColorScheme.light), ("dark", ColorScheme.dark)] {
            NSApp.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let view = MenuPanel()
                .environment(state)
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, scheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
               let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("panel-\(name).png"))
            }
            // Forms use AppKit controls, which ImageRenderer can't draw.
            let host = NSHostingView(rootView: BatteryPane().environment(state).frame(width: 500, height: 720))
            host.frame = NSRect(x: 0, y: 0, width: 500, height: 720)
            let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now.addingTimeInterval(0.3))
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?
                    .write(to: dir.appendingPathComponent("battery-settings-\(name).png"))
            }
        }
        state.prefs.manageCharging = manageCharging
        state.stop()
    }
}
