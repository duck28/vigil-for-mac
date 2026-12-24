import Foundation
import Observation

/// User settings, persisted to UserDefaults.
@MainActor @Observable
final class Preferences {
    private static let d = UserDefaults.standard

    /// Bump when a release changes defaults that existing users should receive once.
    static let defaultsVersion = 3
    private static let migrated: Void = migrate(d)

    private static func value<T>(_ key: String, _ fallback: T) -> T {
        _ = migrated
        return d.object(forKey: key) as? T ?? fallback
    }

    /// Moves saved settings to the current defaults once per defaults version.
    /// Version 2: the display stays on during sessions, which also run on battery.
    /// Version 3: headless mode replaces the separate closed-lid setting.
    static func migrate(_ defaults: UserDefaults) {
        let saved = defaults.integer(forKey: "defaultsVersion")
        guard saved < defaultsVersion else { return }
        if saved < 2 {
            defaults.set(false, forKey: "allowDisplaySleep")
            defaults.set(false, forKey: "onlyOnPower")
        }
        defaults.removeObject(forKey: "closedLidEnabled")
        defaults.set(defaultsVersion, forKey: "defaultsVersion")
    }

    // Session
    /// Minutes; 0 means indefinitely.
    var defaultMinutes: Int = value("defaultMinutes", 0) { didSet { Self.d.set(defaultMinutes, forKey: "defaultMinutes") } }
    var allowDisplaySleep: Bool = value("allowDisplaySleep", false) { didSet { Self.d.set(allowDisplaySleep, forKey: "allowDisplaySleep") } }
    var checkForUpdates: Bool = value("checkForUpdates", true) { didSet { Self.d.set(checkForUpdates, forKey: "checkForUpdates") } }
    var startSessionAtLaunch: Bool = value("startSessionAtLaunch", false) { didSet { Self.d.set(startSessionAtLaunch, forKey: "startSessionAtLaunch") } }

    // Battery
    /// Only keep the Mac awake while it's on a power adapter; pause on battery.
    var onlyOnPower: Bool = value("onlyOnPower", false) { didSet { Self.d.set(onlyOnPower, forKey: "onlyOnPower") } }
    var endOnLowBattery: Bool = value("endOnLowBattery", true) { didSet { Self.d.set(endOnLowBattery, forKey: "endOnLowBattery") } }
    var lowBatteryThreshold: Int = value("lowBatteryThreshold", 15) { didSet { Self.d.set(lowBatteryThreshold, forKey: "lowBatteryThreshold") } }

    // Charging
    /// Vigil manages the macOS charge limit; off leaves charging to macOS.
    var manageCharging: Bool = value("manageCharging", false) { didSet { Self.d.set(manageCharging, forKey: "manageCharging") } }
    var chargeLimit: Int = value("chargeLimit", 80) { didSet { Self.d.set(chargeLimit, forKey: "chargeLimit") } }
    var heatProtection: Bool = value("heatProtection", false) { didSet { Self.d.set(heatProtection, forKey: "heatProtection") } }
    /// Degrees Celsius.
    var heatThreshold: Int = value("heatThreshold", 35) { didSet { Self.d.set(heatThreshold, forKey: "heatThreshold") } }

    // Virtual display
    var displayPresetID: String = value("displayPresetID", DisplayPreset.default.id) { didSet { Self.d.set(displayPresetID, forKey: "displayPresetID") } }
    var displayHiDPI: Bool = value("displayHiDPI", false) { didSet { Self.d.set(displayHiDPI, forKey: "displayHiDPI") } }
    var displayRefreshRate: Int = value("displayRefreshRate", 60) { didSet { Self.d.set(displayRefreshRate, forKey: "displayRefreshRate") } }
    var displayMode: VirtualDisplayMode = VirtualDisplayMode(savedValue: value("displayMode", "off")) {
        didSet { Self.d.set(displayMode.rawValue, forKey: "displayMode") }
    }

    var displayPreset: DisplayPreset {
        DisplayPreset.all.first { $0.id == displayPresetID } ?? .default
    }
}

enum VirtualDisplayMode: String, CaseIterable, Identifiable {
    /// Closing the lid sleeps the Mac normally.
    case off
    /// Headless mode: on AC, stay awake with the lid closed and connect the
    /// virtual display once no other display is left.
    case automatic

    init(savedValue: String) {
        self = savedValue == "always" ? .automatic : Self(rawValue: savedValue) ?? .off
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .automatic: "Headless"
        }
    }

    var detail: String {
        switch self {
        case .off: "Closing the lid puts the Mac to sleep."
        case .automatic: "On power, the Mac stays awake with the lid closed and uses a virtual display when no other display is connected."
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
