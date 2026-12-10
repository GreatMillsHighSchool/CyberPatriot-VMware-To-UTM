import Foundation

public enum UTM {
    private static let osascript = URL(fileURLWithPath: "/usr/bin/osascript")
    public static func run(_ script: String, args: [String] = []) throws -> String {
        #if os(macOS)
        // Script is constant; user strings are passed as argv, never interpolated.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("vtu-script-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("script.applescript")
        try script.write(to: file, atomically: true, encoding: .utf8)
        return try ProcessRunner.run(osascript, [file.path] + args).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        #else
        throw MigrationError("UTM provisioning requires macOS. Use --convert-only on other hosts.")
        #endif
    }
    public static func version() throws -> String {
        try run("tell application \"UTM\" to get UTM version")
    }
    public static func requireSupportedVersion(_ version: String) throws {
        let parts = version.split(whereSeparator: { !$0.isNumber }).prefix(3).compactMap { Int($0) }
        guard parts.count == 3, !parts.lexicographicallyPrecedes([5, 0, 9]) else { throw MigrationError("UTM 5.0.9 or newer required for attached disk verification (found \(version)). Update UTM or use --convert-only.") }
    }
    public static func ensureNameAvailable(_ name: String) throws {
        _ = try run("""
        on run argv
            set vmName to item 1 of argv
            tell application "UTM"
                repeat with existingVM in virtual machines
                    if name of existingVM is vmName then error "A UTM VM already has this name. Choose --name."
                end repeat
            end tell
        end run
        """, args: [name])
    }
    public static func arguments(_ plan: Plan, _ disks: [PreparedDisk], network: Bool) -> [String] {
        [plan.name, String(plan.memory), String(plan.cores), plan.firmware.rawValue, network ? "shared" : "none"] + disks.flatMap { [$0.path, $0.interface.rawValue] }
    }
    public static let provisionScript = """
    on run argv
        set vmName to item 1 of argv
        set ramMiB to item 2 of argv as integer
        set coreCount to item 3 of argv as integer
        set useEFI to (item 4 of argv is "efi")
        set useNetwork to (item 5 of argv is "shared")
        set diskRecords to {}
        set attachedPaths to {}
        tell application "UTM"
            repeat with existingVM in virtual machines
                if name of existingVM is vmName then error "A UTM VM already has this name. Choose --name."
            end repeat
            repeat with i from 6 to (count of argv) by 2
                set diskFile to POSIX file (item i of argv)
                set ifaceName to item (i + 1) of argv
                if ifaceName is "ide" then
                    set diskInterface to IDE
                else if ifaceName is "scsi" then
                    set diskInterface to SCSI
                else if ifaceName is "nvme" then
                    set diskInterface to NVMe
                else
                    set diskInterface to VirtIO
                end if
                set end of diskRecords to {removable:false, interface:diskInterface, source:diskFile}
            end repeat
            set nicRecords to {}
            if useNetwork then set nicRecords to {{hardware:"e1000", mode:shared, isolate from host:true}}
            with timeout of 3600 seconds
                set newVM to make new virtual machine with properties {backend:qemu, configuration:{name:vmName, architecture:"x86_64", machine:"q35", memory:ramMiB, cpu cores:coreCount, hypervisor:false, uefi:useEFI, directory share mode:none, drives:diskRecords, displays:{{hardware:"VGA"}}, network interfaces:nicRecords}}
            end timeout
            set vmID to id of newVM
            try
                set cfg to configuration of newVM
                if machine of cfg does not start with "q35" and machine of cfg does not start with "pc-q35" then error "Machine mismatch"
                if architecture of cfg is not "x86_64" or hypervisor of cfg is not false or uefi of cfg is not useEFI or memory of cfg is not ramMiB or cpu cores of cfg is not coreCount then error "Hardware read-back mismatch"
                if (count of drives of cfg) is not (count of diskRecords) then error "Drive count mismatch"
                if (count of displays of cfg) is 0 then error "Missing display"
                if (count of network interfaces of cfg) is not (count of nicRecords) then error "Network count mismatch"
                if useNetwork then
                    set actualNIC to item 1 of network interfaces of cfg
                    if mode of actualNIC is not shared or isolate from host of actualNIC is not true then error "Network isolation mismatch"
                end if
                if directory share mode of cfg is not none then error "Unexpected host directory sharing"
                repeat with j from 1 to (count of diskRecords)
                    set actualDrive to item j of drives of cfg
                    set expectedDrive to item j of diskRecords
                    if interface of actualDrive is not interface of expectedDrive then error "Disk interface mismatch"
                    if removable of actualDrive is true then error "Unexpected removable drive"
                    set end of attachedPaths to POSIX path of (source of actualDrive)
                end repeat
            on error errText number errNumber
                error ("VM created as " & vmID & " but validation failed; inspect it in UTM: " & errText) number errNumber
            end try
            set resultLines to {vmID} & attachedPaths
            set AppleScript's text item delimiters to linefeed
            return resultLines as text
        end tell
    end run
    """
    public struct Provisioned: Sendable { public let id: String; public let attachedPaths: [String] }
    public static func provision(_ plan: Plan, disks: [PreparedDisk], network: Bool) throws -> Provisioned {
        let result = try run(provisionScript, args: arguments(plan, disks, network: network))
        let lines = result.components(separatedBy: "\n")
        guard let id = lines.first, UUID(uuidString: id) != nil, lines.count == disks.count + 1 else { throw MigrationError("UTM returned an unexpected result: \(result)") }
        return Provisioned(id: id, attachedPaths: Array(lines.dropFirst()))
    }
    public static func start(_ id: String) throws {
        _ = try run("""
        on run argv
            set vmID to item 1 of argv
            tell application "UTM"
                set vm to virtual machine id vmID
                start vm
            end tell
        end run
        """, args: [id])
    }
    public static func show() throws { _ = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/open"), ["-a", "UTM"]) }
}
