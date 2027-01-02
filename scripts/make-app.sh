#!/bin/bash
# Builds dist/SingBing.app, or <folder>/SingBing.app if a folder is named, with the helper that measures songs inside it, both in Apple's sandbox.
# Nothing leaves this Mac: no notarizing, no time stamp from Apple.
# It brings the same lock as test.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
lock="(version 1)(allow default)(deny file-write* (subpath \"$HOME/Music\") (subpath \"$HOME/Music Copy\"))"
build=(--disable-sandbox -c release --scratch-path .build/app)
for product in SingBing Measurer; do sandbox-exec -p "$lock" swift build "${build[@]}" --product "$product"; done
made=$(sandbox-exec -p "$lock" swift build "${build[@]}" --show-bin-path)

# Made beside the old one and swapped in at the end, so that a running SingBing isn't changed under its feet.
out=${1:-dist}
new=$out/new/SingBing.app
helper=$new/Contents/XPCServices/Measurer.xpc
rm -rf "$out/new"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources" "$helper/Contents/MacOS"
cp "$made/SingBing" "$new/Contents/MacOS/"
cp "$made/Measurer" "$helper/Contents/MacOS/"
cp Config/Info.plist "$new/Contents/"
cp Config/Measurer-Info.plist "$helper/Contents/Info.plist"
[ ! -d Resources ] || rsync -a --exclude .DS_Store Resources/ "$new/Contents/Resources/"
# What takes songs apart: 250 MB that stay out of git. Without it the app is complete, and says so in Karaoke and Inside the Song.
parts=InsideTheSong/Model/SongParts.mpsgraphpackage
if [ -d "$parts" ]; then cp -R "$parts" "$new/Contents/Resources/"; else echo "No $parts: built without what takes songs apart."; fi
# What the modules bring along themselves.
find "$made" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$new/Contents/Resources/" \;
number=$((100 + $(git rev-list --count HEAD)))
for plist in "$new/Contents/Info.plist" "$helper/Contents/Info.plist"; do plutil -replace CFBundleVersion -string "$number" "$plist"; done

# The folder that was picked stays open to SingBing only while its signature stays the same,
# so a certificate on this Mac is better than none. SINGBING_SIGNATURE=- signs without one.
identity=${SINGBING_SIGNATURE:-$(security find-identity -v -p codesigning | awk '/"Apple Development/ { print $2 }' | sort | head -1)}
[ -n "$identity" ] || echo "No Apple Development certificate: signed without one. The music folder may have to be picked again after each build."
sign=(codesign --force --timestamp=none --options runtime --sign "${identity:--}")
"${sign[@]}" --entitlements Config/Measurer.entitlements "$helper"
"${sign[@]}" --entitlements Config/SingBing.entitlements "$new"
codesign --verify --deep --strict "$new"

rm -rf "$out/SingBing.app"
mv "$new" "$out/SingBing.app"
rmdir "$out/new"
echo "Built $out/SingBing.app"
