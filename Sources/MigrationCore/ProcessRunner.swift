import Foundation

public struct CommandResult: Sendable {
    public let stdout: String
    public let stderr: String
}
public enum ProcessRunner {
    public static func find(_ name: String) -> URL? {
        let paths =
            (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + [
                "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
            ]
        return paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }
    // Capture via files to avoid pipe-buffer deadlocks on verbose subprocesses.
    public static func run(_ tool: URL, _ args: [String], live: Bool = false, cwd: URL? = nil) throws
        -> CommandResult
    {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(
            "vtu-process-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(
            at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: temp) }
        let stdout = temp.appendingPathComponent("out")
        let stderr = temp.appendingPathComponent("err")
        guard fm.createFile(atPath: stdout.path, contents: nil), fm.createFile(atPath: stderr.path, contents: nil)
        else { throw MigrationError("Unable to create process output files") }
        let out = try FileHandle(forWritingTo: stdout)
        let err = try FileHandle(forWritingTo: stderr)
        defer {
            try? out.close()
            try? err.close()
        }
        let p = Process()
        p.executableURL = tool
        p.arguments = args
        p.currentDirectoryURL = cwd
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = live ? FileHandle.standardError : out
        p.standardError = live ? FileHandle.standardError : err
        try p.run()
        p.waitUntilExit()
        let result = CommandResult(
            stdout: try String(contentsOf: stdout, encoding: .utf8),
            stderr: try String(contentsOf: stderr, encoding: .utf8))
        guard p.terminationReason == .exit && p.terminationStatus == 0 else {
            throw MigrationError(
                "\(tool.lastPathComponent) exited \(p.terminationStatus): \(result.stderr.isEmpty ? (live ? "see output above" : result.stdout) : result.stderr)"
            )
        }
        return result
    }
}
