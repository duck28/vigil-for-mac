import CoreGraphics
import Darwin
import Foundation
import OSLog

/// Temporarily disconnects the built-in panel after Vigil's virtual display is drawable.
@MainActor
final class ClamshellDisplayController {
    private static let log = Logger(subsystem: "dev.rollando.vigil", category: "ClamshellDisplay")
    private let isOnline: (CGDirectDisplayID) -> Bool
    private let isDrawable: (CGDirectDisplayID) -> Bool
    private let activePanel: () -> CGDirectDisplayID?
    private let configure: (Bool, CGDirectDisplayID) -> Bool
    private var disabledPanel: CGDirectDisplayID?
    private var verifyAfter: Date?
    private var disableFailed = false

    convenience init() {
        self.init(isOnline: { CGDisplayIsOnline($0) != 0 },
                  isDrawable: { CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0 },
                  activePanel: Self.activeBuiltInDisplay,
                  configure: Self.setEnabled)
    }

    init(isOnline: @escaping (CGDirectDisplayID) -> Bool,
         isDrawable: @escaping (CGDirectDisplayID) -> Bool,
         activePanel: @escaping () -> CGDirectDisplayID?,
         configure: @escaping (Bool, CGDirectDisplayID) -> Bool) {
        self.isOnline = isOnline
        self.isDrawable = isDrawable
        self.activePanel = activePanel
        self.configure = configure
    }

    /// Waits for WindowServer to report that the replacement is ready before
    /// disconnecting the panel. Returns false when the system declines the switch.
    @discardableResult
    func reconcile(virtualDisplayID: CGDirectDisplayID?, now: Date = .now) -> Bool {
        guard let virtualDisplayID, isOnline(virtualDisplayID) else { return restore() }

        if let verifyAfter {
            guard now >= verifyAfter else { return true }
            self.verifyAfter = nil
            guard activePanel() != disabledPanel else {
                _ = restore()
                disableFailed = true
                Self.log.error("The built-in display stayed active after the clamshell switch")
                return false
            }
            Self.log.notice("Built-in display disconnected during a virtual display session")
            return true
        }

        guard !disableFailed, isDrawable(virtualDisplayID),
              let panel = activePanel(), panel != virtualDisplayID else { return true }
        guard configure(false, panel) else {
            disableFailed = true
            Self.log.error("macOS declined to disconnect the built-in display")
            return false
        }
        disabledPanel = panel
        verifyAfter = now.addingTimeInterval(1)
        return true
    }

    @discardableResult
    func restore() -> Bool {
        disableFailed = false
        verifyAfter = nil
        guard let panel = disabledPanel else { return true }
        guard configure(true, panel) else { return false }
        disabledPanel = nil
        Self.log.notice("Restored the built-in display configuration")
        return true
    }

    private static func activeBuiltInDisplay() -> CGDirectDisplayID? {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return nil }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return nil }
        return displays.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    // Apple exposes the display transaction publicly, but the enable/disable operation
    // is private. Resolve it at runtime so an OS without it can still run Vigil.
    private typealias ConfigureEnabled = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> Int32

    private static let configureEnabled: ConfigureEnabled? = {
        guard let process = dlopen(nil, RTLD_LAZY),
              let symbol = dlsym(process, "CGSConfigureDisplayEnabled") else { return nil }
        return unsafeBitCast(symbol, to: ConfigureEnabled.self)
    }()

    private static func setEnabled(_ enabled: Bool, display: CGDirectDisplayID) -> Bool {
        guard let configureEnabled else { return false }
        var transaction: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&transaction) == .success, let transaction else { return false }
        guard configureEnabled(transaction, display, enabled) == CGError.success.rawValue else {
            CGCancelDisplayConfiguration(transaction)
            return false
        }
        // Never save the disconnected panel to the user's display preferences.
        return CGCompleteDisplayConfiguration(transaction, .forAppOnly) == .success
    }
}
