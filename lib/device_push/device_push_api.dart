import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/device_push/device_push_policy.dart';
import 'package:fl_clash/models/models.dart';

const devicePushApiBase = 'https://flclash-push-7e3b.pages.dev';
const _syncPath = '/api/v1/sync';
const _sharesPath = '/api/v1/device/shares';
const _redeemPath = '/api/v1/device/shares/redeem';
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
  static final Uri _sharesUri = Uri.parse('$devicePushApiBase$_sharesPath');
  static final Uri _redeemUri = Uri.parse('$devicePushApiBase$_redeemPath');

  Future<DevicePushSyncResponse> sync({
    required DevicePushIdentity identity,
    required String appVersion,
    required String userAgent,
    SubscriptionInfo? usage,
    List<DevicePushUsage> usages = const [],
    DevicePushClientUsage? clientUsage,
  }) async {
    final body = utf8.encode(
      json.encode(
        devicePushSyncPayload(
          identity: identity,
          appVersion: appVersion,
          usage: usage,
          usages: usages,
          clientUsage: clientUsage,
        ),
      ),
    );
    final response = await _send(
      method: 'POST',
      uri: _syncUri,
      body: body,
      userAgent: userAgent,
      headers: const {'Accept': 'application/json'},
      maxBytes: _maxApiResponseBytes,
      allowedStatuses: const {200, 403},
    );
    if (response.statusCode == 403) {
      Map<String, Object?> json;
      try {
        json = _decodeJsonMap(response.bytes);
      } on DevicePushException {
        json = const {};
      }
      return DevicePushSyncResponse.fromBlockedJson(json);
    }
    final json = _decodeJsonMap(response.bytes);
    return DevicePushSyncResponse.fromJson(
      json,
      expectedDeviceId: identity.deviceId,
    );
  }

  Future<DevicePushShare> createShare({
    required DevicePushIdentity identity,
    required String subscriptionId,
    required String userAgent,
  }) async {
    final body = utf8.encode(
      json.encode({
        'device_id': identity.deviceId,
        'device_code': identity.deviceCode,
        'device_secret': identity.deviceSecret,
        'subscription_id': subscriptionId,
      }),
    );
    final response = await _send(
      method: 'POST',
      uri: _sharesUri,
      body: body,
      userAgent: userAgent,
      headers: const {'Accept': 'application/json'},
      maxBytes: _maxApiResponseBytes,
      allowedStatuses: const {200, 400, 403, 404, 409},
    );
    final json = _decodeJsonMap(response.bytes);
    if (response.statusCode != 200 || json['ok'] != true) {
      throw _serverError(json);
    }
    return DevicePushShare.fromJson(json);
  }

  Future<DevicePushRedeemResult> redeemShare({
    required DevicePushIdentity identity,
    required String code,
    required String userAgent,
  }) async {
    final body = utf8.encode(
      json.encode({
        'device_id': identity.deviceId,
        'device_code': identity.deviceCode,
        'device_secret': identity.deviceSecret,
        'code': code,
      }),
    );
    final response = await _send(
      method: 'POST',
      uri: _redeemUri,
      body: body,
      userAgent: userAgent,
      headers: const {'Accept': 'application/json'},
      maxBytes: _maxApiResponseBytes,
      allowedStatuses: const {200, 400, 403, 404, 409},
    );
    final json = _decodeJsonMap(response.bytes);
    if (response.statusCode != 200 || json['ok'] != true) {
      throw _serverError(json);
    }
    return DevicePushRedeemResult.fromJson(json);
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
      if (devicePushHasUsage(parsedInfo)) {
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
    Set<int> allowedStatuses = const {200},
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
        if (!allowedStatuses.contains(status)) {
          throw const DevicePushException(DevicePushError.server);
        }
        final bytes = await _readBounded(
          response,
          maxBytes,
        ).timeout(totalTimeout);
        return _HttpResult(
          statusCode: status,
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

Map<String, Object?> _decodeJsonMap(Uint8List bytes) {
  Object? decoded;
  try {
    decoded = json.decode(utf8.decode(bytes));
  } on FormatException {
    throw const DevicePushException(DevicePushError.invalidResponse);
  }
  if (decoded is! Map) {
    throw const DevicePushException(DevicePushError.invalidResponse);
  }
  return Map<String, Object?>.from(decoded);
}

DevicePushException _serverError(Map<String, Object?> json) {
  final code = json['code'];
  final message = json['error'];
  return DevicePushException(
    DevicePushError.server,
    code: code is String && code.trim().isNotEmpty ? code.trim() : null,
    message: message is String && message.trim().isNotEmpty
        ? message.trim()
        : null,
  );
}

class _HttpResult {
  const _HttpResult({
    required this.statusCode,
    required this.headers,
    required this.bytes,
  });

  final int statusCode;
  final Map<String, List<String>> headers;
  final Uint8List bytes;
}

class SubscriptionDownload {
  const SubscriptionDownload({required this.bytes, this.subscriptionInfo});

  final Uint8List bytes;
  final SubscriptionInfo? subscriptionInfo;
}

bool devicePushHasUsage(SubscriptionInfo info) {
  return info.upload > 0 ||
      info.download > 0 ||
      info.total > 0 ||
      info.expire > 0;
}

class DevicePushUsage {
  const DevicePushUsage({required this.subscriptionId, required this.info});

  final String subscriptionId;
  final SubscriptionInfo info;

  Map<String, Object?> toJson() => {
    'subscription_id': subscriptionId,
    'used': info.upload + info.download,
    'total': info.total,
    'expire': info.expire,
  };
}

class DevicePushClientUsage {
  const DevicePushClientUsage({required this.reportId, required this.bytes});

  final String reportId;
  final int bytes;

  Map<String, Object?> toJson() => {
    'report_id': reportId,
    'bytes': bytes,
  };
}

Map<String, Object?> devicePushSyncPayload({
  required DevicePushIdentity identity,
  required String appVersion,
  SubscriptionInfo? usage,
  List<DevicePushUsage> usages = const [],
  DevicePushClientUsage? clientUsage,
}) {
  final usageJson = usage == null || !devicePushHasUsage(usage)
      ? null
      : {
          'used': usage.upload + usage.download,
          'total': usage.total,
          'expire': usage.expire,
        };
  final usageItems = [
    for (final item in usages)
      if (devicePushHasUsage(item.info)) item.toJson(),
  ];
  return {
    'device_id': identity.deviceId,
    'device_code': identity.deviceCode,
    'device_secret': identity.deviceSecret,
    'app_version': appVersion,
    if (usageJson != null) 'usage': usageJson,
    if (usageItems.isNotEmpty) 'usages': usageItems,
    if (clientUsage != null && clientUsage.bytes > 0)
      'client_usage': clientUsage.toJson(),
  };
}

class DevicePushSubscription {
  const DevicePushSubscription({
    required this.id,
    required this.displayName,
    required this.subscriptionUrl,
    required this.legacy,
    required this.revision,
    required this.shareable,
    required this.shared,
  });

  final String id;
  final String? displayName;
  final String? subscriptionUrl;
  final bool legacy;
  final Object? revision;
  final bool shareable;
  final bool shared;
}

class DevicePushSyncResponse {
  const DevicePushSyncResponse({
    required this.subscriptions,
    required this.hasSubscriptionList,
    required this.subscriptionUrl,
    required this.displayName,
    required this.revision,
    required this.syncAfterSeconds,
    required this.policy,
    required this.usageReportId,
    required this.serverTime,
    required this.blocked,
    required this.blockCode,
    required this.blockError,
  });

  final List<DevicePushSubscription> subscriptions;
  final bool hasSubscriptionList;
  final String? subscriptionUrl;
  final String? displayName;
  final Object? revision;
  final int? syncAfterSeconds;
  final DevicePushPolicy? policy;
  final String? usageReportId;
  final DateTime? serverTime;
  final bool blocked;
  final String? blockCode;
  final String? blockError;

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
    final subscriptionUrl = _optionalString(json['subscription_url']);
    final displayName = _optionalString(json['display_name']);
    final revision = _optionalRevision(json['revision']);
    final hasSubscriptionList = json.containsKey('subscriptions');
    final List<DevicePushSubscription> subscriptions;
    if (hasSubscriptionList) {
      final raw = json['subscriptions'];
      if (raw == null) {
        subscriptions = const [];
      } else if (raw is List) {
        subscriptions = _parseSubscriptions(raw);
      } else {
        throw const DevicePushException(DevicePushError.invalidResponse);
      }
    } else if (subscriptionUrl == null && displayName == null) {
      subscriptions = const [];
    } else {
      subscriptions = [
        DevicePushSubscription(
          id: DevicePushIdentity.legacySubscriptionId,
          displayName: displayName,
          subscriptionUrl: subscriptionUrl,
          legacy: true,
          revision: revision,
          shareable: false,
          shared: false,
        ),
      ];
    }
    final syncAfter = json['sync_after_seconds'];
    int? syncAfterSeconds;
    if (syncAfter != null) {
      if (syncAfter is! num) {
        throw const DevicePushException(DevicePushError.invalidResponse);
      }
      syncAfterSeconds = syncAfter.toInt();
    }
    return DevicePushSyncResponse(
      subscriptions: subscriptions,
      hasSubscriptionList: hasSubscriptionList,
      subscriptionUrl: subscriptionUrl,
      displayName: displayName,
      revision: revision,
      syncAfterSeconds: syncAfterSeconds,
      policy: _policyOf(json['policy']),
      usageReportId: _optionalString(json['usage_report_id']),
      serverTime: _optionalDateTime(json['server_time']),
      blocked: false,
      blockCode: null,
      blockError: null,
    );
  }

  factory DevicePushSyncResponse.fromBlockedJson(
    Map<String, Object?> json,
  ) {
    final policy = _policyOf(json['policy']);
    final code = _optionalString(json['code']);
    return DevicePushSyncResponse(
      subscriptions: const [],
      hasSubscriptionList: false,
      subscriptionUrl: null,
      displayName: null,
      revision: null,
      syncAfterSeconds: null,
      policy: policy,
      usageReportId: _optionalString(json['usage_report_id']),
      serverTime:
          _optionalDateTime(json['server_time']) ?? policy?.serverTime,
      blocked: true,
      blockCode: code ?? policy?.blockReason,
      blockError: _optionalString(json['error']),
    );
  }
}

String? _optionalString(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is! String) {
    throw const DevicePushException(DevicePushError.invalidResponse);
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _optionalDateTime(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is String) {
    return DateTime.tryParse(value);
  }
  if (value is num) {
    final millis = value.abs() < 100000000000
        ? value * 1000
        : value;
    return DateTime.fromMillisecondsSinceEpoch(
      millis.round(),
      isUtc: true,
    );
  }
  throw const DevicePushException(DevicePushError.invalidResponse);
}

DevicePushPolicy? _policyOf(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is! Map) {
    throw const DevicePushException(DevicePushError.invalidResponse);
  }
  return DevicePushPolicy.fromJson(Map<String, Object?>.from(value));
}

List<DevicePushSubscription> _parseSubscriptions(List<dynamic> raw) {
  final result = <DevicePushSubscription>[];
  final ids = <String>{};
  for (final item in raw) {
    if (item is! Map) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    final rawId = item['id'];
    final String id;
    if (rawId is String) {
      id = rawId.trim();
    } else if (rawId is num) {
      id = '$rawId';
    } else {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    if (id.isEmpty || !ids.add(id)) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    final legacy = item['legacy'];
    final shareable = item['shareable'];
    final shared = item['shared'];
    if ((legacy != null && legacy is! bool) ||
        (shareable != null && shareable is! bool) ||
        (shared != null && shared is! bool)) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    result.add(
      DevicePushSubscription(
        id: id,
        displayName: _optionalString(item['display_name']),
        subscriptionUrl: _optionalString(item['subscription_url']),
        legacy: legacy == true,
        revision: _optionalRevision(item['revision']),
        shareable: shareable == true,
        shared: shared == true,
      ),
    );
  }
  return result;
}

Object? _optionalRevision(Object? value) {
  if (value == null || value is num || value is String) {
    return value;
  }
  throw const DevicePushException(DevicePushError.invalidResponse);
}

class DevicePushShare {
  const DevicePushShare({
    required this.shareId,
    required this.code,
    required this.expiresAt,
    required this.subscriptionId,
  });

  final String shareId;
  final String code;
  final DateTime? expiresAt;
  final String subscriptionId;

  factory DevicePushShare.fromJson(Map<String, Object?> json) {
    return DevicePushShare(
      shareId: _requiredString(json['share_id']),
      code: _requiredString(json['code']),
      expiresAt: _optionalDateTime(json['expires_at']),
      subscriptionId: _requiredString(json['subscription_id']),
    );
  }
}

class DevicePushRedeemResult {
  const DevicePushRedeemResult({
    required this.shareId,
    required this.subscriptionId,
    required this.displayName,
  });

  final String shareId;
  final String subscriptionId;
  final String? displayName;

  factory DevicePushRedeemResult.fromJson(Map<String, Object?> json) {
    final subscription = json['subscription'];
    if (subscription is! Map) {
      throw const DevicePushException(DevicePushError.invalidResponse);
    }
    final subscriptionMap = Map<String, Object?>.from(subscription);
    return DevicePushRedeemResult(
      shareId: _requiredString(json['share_id']),
      subscriptionId: _requiredString(subscriptionMap['id']),
      displayName: _optionalString(subscriptionMap['display_name']),
    );
  }
}

String _requiredString(Object? value) {
  if (value is String && value.trim().isNotEmpty) {
    return value.trim();
  }
  throw const DevicePushException(DevicePushError.invalidResponse);
}
