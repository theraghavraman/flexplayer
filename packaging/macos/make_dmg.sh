#!/usr/bin/env bash
# Builds the Mac disk image: FlexPlayer.app plus an Applications link, with the
# FlexPlayer logo as the disk's own icon (desktop, Finder window, Get Info).
# Finder's sidebar always draws disks as a plain outline, whatever the icon.
# Usage: bash packaging/macos/make_dmg.sh <FlexPlayer.app> <output.dmg>
set -euo pipefail
app="$1"; out="$2"
root="$(cd "$(dirname "$0")/../.." && pwd)"
png="$root/native/macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png"
work="$(mktemp -d)"
mnt="$work/mnt"
cleanup() { hdiutil detach -quiet "$mnt" 2>/dev/null || true; rm -rf "$work"; }
trap cleanup EXIT

# Volume icon, every size macOS asks for.
mkdir -p "$work/FlexPlayer.iconset" "$work/src" "$mnt"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$png" --out "$work/FlexPlayer.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z "$((s * 2))" "$((s * 2))" "$png" --out "$work/FlexPlayer.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$work/FlexPlayer.iconset" -o "$work/src/.VolumeIcon.icns"

ditto "$app" "$work/src/FlexPlayer.app"
ln -s /Applications "$work/src/Applications"

# A writable image first: the "has custom icon" flag is set on the mounted volume.
hdiutil create -quiet -volname FlexPlayer -srcfolder "$work/src" -fs HFS+ -format UDRW -ov "$work/rw.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mnt" "$work/rw.dmg"
SetFile -a C "$mnt"
hdiutil detach -quiet "$mnt"
rm -f "$out"
hdiutil convert -quiet "$work/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$out"

# Check the result: app, Applications link, icon file and icon flag.
hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$mnt" "$out"
test -d "$mnt/FlexPlayer.app"
test -L "$mnt/Applications"
test -s "$mnt/.VolumeIcon.icns"
GetFileInfo -a "$mnt" | grep -q C
codesign --verify --deep --strict "$mnt/FlexPlayer.app"
hdiutil detach -quiet "$mnt"
echo "Built $out with the FlexPlayer volume icon"
