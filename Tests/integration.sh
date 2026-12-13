#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
command -v qemu-img >/dev/null || { echo 'qemu-img required for real integration tests' >&2; exit 1; }
command -v qemu-io >/dev/null || { echo 'qemu-io required for real integration tests' >&2; exit 1; }
swift build
cli="$(swift build --show-bin-path)/vmware-to-utm"
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
for format in monolithicSparse twoGbMaxExtentSparse; do
  src="$root/$format"
  mkdir "$src"
  capacity=16M
  if [[ "$format" == twoGbMaxExtentSparse ]]; then capacity=2300M; fi
  qemu-img create -f vmdk -o "subformat=$format" "$src/Debian disk.vmdk" "$capacity"
  qemu-io -f vmdk -c 'write -P 0x5a 0 64k' "$src/Debian disk.vmdk"
  if [[ "$format" == twoGbMaxExtentSparse ]]; then
    qemu-io -f vmdk -c 'write -P 0x9d 2200M 64k' "$src/Debian disk.vmdk"
  fi
  cat > "$src/test.vmx" <<VMX
guestOS = "debian12-64"
memsize = "4096"
numvcpus = "2"
scsi0:0.present = "TRUE"
scsi0:0.fileName = "Debian disk.vmdk"
VMX
  plan=$("$cli" migrate "$src" --dry-run --json)
  grep -Eq '"memory" *: *8192,' <<< "$plan"
  grep -Eq '"cores" *: *4,' <<< "$plan"
  grep -Eq '"display" *: *"virtio-vga-gl"' <<< "$plan"
  [[ ! -e "$root/test-UTM" ]]
  custom=$("$cli" inspect "$src/test.vmx" --memory 3072 --cores 2 --display vga)
  grep -Fq 'RAM: 3072 MiB | CPU: 2 | Display: VGA' <<< "$custom"
  if "$cli" inspect "$src" --display unknown; then echo 'Invalid display accepted' >&2; exit 1; fi
  "$cli" migrate "$src" --convert-only --output "$root/$format-out"
  qemu-img compare -f vmdk -F qcow2 "$src/Debian disk.vmdk" "$root/$format-out/disk-1.qcow2"
  if "$cli" migrate "$src" --convert-only --output "$root/$format-out"; then echo 'Duplicate output was not rejected' >&2; exit 1; fi
  if [[ "$format" == twoGbMaxExtentSparse ]]; then
    extent=$(find "$src" -name '*-s002.vmdk' -print -quit)
    [[ -n "$extent" ]] || { echo 'Expected a second VMDK extent' >&2; exit 1; }
    mv "$extent" "$extent.missing"
    if "$cli" migrate "$src" --convert-only --output "$root/missing-out"; then echo 'Missing extent was not rejected' >&2; exit 1; fi
  fi
done
echo 'Real QEMU integration checks passed.'
