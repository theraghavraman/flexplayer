# Install, upgrade and rollback (FlexPlayer 1.7.1)

## Clean install
- **Android:** install the APK for the phone's ABI (most phones: arm64-v8a); allow installs from the browser or file manager when asked. First launch asks for video access; "Allow limited access" (Android 14+) shows only the chosen videos.
- **macOS:** open the DMG and drag FlexPlayer to Applications. A signed and notarized build opens normally; an engineering build needs System Settings → Privacy & Security → Open Anyway.
- **Windows:** run the setup (installs for the current user, no admin prompt) or unzip the portable build and run `FlexPlayer.exe`. An unsigned build shows SmartScreen.

## Upgrade
- **Android from 1.6.x / 1.7.0:** installs in place if both are signed with the FlexPlayer key (`qa/compare_signing.sh` proves it). History, bookmarks, playlists and settings stay.
- **Android from before 1.6.0 (different key):** Android refuses the update. Uninstall the old app first. Data is lost: history and settings live in app storage, and from 1.7.1 Android backup is off, so they cannot be restored from a backup either. Playlists and favorites must be recreated.
- **macOS:** replace the app in Applications; settings stay in the user's Library.
- **Windows:** run the new setup over the old one (same AppId); settings live in the user profile and stay. Uninstall leaves settings in the profile.

## Rollback
- **Android:** a lower versionCode cannot install over a higher one. Rolling back means uninstalling 1.7.1 (data lost) and installing 1.7.0. Prefer a forward fix.
- **macOS / Windows:** install the previous version over the current one; settings written by 1.7.1 are read by 1.7.0 (no format changes in 1.7.1).
- **GitHub release:** if a published release is bad, mark it as pre-release or edit its notes to point to the fix; do not replace its files. Publish the fix as 1.7.2 (`python3 scripts/set_version.py 1.7.2+13`).

## Forward fix
1. Fix on `main`, bump the version and build number, add `RELEASE_NOTES_1.7.2.md`.
2. Tag `v1.7.2`, approve the `release` environment, review and publish the draft.
