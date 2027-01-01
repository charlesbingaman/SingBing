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
    set -- --filter AppTests "$@"
elif [ $# -gt 0 ]; then
    [ -d "Sources/$1" ] || { echo "No module called $1"; exit 1; }
    export SINGBING_ONLY=$1
    folder=$1
    shift
fi
lock="(version 1)(allow default)(deny file-write* (subpath \"$HOME/Music\") (subpath \"$HOME/Music Copy\"))"
# --disable-sandbox: macOS refuses a sandbox inside another.
exec sandbox-exec -p "$lock" swift test --disable-sandbox --scratch-path ".build/$folder" "$@"
