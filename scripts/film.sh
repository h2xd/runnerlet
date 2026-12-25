#!/bin/zsh
# Makes the film again, with its sound, in about two minutes:
#
#   scripts/film.sh                    everything
#   scripts/film.sh stills 28.4 40     only these seconds, as pictures to look at
#   scripts/film.sh stills --app 28.4  the same, after a change of the app
#
# It writes docs/film.mp4 for the website, and one with more
# detail to dist/film/runnerlet.mp4. All that it needs on the way is in
# /tmp/ghr-film. The data comes from EngineDemo, so nothing in the film is real.
# It needs no screen, and it plays no sound.
set -euo pipefail
cd "${0:A:h}/.."
work=/tmp/ghr-film
film=docs/film.mp4

usage() { sed -n '2,6s/^# \{0,1\}//p' "$0" >&2; exit 2; }
stills=() isNew=1
if (( $# )); then
  [[ $1 == stills ]] || usage
  shift
  isNew=0
  [[ ${1:-} == --app ]] && { isNew=1; shift; }
  stills=("$@")
  (( $#stills )) || usage
fi
mkdir -p $work/{parts,stills,pieces} dist/film
[[ -f $work/parts/overview.png ]] || isNew=1

build=(swift build --package-path app --scratch-path /tmp/ghr-kit-tests)
for product in EngineDemo Gallery; do
  $build --product $product >$work/build.log || { cat $work/build.log; exit 1; }
done
programs=$($build --show-bin-path)

jobs=() engines=()
trap 'kill $engines $jobs 2>/dev/null || true; rm -rf $work/engines' EXIT
gallery() { "$programs/Gallery" "$@" -AppleLocale en_US; }
# All steps that run at the same time, or nothing at all.
finish() { for job in $jobs; do wait $job || { echo "A step failed, see above." >&2; exit 1; }; done; jobs=() }

if (( isNew )); then
  echo "The pictures of the app"
  rm -rf $work/parts $work/engines
  mkdir -p $work/{parts,engines}
  groups=(windows exact-1 exact-2)
  for group in $groups; do
    "$programs/EngineDemo" tour $work/engines/$group >$work/$group.log 2>&1 &
    engines+=($!)
  done
  for group in $groups; do
    until [[ -S $work/engines/$group/engine.sock ]]; do
      kill -0 $engines || { cat $work/$^groups.log; exit 1; }
      sleep 0.1
    done
    gallery $work/engines/$group/engine.sock $work film-parts $group >/dev/null &
    jobs+=($!)
  done
fi

if (( $#stills )); then
  finish
  rm -f $work/stills/*.png(N)
  gallery - $work film-stills $stills | sed "s|.*|$work/&.png|"
  exit
fi

gallery - $work film-sound &
sound=$!
finish
wait $sound
echo "The film"
for piece in 0 1 2 3; do
  gallery - $work film-piece $piece &
  jobs+=($!)
done
finish
echo "The files, and a check of each"
for size in silent small-silent; do
  gallery - $work film-join $size &
  jobs+=($!)
done
finish
cp $work/film.mp4 dist/film/runnerlet.mp4
cp $work/small-film.mp4 $film
ls -lh $film dist/film/runnerlet.mp4
