import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/models/models.dart';

const devicePushApiBase = 'https://flclash-push-7e3b.pages.dev';
const _syncPath = '/api/v1/sync';
const _maxApiResponseBytes = 64 * 1024;

class DevicePushApiClient {
  DevicePushApiClient({
    HttpClient Function()? clientFactory,
    this.connectTimeout = const Duration(seconds: 10),
    this.totalTimeout = const Duration(seconds: 20),
    this.maxRedirects = 3,
  }) : _clientFactory = clientFactory ?? (() => HttpClient());

  final HttpClient Function() _clientFactory;
  final Duration connectTimeout;
  final Duration totalTimeout;
  final int maxRedirects;

  static final Uri _syncUri = Uri.parse('$devicePushApiBase$_syncPath');

  Future<DevicePushSyncResponse> sync({
    required DevicePushIdentity identity,
    required String appVersion,
    required String userAgent,
    SubscriptionInfo? usage,
  }) async {
    final usageJson = usage == null || (usage.total <= 0 && usage.expire <= 0)
        ? null
        : {
            'used': usage.upload + usage.download,
            'total': usage.total,
            'expire': usage.expire,
          };
    final body = utf8.encode(
      json.encode({
        'device_id': identity.deviceId,
        'device_code': identity.deviceCode,
        'device_secret': identity.deviceSecret,
        'app_version': appVersion,
        if (usageJson != null) 'usage': usageJson,
      }),
    );
    final response = await _send(
      method: 'POST',
      uri: _syncUri,
      body: body,
      userAgent: userAgent,
      headers: const {'Accept': 'application/json'},
      maxBytes: _maxApiResponseBytes,
    );
    Object? decoded;
    try {
      decoded = json.decode(utf8.decode(response.bytes));
    } on FormatException {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    if (decoded is! Map) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    return DevicePushSyncResponse.fromJson(
      Map<String, Object?>.from(decoded),
      expectedDeviceId: identity.deviceId,
    );
  }

  Future<SubscriptionDownload> downloadSubscription(
    String url, {
    required String userAgent,
  }) async {
    final parsed = Uri.tryParse(url.trim());
    if (parsed == null ||
        parsed.scheme.toLowerCase() != 'https' ||
        parsed.host.isEmpty) {
      throw const DevicePushException(DevicePushError.invalidSubscriptionUrl);
    }
    late final ({Uri uri, Map<String, Object> headers}) target;
    try {
      target = downloadTarget(url.trim());
    } on FormatException {
      throw const DevicePushException(DevicePushError.invalidSubscriptionUrl);
    } on ArgumentError {
      throw const DevicePushException(DevicePushError.invalidSubscriptionUrl);
    }
    final response = await _send(
      method: 'GET',
      uri: target.uri,
      userAgent: userAgent,
      headers: {
        'Accept': '*/*',
        for (final entry in target.headers.entries)
          entry.key: entry.value.toString(),
      },
      maxBytes: maxSubscriptionDownloadBytes,
    );
    final bytes = decompressUnlabeled(response.bytes);
    if (bytes.isEmpty) {
      throw const DevicePushException(DevicePushError.empty);
    }
    final header = response.headers['subscription-userinfo']?.firstOrNull;
    SubscriptionInfo? info;
    if (header != null && header.trim().isNotEmpty) {
      final parsedInfo = SubscriptionInfo.formHString(header);
      if (parsedInfo.upload > 0 ||
          parsedInfo.download > 0 ||
          parsedInfo.total > 0 ||
          parsedInfo.expire > 0) {
        info = parsedInfo;
      }
    }
    return SubscriptionDownload(bytes: bytes, subscriptionInfo: info);
  }

  Future<_HttpResult> _send({
    required String method,
    required Uri uri,
    required String userAgent,
    required Map<String, String> headers,
    required int maxBytes,
    List<int>? body,
  }) async {
    if (uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
      throw const DevicePushException(DevicePushError.invalidSubscriptionUrl);
    }
    final allowedHost = uri.host;
    var target = uri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (target.scheme.toLowerCase() != 'https' ||
          target.host != allowedHost ||
          target.userInfo.isNotEmpty) {
        throw DevicePushException(
          hop == 0
              ? DevicePushError.invalidSubscriptionUrl
              : DevicePushError.redirect,
        );
      }
      final client = _clientFactory()
        ..connectionTimeout = connectTimeout
        ..badCertificateCallback = ((_, _, _) => false);
      try {
        final request = await client
            .openUrl(method, target)
            .timeout(connectTimeout);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.userAgentHeader, userAgent);
        request.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        request.headers.set(HttpHeaders.pragmaHeader, 'no-cache');
        for (final entry in headers.entries) {
          request.headers.set(entry.key, entry.value);
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.contentLength = body.length;
          request.add(body);
        }
        final response = await request.close().timeout(totalTimeout);
        final status = response.statusCode;
        if (const {301, 302, 303, 307, 308}.contains(status)) {
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null || hop == maxRedirects) {
            throw const DevicePushException(DevicePushError.redirect);
          }
          final next = target.resolve(location);
          if (next.scheme.toLowerCase() != 'https' ||
              next.host != allowedHost ||
              next.userInfo.isNotEmpty) {
            throw const DevicePushException(DevicePushError.redirect);
          }
          target = next;
          continue;
        }
        if (status != HttpStatus.ok) {
          throw const DevicePushException(DevicePushError.server);
        }
        final bytes = await _readBounded(
          response,
          maxBytes,
        ).timeout(totalTimeout);
        return _HttpResult(
          headers: _headersOf(response.headers),
          bytes: bytes,
        );
      } on DevicePushException {
        rethrow;
      } on TimeoutException {
        throw const DevicePushException(DevicePushError.timeout);
      } on IOException {
        throw const DevicePushException(DevicePushError.network);
      } on FormatException {
        throw const DevicePushException(DevicePushError.invalidResponse);
      } finally {
        client.close(force: true);
      }
    }
    throw const DevicePushException(DevicePushError.redirect);
  }

  Future<Uint8List> _readBounded(
    HttpClientResponse response,
    int maxBytes,
  ) async {
    if (response.contentLength > maxBytes) {
      throw const DevicePushException(DevicePushError.tooLarge);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > maxBytes) {
        throw const DevicePushException(DevicePushError.tooLarge);
      }
    }
    return builder.takeBytes();
  }

  Map<String, List<String>> _headersOf(HttpHeaders headers) {
    final result = <String, List<String>>{};
    headers.forEach((name, values) {
      result[name.toLowerCase()] = List<String>.of(values);
    });
    return result;
  }
}

