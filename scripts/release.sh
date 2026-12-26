#!/bin/bash
# Makes the files of a release in dist/release: Runnerlet.dmg for the number in VERSION with
# its signature for the updater, and notes.md for the page on GitHub. It publishes nothing, and prints how to do it.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=$(cat VERSION)
TAG=v$VERSION
ADDRESS=https://raw.githubusercontent.com/h2xd/runnerlet/$TAG/docs/releases
NOTES=docs/releases/$VERSION.md
for file in "$NOTES" "docs/releases/$VERSION.webp"; do
  [ -f "$file" ] || { echo "$file is missing. The skill make-release says how to make it." >&2; exit 1; }
done

scripts/build.sh --release
[ -z "$(git status --porcelain)" ] || echo "Some changes are not committed, so this is only good for a test." >&2

WORK=$(mktemp -d "${TMPDIR:-/tmp}/runnerlet-release.XXXXXX")
DISK=
trap '[ -z "$DISK" ] || hdiutil detach -quiet "$DISK" || true; rm -rf "$WORK"' EXIT
# Without a window. Another disk with this name may be there already, so the place varies.
mount() { DISK=$(hdiutil attach -nobrowse "$@" | sed -n 's#.*\(/Volumes/.*\)$#\1#p'); }
unmount() { hdiutil detach -quiet "$DISK"; DISK=; }
BUILD=(swift build --package-path app --scratch-path /tmp/ghr-kit-tests)
"${BUILD[@]}" --product Gallery >"$WORK/build.log" || { cat "$WORK/build.log"; exit 1; }
GALLERY=$("${BUILD[@]}" --show-bin-path)/Gallery
mkdir -p "$WORK/files/.background" dist/release
ditto dist/Runnerlet.app "$WORK/files/Runnerlet.app"
ln -s /Applications "$WORK/files/Applications"
"$GALLERY" - "$WORK" disk-image >/dev/null
tiffutil -cathidpicheck "$WORK"/disk-image{,@2x}.png -out "$WORK/files/.background/background.tiff" >/dev/null 2>&1
cp app/Resources/AppIcon.icns "$WORK/files/.VolumeIcon.icns"
hdiutil create -quiet -volname Runnerlet -fs HFS+ -size 60m -format UDRW -srcfolder "$WORK/files" "$WORK/open.dmg"
mount "$WORK/open.dmg"
"$GALLERY" - "$DISK" disk-window
SetFile -a C "$DISK"
unmount
hdiutil convert -quiet "$WORK/open.dmg" -format ULMO -o "$WORK/Runnerlet.dmg"

# Look at the finished file the way a new user gets it.
hdiutil verify -quiet "$WORK/Runnerlet.dmg"
mount -readonly "$WORK/Runnerlet.dmg"
codesign --verify --deep --strict "$DISK/Runnerlet.app"
FOUND=$(plutil -extract CFBundleShortVersionString raw "$DISK/Runnerlet.app/Contents/Info.plist")
[ "$FOUND" = "$VERSION" ] || { echo "The app says $FOUND and not $VERSION." >&2; exit 1; }
unmount

# The app installs only an update with this signature. macOS asks for the password of the
# Mac, because the key in the keychain trusts no program.
"$GALLERY" - "$WORK" sign "$WORK/Runnerlet.dmg"
mv -f "$WORK/Runnerlet.dmg" "$WORK/Runnerlet.dmg.signature" dist/release/
mv -f "$WORK/disk-preview.png" dist/release/window.png
HASH=$(shasum -a 256 dist/release/Runnerlet.dmg | cut -d ' ' -f 1)
# On GitHub the notes stand alone, so the picture needs its full address, and the title is that of the page.
sed -e 1d -e "s#]($VERSION.webp)#]($ADDRESS/$VERSION.webp)#" "$NOTES" > dist/release/notes.md
printf '\nSHA-256 of `Runnerlet.dmg`: `%s`\n' "$HASH" >> dist/release/notes.md
TITLE=$(sed -n '1s/^# //p' "$NOTES")
echo "Made dist/release/Runnerlet.dmg $VERSION ($(du -h dist/release/Runnerlet.dmg | cut -f 1 | tr -d ' '))"
echo "To publish it, once the tag $TAG is on GitHub:"
echo "  gh release create $TAG dist/release/Runnerlet.dmg dist/release/Runnerlet.dmg.signature --title \"$TITLE\" --notes-file dist/release/notes.md"
