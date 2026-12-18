import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library/library_store.dart';

/// The build supplies a public Sentry ingest DSN. If it is absent, there is
/// no provider to initialize even if a preference from an older build exists.
class CrashReporting {
  CrashReporting._();
  static final instance = CrashReporting._();

  static const _dsn = String.fromEnvironment('SENTRY_DSN');
  static bool get available {
    final uri = Uri.tryParse(_dsn);
    return uri != null &&
        uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isNotEmpty &&
        uri.pathSegments.isNotEmpty &&
        int.tryParse(uri.pathSegments.last) != null &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  bool _started = false;
  bool _consent = false;

  static bool optedIn(SharedPreferences? prefs) => LibraryStore(prefs).crashReports;

  Future<void> start(SharedPreferences? prefs, String version) async {
    if (!available || !optedIn(prefs)) return;
    _consent = true;
    try {
      await SentryFlutter.init((options) {
        options.dsn = _dsn;
        options.release = 'FlexPlayer@$version';
        options.sendDefaultPii = false;
        options.tracesSampleRate = 0;
        options.sendClientReports = false;
        options.enableNativeCrashHandling = true;
        options.enableAutoSessionTracking = false;
        options.enableAutoPerformanceTracing = false;
        options.enableAutoNativeBreadcrumbs = false;
        options.enableUserInteractionBreadcrumbs = false;
        options.enableUserInteractionTracing = false;
        options.enableWatchdogTerminationTracking = false;
        options.enableAppHangTracking = false;
        options.anrEnabled = false;
        options.captureFailedRequests = false;
        options.recordHttpBreadcrumbs = false;
        options.maxBreadcrumbs = 0;
        options.attachScreenshot = false;

        options.enableNdkScopeSync = false;
        options.reportPackages = false;
        options.beforeSend = (event, _) =>
            _consent ? _diagnosticEvent(event) : null;
      });
      _started = true;
    } catch (_) {
      _consent = false;
      await Sentry.close();
    }
  }

  Future<void> stop() async {
    _consent = false;
    if (!_started) return;
    _started = false;
    await Sentry.close();
  }

  // Free-form Dart error messages can contain paths, URLs and API data.
  // Keep exception types and code locations useful for grouping and diagnosis.
  static SentryEvent? _diagnosticEvent(SentryEvent source) {
    final exceptions = source.exceptions;
    if (exceptions == null || exceptions.isEmpty) return null;
    final identifier = RegExp(r'^[A-Za-z0-9_.$<> ,()]+$');
    final codePath = RegExp(r'^((package|dart):)?[A-Za-z0-9_./-]+$');
    return SentryEvent(
      eventId: source.eventId,
      timestamp: source.timestamp,
      sdk: source.sdk,
      release: source.release,
      environment: source.environment,
      platform: source.platform,
      level: source.level,
      exceptions: [
        for (final error in exceptions.take(8))
          SentryException(
            type: identifier.hasMatch(error.type ?? '')
                ? error.type
                : 'UnhandledError',
            value: 'Unhandled application error',
            stackTrace: SentryStackTrace(
              frames: [
                for (final frame
                    in (error.stackTrace?.frames ?? const <SentryStackFrame>[])
                        .take(100))
                  SentryStackFrame(
                    fileName:
                        codePath.hasMatch(frame.fileName ?? '') &&
                            !frame.fileName!.startsWith('/')
                        ? frame.fileName
                        : null,
                    function: identifier.hasMatch(frame.function ?? '')
                        ? frame.function
                        : null,
                    lineNo: frame.lineNo,
                    colNo: frame.colNo,
                    inApp: frame.inApp,
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
