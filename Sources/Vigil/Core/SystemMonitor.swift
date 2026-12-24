import AppKit
import BatteryPrivate
import CoreGraphics
import Darwin
import IOKit
import IOKit.ps
import SystemConfiguration

/// Stateless helpers that read power, lid, display and sharing state.
enum SystemMonitor {
    struct Battery: Equatable {
        var level: Int
        var onBattery: Bool
    }

    static func battery() -> Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d["Type"] as? String == "InternalBattery",
                  let current = d["Current Capacity"] as? Int,
                  let max = d["Max Capacity"] as? Int, max > 0
            else { continue }
            let state = d["Power Source State"] as? String
            return Battery(level: Int((Double(current) / Double(max) * 100).rounded()),
                           onBattery: state == "Battery Power")
        }
        return nil
    }

    struct BatteryDetails: Equatable {
        /// Percent of the design capacity, capped at 100 as in System Settings.
        var health: Int?
        var cycles: Int?
        var temperature: Double?
        /// Watts into the battery; negative while it discharges.
        var batteryPower: Double?
        /// Watts drawn from the adapter.
        var adapterPower: Double?
        var isCharging = false
    }

    static func batteryDetails() -> BatteryDetails? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var properties: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let values = properties?.takeRetainedValue() as? [String: Any],
              values["BatteryInstalled"] as? Bool != false else { return nil }
        // macOS 27 moved the capacities into a nested dictionary.
        let nested = values["BatteryData"] as? [String: Any] ?? [:]
        func number(_ key: String) -> Int? { ((values[key] ?? nested[key]) as? NSNumber)?.intValue }

        var details = BatteryDetails()
        if let design = number("DesignCapacity"), design > 0,
           let full = number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity"), full > 0 {
            details.health = min(100, Int((Double(full) / Double(design) * 100).rounded()))
        }
        details.cycles = number("CycleCount")
        let sensors = ["TB0T", "TB1T", "TB2T"].compactMap { key -> Double? in
            var value: Float = 0
            return VGLSMCReadFloat(key, &value) && value > 0 && value < 100 ? Double(value) : nil
        }
        details.temperature = sensors.max() ?? number("Temperature").map { Double($0) / 100 }
        if let millivolts = number("Voltage"), let milliamps = number("InstantAmperage") ?? number("Amperage") {
            details.batteryPower = Double(millivolts) * Double(milliamps) / 1_000_000
        }
        var adapter: Float = 0
        if VGLSMCReadFloat("PDTR", &adapter), adapter >= 0 { details.adapterPower = Double(adapter) }
        details.isCharging = values["IsCharging"] as? Bool ?? false
        return details
    }

    /// Use the system power source, since a battery can discharge with an adapter attached.
    static func isOnACPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return false }
        return (source as String) == "AC Power"
    }

    /// `nil` on Macs without a lid.
    static func isLidClosed() -> Bool? {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        guard let value = IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString,
                                                          kCFAllocatorDefault, 0)?.takeRetainedValue()
        else { return nil }
        return (value as? Bool) ?? false
    }

    /// Online displays that are neither built in nor in `excluding`.
    static func externalDisplayCount(excluding: Set<CGDirectDisplayID>) -> Int {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return 1 }
        guard count > 0 else { return 0 }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return 1 }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 && !excluding.contains($0) }.count
    }

    static func localHostName() -> String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String? else { return nil }
        return "\(name).local"
    }

    /// Whether something accepts TCP connections on localhost:port.
    static func isListening(port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return result == 0
    }

    static func openSharingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openDisplaySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
