#!/bin/bash
# Stop FireVol and remove it.
LABEL=io.github.florianfreyd.firevol
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/FireVol.app"
defaults delete "$LABEL" 2>/dev/null || true
echo "FireVol removed. You can also remove it from System Settings > Privacy & Security."
