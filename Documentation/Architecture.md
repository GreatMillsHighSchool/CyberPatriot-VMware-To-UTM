# Architecture and qualification

## Implementation

- `Sources/MigrationCore/VMware.swift`: case-insensitive VMX parsing, escaped characters, supported guest/firmware detection, active disk discovery and overrides. Explicitly rejects selected unsafe or unsupported cases.
- `ProcessRunner.swift`: Foundation Process argument arrays, no shell interpolation, temporary capture files to avoid pipe deadlocks, streamed conversion output.
- `QEMU.swift`: format-specific inspection, backing chain rejection, conservative free-space check, QCOW2 conversion, consistency check, byte-content comparison, post-import independent disk verification.
- `UTM.swift`: constant AppleScript and separate argv; creates a Q35 machine, configures CPU/RAM/firmware/display/drive interfaces and isolated NAT, reads settings and disk paths back, optionally starts by UUID. No private UTM plist writes. Version 5.0.9+ is required because earlier versions do not expose attached sources reliably. The actual UTM-attached QCOW2 is compared against the verified preparation copy; `guest size` is not relied on because the documented field is not serialized by current UTM source implementation.
- `Migration.swift`: preflight, stateful report, ordered conversion and provision, never automatically deletes a VM. On a crash or timeout inspect UTM before retrying.
- `VMwareToUTM/main.swift`: dependency-free CLI, inspection, dry run, convert-only, provisioning and Finder action preparation. This uses a small local parser instead of external Swift Argument Parser to keep the package self-contained and buildable offline. The project uses one core target rather than five separate libraries; boundaries are file-level.

All command subprocesses are local. The tool never attempts to modify original VMware data. Lock checks are best-effort, not a substitute for shutting down the source. An external VMDK descriptor may reference further extents; only use trusted input packages. No guest agent is required to provision; no automatic guest boot detection is claimed.

## macOS acceptance checklist (not executed in the build environment)

1. Install/update UTM to at least 5.0.9, install QEMU, and run `swift test`, `bash Tests/integration.sh`, and `./install.sh` on the Mac.
2. Run `vmware-to-utm doctor` and grant Apple Events consent if prompted. If UTM scripting syntax is rejected, inspect its local dictionary using Script Editor → File → Open Dictionary → UTM, and report the exact error.
3. Inspect the original Debian VMX and confirm absent firmware defaults to BIOS, one active logical disk and source segment availability. `--dry-run` must not create a file or VM.
4. Run a full migration with a new name. Verify report phase `provisioned`, UUID, attached drive paths, original source unchanged and both QEMU comparisons successful. Confirm UTM shows Q35, x86_64, hypervisor off, UEFI off for BIOS, IDE disk and graphical display.
5. Start in UTM and confirm Debian reaches a login prompt or desktop. Check data, disk mounts and network behavior. The report deliberately leaves `bootVerified: false`.
6. Repeat with an EFI Linux guest that has a valid fallback loader; check UEFI enabled. Repair boot entry manually if necessary. Also test multiple disks and overrides before relying on them.
7. Run Finder Quick Action against a disposable source. Confirm it creates a new VM, writes logs, displays notification or opens error log. Verify duplicate-name/output cases do not overwrite.

## Design decisions

The package targets macOS 14 and Swift 6, but core code is portable for Linux tests. Finder integration uses documented Automator actions and a one-time manual registration rather than undocumented workflow serialization. UTM's AppleScript supports start directly, so there is no separate utmctl dependency. VM bundles are not exported; the tool registers the VM directly in UTM. Conversion and verification are intentionally expensive rather than trading integrity for speed. No signing, publishing, or license assignment was performed; the source is supplied for the user to evaluate.
