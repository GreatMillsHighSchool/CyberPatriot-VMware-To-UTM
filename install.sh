#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ $(uname -s) != Darwin ]]; then echo 'This installer requires macOS.' >&2; exit 1; fi
if ! command -v swift >/dev/null; then echo 'Install Xcode Command Line Tools: xcode-select --install' >&2; exit 1; fi
swift --version
swift build -c release
bin="$(swift build -c release --show-bin-path)/vmware-to-utm"
mkdir -p "$HOME/.local/bin"
if [[ -e "$HOME/.local/bin/vmware-to-utm" || -L "$HOME/.local/bin/vmware-to-utm" ]]; then
  backup="$HOME/.local/bin/vmware-to-utm.backup.$(date +%Y%m%d-%H%M%S).$$"
  mv "$HOME/.local/bin/vmware-to-utm" "$backup"
  printf 'Previous command saved as %s\n' "$backup"
fi
install -m 755 "$bin" "$HOME/.local/bin/vmware-to-utm"
printf '\nInstalled: %s\n' "$HOME/.local/bin/vmware-to-utm"
printf 'If needed, add to your PATH: export PATH="$HOME/.local/bin:$PATH"\n'
printf 'Next: ~/.local/bin/vmware-to-utm doctor\n'
