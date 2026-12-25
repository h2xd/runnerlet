#!/bin/sh
# Runs the tests with the Command Line Tools, which keep swift-testing outside the default search paths.
# Without arguments, the tests of the app and of the engine run at the same time.
dev=/Library/Developer/CommandLineTools/Library/Developer
cd "$(dirname "$0")/../app" || exit 1
run() {
  swift "$@" --scratch-path /tmp/ghr-kit-tests \
    -Xswiftc -F$dev/Frameworks -Xlinker -rpath -Xlinker $dev/Frameworks -Xlinker -rpath -Xlinker $dev/usr/lib
}
[ $# -gt 0 ] && { run test "$@"; exit; }
run build --build-tests || exit 1
run test --skip-build --ignore-lock --filter '^(Runner(Kit|UI)|FilmStudio)Tests' & kit=$!
run test --skip-build --ignore-lock --filter '^RunnerEngineTests'; engine=$?
wait $kit && exit $engine
