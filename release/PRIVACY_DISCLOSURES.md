# Privacy behavior and draft store disclosures (FlexPlayer 1.7.1)

Written from the 1.7.1 source. Each row still needs one confirmation on a built
app (for example a network capture with a local proxy) before it is published.

## What the app sends, and when

| Feature | Sends | To | When |
|---|---|---|---|
| Local playback, library, thumbnails, screenshots | Nothing | — | Always local |
| Network streams and saved/recent streams | The stream request (address, any credentials in it) | The server the user entered | Only after the user opens it and accepts the consent dialog; HTTPS by default, plain HTTP only with the setting on |
| Media servers (DLNA/UPnP) | SSDP search on the local network; browse requests | Devices on the local network | Only on **Search local network** or **Add by address**; answers pointing outside the local network are ignored |
| Online subtitles (OpenSubtitles) | Title or search text, file hash, chosen languages, app version; sign-in credentials if the user signs in; subtitle id for downloads | OpenSubtitles (HTTPS) | Only after the user enables network requests for subtitles; automatic download has its own opt-in |
| Crash reports (Sentry) | Crash type and stack, app version, device and OS information. Dart reports drop messages that can contain paths or addresses; native (Kotlin/NDK) reports are not filtered by the app | The Sentry project in the build (`SENTRY_DSN`) | Off by default; only after the user turns it on and restarts; builds without a DSN send nothing |
| Error log | Nothing (kept on the device; passwords, link tokens and folder names removed) | — | Off by default |

Stored on the device: watch history, bookmarks, playlists, favorites, settings,
saved stream addresses (can contain passwords), downloaded subtitles. The
OpenSubtitles API key and sign-in token are in the Android Keystore / macOS
Keychain / Windows Credential Manager. From 1.7.1 Android app data is excluded
from cloud backup and device transfer.

## Draft: Google Play Data safety
- Data collected: **Crash logs** and **Diagnostics** (optional, user can turn off; purpose: app functionality/analytics of crashes; processed by Sentry as a service provider). Device or other IDs: confirm against the native Sentry SDK on a capture (installation id).
- Data shared with third parties: none beyond the service provider above. Searches sent to OpenSubtitles happen at the user's request to that service; check Play's current definition of "shared" before answering.
- Encrypted in transit: yes for OpenSubtitles and Sentry; streams follow the address the user enters (plain HTTP only when the user allows it).
- Users can request deletion: crash reports via the Sentry project owner (you); local data by clearing history in Settings or uninstalling.
- No account in FlexPlayer itself; no ads; no location, contacts or photos collected. Media files are read only to play and list them.

## Draft: privacy policy points
1. FlexPlayer plays files on your device and addresses you enter; it has no FlexPlayer account and no ads.
2. Online subtitles, media-server search and crash reports are off until you turn them on, and say what they send when you do.
3. Your history, playlists and settings stay on your device and are not backed up by FlexPlayer.
4. Contact: <owner contact>.

## Apple and Windows
- macOS: not distributed through the Mac App Store, so no privacy label is required; the same policy applies. The app is not sandboxed (needed for general file access); say so if asked.
- Windows: no store listing planned; link the same privacy policy from the release page.
