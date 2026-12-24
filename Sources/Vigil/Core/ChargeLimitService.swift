import BatteryPrivate
import Foundation

/// Talks to macOS's charge limit off the main thread.
actor ChargeLimitService {
    struct State: Equatable {
        /// Percent; 100 when macOS has no manual limit.
        var limit: Int
        /// Optimized Battery Charging.
        var optimized: Bool
    }

    struct Failure: Error { let message: String }

    /// Limits below 80% use the macOS 27 storage format and need the helper.
    nonisolated static let supportsLowLimits = ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27

    private lazy var client = VGLChargeLimitClient.make()

    /// `nil` when this Mac or macOS version has no charge limit.
    func read() throws -> State? {
        guard let client else { return nil }
        return State(limit: try client.manualLimit().intValue, optimized: try client.optimizedChargingEnabled().boolValue)
    }

    func apply(_ state: State) async throws {
        guard let client, let current = try read() else {
            throw Failure(message: "This Mac doesn't offer a charge limit.")
        }
        var needsHelper = false
        if current.limit != state.limit {
            if state.limit >= 100 {
                try client.disableManualLimit()
            } else if try client.availableLimits().contains(NSNumber(value: state.limit)) {
                try client.setManualLimit(state.limit)
            } else {
                // Turn the limit on through macOS before the helper adjusts it.
                if current.limit >= 100 { try client.setManualLimit(80) }
                needsHelper = true
            }
        }
        if current.optimized != state.optimized { try client.setOptimizedCharging(state.optimized) }

        for attempt in 0..<40 {
            if try read() == state { return }
            // Right after another change, macOS can overwrite the helper's value with its own,
            // so write it again until macOS reports it.
            if needsHelper && attempt % 7 == 0 {
                let result = await BatteryHelper.run("limit", String(state.limit))
                guard result.succeeded else {
                    throw Failure(message: BatteryHelper.message(for: result, fallback: "macOS didn't accept a \(state.limit)% limit."))
                }
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        throw Failure(message: "macOS didn't apply the \(state.limit)% charge limit.")
    }
}

/// The root helper for limits below 80% and discharging. A sudoers rule lets this account
/// run only the helper's own commands.
enum BatteryHelper {
    static let version = "1"
    static let path = "/Library/PrivilegedHelperTools/dev.rollando.vigil.battery"
    static let sudoersPath = "/etc/sudoers.d/vigil-battery"

    enum Status { case missing, outdated, installed }

    static func status() async -> Status {
        let files = FileManager.default
        guard files.fileExists(atPath: path), files.fileExists(atPath: sudoersPath) else { return .missing }
        let result = await Shell.run(path, ["version"])
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines) == version ? .installed : .outdated
    }

    static func run(_ arguments: String...) async -> Shell.Result {
        await Shell.run("/usr/bin/sudo", ["-n", path] + arguments)
    }

    static func message(for result: Shell.Result, fallback: String) -> String {
        if result.error.contains("password is required") || result.error.contains("command not found") {
            return "Reinstall the battery helper in Settings → Battery."
        }
        let text = result.error.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? fallback : text
    }

    static func install() async -> ClosedLidController.Failure? {
        let user = NSUserName()
        guard user.range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            return .failed("Unsupported user name.")
        }
        let source = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/VigilBatteryHelper").path
        guard FileManager.default.isExecutableFile(atPath: source) else {
            return .failed("The battery helper is missing from this copy of Vigil.")
        }
        let commands = ["limit [1-9][0-9]", "discharge [5-9][0-9]", "adapter-on"].map { "\(path) \($0)" }
        let rule = "\(user) ALL=(root) NOPASSWD: \(commands.joined(separator: ", "))"
        // Check the rule before anything is installed: a broken sudoers file disables sudo.
        let command = """
        set -e; f=$(/usr/bin/mktemp); printf '%s\\n' \(Shell.quote(rule)) > "$f"; \
        /usr/sbin/visudo -cf "$f" >/dev/null; \
        /bin/mkdir -p /Library/PrivilegedHelperTools; \
        /usr/bin/install -m 0755 -o root -g wheel \(Shell.quote(source)) \(path); \
        /usr/bin/xattr -c \(path); \
        /usr/bin/install -m 0440 -o root -g wheel "$f" \(sudoersPath); /bin/rm -f "$f"
        """
        return failure(await Shell.runAsAdmin(command, prompt: "Vigil wants to install its battery helper."))
    }

    static func remove() async -> ClosedLidController.Failure? {
        failure(await Shell.runAsAdmin("/bin/rm -f \(sudoersPath) \(path)",
                                       prompt: "Vigil wants to remove its battery helper."))
    }

    private static func failure(_ result: Shell.Result) -> ClosedLidController.Failure? {
        if result.succeeded { return nil }
        return Shell.isUserCancel(result) ? .cancelled : .failed(result.error)
    }
}
