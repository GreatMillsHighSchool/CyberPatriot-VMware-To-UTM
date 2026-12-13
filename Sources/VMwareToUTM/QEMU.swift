import Foundation

struct ImageInfo: Codable, Sendable {
    let format: String
    let virtualSize: Int64
    let backingFilename: String?
    let fullBackingFilename: String?
    enum CodingKeys: String, CodingKey {
        case format
        case virtualSize = "virtual-size"
        case backingFilename = "backing-filename"
        case fullBackingFilename = "full-backing-filename"
    }
}
struct PreparedDisk: Codable, Sendable {
    let slot: String
    let path: String
    let interface: DiskInterface
    let virtualSize: Int64
}
struct QEMU: Sendable {
    let executable: URL
    static func discover() throws -> QEMU {
        guard let url = ProcessRunner.find("qemu-img") else {
            throw MigrationError("qemu-img not found. Install with: brew install qemu")
        }
        return QEMU(executable: url)
    }

    private var progress: [String] {
        isatty(STDERR_FILENO) == 1 ? ["-p"] : []
    }

    private func info(_ path: String, format: String) throws -> ImageInfo {
        let result = try ProcessRunner.run(executable, ["info", "--output=json", "-f", format, path])
        return try JSONDecoder().decode(ImageInfo.self, from: Data(result.utf8))
    }
    func sourceInfo(_ disk: Disk) throws -> ImageInfo {
        let info = try info(disk.path, format: "vmdk")
        guard info.format == "vmdk", info.virtualSize > 0, info.backingFilename == nil,
            info.fullBackingFilename == nil
        else { throw MigrationError("Unsupported source disk or backing chain: \(disk.path)") }
        return info
    }
    func convert(_ disk: Disk, expected: ImageInfo, into destination: URL) throws -> PreparedDisk {
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            throw MigrationError("Refusing to overwrite \(destination.path)")
        }
        try ProcessRunner.run(
            executable, ["convert"] + progress + ["-f", "vmdk", "-O", "qcow2", disk.path, destination.path],
            live: true)
        try verify(destination.path, size: expected.virtualSize, against: disk.path, format: "vmdk")
        return PreparedDisk(
            slot: disk.slot, path: destination.path, interface: disk.interface, virtualSize: expected.virtualSize)
    }
    func verifyAttached(_ disk: PreparedDisk, path: String) throws {
        let actual = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let prepared = URL(fileURLWithPath: disk.path).resolvingSymlinksInPath().path
        guard actual != prepared else {
            throw MigrationError("UTM did not import an independent copy of \(disk.slot)")
        }
        try verify(actual, size: disk.virtualSize, against: prepared, format: "qcow2")
    }

    private func verify(_ path: String, size: Int64, against original: String, format: String) throws {
        let image = try info(path, format: "qcow2")
        guard image.format == "qcow2", image.virtualSize == size, image.backingFilename == nil,
            image.fullBackingFilename == nil
        else { throw MigrationError("Expected an independent \(size)-byte QCOW2 disk at \(path)") }
        try ProcessRunner.run(executable, ["check", "-f", "qcow2", path], live: true)
        try ProcessRunner.run(
            executable, ["compare"] + progress + ["-f", format, "-F", "qcow2", original, path], live: true)
    }

    func checkSpace(_ infos: [ImageInfo], at folder: URL, copies: Int64) throws {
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
