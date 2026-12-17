#!/bin/bash
# Build, copy to ~/Applications and start FireVol at every login.
set -euo pipefail
cd "$(dirname "$0")"
LABEL=io.github.florianfreyd.firevol
APP="$HOME/Applications/FireVol.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

./build.sh
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
rm -rf "$APP" && cp -R build/FireVol.app "$APP"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/FireVol</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "FireVol installed and running. Log: ~/Library/Logs/FireVol.log"
