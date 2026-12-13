import Foundation

public struct Report: Codable, Sendable {
    public let plan: Plan
    public var phase: String
    public var disks: [PreparedDisk] = []
    public var vmID: String? = nil
    public var attachedPaths: [String] = []
    public var error: String? = nil
    public var bootVerified = false
    public var createdAt = Date()
    public var networkEnabled: Bool
}
public enum Migration {
    public static func json<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(value)
    }
    public static func log(_ value: String) { FileHandle.standardError.write(Data((value + "\n").utf8)) }
    public static func execute(plan: Plan, output: URL, qemu: QEMU, convertOnly: Bool, network: Bool, start: Bool)
        throws -> Report
    {
        let fm = FileManager.default
        let sourceRoot = URL(fileURLWithPath: plan.vmx).deletingLastPathComponent().resolvingSymlinksInPath().path
        let parent = output.deletingLastPathComponent().resolvingSymlinksInPath()
        let dest = parent.appendingPathComponent(output.lastPathComponent)
        guard dest.path != sourceRoot, !dest.path.hasPrefix(sourceRoot + "/") else {
            throw MigrationError("Choose an output directory outside the source folder.")
        }
        guard !dest.path.contains("\n"), !dest.path.contains("\r") else {
            throw MigrationError("Output paths must not contain newlines")
        }
        guard !fm.fileExists(atPath: dest.path) else {
            throw MigrationError("Output already exists; use a new --output directory: \(dest.path)")
        }
        try VMware.checkOffline(URL(fileURLWithPath: sourceRoot))
        if !convertOnly {
            log("Checking UTM automation access…")
            let version = try UTM.version()
            log("UTM \(version)")
            try UTM.requireSupportedVersion(version)
            try UTM.ensureNameAvailable(plan.name)
            let hostMemoryMiB = ProcessInfo.processInfo.physicalMemory / 1_048_576
            guard UInt64(plan.memory) < hostMemoryMiB else {
                throw MigrationError("VM memory must be below physical host memory; use --memory.")
            }
        }
        log("Inspecting \(plan.disks.count) logical disk(s)…")
        let infos = try plan.disks.map { try qemu.sourceInfo($0) }
        try qemu.checkSpace(infos, at: parent, copies: convertOnly ? 1 : 2)
        if !convertOnly { try qemu.checkSpace(infos, at: fm.homeDirectoryForCurrentUser, copies: 2) }
        try fm.createDirectory(
            at: dest, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let reportURL = dest.appendingPathComponent("migration-report.json")
        var report = Report(plan: plan, phase: "converting", networkEnabled: network)
        func save() throws { try json(report).write(to: reportURL, options: .atomic) }
        do {
            try save()
            for (i, disk) in plan.disks.enumerated() {
                try VMware.checkOffline(URL(fileURLWithPath: sourceRoot))
                log("Converting \(disk.slot): \(URL(fileURLWithPath: disk.path).lastPathComponent)")
                let target = dest.appendingPathComponent("disk-\(i+1).qcow2")
                report.disks.append(try qemu.convert(disk, expected: infos[i], into: target))
                try save()
            }
            report.phase = "converted-and-verified"
            try save()
            if !convertOnly {
                report.phase = "provisioning"
                try save()
                log("Creating UTM VM and reading back configuration…")
                let provisioned = try UTM.provision(plan, disks: report.disks, network: network)
                report.vmID = provisioned.id
                report.attachedPaths = provisioned.attachedPaths
                report.phase = "verifying-attached-disks"
                try save()
                for (disk, attached) in zip(report.disks, provisioned.attachedPaths) {
                    try qemu.verifyAttached(disk, path: attached)
                }
                report.phase = "provisioned"
                try save()
                if start, let id = report.vmID {
                    try UTM.start(id)
                    report.phase = "start-requested"
                    try save()
                }
            }
            return report
        } catch {
            report.error = error.localizedDescription
            report.phase = "failed-during-\(report.phase)"
            try? save()
            log(
                "Recovery files retained at \(dest.path). If provisioning began, inspect UTM before retrying; no VM is automatically deleted."
            )
            throw error
        }
    }
}
