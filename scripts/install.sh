#!/bin/bash
# Build the app, put it into /Applications and open it. Runs as your user, no sudo.
# The runner itself is started from the app, on the Welcome or the General page.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/build.sh
TARGET="/Applications/Runnerlet.app"
# A new folder with a new signature: macOS stops a program whose file changes while it runs.
rm -rf "$TARGET.new"
ditto "dist/Runnerlet.app" "$TARGET.new"
while pkill -f "^$TARGET/Contents/MacOS/"; do sleep 0.2; done
rm -rf "$TARGET"
mv "$TARGET.new" "$TARGET"
open "$TARGET"
echo "Installed. Look for the meters in the menu bar."
