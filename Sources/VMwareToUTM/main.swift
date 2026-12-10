import Foundation
import MigrationCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

let help = """
vmware-to-utm 3.0.0 — VMware x86_64 Linux migration

  vmware-to-utm doctor
  vmware-to-utm inspect SOURCE [--json] [options]
  vmware-to-utm migrate SOURCE [options]
  vmware-to-utm install-integration finder

SOURCE is a folder containing one VMX, or a specific .vmx file.
Options:
  --dry-run           Print the plan; no files or VMs created
  --convert-only      Convert and verify, without provisioning UTM
  --output PATH       New output directory (default: sibling NAME-UTM)
  --name NAME         Override UTM name
  --memory MIB        Override RAM
  --cores N           Override CPU count
  --firmware bios|efi Override firmware
  --interface ide|scsi|nvme|virtio  Override all disk interfaces
  --no-network        Do not attach networking
  --start             Request startup after provisioning (not boot proof)
  --json              Machine-readable plan/report on stdout
  --help              Show help
"""
struct CLIOptions {
    var source: String?; var output: String?; var overrides = Overrides()
    var dry = false, convertOnly = false, network = true, start = false, json = false
    init(_ args: [String]) throws {
        var i = 0
        while i < args.count {
            let arg = args[i]; i += 1
            func value() throws -> String { guard i < args.count, !args[i].hasPrefix("--") else { throw MigrationError("Missing value for \(arg)") }; defer { i += 1 }; return args[i] }
            switch arg {
            case "--output": output = try value()
            case "--name": overrides.name = try value()
            case "--memory": guard let n = Int(try value()) else { throw MigrationError("Invalid memory") }; overrides.memory = n
            case "--cores": guard let n = Int(try value()) else { throw MigrationError("Invalid cores") }; overrides.cores = n
            case "--firmware": guard let f = Firmware(rawValue: try value()) else { throw MigrationError("Expected bios or efi") }; overrides.firmware = f
            case "--interface": guard let f = DiskInterface(rawValue: try value()) else { throw MigrationError("Unsupported interface") }; overrides.diskInterface = f
            case "--dry-run": dry = true
            case "--convert-only": convertOnly = true
            case "--no-network": network = false
            case "--start": start = true
            case "--json": json = true
            default: guard !arg.hasPrefix("-"), source == nil else { throw MigrationError("Unexpected argument: \(arg)") }; source = arg
            }
        }
        if start && (convertOnly || dry) { throw MigrationError("--start is incompatible with --convert-only or --dry-run") }
    }
}
func printJSON<T: Encodable>(_ object: T) throws { print(String(decoding: try Migration.json(object), as: UTF8.self)) }
func printPlan(_ p: Plan, network: Bool) {
    print("\(p.name) | \(p.guest) | x86_64 / Q35 / QEMU\nRAM: \(p.memory) MiB | CPU: \(p.cores) | Firmware: \(p.firmware.rawValue)\nNetwork: \(network ? "shared NAT, isolated from host" : "disabled")")
    for d in p.disks { print("\(d.slot) → \(d.interface.rawValue): \(d.path)") }
    for w in p.warnings { print("Note: \(w)") }
}
func finderIntegration() throws {
    #if os(macOS)
    let installed = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/vmware-to-utm")
    guard FileManager.default.isExecutableFile(atPath: installed.path) else { throw MigrationError("Run ./install.sh first; Finder uses ~/.local/bin/vmware-to-utm") }
    let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/VMwareToUTM")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let script = """
    export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
    for source in "$@"; do
      logdir="$HOME/Library/Logs/VMwareToUTM"
      mkdir -p "$logdir" || exit 1
      logfile=$(/usr/bin/mktemp "$logdir/migration.XXXXXXXX") || exit 1
      if "$HOME/.local/bin/vmware-to-utm" migrate "$source" >"$logfile" 2>&1; then
        /usr/bin/osascript -e 'display notification "Virtual machine created. Check UTM and the migration report." with title "VMware to UTM"' || true
      else
        /usr/bin/open -a TextEdit "$logfile"
        exit 1
      fi
    done
    """
    let target = folder.appendingPathComponent("Finder-Shell-Action.txt")
    try script.write(to: target, atomically: true, encoding: .utf8)
    print("Finder action prepared at \(target.path).\nIn Automator: New Quick Action → receives files or folders in Finder → Run Shell Script → /bin/zsh → Pass input as arguments. Paste the prepared script and save as Convert VMware to UTM.")
    _ = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/open"), ["-a", "TextEdit", target.path])
    _ = try ProcessRunner.run(URL(fileURLWithPath: "/usr/bin/open"), ["-a", "Automator"])
    #else
    throw MigrationError("Finder integration requires macOS")
    #endif
}
func runCLI() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first, command != "--help", command != "help" else { print(help); return }
    if command == "--version" { print("3.0.0"); return }
    if args.contains("--help") { print(help); return }
    switch command {
    case "doctor":
        guard args.count == 1 else { throw MigrationError("doctor takes no arguments") }
        let q = try QEMU.discover(); print(try ProcessRunner.run(q.executable, ["--version"]).stdout)
        let version = try UTM.version(); print("UTM: \(version)"); try UTM.requireSupportedVersion(version)
    case "install-integration":
        guard args == ["install-integration", "finder"] else { throw MigrationError("Expected install-integration finder") }; try finderIntegration()
    case "inspect", "migrate":
        let o = try CLIOptions(Array(args.dropFirst()))
        guard let source = o.source else { throw MigrationError("Specify a VMware folder or VMX file") }
        let vmx = try VMware.locate(URL(fileURLWithPath: source))
        let plan = try VMware.plan(vmx, overrides: o.overrides)
        if command == "inspect" || o.dry { if o.json { try printJSON(plan) } else { printPlan(plan, network: o.network) }; return }
        let q = try QEMU.discover()
        let output = o.output.map { URL(fileURLWithPath: $0) } ?? vmx.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(vmx.deletingPathExtension().lastPathComponent + "-UTM")
        if !o.json { printPlan(plan, network: o.network) }
        let report = try Migration.execute(plan: plan, output: output, qemu: q, convertOnly: o.convertOnly, network: o.network, start: o.start)
        if o.json { try printJSON(report) } else { print("\nResult: \(report.phase)\nReport: \(output.path)/migration-report.json\nVM ID: \(report.vmID ?? "not provisioned")\nGuest boot verified: no\nVerified QCOW2 copies retained.") }
    default: throw MigrationError("Unknown command: \(command). Use --help.")
    }
}
do { try runCLI() } catch { Migration.log("Error: \(error.localizedDescription)"); exit(1) }
