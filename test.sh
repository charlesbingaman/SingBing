#!/bin/bash
# Builds the backend with warnings as errors and runs its tests.
# Name a module to build and test only Shared and that one, in a build folder of its own: ./test.sh Playback
#
# It brings its own sandbox: everything below it can't change the music folders, whatever the code does.
set -euo pipefail
cd "$(dirname "$0")"
folder=all
if [ "${1:-}" = App ]; then
    # The app needs every module. SINGBING_PICTURES=<folder> also draws its pages to images.
    shift
    folder=app-tests
    # ./test.sh App --filter AppleTests runs only those.
    [ $# -gt 0 ] || set -- --filter AppTests
elif [ $# -gt 0 ]; then
    [ -d "Sources/$1" ] || { echo "No module called $1"; exit 1; }
    export SINGBING_ONLY=$1
    folder=$1
    shift
fi
lock="(version 1)(allow default)(deny file-write* (subpath \"$HOME/Music\") (subpath \"$HOME/Music Copy\"))"
# --disable-sandbox: macOS refuses a sandbox inside another.
mkdir -p .build
log=$(mktemp ".build/test-$folder-XXXXXX")
trap 'rm -f "$log"' EXIT
if sandbox-exec -p "$lock" swift test --disable-sandbox --scratch-path ".build/$folder" "$@" 2>&1 | tee "$log"; then exit 0; fi
# What went wrong once more at the end, because the output is long.
echo "Failed:"
grep -E "✘|error:|unexpected signal|Fatal error" "$log" | sort -u || true
exit 1
