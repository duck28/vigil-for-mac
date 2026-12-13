import Foundation
import Observation

/// User settings, persisted to UserDefaults.
@MainActor @Observable
final class Preferences {
    private static let d = UserDefaults.standard

    private static func value<T>(_ key: String, _ fallback: T) -> T {
        d.object(forKey: key) as? T ?? fallback
    }

    // Session
    /// Minutes; 0 means indefinitely.
    var defaultMinutes: Int = value("defaultMinutes", 0) { didSet { Self.d.set(defaultMinutes, forKey: "defaultMinutes") } }
    var allowDisplaySleep: Bool = value("allowDisplaySleep", false) { didSet { Self.d.set(allowDisplaySleep, forKey: "allowDisplaySleep") } }
    var checkForUpdates: Bool = value("checkForUpdates", true) { didSet { Self.d.set(checkForUpdates, forKey: "checkForUpdates") } }
    var startSessionAtLaunch: Bool = value("startSessionAtLaunch", false) { didSet { Self.d.set(startSessionAtLaunch, forKey: "startSessionAtLaunch") } }

    // Battery
    /// Only keep the Mac awake while it's on a power adapter; pause on battery.
    var onlyOnPower: Bool = value("onlyOnPower", true) { didSet { Self.d.set(onlyOnPower, forKey: "onlyOnPower") } }
    var endOnLowBattery: Bool = value("endOnLowBattery", true) { didSet { Self.d.set(endOnLowBattery, forKey: "endOnLowBattery") } }
    var lowBatteryThreshold: Int = value("lowBatteryThreshold", 15) { didSet { Self.d.set(lowBatteryThreshold, forKey: "lowBatteryThreshold") } }

    // Closed-lid mode
    var closedLidEnabled: Bool = value("closedLidEnabled", false) { didSet { Self.d.set(closedLidEnabled, forKey: "closedLidEnabled") } }

    // Virtual display
    var displayPresetID: String = value("displayPresetID", DisplayPreset.default.id) { didSet { Self.d.set(displayPresetID, forKey: "displayPresetID") } }
    var displayHiDPI: Bool = value("displayHiDPI", false) { didSet { Self.d.set(displayHiDPI, forKey: "displayHiDPI") } }
    var displayRefreshRate: Int = value("displayRefreshRate", 60) { didSet { Self.d.set(displayRefreshRate, forKey: "displayRefreshRate") } }
    var displayMode: VirtualDisplayMode = VirtualDisplayMode(rawValue: value("displayMode", "")) ?? .automatic {
        didSet { Self.d.set(displayMode.rawValue, forKey: "displayMode") }
    }

    var displayPreset: DisplayPreset {
        DisplayPreset.all.first { $0.id == displayPresetID } ?? .default
    }
}

enum VirtualDisplayMode: String, CaseIterable, Identifiable {
    /// Never connected.
    case off
    /// Connected only while the Mac is headless: lid closed (or no lid) and no other display attached.
    case automatic
    /// Always connected while Vigil runs.
    case always

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .automatic: "Automatic"
        case .always: "Always On"
        }
    }

    var detail: String {
        switch self {
        case .off: "Never connect a virtual display."
        case .automatic: "Only when the lid is closed and no other display is connected."
        case .always: "Keep it connected, even next to other displays."
        }
    }
}

struct DisplayPreset: Identifiable, Hashable {
    let id: String
    let width: Int
    let height: Int
    let note: String

    var label: String { "\(width) × \(height)" }

    static let all: [DisplayPreset] = [
        .init(id: "1280x800", width: 1280, height: 800, note: "16:10 · light"),
        .init(id: "1440x900", width: 1440, height: 900, note: "16:10"),
        .init(id: "1680x1050", width: 1680, height: 1050, note: "16:10"),
        .init(id: "1920x1080", width: 1920, height: 1080, note: "Full HD"),
        .init(id: "1920x1200", width: 1920, height: 1200, note: "16:10"),
        .init(id: "2560x1440", width: 2560, height: 1440, note: "QHD"),
        .init(id: "2560x1600", width: 2560, height: 1600, note: "16:10"),
        .init(id: "3840x2160", width: 3840, height: 2160, note: "4K"),
    ]
    static let `default` = all[3]
}
