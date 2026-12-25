#!/bin/bash
# Stop the runner and remove the app. Running jobs finish first. The data stays.
set -euo pipefail
LABEL=local.gha-controller
TARGET="/Applications/Runnerlet.app"
while pkill -f "^$TARGET/Contents/MacOS/"; do sleep 0.2; done
echo "Waiting for the running jobs to finish…"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
while launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1; do sleep 1; done
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$TARGET"
echo "Removed. Your settings and your history are still in ~/Library/Application Support/gh-runner."
echo "Your tokens are still in the keychain, under the name Runnerlet. Keychain Access shows and deletes them."
echo "Run 'container system stop' to stop the container service too."
