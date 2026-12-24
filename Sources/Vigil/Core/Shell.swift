import Foundation

enum Shell {
    struct Result {
        let status: Int32
        let output: String
        let error: String
        var succeeded: Bool { status == 0 }
    }

    /// Runs an executable without blocking the main thread.
    static func run(_ path: String, _ arguments: [String]) async -> Result {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            process.terminationHandler = { p in
                let o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                continuation.resume(returning: Result(status: p.terminationStatus, output: o, error: e))
            }
            do { try process.run() } catch {
                continuation.resume(returning: Result(status: -1, output: "", error: error.localizedDescription))
            }
        }
    }

    /// Runs a shell command as root via the standard macOS administrator prompt.
    static func runAsAdmin(_ command: String, prompt: String) async -> Result {
        func escape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        }
        let script = "do shell script \"\(escape(command))\" with prompt \"\(escape(prompt))\" with administrator privileges"
        return await run("/usr/bin/osascript", ["-e", script])
    }

    /// Quotes a path or argument for `/bin/sh`.
    static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func isUserCancel(_ result: Result) -> Bool {
        result.error.contains("-128")
    }
}
