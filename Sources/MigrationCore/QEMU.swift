import Foundation

public struct ImageInfo: Codable, Sendable {
    public let format: String
    public let virtualSize: Int64
    public let actualSize: Int64?
    public let backingFilename: String?
    public let fullBackingFilename: String?
    enum CodingKeys: String, CodingKey {
        case format
        case virtualSize = "virtual-size"
        case actualSize = "actual-size"
        case backingFilename = "backing-filename"
        case fullBackingFilename = "full-backing-filename"
    }
}
public struct PreparedDisk: Codable, Sendable {
    public let slot: String
    public let path: String
    public let interface: DiskInterface
    public let virtualSize: Int64
}
public struct QEMU: Sendable {
    public let executable: URL
    public init(executable: URL) { self.executable = executable }
    public static func discover() throws -> QEMU {
        guard let url = ProcessRunner.find("qemu-img") else {
            throw MigrationError("qemu-img not found. Install with: brew install qemu")
        }
        return QEMU(executable: url)
    }
    public func info(_ path: String, format: String) throws -> ImageInfo {
        let result = try ProcessRunner.run(executable, ["info", "--output=json", "-f", format, path])
        return try JSONDecoder().decode(ImageInfo.self, from: Data(result.stdout.utf8))
    }
    public func sourceInfo(_ disk: Disk) throws -> ImageInfo {
        let info = try info(disk.path, format: "vmdk")
        guard info.format == "vmdk", info.virtualSize > 0, info.backingFilename == nil,
            info.fullBackingFilename == nil
        else { throw MigrationError("Unsupported source disk or backing chain: \(disk.path)") }
        return info
    }
    public func convert(_ disk: Disk, expected: ImageInfo, into destination: URL) throws -> PreparedDisk {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw MigrationError("Refusing to overwrite \(destination.path)")
        }
        _ = try ProcessRunner.run(
            executable, ["convert", "-p", "-f", "vmdk", "-O", "qcow2", disk.path, destination.path], live: true)
        _ = try ProcessRunner.run(executable, ["check", "-f", "qcow2", destination.path], live: true)
        let converted = try info(destination.path, format: "qcow2")
        guard converted.virtualSize == expected.virtualSize, converted.format == "qcow2",
            converted.backingFilename == nil, converted.fullBackingFilename == nil
        else { throw MigrationError("Converted disk size or format mismatch") }
        _ = try ProcessRunner.run(
            executable, ["compare", "-p", "-f", "vmdk", "-F", "qcow2", disk.path, destination.path], live: true)
        return PreparedDisk(
            slot: disk.slot, path: destination.path, interface: disk.interface, virtualSize: converted.virtualSize)
    }
    public func verifyAttached(_ disk: PreparedDisk, path: String) throws {
        let actual = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let prepared = URL(fileURLWithPath: disk.path).resolvingSymlinksInPath().path
        guard actual != prepared else {
            throw MigrationError("UTM did not import an independent copy of \(disk.slot)")
        }
        let info = try info(actual, format: "qcow2")
        guard info.format == "qcow2", info.virtualSize == disk.virtualSize, info.backingFilename == nil,
            info.fullBackingFilename == nil
        else { throw MigrationError("Attached disk capacity or format mismatch: \(actual)") }
        _ = try ProcessRunner.run(executable, ["check", "-f", "qcow2", actual], live: true)
        _ = try ProcessRunner.run(
            executable, ["compare", "-p", "-f", "qcow2", "-F", "qcow2", prepared, actual], live: true)
    }
    public func checkSpace(_ infos: [ImageInfo], at folder: URL, copies: Int64) throws {
        var required: Int64 = 256 * 1024 * 1024
        for info in infos {
            let (capacity, overflow) = info.virtualSize.multipliedReportingOverflow(by: copies)
            let (sum, overflow2) = required.addingReportingOverflow(capacity)
            guard !overflow && !overflow2 else { throw MigrationError("Disk capacity too large") }
            required = sum
        }
        let attrs = try FileManager.default.attributesOfFileSystem(forPath: folder.path)
        guard let available = (attrs[.systemFreeSize] as? NSNumber)?.int64Value else {
            throw MigrationError("Cannot determine free space at \(folder.path)")
        }
        guard available >= required else {
            throw MigrationError(
                "Insufficient free space at \(folder.path). Conservative budget: \(required / 1_048_576) MiB; available: \(available / 1_048_576) MiB."
            )
        }
    }
}
