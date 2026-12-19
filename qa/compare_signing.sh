#!/usr/bin/env bash
# Upgrade check: an APK installs over another only when both are signed with
# the same certificate and the new versionCode is higher. Compares two APKs
# with the Android SDK's apksigner and aapt2.
# Usage: bash qa/compare_signing.sh <installed-or-previous.apk> <new.apk>
set -euo pipefail
tools="$(ls -d "${ANDROID_HOME:?ANDROID_HOME not set}"/build-tools/* | sort -V | tail -1)"
cert() { "$tools/apksigner" verify --print-certs "$1" | sed -n 's/.*certificate SHA-256 digest: //p' | head -1; }
code() { "$tools/aapt2" dump badging "$1" | sed -n "s/.*versionCode='\([0-9]*\)'.*/\1/p" | head -1; }
old_cert="$(cert "$1")"; new_cert="$(cert "$2")"
old_code="$(code "$1")"; new_code="$(code "$2")"
echo "old: $1  cert $old_cert  versionCode $old_code"
echo "new: $2  cert $new_cert  versionCode $new_code"
fail=0
if [[ "$old_cert" == "$new_cert" ]]; then echo "PASS same signing certificate"; else echo "FAIL different signing certificate: uninstall needed (app data is lost)"; fail=1; fi
if (( new_code > old_code )); then echo "PASS versionCode increases"; else echo "FAIL versionCode does not increase"; fail=1; fi
exit "$fail"
