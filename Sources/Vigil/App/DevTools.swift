import AppKit
import SwiftUI

/// Developer hooks, triggered by launch arguments:
///   --selftest          exercise keep-awake + virtual display, print results, exit
///   --snapshot <dir>    render the menu panel in light and dark mode to PNGs, exit
@MainActor
enum DevTools {
    static func runIfRequested() -> Bool {
        let args = CommandLine.arguments
        if args.contains("--selftest") {
            Task { await selfTest(); exit(0) }
            return true
        }
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            snapshot(to: URL(fileURLWithPath: args[i + 1]))
            exit(0)
        }
        return false
    }

    private static func log(_ s: String) { FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!) }

    private static func selfTest() async {
        let state = AppState(manageSystemSleep: false)
        func displays() -> Int {
            var n: UInt32 = 0; CGGetOnlineDisplayList(0, nil, &n); return Int(n)
        }
        state.start(minutes: 1)
        let assertions = await Shell.run("/usr/bin/pmset", ["-g", "assertions"])
        log("session active: \(state.isActive), ends: \(state.sessionEnd.map { "\($0)" } ?? "never")")
        log("pmset lists Vigil assertion: \(assertions.output.contains("Vigil keep-awake session"))")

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
        let onBattery = await Shell.run("/usr/bin/pmset", ["-g", "assertions"])
        log("on battery: paused \(state.isPausedOnBattery), assertion held \(onBattery.output.contains("Vigil keep-awake session"))")
        state.simulatedBattery = .init(level: 80, onBattery: false)
        state.tick()
        let onPower = await Shell.run("/usr/bin/pmset", ["-g", "assertions"])
        log("on power: paused \(state.isPausedOnBattery), assertion held \(onPower.output.contains("Vigil keep-awake session"))")
        state.simulatedBattery = nil
        state.prefs.onlyOnPower = savedOnlyOnPower

        state.stop()
        let after = await Shell.run("/usr/bin/pmset", ["-g", "assertions"])
        log("assertion released: \(!after.output.contains("Vigil keep-awake session"))")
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
