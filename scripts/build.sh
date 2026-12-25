#!/bin/bash
# Build "dist/Runnerlet.app": the Mac app with the engine inside.
# With --release it gets the plain number in VERSION, see scripts/release.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
command -v swift >/dev/null || { echo "Install the Command Line Tools first: xcode-select --install" >&2; exit 1; }

# The app restarts the engine when the versions differ, so each build needs its own.
VERSION=$(cat VERSION)
[ "${1:-}" = --release ] || VERSION=$VERSION-$(date +%m%d%H%M)
NEW=$(mktemp -d "${TMPDIR:-/tmp}/gh-runner-build.XXXXXX")
trap 'rm -rf "$NEW"' EXIT
APP="$NEW/Runnerlet.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Helpers" "$APP/Contents/Resources" dist

for product in Runnerlet gh-runner; do swift build --package-path app -c release --product $product; done
cp app/.build/release/Runnerlet "$APP/Contents/MacOS/Runnerlet"
cp app/.build/release/gh-runner "$APP/Contents/Helpers/"
strip -x "$APP/Contents/MacOS/Runnerlet" "$APP/Contents/Helpers/gh-runner"
cp LICENSE "$APP/Contents/Resources/License.txt"
cp app/Sources/RunnerUI/MenuBar/MenuBarLetters-OFL.txt "$APP/Contents/Resources/"
cp app/Resources/AppIcon.icns "$APP/Contents/Resources/"
# Of two copies of the app, macOS opens the one with the higher build number.
sed "s/__VERSION__/$VERSION/g; s/__BUILD__/$(date +%Y.%-m%d).$((10#$(date +%H%M)))/g" app/Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"

# Signed ad hoc, without a certificate from Apple. So macOS blocks a downloaded copy until the user allows it.
# The keychain gives the tokens only to this very engine, and the hardened runtime keeps
# other programs from loading code into it.
codesign --force --options runtime --sign - --identifier local.gh-runner.engine "$APP/Contents/Helpers/gh-runner"
codesign --force --options runtime --sign - "$APP"
rm -rf "dist/Runnerlet.app"
mv "$APP" dist/
echo "Built dist/Runnerlet.app $VERSION"
