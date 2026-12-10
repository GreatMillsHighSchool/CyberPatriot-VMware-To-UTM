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