class _HttpResult {
  const _HttpResult({required this.headers, required this.bytes});

  final Map<String, List<String>> headers;
  final Uint8List bytes;
}

class SubscriptionDownload {
  const SubscriptionDownload({required this.bytes, this.subscriptionInfo});

  final Uint8List bytes;
  final SubscriptionInfo? subscriptionInfo;
}

class DevicePushSyncResponse {
  const DevicePushSyncResponse({
    required this.subscriptionUrl,
    required this.displayName,
    required this.revision,
    required this.syncAfterSeconds,
  });

  final String? subscriptionUrl;
  final String? displayName;
  final Object? revision;
  final int? syncAfterSeconds;

  factory DevicePushSyncResponse.fromJson(
    Map<String, Object?> json, {
    required String expectedDeviceId,
  }) {
    if (json['ok'] != true) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    final deviceId = json['device_id'];
    if (deviceId is! String || deviceId != expectedDeviceId) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    final subscriptionUrl = json['subscription_url'];
    final displayName = json['display_name'];
    if ((subscriptionUrl != null && subscriptionUrl is! String) ||
        (displayName != null && displayName is! String)) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    final syncAfter = json['sync_after_seconds'];
    int? syncAfterSeconds;
    if (syncAfter != null) {
      if (syncAfter is! num) {
        throw const DevicePushException(DevicePushError.invalidResponse);
      }
      syncAfterSeconds = syncAfter.toInt();
    }
    final url = (subscriptionUrl as String?)?.trim();
    final name = (displayName as String?)?.trim();
    return DevicePushSyncResponse(
      subscriptionUrl: url == null || url.isEmpty ? null : url,
      displayName: name == null || name.isEmpty ? null : name,
      revision: json['revision'],
      syncAfterSeconds: syncAfterSeconds,
    );
  }
}
