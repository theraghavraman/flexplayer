# Third-party components in FlexPlayer 1.7.3

Prepared from `pubspec.lock` and the app's configuration. **Status: draft.**
Three items below need the owner's decision before any public download
(section 3). Regenerate section 2 from `pubspec.lock` when dependencies change.

## 1. Native media engine (bundled in every build)

| Component | Comes from | License | What must ship with it |
|---|---|---|---|
| libmpv | media_kit_libs_android_video 1.3.8, media_kit_libs_macos_video 1.1.4, media_kit_libs_windows_video 1.0.11 | mpv: LGPL-2.1-or-later when built with `-Dgpl=false`, otherwise GPL-2.0-or-later | License text; for LGPL, the corresponding mpv source (or a written offer) and the ability to replace the library |
| FFmpeg (libavcodec, libavformat, libavutil, libswscale, libswresample, …) | same packages | LGPL-2.1-or-later, unless built with `--enable-gpl` (GPL-2.0-or-later) or `--enable-version3` (LGPL/GPL v3). `--enable-nonfree` builds cannot be distributed | Same as above, for FFmpeg's source and build configuration |
| Other libraries inside the media engine (for example libass, freetype, harfbuzz, fribidi, dav1d, libplacebo, mbedTLS/OpenSSL) | same packages | Mostly permissive (MIT, BSD, ISC, FTL, Apache-2.0) or LGPL | License texts |
| Sentry native SDKs (sentry-android, sentry-native, sentry-cocoa) | sentry_flutter 10.8.0 | MIT | License text |
| Flutter engine and Dart runtime | Flutter SDK | BSD-3-Clause plus the engine's bundled third-party licenses | Included in the app's NOTICES automatically |

The exact license of the engine **is decided by how media_kit built it**, which
cannot be read from source. Every CI build now writes
`native-inventory-<platform>.json` (by `qa/inventory_native.py`), which lists
each native library with its architecture, SHA-256, FFmpeg/mpv version and any
`--enable-gpl` / `--enable-nonfree` / `--enable-version3` flags found in the binary.

`media_kit_video` 2.0.1 (MIT) is included as a modified copy in
`third_party/media_kit_video/`; its license is kept there and the changes are in
`PATCHES.md`.

## 2. Dart packages (92 in `pubspec.lock`)

Their license texts are bundled automatically into the app's NOTICES and are
shown in **Settings → Licenses** (added in 1.7.1).

