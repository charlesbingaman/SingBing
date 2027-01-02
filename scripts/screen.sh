#!/bin/bash
# Builds drive.swift or sheet.swift with what they share and runs it: scripts/screen.sh <drive|sheet> <SingBing.app> <folder>
# They take over the pointer, the keyboard and the screen, so this is for a Mac that nobody sits at, such as GitHub's.
set -euo pipefail
[ $# -eq 3 ] || { echo "screen.sh <drive|sheet> <SingBing.app> <folder for pictures>"; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
# Only a file of this name may have code outside of functions when there is more than one.
cp "$here/$1.swift" "$work/main.swift"
swiftc -O -warnings-as-errors "$here/hands.swift" "$here/paper.swift" "$work/main.swift" -o "$work/$1"
if [ "${CI:-}" = true ]; then
  # The Dock lies over the control strip, and Tab reaches buttons only with this setting. Both only on GitHub's Mac.
  defaults write com.apple.dock autohide -bool true
  defaults write com.apple.dock autohide-delay -float 1000
  killall Dock || true
  defaults write -g AppleKeyboardUIMode -int 3
  # It makes every surface solid, so that the choice of glass would do nothing.
  defaults write com.apple.universalaccess reduceTransparency -bool false || sudo defaults write "$HOME/Library/Preferences/com.apple.universalaccess" reduceTransparency -bool false || true
fi
"$work/$1" "$2" "$3" || failed=1
if [ "$1" = drive ]; then
  # The song views have their sheets here, where there is time left.
  cp "$here/sheet.swift" "$work/main.swift"
  swiftc -O -warnings-as-errors "$here/hands.swift" "$here/paper.swift" "$work/main.swift" -o "$work/views"
  SINGBING_SHEET=views "$work/views" "$2" "$3" || failed=1
fi
exit ${failed:-0}
