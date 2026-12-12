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
    var startSessionAtLaunch: Bool = value("startSessionAtLaunch", false) { didSet { Self.d.set(startSessionAtLaunch, forKey: "startSessionAtLaunch") } }

    // Battery
    var endOnLowBattery: Bool = value("endOnLowBattery", true) { didSet { Self.d.set(endOnLowBattery, forKey: "endOnLowBattery") } }
    var lowBatteryThreshold: Int = value("lowBatteryThreshold", 15) { didSet { Self.d.set(lowBatteryThreshold, forKey: "lowBatteryThreshold") } }

    // Closed-lid mode
    var closedLidEnabled: Bool = value("closedLidEnabled", false) { didSet { Self.d.set(closedLidEnabled, forKey: "closedLidEnabled") } }

    // Virtual display
    var displayPresetID: String = value("displayPresetID", DisplayPreset.default.id) { didSet { Self.d.set(displayPresetID, forKey: "displayPresetID") } }
    var displayHiDPI: Bool = value("displayHiDPI", false) { didSet { Self.d.set(displayHiDPI, forKey: "displayHiDPI") } }
    var displayRefreshRate: Int = value("displayRefreshRate", 60) { didSet { Self.d.set(displayRefreshRate, forKey: "displayRefreshRate") } }
    var displayAutoOnLidClose: Bool = value("displayAutoOnLidClose", true) { didSet { Self.d.set(displayAutoOnLidClose, forKey: "displayAutoOnLidClose") } }
    var displayAutoOnlyWithoutExternal: Bool = value("displayAutoOnlyWithoutExternal", true) { didSet { Self.d.set(displayAutoOnlyWithoutExternal, forKey: "displayAutoOnlyWithoutExternal") } }

    var displayPreset: DisplayPreset {
        DisplayPreset.all.first { $0.id == displayPresetID } ?? .default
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
