import Foundation
import MigrationCore

let version = "4.0.0"
let help = """
    vmware-to-utm \(version) — import a powered-off x86_64 Linux VM into UTM

      vmware-to-utm doctor
      vmware-to-utm inspect SOURCE [options]
      vmware-to-utm migrate SOURCE [options]

    SOURCE is a .vmx file or a folder containing one .vmx file.

    Import settings (RAM and CPU defaults replace the VMware values):
      --name NAME          Override the VM name
      --memory MIB         RAM in MiB (default \(Overrides().memory))
      --cores N            CPU cores (default \(Overrides().cores))
      --display MODEL      virtio-vga-gl (GPU accelerated, default) or vga
      --firmware MODE      bios or efi (default from VMX, otherwise bios)
      --interface TYPE     Set all disks to ide, scsi, nvme or virtio
      --no-network         Disable the isolated shared network
      --json               Print the plan or migration report as JSON

    Migration only:
      --dry-run            Show the plan without creating files or VMs
      --convert-only       Convert and verify disks without contacting UTM
      --output PATH        New directory (default sibling <vmx-name>-UTM)
      --start              Start the VM after verifying its imported disks
    """

struct Options {
    let source: URL
    var output: URL?
    var settings = Overrides()
    var dryRun = false
    var convertOnly = false
    var network = true
    var start = false
    var json = false

    init(_ arguments: ArraySlice<String>, inspecting: Bool) throws {
        var args = arguments
        var input: String?
        while let arg = args.popFirst() {
            func value() throws -> String {
                guard let next = args.popFirst(), !next.hasPrefix("--") else {
                    throw MigrationError("Missing value for \(arg)")
                }
                return next
            }
            func number() throws -> Int {
                guard let n = Int(try value()) else { throw MigrationError("Expected an integer for \(arg)") }
                return n
            }
            switch arg {
            case "--name": settings.name = try value()
            case "--memory": settings.memory = try number()
            case "--cores": settings.cores = try number()
            case "--display":
                switch try value().lowercased() {
                case Display.accelerated.rawValue: settings.display = .accelerated
                case "vga": settings.display = .vga
                default: throw MigrationError("Expected virtio-vga-gl or vga for --display")
                }
            case "--firmware":
                guard let firmware = Firmware(rawValue: try value()) else {
                    throw MigrationError("Expected bios or efi")
                }
                settings.firmware = firmware
            case "--interface":
                guard let interface = DiskInterface(rawValue: try value()) else {
                    throw MigrationError("Unsupported disk interface")
                }
                settings.diskInterface = interface
            case "--no-network": network = false
            case "--json": json = true
            case "--output" where !inspecting: output = URL(fileURLWithPath: try value())
            case "--dry-run" where !inspecting: dryRun = true
            case "--convert-only" where !inspecting: convertOnly = true
            case "--start" where !inspecting: start = true
            default:
                guard !arg.hasPrefix("-"), input == nil else {
                    throw MigrationError("Unexpected argument: \(arg)")
                }
                input = arg
            }
        }
        guard let input else { throw MigrationError("Specify a VMware folder or VMX file") }
        source = URL(fileURLWithPath: input)
        if start && (convertOnly || dryRun) {
            throw MigrationError("--start is incompatible with --convert-only or --dry-run")
        }
    }
}

func printJSON(_ object: some Encodable) throws {
    print(String(decoding: try Migration.json(object), as: UTF8.self))
}

func printPlan(_ plan: Plan, network: Bool) {
    print("\(plan.name) | \(plan.guest) | x86_64 / Q35 / QEMU")
    print(
        "RAM: \(plan.memory) MiB | CPU: \(plan.cores) | Display: \(plan.display.rawValue) | Firmware: \(plan.firmware.rawValue)"
    )
    print("Network: \(network ? "shared NAT, isolated from host" : "disabled")")
    for disk in plan.disks { print("\(disk.slot) → \(disk.interface.rawValue): \(disk.path)") }
    for warning in plan.warnings { print("Note: \(warning)") }
}

func runCLI() throws {
    let args = CommandLine.arguments.dropFirst()
    guard let command = args.first, command != "help", !args.contains("--help") else {
        print(help)
        return
    }
    switch command {
    case "--version": print(version)
    case "doctor":
        guard args.count == 1 else { throw MigrationError("doctor takes no arguments") }
        let qemu = try QEMU.discover()
        print(try ProcessRunner.run(qemu.executable, ["--version"]).stdout)
        let installed = try UTM.version()
        print("UTM: \(installed)")
        try UTM.requireSupportedVersion(installed)
    case "inspect", "migrate":
        let inspecting = command == "inspect"
        let options = try Options(args.dropFirst(), inspecting: inspecting)
        let vmx = try VMware.locate(options.source)
        let plan = try VMware.plan(vmx, overrides: options.settings)
        if !options.json { printPlan(plan, network: options.network) }
        if inspecting || options.dryRun {
            if options.json { try printJSON(plan) }
            return
        }
        let output =
            options.output
            ?? vmx.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(vmx.deletingPathExtension().lastPathComponent + "-UTM")
        let report = try Migration.execute(
            plan: plan, output: output, qemu: QEMU.discover(), convertOnly: options.convertOnly,
            network: options.network, start: options.start
        )
        if options.json {
            try printJSON(report)
        } else {
            print("Result: \(report.phase)")
            print("Report: \(output.path)/migration-report.json")
            if let id = report.vmID { print("VM ID: \(id)") }
        }
    default: throw MigrationError("Unknown command: \(command). Use --help.")
    }
}

do {
    try runCLI()
} catch {
    Migration.log("Error: \(error.localizedDescription)")
    exit(1)
}