| Package | Version | Dependency | Source |
|---|---|---|---|
| archive | 4.7.1 | transitive | hosted |
| args | 2.7.0 | transitive | hosted |
| async | 2.13.1 | transitive | hosted |
| boolean_selector | 2.1.2 | transitive | hosted |
| characters | 1.4.1 | transitive | hosted |
| cli_util | 0.6.2 | transitive | hosted |
| clock | 1.1.3 | transitive | hosted |
| code_assets | 2.2.0 | transitive | hosted |
| collection | 1.19.1 | transitive | hosted |
| crypto | 3.0.8 | transitive | hosted |
| dbus | 0.8.1 | transitive | hosted |
| fake_async | 1.3.3 | transitive | hosted |
| ffi | 2.2.0 | transitive | hosted |
| ffi_leak_tracker | 0.1.2 | transitive | hosted |
| file | 7.0.1 | transitive | hosted |
| fixnum | 1.1.1 | transitive | hosted |
| flutter | 0.0.0 | direct main | sdk |
| flutter_driver | 0.0.0 | transitive | sdk |
| flutter_test | 0.0.0 | direct dev | sdk |
| flutter_web_plugins | 0.0.0 | transitive | sdk |
| fuchsia_remote_debug_protocol | 0.0.0 | transitive | sdk |
| hooks | 2.2.0 | transitive | hosted |
| http | 1.7.0 | transitive | hosted |
| http_parser | 4.1.3 | transitive | hosted |
| image | 4.13.1 | transitive | hosted |
| integration_test | 0.0.0 | direct dev | sdk |
| jni | 1.3.0 | transitive | hosted |
| jni_util | 1.0.1 | transitive | hosted |
| leak_tracker | 11.0.2 | transitive | hosted |
| leak_tracker_flutter_testing | 3.0.10 | transitive | hosted |
| leak_tracker_testing | 3.0.2 | transitive | hosted |
| listen | 1.0.1 | transitive | hosted |
| logging | 1.3.0 | transitive | hosted |
| matcher | 0.12.20 | transitive | hosted |
| material_color_utilities | 0.13.0 | transitive | hosted |
| media_kit | 1.2.6 | direct main | hosted |
| media_kit_libs_android_video | 1.3.8 | transitive | hosted |
| media_kit_libs_ios_video | 1.1.4 | transitive | hosted |
| media_kit_libs_linux | 1.2.1 | transitive | hosted |
| media_kit_libs_macos_video | 1.1.4 | transitive | hosted |
| media_kit_libs_video | 1.0.7 | direct main | hosted |
| media_kit_libs_windows_video | 1.0.11 | transitive | hosted |
| media_kit_video | 2.0.1 | direct main | path (modified copy) |
| meta | 1.19.0 | transitive | hosted |
| objective_c | 9.6.4 | transitive | hosted |
| package_config | 3.0.0 | transitive | hosted |
| package_info_plus | 10.2.2 | transitive | hosted |
| package_info_plus_platform_interface | 4.1.0 | transitive | hosted |
| path | 1.9.1 | transitive | hosted |
| path_provider_linux | 2.2.2 | transitive | hosted |
| path_provider_platform_interface | 2.1.3 | transitive | hosted |
| path_provider_windows | 2.3.0 | transitive | hosted |
| petitparser | 7.3.0 | transitive | hosted |
| platform | 3.2.0 | transitive | hosted |
| plugin_platform_interface | 2.1.8 | transitive | hosted |
| posix | 6.5.4 | transitive | hosted |
| process | 5.0.6 | transitive | hosted |
| pub_semver | 2.2.1 | transitive | hosted |
| record_use | 1.1.1 | transitive | hosted |
| safe_local_storage | 2.0.7 | transitive | hosted |
| sentry | 10.8.0 | transitive | hosted |
| sentry_flutter | 10.8.0 | direct main | hosted |
| shared_preferences | 2.5.6 | direct main | hosted |
| shared_preferences_android | 2.5.5 | transitive | hosted |
| shared_preferences_foundation | 2.6.2 | transitive | hosted |
| shared_preferences_linux | 2.4.1 | transitive | hosted |
| shared_preferences_platform_interface | 2.4.2 | transitive | hosted |
| shared_preferences_web | 2.4.3 | transitive | hosted |
| shared_preferences_windows | 2.4.1 | transitive | hosted |
| sky_engine | 0.0.0 | transitive | sdk |
| source_span | 1.10.2 | transitive | hosted |
| stack_trace | 1.12.2 | transitive | hosted |
| stream_channel | 2.1.4 | transitive | hosted |
| string_scanner | 1.4.1 | transitive | hosted |
| sync_http | 0.3.2 | transitive | hosted |
| synchronized | 3.6.1+3 | transitive | hosted |
| term_glyph | 1.2.2 | transitive | hosted |
| test_api | 0.7.14 | transitive | hosted |
| typed_data | 1.4.0 | transitive | hosted |
| universal_platform | 1.1.0 | transitive | hosted |
| uri_parser | 3.0.2 | transitive | hosted |
| uuid | 4.7.0 | transitive | hosted |
| vector_math | 2.4.4 | transitive | hosted |
| vm_service | 15.4.0 | transitive | hosted |
| wakelock_plus | 1.8.2 | transitive | hosted |
| wakelock_plus_platform_interface | 1.7.0 | transitive | hosted |
| web | 1.1.2 | transitive | hosted |
| webdriver | 3.2.0 | transitive | hosted |
| win32 | 6.4.0 | transitive | hosted |
| xdg_directories | 1.1.0 | transitive | hosted |
| xml | 6.6.1 | direct main | hosted |
| yaml | 3.1.4 | transitive | hosted |

## 3. Owner decisions before public distribution

1. **Media engine license.** Read `native-inventory-*.json` from the release
   candidate's CI run. If no GPL flags appear, the engine is LGPL: publish the
   exact mpv/FFmpeg source or a written offer for each release (media_kit's
   build repositories and tags), and keep the libraries replaceable (they are
   separate shared libraries on all three platforms). If GPL flags appear,
   FlexPlayer as distributed is under GPL-2.0-or-later terms: its own source
   must be offered under the GPL too. If `--enable-nonfree` appears: do not distribute.
2. **Codec patents.** H.264, HEVC, AAC, DTS and TrueHD decoders ship in the
   engine. Patent licensing depends on the countries and channels you distribute
   in; this is a legal question for you, not something a build can settle.
3. **OpenSubtitles API key.** A key passed with `--dart-define` is readable in
   every distributed binary. Either treat it as a public, per-app identifier
   with OpenSubtitles' agreement, or build without it so users add their own.
