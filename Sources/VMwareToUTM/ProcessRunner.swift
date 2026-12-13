import Foundation

enum ProcessRunner {
    static func find(_ name: String) -> URL? {
        let paths =
            (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init) + [
                "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
            ]
        return paths.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    @discardableResult
    static func run(_ tool: URL, _ args: [String], live: Bool = false) throws -> String {
        let process = Process()
        process.executableURL = tool
        process.arguments = args
        process.standardInput = FileHandle.nullDevice

        if live {
            process.standardOutput = FileHandle.standardError
            process.standardError = FileHandle.standardError
            try process.run()
            process.waitUntilExit()
            guard process.terminationReason == .exit, process.terminationStatus == 0 else {
                throw MigrationError(
                    "\(tool.lastPathComponent) \(args.first ?? "") failed (status \(process.terminationStatus)). See output above."
                )
            }
            return ""
        }

        // Drain stdout while the tool runs. Spool diagnostics separately so a full stderr
        // pipe cannot stall the child or contaminate JSON and AppleScript results.
        let output = Pipe()
        guard let diagnostics = tmpfile() else { throw MigrationError("Cannot capture command diagnostics") }
        defer { fclose(diagnostics) }
        let errors = FileHandle(fileDescriptor: fileno(diagnostics), closeOnDealloc: false)
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard process.terminationReason == .exit, process.terminationStatus == 0 else {
            try errors.seek(toOffset: 0)
            let detail = String(decoding: errors.readDataToEndOfFile(), as: UTF8.self)
            throw MigrationError(
                "\(tool.lastPathComponent) exited \(process.terminationStatus): \(detail.isEmpty ? text : detail)")
        }
        return text
    }
}
