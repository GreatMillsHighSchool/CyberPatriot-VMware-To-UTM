import Foundation

struct MigrationError: Error, LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
enum Firmware: String, Codable, Sendable { case bios, efi }
enum DiskInterface: String, Codable, Sendable { case ide, scsi, nvme, virtio }
enum Display: String, Codable, Sendable {
    case accelerated = "virtio-vga-gl"
    case vga = "VGA"
}
struct Disk: Codable, Equatable, Sendable {
    let slot: String
    let path: String
    let interface: DiskInterface
}
struct Plan: Codable, Equatable, Sendable {
    let vmx: String
    let name: String
    let guest: String
    let memory: Int
    let cores: Int
    let display: Display
    let firmware: Firmware
    let disks: [Disk]
    let warnings: [String]
}
struct Overrides: Sendable {
    var name: String?
    var memory = 8192
    var cores = 4
    var display = Display.accelerated
    var firmware: Firmware?
    var diskInterface: DiskInterface?
}

enum VMware {
    static func parse(_ text: String) throws -> [String: String] {
        var result: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let eq = line.firstIndex(of: "=") else {
                throw MigrationError("Malformed VMX setting: \(line.prefix(80))")
            }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\"") {
                guard value.hasSuffix("\""), value.count >= 2 else {
                    throw MigrationError("Malformed quoted value for \(key)")
                }
                value = String(value.dropFirst().dropLast())
            }
            // VMware encodes special characters as |HH, not shell escapes.
            var bytes: [UInt8] = []
            let input = Array(value.utf8)
            var i = 0
            while i < input.count {
                if input[i] == 124, i + 2 < input.count,
                    let hex = UInt8(String(decoding: input[(i + 1)...(i + 2)], as: UTF8.self), radix: 16)
                {
                    bytes.append(hex)
                    i += 3
                } else {
                    bytes.append(input[i])
                    i += 1
                }
            }
            guard let decoded = String(bytes: bytes, encoding: .utf8), !decoded.contains("\0") else {
                throw MigrationError("Unsupported VMX encoding for \(key)")
            }
            if let old = result[key], old != decoded { throw MigrationError("Conflicting VMX setting: \(key)") }
            result[key] = decoded
        }
        return result
    }
    static func locate(_ input: URL) throws -> URL {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: input.path, isDirectory: &isDir) else {
            throw MigrationError("Source does not exist: \(input.path)")
        }
        if !isDir.boolValue {
            guard input.pathExtension.lowercased() == "vmx" else {
                throw MigrationError("Select a VMware folder or .vmx file")
            }
            return input.standardizedFileURL.resolvingSymlinksInPath()
        }
        let files = try fm.contentsOfDirectory(at: input, includingPropertiesForKeys: nil).filter {
            $0.pathExtension.lowercased() == "vmx"
        }
        guard files.count == 1, let file = files.first else {
            throw MigrationError("Expected one VMX; found \(files.count). Select a specific .vmx file instead.")
        }
        return file.standardizedFileURL.resolvingSymlinksInPath()
    }
    static func checkOffline(_ folder: URL) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        if let lock = files.first(where: {
            $0.pathExtension.lowercased() == "lck" || $0.pathExtension.lowercased() == "vmss"
        }) {
            throw MigrationError(
                "Possible active or suspended VMware VM: \(lock.lastPathComponent). Shut it down in VMware first; do not delete locks to bypass this check."
            )
        }
    }
    static func plan(_ vmx: URL, overrides: Overrides = .init()) throws -> Plan {
        let folder = vmx.deletingLastPathComponent()
        try checkOffline(folder)
        let settings = try parse(String(contentsOf: vmx, encoding: .utf8))
        return try makePlan(settings, vmx: vmx, overrides: overrides)
    }
    static func makePlan(_ s: [String: String], vmx: URL, overrides o: Overrides = .init()) throws -> Plan {
        var warnings: [String] = []
        let guest = s["guestos"] ?? "unknown"
        let g = guest.lowercased()
        guard g.contains("64"), !g.contains("arm"),
            [
                "linux", "debian", "ubuntu", "fedora", "centos", "rhel", "suse", "oracle", "arch", "rocky", "alma",
                "mandrake", "gentoo",
            ].contains(where: { g.contains($0) })
        else {
            throw MigrationError(
                "Expected an x86_64 Linux guest (guestOS: \(guest)).")
        }
        if s.keys.contains(where: {
            $0.hasPrefix("encryption.") || $0.hasPrefix("vtpm.") || $0 == "managedvm.autoaddvtpm"
        }) {
            throw MigrationError("Encrypted or virtual TPM configurations are not supported.")
        }
        if s["uefi.secureboot.enabled"]?.lowercased() == "true" {
            throw MigrationError("Secure Boot source is not supported; this tool does not transfer keys.")
        }
        let firmware: Firmware
        if let forced = o.firmware {
            firmware = forced
            warnings.append("Firmware explicitly overridden.")
        } else if let value = s["firmware"] {
            guard let f = Firmware(rawValue: value.lowercased()) else {
                throw MigrationError("Unsupported firmware: \(value)")
            }
            firmware = f
        } else {
            firmware = .bios
            warnings.append("No firmware declared; legacy BIOS assumed (use --firmware efi if needed).")
        }
        if firmware == .efi {
            warnings.append("VMware NVRAM is not imported; EFI boot entry may need repair or fallback loader.")
        }
        guard (1...1_048_576).contains(o.memory) else {
            throw MigrationError("--memory must be between 1 and 1048576 MiB")
        }
        guard (1...255).contains(o.cores) else { throw MigrationError("--cores must be between 1 and 255") }
        let name = o.name ?? s["displayname"] ?? vmx.deletingPathExtension().lastPathComponent
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
            !name.contains("/"), !name.contains(":")
        else { throw MigrationError("Invalid VM name. Use --name to choose a safe name.") }
        let root = vmx.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        var disks: [Disk] = []
        for key in s.keys.sorted()
        where key.range(of: #"^(ide|sata|scsi|nvme)[0-9]+:[0-9]+\.filename$"#, options: .regularExpression) != nil
        {
            guard let filename = s[key], filename.lowercased().hasSuffix(".vmdk") else { continue }
            let slot = String(key.dropLast(".filename".count))
            let controller = String(slot.split(separator: ":")[0])
            if s[slot + ".present"]?.lowercased() == "false" || s[controller + ".present"]?.lowercased() == "false"
            {
                continue
            }
            if filename.range(of: #"-[0-9]{6}\.vmdk$"#, options: [.regularExpression, .caseInsensitive]) != nil {
                throw MigrationError("Snapshot disk not supported: \(filename)")
            }
            guard !filename.hasPrefix("/"), !filename.contains(":"), !filename.contains("\\") else {
                throw MigrationError("External or Windows-style disk path is unsupported: \(filename)")
            }
            let url = root.appendingPathComponent(filename).standardizedFileURL.resolvingSymlinksInPath()
            guard url.path.hasPrefix(root.path + "/"), FileManager.default.fileExists(atPath: url.path) else {
                throw MigrationError("Missing or external disk: \(filename)")
            }
            let iface: DiskInterface = o.diskInterface ?? (slot.hasPrefix("nvme") ? .nvme : .ide)
            if slot.hasPrefix("scsi") && o.diskInterface == nil {
                warnings.append(
                    "\(slot): SCSI translated to IDE/SATA for Linux compatibility; use --interface scsi if needed."
                )
            }
            disks.append(Disk(slot: slot, path: url.path, interface: iface))
        }
        guard !disks.isEmpty else { throw MigrationError("No active VMDK disks found in VMX.") }
        guard Set(disks.map(\.path)).count == disks.count else {
            throw MigrationError("Duplicate disk references are not supported.")
        }
        guard disks.count <= 4 else { throw MigrationError("Up to four disks are supported.") }
        if disks.count > 1 {
            warnings.append(
                "Multiple disks: VMX slot order is preserved within controller families; verify guest boot order and mounts manually."
            )
        }
        if s["bios.bootorder"] != nil || s["bios.hddorder"] != nil {
            warnings.append("Custom VMware boot order is not transferred.")
        }
        warnings.append(
            "VMware MACs, shared folders and bridged networking are not transferred. Default networking is isolated shared NAT; --no-network disables it."
        )
        return Plan(
            vmx: vmx.path, name: name, guest: guest, memory: o.memory, cores: o.cores, display: o.display,
            firmware: firmware, disks: disks, warnings: warnings)
    }
}
