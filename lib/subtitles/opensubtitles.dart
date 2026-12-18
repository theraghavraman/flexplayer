import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show Uint8List;

import '../network/bounded_http.dart';
import '../playback_policy.dart';
import '../version.dart';
import 'subtitle_query.dart';

/// An OpenSubtitles failure, worded for people.
class OpenSubtitlesException implements Exception {
  const OpenSubtitlesException(this.message, {this.status});

  final String message;
  final int? status;

  @override
  String toString() => message;
}

/// A granted download: a short-lived link plus the remaining daily quota.
class SubtitleDownload {
  const SubtitleDownload({required this.link, required this.fileName, this.remaining, this.resetTime});

  final String link;
  final String fileName;
  final int? remaining;
  final String? resetTime;
}

class OpenSubtitlesLogin {
  const OpenSubtitlesLogin({required this.token, required this.host, this.allowedDownloads, this.level});

  final String token;
  final String host;
  final int? allowedDownloads;
  final String? level;
}

/// Minimal client for the OpenSubtitles.com REST API (api.opensubtitles.com/api/v1).
///
/// Every request carries the consumer API key and a "FlexPlayer vX" user
/// agent; downloads also carry the user token when signed in. GET parameters
/// are sorted and lower-cased, as the API asks, so it does not redirect.
class OpenSubtitlesClient {
  OpenSubtitlesClient({required this.apiKey, this.token, String? host, this.userAgent = kUserAgent, this.cancellation})
      : host = normalizeHost(host);

  static const String kUserAgent = 'FlexPlayer v$kVersion';
  static const String defaultHost = 'api.opensubtitles.com';

  final String apiKey;
  final String? token;
  final String host;
  final String userAgent;

  static const _maxApiBytes = 2 * 1024 * 1024;
  static const _maxSubtitleBytes = 8 * 1024 * 1024;

  /// Stops in-flight requests when the user withdraws consent.
  final HttpCancellation? cancellation;

  /// "https://vip-api.opensubtitles.com/api/v1/" → "vip-api.opensubtitles.com".
  static String normalizeHost(String? value) {
    var h = (value ?? '').trim().toLowerCase();
    h = h.replaceFirst(RegExp(r'^[a-z]+://'), '');
    final slash = h.indexOf('/');
    if (slash >= 0) h = h.substring(0, slash);
    final valid = RegExp(r'^[a-z0-9.-]+\.opensubtitles\.(com|org)$').hasMatch(h);
    return valid ? h : defaultHost;
  }

  /// Query string for /subtitles: keys sorted, values lower-cased, spaces as "+".
  static String searchQuery({
    String? moviehash,
    String? query,
    int? season,
    int? episode,
    int? year,
    required List<String> languages,
  }) {
    final langs = languages.map((l) => l.toLowerCase().trim()).where((l) => RegExp(r'^[a-z]{2}(-[a-z]{2})?$').hasMatch(l)).toSet().toList()
      ..sort();
    final params = <String, String>{
      if (episode != null) 'episode_number': '$episode',
      if (langs.isNotEmpty) 'languages': langs.join(','),
      if (moviehash != null && moviehash.isNotEmpty) 'moviehash': moviehash.toLowerCase(),
      if (query != null && query.trim().isNotEmpty) 'query': query.trim().toLowerCase(),
      if (season != null) 'season_number': '$season',
      if (year != null) 'year': '$year',
    };
    final keys = params.keys.toList()..sort();
    return [
      // Language codes are [a-z-] only; keeping the commas unescaped matches the API's own form.
      for (final k in keys) k == 'languages' ? '$k=${params[k]}' : '$k=${Uri.encodeQueryComponent(params[k]!)}',
    ].join('&');
  }

  Future<List<SubtitleResult>> search({
    String? moviehash,
    String? query,
    int? season,
    int? episode,
    int? year,
    required List<String> languages,
  }) async {
    final qs = searchQuery(
      moviehash: moviehash,
      query: query,
      season: season,
      episode: episode,
      year: year,
      languages: languages,
    );
    final reply = await _send('GET', Uri.parse('https://$host/api/v1/subtitles?$qs'), withToken: false);
    if (reply.status != 200) throw _failure(reply, 'search');
    return SubtitleResult.parseSearch(_json(reply.body));
  }

  Future<SubtitleDownload> requestDownload(int fileId) async {
    final reply = await _send('POST', Uri.parse('https://$host/api/v1/download'), body: {'file_id': fileId});
    if (reply.status != 200) throw _failure(reply, 'download');
    final json = _json(reply.body);
    if (json is! Map) throw const OpenSubtitlesException('OpenSubtitles sent an unexpected reply.');
    final link = json['link'];
    if (link is! String || link.isEmpty) {
      throw OpenSubtitlesException(json['message']?.toString() ?? 'OpenSubtitles did not return a download link.');
    }
    return SubtitleDownload(
      link: link,
      fileName: (json['file_name'] ?? '').toString(),
      remaining: json['remaining'] is num ? (json['remaining'] as num).toInt() : null,
      resetTime: json['reset_time']?.toString(),
    );
  }

