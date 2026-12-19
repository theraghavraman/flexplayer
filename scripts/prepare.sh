#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
platform="${1:-}"
case "$platform" in
  android|macos|windows|linux) ;;
  *) echo "Usage: bash scripts/prepare.sh android|macos|windows|linux" >&2; exit 2 ;;
esac
if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter is required. Install it from https://docs.flutter.dev/install" >&2
  exit 1
fi
if [[ "$platform" == linux && "$(uname -s)" != Linux ]]; then
  echo "Linux builds require Linux." >&2; exit 1
fi
if [[ "$platform" == macos && "$(uname -s)" != Darwin ]]; then
  echo "macOS builds require macOS and Xcode." >&2; exit 1
fi
# Generate native scaffold separately; never replace the supplied Dart code or pubspec.
if [[ ! -d "$root/$platform" ]]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  flutter create --no-pub --org com.flexplayer --project-name flexplayer --platforms "$platform" "$tmp/flexplayer"
  cp -R "$tmp/flexplayer/$platform" "$root/$platform"
  if [[ ! -f "$root/.metadata" ]]; then
    cp "$tmp/flexplayer/.metadata" "$root/.metadata"
  fi
fi
# Apply supplied native customizations. These overlay files are the source of truth.
cp -R "$root/native/$platform/." "$root/$platform/"
if [[ "$platform" == macos ]]; then
  sed -i '' 's/^PRODUCT_NAME = .*/PRODUCT_NAME = FlexPlayer/' macos/Runner/Configs/AppInfo.xcconfig
fi
if [[ "$platform" == windows ]]; then
  # FlexPlayer.exe, "FlexPlayer" in the title bar and in the file's details.
  perl -pi -e 's/set\(BINARY_NAME "flexplayer"\)/set(BINARY_NAME "FlexPlayer")/' windows/CMakeLists.txt
  perl -pi -e 's/L"flexplayer"/L"FlexPlayer"/' windows/runner/main.cpp
  perl -pi -e 's/com\.flexplayer/FlexPlayer/g; s/"flexplayer"/"FlexPlayer"/g; s/flexplayer\.exe/FlexPlayer.exe/g' windows/runner/Runner.rc
fi
# Release APKs: sign with the FlexPlayer key when one is supplied, so every
# release installs over the previous one. Without it, Flutter's debug key is used.
if [[ "$platform" == android && -n "${FLEXPLAYER_KEYSTORE:-}" ]]; then
  gradle="android/app/build.gradle.kts"
  if [[ ! -f "$gradle" ]]; then
    echo "Expected $gradle from flutter create; cannot add release signing." >&2; exit 1
  fi
  if ! grep -q flexplayerRelease "$gradle"; then
    cat >> "$gradle" <<'EOF'

// Added by scripts/prepare.sh: release signing from FLEXPLAYER_KEYSTORE*.
android {
    signingConfigs {
        create("flexplayerRelease") {
            storeFile = file(System.getenv("FLEXPLAYER_KEYSTORE"))
            storePassword = System.getenv("FLEXPLAYER_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("FLEXPLAYER_KEY_ALIAS") ?: "flexplayer"
            keyPassword = System.getenv("FLEXPLAYER_KEYSTORE_PASSWORD")
            storeType = "pkcs12"
        }
    }
    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.getByName("flexplayerRelease")
        }
    }
}
EOF
  fi
fi
flutter pub get
