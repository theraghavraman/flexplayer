#!/usr/bin/env bash
# Owner-side: Developer ID signing, notarization and stapling of FlexPlayer.app,
# then the zip and disk image are rebuilt from the signed app and verified.
# Nothing here runs in CI. Needs a Mac with Xcode command-line tools and:
#   DEVELOPER_ID   the signing identity, e.g. "Developer ID Application: Name (TEAMID)"
#   NOTARY_PROFILE a keychain profile made once with
#                  xcrun notarytool store-credentials <profile> --apple-id <id> --team-id <TEAMID>
# Usage: bash packaging/macos/sign_and_notarize.sh <FlexPlayer.app> <version> <out-dir>
set -euo pipefail
app="$1"; version="$2"; out="$3"
: "${DEVELOPER_ID:?Set DEVELOPER_ID}"; : "${NOTARY_PROFILE:?Set NOTARY_PROFILE}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
entitlements="$root/native/macos/Runner/Release.entitlements"
mkdir -p "$out"

echo "Architectures:"; lipo -archs "$app/Contents/MacOS/FlexPlayer"
find "$app/Contents/Frameworks" -maxdepth 2 \( -name '*.dylib' -o -name '*.framework' \) | while read -r lib; do
  echo "  $(basename "$lib"): $(lipo -archs "$lib" 2>/dev/null || lipo -archs "$lib/$(basename "${lib%.framework}")" 2>/dev/null || echo '?')"
done

# Inside out: nested libraries and frameworks first, then the app, all with the
# hardened runtime and a secure timestamp (both required for notarization).
find "$app/Contents" \( -name '*.dylib' -o -name '*.framework' \) -print0 | sort -rz |
  xargs -0 -I{} codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID" {}
codesign --force --timestamp --options runtime --entitlements "$entitlements" --sign "$DEVELOPER_ID" "$app"
codesign --verify --deep --strict --verbose=2 "$app"

zip="$out/FlexPlayer-v$version-macOS.zip"
ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=4 "$app"

# Ship the stapled app.
rm -f "$zip"; ditto -c -k --keepParent "$app" "$zip"
dmg="$out/FlexPlayer-v$version-macOS.dmg"
bash "$root/packaging/macos/make_dmg.sh" "$app" "$dmg"
codesign --force --timestamp --sign "$DEVELOPER_ID" "$dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=4 "$dmg"
(cd "$out" && shasum -a 256 "$(basename "$zip")" "$(basename "$dmg")")
echo "Signed and notarized. Record the identity class (Developer ID) and the notary submission ids above."
