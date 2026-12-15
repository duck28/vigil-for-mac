import AppKit
import ServiceManagement
import SwiftUI

/// Developer hooks, triggered by launch arguments:
///   --selftest          exercise keep-awake + virtual display, print results, exit
///                       (VIGIL_SELFTEST_EXPIRY=1 also waits for a 1-minute session to end)
///   --login-item-status print the Launch at Login registration, exit
///   --snapshot <dir>    render the menu panel in light and dark mode to PNGs, exit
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

    private static func snapshot(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let state = AppState(manageSystemSleep: false)
        state.start(minutes: 60)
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
        }
        state.stop()
    }
}
