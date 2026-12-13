# vmware-to-utm

Import a powered-off x86_64 Linux VMware VM into UTM on Apple Silicon. The CLI converts and verifies the disks, creates a Q35 VM, then checks the saved hardware and the independent disk copies UTM attached.

New imports use **8192 MiB RAM, 4 CPU cores and the GPU-accelerated `virtio-vga-gl` display**, even when the VMX specifies different resources. Use `--display vga` for guests that need a basic display.

## Install

On Apple Silicon with macOS 14 or later and a Swift 6 toolchain, run

```sh
brew install cdenihan/tap/vmware-to-utm
```

Homebrew installs QEMU. Install [UTM](https://getutm.app/) 5.0.9 or later separately for full imports. The first time you run `doctor` or import a VM, macOS may ask for permission to control UTM. You can inspect and convert disks without UTM.

## Usage

Pass a folder containing one VMX or the path to a specific `.vmx` file.

```sh
vmware-to-utm doctor
vmware-to-utm inspect ~/Downloads/Mint
vmware-to-utm migrate ~/Downloads/Mint
```

The VM stays powered off unless you pass `--start`. To preview custom settings, run

```sh
vmware-to-utm migrate ~/Downloads/Mint --dry-run --memory 4096 --cores 2 --display vga
```

- Use `--json` for a machine-readable plan or report. Progress goes to stderr.
- Use `--convert-only` to verify and save QCOW2 disks without contacting UTM.
- Use `--no-network` to disable the default shared network with host isolation.
- Use `--firmware efi` or `--firmware bios` to override VMX firmware detection. Missing firmware defaults to BIOS. EFI boot entries may need repair because VMware NVRAM is not copied.
- Use `--interface` to override disk interfaces. NVMe stays NVMe. Other disks default to IDE for compatibility.
- Use `--name` and `--output` to choose a new VM name and output directory. Existing names and directories are never overwritten.

## Before importing

Use a trusted, fully shut down VM with all VMDK segments present. Only x86_64 Linux VMX files with up to four disks are supported. Snapshots, encrypted disks, virtual TPMs, Secure Boot and suspended VMs are unsupported.

Allow space for twice the disks' total virtual capacity plus overhead. The default output directory is `<VMX basename>-UTM` beside the source folder. It contains the verified QCOW2 files and `migration-report.json`. UTM stores its own copies. On failure, check the report and UTM before retrying. Keep the source until you verify guest boot and disk mounts.

## Development

Use Swift 6 or later from Xcode or the Command Line Tools. [mise](https://mise.jdx.dev/) runs the project tasks with the Swift toolchain already selected on your Mac. The integration tests also need QEMU.

```sh
mise run cli help
mise run cli inspect ~/Downloads/Mint --json
mise run test
mise run integration
mise run build
```

`mise run ci` runs the unit tests, converts disposable monolithic and split VMDKs, and builds `.build/release/vmware-to-utm`. It does not contact UTM. Use `mise run lint` to check Swift formatting or `mise run fmt` to apply it.

The CLI builds independently of mise with `swift build -c release`.