  Future<OpenSubtitlesLogin> login(String username, String password) async {
    final reply = await _send(
      'POST',
      Uri.parse('https://$defaultHost/api/v1/login'),
      body: {'username': username, 'password': password},
      withToken: false,
    );
    if (reply.status != 200) throw _failure(reply, 'login');
    final json = _json(reply.body);
    if (json is! Map) throw const OpenSubtitlesException('OpenSubtitles sent an unexpected reply.');
    final token = json['token'];
    if (token is! String || token.isEmpty) {
      throw const OpenSubtitlesException('OpenSubtitles did not accept the sign-in.');
    }
    final user = json['user'] is Map ? json['user'] as Map : const <String, Object?>{};
    return OpenSubtitlesLogin(
      token: token,
      host: normalizeHost(json['base_url']?.toString()),
      allowedDownloads: user['allowed_downloads'] is num ? (user['allowed_downloads'] as num).toInt() : null,
      level: user['level']?.toString(),
    );
  }

  /// CDN redirects carry only the user agent and must stay on HTTPS.
  static Future<Uint8List> fetchFile(String link, {HttpCancellation? cancellation}) =>
      _handleErrors(() => boundedHttp((http) async {
        var url = webUri(link);
        for (var redirects = 0; redirects <= 4 && url != null; redirects++) {
          final request = await http.getUrl(url);
          request.followRedirects = false;
          request.headers.set(HttpHeaders.userAgentHeader, kUserAgent);
          final response = await request.close();
          if (response.statusCode == 200) return readBoundedBody(response, _maxSubtitleBytes);
          if (!isHttpRedirect(response.statusCode)) {
            throw OpenSubtitlesException('The subtitle download failed (HTTP ${response.statusCode}).');
          }
          final location = response.headers.value(HttpHeaders.locationHeader);
          url = location == null ? null : webUri(url.resolve(location).toString());
          // Limit redirect bodies as well, before trying the next URL.
          if (url != null && redirects < 4) await readBoundedBody(response, _maxApiBytes);
        }
        throw const OpenSubtitlesException('OpenSubtitles did not provide a secure download link.');
      }, cancellation: cancellation));

  Future<_Reply> _send(String method, Uri uri, {Object? body, bool withToken = true}) =>
      _handleErrors(() => boundedHttp((http) async {
        final request = await http.openUrl(method, uri);
        request.followRedirects = false;
        request.headers.set('Api-Key', apiKey);
        request.headers.set(HttpHeaders.userAgentHeader, userAgent);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        final t = token;
        if (withToken && t != null && t.isNotEmpty) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $t');
        }
        if (body != null) {
          final data = utf8.encode(jsonEncode(body));
          request.headers.contentType = ContentType.json;
          request.contentLength = data.length;
          request.add(data);
        }
        final response = await request.close();
        return _Reply(response.statusCode, utf8.decode(await readBoundedBody(response, _maxApiBytes), allowMalformed: true));
      }, cancellation: cancellation));

  static Future<T> _handleErrors<T>(Future<T> Function() send) async {
    try {
      return await send();
    } on TimeoutException {
      throw const OpenSubtitlesException('OpenSubtitles did not answer in time. Check the connection and try again.');
    } on SocketException {
      throw const OpenSubtitlesException('No connection to OpenSubtitles. Check the internet connection.');
    } on HandshakeException {
      throw const OpenSubtitlesException('A secure connection to OpenSubtitles could not be made.');
    } on HttpException catch (e) {
      throw OpenSubtitlesException('OpenSubtitles connection failed: ${e.message}');
    }
  }

  static Object? _json(String body) {
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static OpenSubtitlesException _failure(_Reply reply, String action) {
    final json = _json(reply.body);
    String? message;
    if (json is Map) {
      message = json['message']?.toString();
      final errors = json['errors'];
      if ((message == null || message.isEmpty) && errors is List && errors.isNotEmpty) {
        message = errors.join(' ');
      }
    }
    switch (reply.status) {
      case 401:
        return OpenSubtitlesException(
          action == 'login'
              ? 'OpenSubtitles did not accept that username and password.'
              : 'OpenSubtitles did not accept the API key${action == 'download' ? ' or sign-in' : ''}. Check it in Online subtitles settings.',
          status: 401,
        );
      case 403:
        return OpenSubtitlesException(message ?? 'OpenSubtitles refused the request.', status: 403);
      case 406:
        return OpenSubtitlesException(
          message ?? 'The daily download limit is used up. Sign in to OpenSubtitles for more downloads.',
          status: 406,
        );
      case 429:
        return const OpenSubtitlesException('Too many requests to OpenSubtitles. Wait a minute and try again.', status: 429);
    }
    if (reply.status >= 500) {
      return OpenSubtitlesException('OpenSubtitles is not available right now (HTTP ${reply.status}).', status: reply.status);
    }
    return OpenSubtitlesException(
      message ?? 'OpenSubtitles could not complete the $action (HTTP ${reply.status}).',
      status: reply.status,
    );
  }
}

class _Reply {
  const _Reply(this.status, this.body);

  final int status;
  final String body;
}
