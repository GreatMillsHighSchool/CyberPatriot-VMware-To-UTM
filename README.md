# VMware to UTM — V3 (3.0.0)

A local, CLI-first Swift utility for migrating **powered-off x86_64 Linux VMware VMX folders** to UTM on Apple Silicon. Converts VMDKs (including split disks), verifies logical contents, provisions UTM using its AppleScript API, and verifies the actual imported drives before optionally starting the VM. No cloud service, credentials, or changes to original VMware files.

**Release status:** implementation candidate; portable Swift build and tests have been run on Linux. Real QEMU and macOS acceptance testing are required before calling this production-ready. Your original Debian image is not included.

## Requirements

- Apple Silicon Mac, macOS 14 or newer (provisional package deployment target).
- Swift 6.0 or newer from Xcode or Command Line Tools.
- Homebrew QEMU (`brew install qemu`).
- UTM **5.0.9 or newer** for full provisioning/attached-drive verification. Older versions can use `--convert-only` and import the QCOW2 manually. Upgrade UTM only through its normal distribution channel.
- Source VM fully shut down; all VMDK extents present. Do not open the VM in VMware during migration. Use trusted VM images only.
- Space for two copies of the sum of disk virtual capacities plus overhead (conservative estimate; sparse disks may consume far less). UTM's actual storage volume can differ, so check it manually if customized.

## Install

Open Terminal, `cd` into the extracted project folder, then run:

```sh
brew install qemu
./install.sh
export PATH="$HOME/.local/bin:$PATH"
vmware-to-utm doctor
```

The installer builds from source, installs to `~/.local/bin`, and backs up a prior command at that path. It does not edit your shell configuration. To make PATH persistent, add `export PATH="$HOME/.local/bin:$PATH"` once to `~/.zshrc` yourself. If Swift is not installed, use `xcode-select --install` first and make sure your selected toolchain supports Swift 6.

On the first `doctor` invocation, macOS may ask whether Terminal can control UTM. Allow it if you want the integration. If refused, review System Settings → Privacy & Security → Automation. `doctor` checks dependency access and the minimum UTM version; it is not a full AppleScript compilation or guest boot test.

## First migration

```sh
vmware-to-utm inspect ~/Downloads/cp19_tr2_m_deb12
vmware-to-utm migrate ~/Downloads/cp19_tr2_m_deb12 --dry-run
vmware-to-utm migrate ~/Downloads/cp19_tr2_m_deb12
```

Drag your actual source folder into Terminal instead of using the example path. Use `--name 'Debian test'` if a VM by the same name already exists. The expected result for the supplied screenshot scenario is x86_64 Q35 emulation, firmware BIOS when unspecified, IDE disk, and no hypervisor. Confirm the output against your actual VMX before migrating.

The default output is a new sibling folder named `<VMX basename>-UTM` containing verified `disk-1.qcow2` (plus any additional disks) and `migration-report.json`. UTM also imports its own independent copy. The tool keeps verified copies on success and partial/recovery files on failure. It will never silently overwrite a VM or output folder. Choose `--output` and `--name` for a new attempt. Do not delete recovery files until you have verified the new VM boots.

Start the VM in UTM manually, or add `--start` to request startup immediately. Startup is not proof that the guest OS boots. No guest files are changed by the migration engine itself.

## Finder Quick Action (one-time setup)

```sh
vmware-to-utm install-integration finder
```

This prepares the native Automator shell action and opens Automator and TextEdit. macOS does not provide a documented CLI for creating a Finder Quick Action workflow, so this final registration is manual (no fragile GUI scripting or private workflow schema).

1. Create a new **Quick Action** in Automator.
2. At the top, set workflow receives **files or folders** in **Finder**.
3. Add **Run Shell Script**, set shell to `/bin/zsh`, and set **Pass input** to **as arguments**.
4. Paste the prepared script from TextEdit (also in `Integrations/Finder/Run-Shell-Script.sh`). Save as **Convert VMware to UTM**.
5. Right-click the VMware folder or VMX file → Quick Actions → Convert VMware to UTM. Enable the action in Finder extensions if it is not shown. macOS may request Automation permission again for Automator.

The Quick Action runs the same CLI synchronously, shows a success notification, and opens the log in TextEdit on failure. Logs are in `~/Library/Logs/VMwareToUTM/`. No terminal window is required for future migrations. Notification delivery depends on your macOS settings. Multiple selected items run sequentially; the action stops after the first failure.

## Options

```sh
vmware-to-utm --help
vmware-to-utm inspect /path/to/source --json
vmware-to-utm migrate /path/to/source --convert-only
vmware-to-utm migrate /path/to/source --firmware efi --memory 4096 --cores 4 --interface ide
vmware-to-utm migrate /path/to/source --no-network
vmware-to-utm migrate /path/to/source --output /path/to/new-output --name 'Debian migrated' --start
```

`--dry-run` validates the VMX and source disk filenames without starting QEMU or UTM or writing migration output. It does not prove extent integrity or sufficient free space. `--json` emits plan/report JSON on stdout, with conversion progress on stderr. `--convert-only` also works on Linux with Swift and QEMU.

## Compatibility and recovery

See [compatibility and troubleshooting](Documentation/Compatibility.md) and [architecture and qualification](Documentation/Architecture.md). Secure Boot, encryption, snapshots/backing chains, TPM, suspended state, Windows, ARM guests, OVF/OVA and external VMX disk paths are out of scope. Up to four disks are provisioned in deterministic VMX slot order; actual multidisk boot order must be verified. UEFI NVRAM is not transferred and EFI boot repair may be required. Use `--firmware` to override the BIOS default where appropriate.

## Build and test

```sh
swift test
swift build -c release
bash Tests/integration.sh
```

The third command requires actual `qemu-img` and `qemu-io` and creates disposable monolithic and split fixtures, including a second extent. The CI workflow runs it on macOS. It does not start UTM or verify a bootable guest. See the acceptance checklist before using the tool for an important VM.

## Reference documentation

- [Apple Foundation Process](https://developer.apple.com/documentation/foundation/process) and [FileManager](https://developer.apple.com/documentation/foundation/filemanager)
- [Apple Automator Quick Actions](https://support.apple.com/guide/automator/create-workflows-aut7cac58839/mac)
- [Swift Package Manager](https://www.swift.org/documentation/package-manager/) and [Swift Testing](https://www.swift.org/blog/announcing-swift-6/)
- [UTM scripting reference](https://docs.getutm.app/scripting/reference/), [examples](https://docs.getutm.app/scripting/cheat-sheet/), and [5.0.9 changes](https://github.com/utmapp/UTM/discussions/8186)
- [QEMU image utility](https://www.qemu.org/docs/master/tools/qemu-img.html)
