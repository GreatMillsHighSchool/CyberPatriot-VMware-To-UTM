# Compatibility and troubleshooting

| Configuration | Policy |
| --- | --- |
| x86_64 Linux VMX | Initial supported scope, runtime acceptance pending |
| Split sparse VMDK | Pass descriptor to QEMU; all extents must be present |
| Monolithic VMDK | QEMU conversion |
| BIOS | Explicit BIOS or assumed if firmware omitted |
| UEFI | Explicit EFI or override; NVRAM is not transferred |
| SCSI | IDE/SATA fallback by default, SCSI override available |
| NVMe | NVMe default; override if needed |
| Multiple disks | Up to 4; boot order and mounts require manual verification |
| UTM <5.0.9 | Convert-only, then manual UTM import |
| Windows, ARM, OVF/OVA, encryption, secure boot, TPM, snapshots, suspended VM | Out of scope |

## UEFI shell / no boot device

Check `migration-report.json`, including phase and source/attached disk paths. If migration passed, confirm VMX firmware. Missing firmware defaults to BIOS. A BIOS-installed Debian guest may show MBR block devices in the UEFI shell but no EFI filesystem. Turn UEFI off for that guest. An EFI-installed guest may require reconstructing its boot entry because VMware NVRAM is not copied. Do not blindly reinstall or toggle firmware after a real boot has been verified.

## Disk is tiny or missing segments

The physical size of a sparse QCOW2 is not its virtual size. The tool validates both exact virtual capacity and logical contents, including the imported disk. Do not select individual VMDK segments in UTM. If QEMU cannot open a descriptor, restore missing extents from the original distribution. Never use `--salvage` for a normal verified conversion.

## Permissions / unavailable UTM scripting

Allow only the necessary Automation permissions for Terminal or Automator in System Settings. Ensure UTM is installed as an application named UTM and is up to date. Do not disable Gatekeeper or SIP. If the scripting API cannot be used, run `--convert-only` and manually import the resulting QCOW2 into UTM. The CLI does not work around macOS security controls.

## Failure and recovery

Migration does not overwrite output folders or existing VM names. Partial and verified files are retained with the last report when possible. If provisioning began, check UTM before retrying; an Apple Events timeout can leave a created VM. Do not manually delete any file UTM uses. To retry, choose a new `--name` and `--output`, or carefully remove only an independently confirmed failed VM using the UTM GUI. Original VMware files should be kept until the converted guest is verified.

The conservative storage check can reject sparse VMs that would fit in practice. Free additional space; the tool does not provide an unsafe bypass. If you have customized where UTM stores VMs, check that volume separately. Host isolation is not a substitute for trusting the guest; use `--no-network` when appropriate.
