#!/bin/zsh
# Turns AppIcon.icon into the two files the app carries. Needs Xcode; ./build.sh only copies the results.
#   AppIcon.icns  one fixed picture, for older versions of macOS
#   Assets.car    the light and dark versions, which macOS switches between
set -e
cd "${0:A:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
work="$(mktemp -d)"
trap 'rm -r "$work"' EXIT
preview="$DEVELOPER_DIR/../Applications/Icon Composer.app/Contents/Executables/ictool"
"$preview" AppIcon.icon --export-image --output-file "$work/full.png" --platform macOS --rendition Default --width 824 --height 824 --scale 1 >/dev/null
# Older icons keep a clear margin around the tile.
sips --padToHeightWidth 1024 1024 "$work/full.png" --out "$work/1024.png" >/dev/null
set="$work/AppIcon.iconset"
mkdir "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s "$work/1024.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$work/1024.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o AppIcon.icns
echo "Made AppIcon.icns"
mkdir "$work/out"
"$DEVELOPER_DIR/usr/bin/actool" "$PWD/AppIcon.icon" --compile "$work/out" --platform macosx --minimum-deployment-target 14.0 \
  --app-icon AppIcon --output-partial-info-plist "$work/partial.plist" --errors --warnings > "$work/log" 2>&1 || { cat "$work/log"; exit 1; }
[[ -f "$work/out/Assets.car" ]] || { cat "$work/log"; exit 1; }
mv "$work/out/Assets.car" .
echo "Made Assets.car"
