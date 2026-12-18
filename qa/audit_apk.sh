#!/usr/bin/env bash
# Security audit of built release APKs: checks that the audit's manifest
# hardening survived the build, and that the APKs are signed with the
# FlexPlayer release key (when EXPECT_CERT_SHA256 is set).
# Usage: bash qa/audit_apk.sh path/to/*.apk
set -euo pipefail
tools="$(ls -d "${ANDROID_HOME:?ANDROID_HOME not set}"/build-tools/* | sort -V | tail -1)"
aapt2="$tools/aapt2"
apksigner="$tools/apksigner"
fail=0
check() { if eval "$2"; then echo "PASS $1"; else echo "FAIL $1"; fail=1; fi; }
for apk in "$@"; do
  name="$(basename "$apk")"
  manifest="$("$aapt2" dump xmltree --file AndroidManifest.xml "$apk")"
  check "$name: cleartext traffic off" 'grep -q "usesCleartextTraffic(0x[0-9a-f]*)=false" <<<"$manifest"'
  check "$name: not debuggable" '! grep -q "debuggable(0x[0-9a-f]*)=true" <<<"$manifest"'
  check "$name: Sentry waits for consent" 'grep -A2 "io.sentry.auto-init" <<<"$manifest" | grep -q "=false"'
  check "$name: no HLS playlist handlers" '! grep -qi "mpegurl" <<<"$manifest"'
  check "$name: no network security override" '! grep -q "networkSecurityConfig" <<<"$manifest"'
  certs="$("$apksigner" verify --print-certs "$apk" 2>&1)" && ok=0 || ok=$?
  check "$name: signature verifies" '[[ $ok == 0 ]]'
  check "$name: not signed with the Android debug key" '! grep -q "CN=Android Debug" <<<"$certs"'
  if [[ -n "${EXPECT_CERT_SHA256:-}" ]]; then
    want="$(tr -d ':' <<<"$EXPECT_CERT_SHA256" | tr 'A-F' 'a-f')"
    check "$name: signed with the FlexPlayer release key" 'grep -q "certificate SHA-256 digest: $want" <<<"$certs"'
  fi
done
exit "$fail"
