import BatteryPrivate
import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import notify

// Vigil's root helper for battery management. Vigil runs it through a sudoers rule that
// permits only the commands below. It takes no paths and reads no files.
//
//   version              print the helper version
//   limit <10-99>        set a macOS charge limit that System Settings doesn't offer
//   discharge <50-99>    run from the battery until it reaches the level
//   adapter-on           restore adapter power
//
// `discharge` cuts adapter power only while it runs. It restores power when the level is
// reached, the lid closes, the Mac goes to sleep, or standard input closes, which also
// happens when Vigil quits or crashes.

/// Bump when the commands change, so Vigil asks to reinstall an outdated copy.
let helperVersion = "1"
let adapterKey = "CHIE"
let adapterOff: UInt8 = 0x08

func finish(_ message: String, _ status: Int32) -> Never {
    let handle = status == 0 ? FileHandle.standardOutput : FileHandle.standardError
    try? handle.write(contentsOf: Data((message + "\n").utf8))
    exit(status)
}

func percent(_ range: ClosedRange<Int>) -> Int {
    guard CommandLine.arguments.count == 3, let value = Int(CommandLine.arguments[2]), range.contains(value) else {
        finish("Expected a level from \(range.lowerBound) to \(range.upperBound).", 64)
    }
    return value
}

func requireRoot() {
    guard geteuid() == 0, setgid(0) == 0, setuid(0) == 0 else { finish("The helper must run as root.", 77) }
    // sudo can keep the caller's home folder; preferences must go to root's.
    setenv("HOME", "/var/root", 1)
    unsetenv("CFFIXED_USER_HOME")
}

// MARK: Charge limit

/// The macOS charging agent runs as root and reads its limit from this domain. The public
/// setter only accepts 80% and up, but the agent honors lower values. Checked on macOS 27.
func setLimit(_ limit: Int) {
    guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else {
        finish("Limits below 80% need macOS 27.", 69)
    }
    let domain = "com.apple.smartcharging.topoffprotection" as CFString
    let user = kCFPreferencesCurrentUser, host = kCFPreferencesAnyHost
    CFPreferencesSynchronize(domain, user, host)
    // Vigil turns the limit on first. Anything else means macOS changed how it stores this.
    guard CFPreferencesCopyValue("MCLFeatureState" as CFString, domain, user, host) as? Int == 1,
          CFPreferencesCopyValue("mclLimitValue" as CFString, domain, user, host) is Int
    else { finish("macOS stores its charge limit in an unknown format.", 69) }
    CFPreferencesSetValue("mclLimitValue" as CFString, limit as CFNumber, domain, user, host)
    guard CFPreferencesSynchronize(domain, user, host),
          notify_post("com.apple.smartcharging.defaultschanged") == UInt32(NOTIFY_STATUS_OK)
    else { finish("macOS didn't save the charge limit.", 74) }
    finish("limit \(limit)", 0)
}

// MARK: Adapter

func restoreAdapter() -> Bool {
    for _ in 0..<20 {
        if VGLSMCWriteByte(adapterKey, 0) { return true }
        usleep(100_000)
    }
    return false
}

func batteryLevel() -> Int? {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
    for source in list {
        guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
              d["Type"] as? String == "InternalBattery",
              let current = d["Current Capacity"] as? Int, let max = d["Max Capacity"] as? Int, max > 0
        else { continue }
        return Int((Double(current) / Double(max) * 100).rounded())
    }
    return nil
}

func lidIsClosed() -> Bool {
    let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    guard root != 0 else { return false }
    defer { IOObjectRelease(root) }
    return IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?
        .takeRetainedValue() as? Bool ?? false
}

/// Restores adapter power, then exits. Every way out of `discharge` goes through here.
func endDischarge(_ reason: String) -> Never {
    restoreAdapter() ? finish("ended \(reason)", 0) : finish("Couldn't restore adapter power.", 74)
}

var sleepPort: io_connect_t = 0
var signalSources: [DispatchSourceSignal] = []

func discharge(to target: Int) -> Never {
    guard !lidIsClosed() else { finish("ended lid", 0) }
    guard let level = batteryLevel() else { finish("Couldn't read the battery level.", 69) }
    guard level > target else { finish("ended target", 0) }

    // Set up every way back before cutting power.
    signal(SIGPIPE, SIG_IGN)
    for number in [SIGTERM, SIGINT, SIGHUP, SIGQUIT] {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler { endDischarge("signal") }
        source.resume()
        signalSources.append(source)
    }
    var notifier: io_object_t = 0
    var notifyPort: IONotificationPortRef?
    sleepPort = IORegisterForSystemPower(nil, &notifyPort, { _, _, message, argument in
        let canSleep: UInt32 = 0xE000_0270, willSleep: UInt32 = 0xE000_0280
        guard message == canSleep || message == willSleep else { return }
        if message == willSleep {
            let restored = restoreAdapter()
            IOAllowPowerChange(sleepPort, Int(bitPattern: argument))
            restored ? finish("ended sleep", 0) : finish("Couldn't restore adapter power.", 74)
        }
        IOAllowPowerChange(sleepPort, Int(bitPattern: argument))
    }, &notifier)
    guard sleepPort != 0, let notifyPort else { finish("Couldn't watch for system sleep.", 69) }
    IONotificationPortSetDispatchQueue(notifyPort, .main)

    var assertion: IOPMAssertionID = 0
    IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                "Vigil is discharging the battery" as CFString, &assertion)

    // Vigil holds the other end of this pipe; end of file means it stopped or is gone.
    Thread.detachNewThread {
        var byte: UInt8 = 0
        while true {
            let count = read(STDIN_FILENO, &byte, 1)
            if count == 0 || (count < 0 && errno != EINTR) { break }
        }
        DispatchQueue.main.async { endDischarge("stopped") }
    }

    guard VGLSMCWriteByte(adapterKey, adapterOff) else {
        _ = restoreAdapter()
        finish("This Mac doesn't let Vigil switch adapter power.", 69)
    }
    try? FileHandle.standardOutput.write(contentsOf: Data("discharging\n".utf8))

    var failedReads = 0
    let timer = DispatchSource.makeTimerSource(queue: .main)
    timer.schedule(deadline: .now(), repeating: 0.5)
    timer.setEventHandler {
        if lidIsClosed() { endDischarge("lid") }
        guard let level = batteryLevel() else {
            failedReads += 1
            if failedReads > 10 { endDischarge("unreadable") }
            return
        }
        failedReads = 0
        if level <= target { endDischarge("target") }
    }
    timer.resume()
    withExtendedLifetime(timer) { dispatchMain() }
}

switch CommandLine.arguments.dropFirst().first {
case "version":
    finish(helperVersion, 0)
case "limit":
    let limit = percent(10...99)
    requireRoot()
    setLimit(limit)
case "discharge":
    let target = percent(50...99)
    requireRoot()
    discharge(to: target)
case "adapter-on":
    requireRoot()
    restoreAdapter() ? finish("adapter on", 0) : finish("Couldn't restore adapter power.", 74)
default:
    finish("usage: version | limit <10-99> | discharge <50-99> | adapter-on", 64)
}
