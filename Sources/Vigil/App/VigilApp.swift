import SwiftUI

@main
struct VigilApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuPanel()
                .environment(state)
        } label: {
            Image(systemName: state.isHolding ? "cup.and.heat.waves.fill" : "cup.and.saucer")
                .accessibilityLabel(state.isHolding ? "Vigil: awake" : state.isPausedOnBattery ? "Vigil: paused on battery" : "Vigil")
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView()
                .environment(state)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if DevTools.runIfRequested() { return }
        AppState.shared.launch()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task { @MainActor in
            let ready = await AppState.shared.prepareForTermination()
            sender.reply(toApplicationShouldTerminate: ready)
        }
        return .terminateLater
    }
}
