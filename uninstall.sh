#!/bin/bash
set -euo pipefail
shopt -s nullglob

usage() {
    cat <<'HELP'
Usage: ./uninstall.sh [--dry-run] [--keep-finder] [--remove-logs] [--remove-backups]

  --dry-run         Preview changes without removing anything
  --keep-finder     Preserve the Finder Quick Action and setup file
  --remove-logs     Also remove VMwareToUTM Finder migration logs
  --remove-backups  Also remove previous CLI installation backups
  --help            Show this message

Removes the current user's VMware-to-UTM installation. Never removes UTM,
QEMU, Homebrew, virtual machines, disk images, migration reports, repository
files, shell profiles, or other applications.
HELP
}

fail() { printf 'Error: %s\n' "$*" >&2; exit 1; }
warn() { printf 'Warning: %s\n' "$*" >&2; }

dry_run=0
keep_finder=0
remove_logs=0
remove_backups=0
while [[ $# -gt 0 ]]; do
    case "$1" in
        --dry-run) dry_run=1 ;;
        --keep-finder) keep_finder=1 ;;
        --remove-logs) remove_logs=1 ;;
        --remove-backups) remove_backups=1 ;;
        -h|--help) usage; exit 0 ;;
        *) fail "Unknown option: $1 (use --help)" ;;
    esac
    shift
done

[[ $(uname -s) == Darwin ]] || fail 'This uninstaller requires macOS.'
[[ $(id -u) -ne 0 ]] || fail 'Run as your normal user, without sudo.'
[[ -n ${HOME:-} && $HOME == /* && $HOME != / && -d $HOME ]] || fail 'Invalid home directory.'

bin_dir="$HOME/.local/bin"
binary="$bin_dir/vmware-to-utm"
support_dir="$HOME/Library/Application Support/VMwareToUTM"
setup_file="$support_dir/Finder-Shell-Action.txt"
log_dir="$HOME/Library/Logs/VMwareToUTM"
workflow="$HOME/Library/Services/Convert VMware to UTM.workflow"

remove_file() {
    local path=$1
    if [[ -L "$path" || -f "$path" ]]; then
        if [[ $dry_run == 1 ]]; then
            printf 'Would remove: %s\n' "$path"
        else
            /bin/rm -f -- "$path"
            printf 'Removed: %s\n' "$path"
        fi
    elif [[ -e "$path" ]]; then
        warn "Preserving unexpected file type: $path"
    fi
}

remove_empty_dir() {
    local path=$1
    if [[ -d "$path" && ! -L "$path" && $dry_run == 0 ]]; then
        /bin/rmdir -- "$path" 2>/dev/null || true
    fi
}

remove_tree() {
    local path=$1
    if [[ $dry_run == 1 ]]; then
        printf 'Would remove directory: %s\n' "$path"
    else
        /bin/rm -rf -- "$path"
        printf 'Removed directory: %s\n' "$path"
    fi
}

printf 'VMware-to-UTM uninstaller\n\n'
[[ $dry_run == 0 ]] || printf 'Dry run: no files will be removed.\n\n'

remove_file "$binary"

if [[ $keep_finder == 0 ]]; then
    remove_file "$setup_file"
    remove_empty_dir "$support_dir"

    if [[ -L "$workflow" ]]; then
        warn "Preserving symbolic link at Finder workflow path: $workflow"
    elif [[ -d "$workflow" ]]; then
        document="$workflow/Contents/document.wflow"
        # Only remove the documented Quick Action if it references our CLI.
        if [[ -f "$document" && ! -L "$document" ]] && /usr/bin/grep -aFq '.local/bin/vmware-to-utm' "$document"; then
            remove_tree "$workflow"
        else
            warn "Could not identify the Finder workflow safely; remove manually if appropriate: $workflow"
        fi
    elif [[ -e "$workflow" ]]; then
        warn "Preserving unexpected file at Finder workflow path: $workflow"
    fi
fi

if [[ $remove_logs == 1 ]]; then
    if [[ -L "$log_dir" ]]; then
        warn "Preserving symbolic link at log directory: $log_dir"
    elif [[ -d "$log_dir" ]]; then
        remove_tree "$log_dir"
    elif [[ -e "$log_dir" ]]; then
        warn "Preserving unexpected file at log directory: $log_dir"
    fi
elif [[ -e "$log_dir" || -L "$log_dir" ]]; then
    printf 'Preserved logs: %s\n' "$log_dir"
fi

backups=("$bin_dir"/vmware-to-utm.backup.*)
if [[ $remove_backups == 1 ]]; then
    for backup in "${backups[@]}"; do
        # Match the timestamp and PID naming scheme of the installer.
        name=${backup##*/}
        if [[ $name =~ ^vmware-to-utm\.backup\.[0-9]{8}-[0-9]{6}\.[0-9]+$ ]]; then
            remove_file "$backup"
        else
            warn "Preserving unrecognized backup: $backup"
        fi
    done
elif [[ ${#backups[@]} -gt 0 ]]; then
    printf 'Preserved installation backups: %s\n' "$bin_dir"
fi

if [[ $dry_run == 1 ]]; then
    printf '\nPreview complete. Rerun without --dry-run to uninstall.\n'
else
    printf '\nUninstall complete. Open a new Terminal if your shell cached the command.\n'
    printf 'If Finder still shows the Quick Action, reopen Finder or log out and back in.\n'
fi
printf 'UTM, QEMU, Homebrew, VMs, converted disks, reports, and shell profiles were not changed.\n'
