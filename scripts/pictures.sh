#!/bin/zsh
# Makes the pictures of the README and the app icon again, all of them or only
# those you name: scripts/pictures.sh [names…]
#
# It writes docs/images/<name>.webp and <name>-dark.webp, one docs/images/header.webp, and
# for the name "icon" app/Resources/AppIcon.icns, www/src/images/icon.webp and
# www/public/phone/icon*.png. "share" is www/src/images/share.webp, which a chat shows for a
# link to the website. "release" draws docs/releases/<version>.webp, only when you name it.
# The data comes from EngineDemo, so nothing in them is real, and no screen is needed.
# www/shrink.mjs makes them small, so it needs Node and the packages of www.
set -euo pipefail
cd "${0:A:h}/.."

# The pictures of each scene of EngineDemo.
tour=(header desktop panel limits repos images job macs how pick push menubar look widgets edit colors release)
paused=(pause)
attention=(todo)
empty=(guide)
# Without the picture of the release, which stays as it was on the day of the release.
all=(icon share ${tour:#release} $paused $attention $empty)

names=($all)
(( $# == 0 )) || names=("$@")
known=($all release)
unknown=(${names:|known})
if (( $#unknown )); then
  echo "No picture has the name $unknown. The names are: $known" >&2
  exit 2
fi

[[ -d www/node_modules/sharp ]] && command -v node >/dev/null || {
  echo "This needs Node and the packages of the website: cd www && npm install" >&2
  exit 1
}

# In /tmp, because the path of a socket has little room.
work=$(mktemp -d /tmp/ghr-pictures.XXXXXX)
engines=()
trap 'kill $engines 2>/dev/null || true; rm -rf "$work"' EXIT

build=(swift build --package-path app --scratch-path /tmp/ghr-kit-tests)
for product in EngineDemo Gallery; do
  $build --product $product >"$work/build.log" || { cat "$work/build.log"; exit 1; }
done
programs=$($build --show-bin-path)
gallery=$programs/Gallery
touch "$work/start"

# First, because the setup shows the icon.
if (( $names[(Ie)icon] )); then
  "$gallery" - "$work/AppIcon.iconset" icon >/dev/null
  mkdir "$work/icon"
  cp "$work/AppIcon.iconset/icon_256x256@2x.png" "$work/icon/icon.png"
  node www/shrink.mjs "$work/icon" www/src/images
  mv "$work"/AppIcon.iconset/{icon,icon-512}.png www/public/phone/
  iconutil -c icns "$work/AppIcon.iconset" -o app/Resources/AppIcon.icns
  node www/shrink.mjs app/Resources/AppIcon.icns www/public/phone/icon{,-512}.png
fi

if (( $names[(Ie)share] )); then
  "$gallery" - "$work/share" share >/dev/null
  node www/shrink.mjs "$work/share" www/src/images
fi

mkdir -p docs/images "$work/drawn"
jobs=()
for scene in tour paused attention empty; do
  wanted=(${${(P)scene}:*names})
  (( $#wanted )) || continue
  "$programs/EngineDemo" $scene "$work/$scene" >"$work/$scene.log" 2>&1 &
  engines+=($!)
  until [[ -S "$work/$scene/engine.sock" ]]; do
    kill -0 $engines[-1] 2>/dev/null || { cat "$work/$scene.log"; exit 1; }
    sleep 0.1
  done
  for one two in $wanted; do
    "$gallery" "$work/$scene/engine.sock" "$work/drawn" readme $one $two -AppleLocale en_US &
    jobs+=($!)
  done
done
for job in $jobs; do wait $job; done
if (( $names[(Ie)release] )); then
  mkdir "$work/release"
  mv "$work"/drawn/[0-9]*.png "$work/release/"
  node www/shrink.mjs "$work/release" docs/releases
fi
node www/shrink.mjs "$work/drawn" docs/images

# Gallery leaves out what its scene does not have, so look for each file.
problems=0
for name in $names; do
  case $name in
    icon) files=(app/Resources/AppIcon.icns www/src/images/icon.webp www/public/phone/icon{,-512}.png) ;;
    share) files=(www/src/images/share.webp) ;;
    # Fails when Gallery draws a number that is not in VERSION.
    release) files=(docs/releases/$(<VERSION).webp) ;;
    header) files=(docs/images/header.webp) ;;
    *) files=(docs/images/$name{,-dark}.webp) ;;
  esac
  for file in $files; do
    [[ $file -nt "$work/start" ]] || { echo "Not drawn: $file" >&2; problems=1; }
  done
done
there=(docs/images/*)
shown=(${(fu)"$(grep -o 'docs/images/[a-z0-9.-]*' README.md)"})
for file in ${shown:|there}; do echo "README.md shows it, but it is not there: $file" >&2; problems=1; done
for file in ${there:|shown}; do echo "README.md does not show it: $file" >&2; problems=1; done
exit $problems
