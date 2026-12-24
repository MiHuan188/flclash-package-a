import 'dart:convert';

import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_policy.dart';
import 'package:fl_clash/models/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DevicePushSubscriptionSnapshot {
  const DevicePushSubscriptionSnapshot({
    required this.id,
    this.displayName,
    this.subscriptionInfo,
    this.fallbackRemainingBytes,
    this.legacy = false,
    this.error,
    this.shareable = false,
    this.shared = false,
  });

  final String id;
  final String? displayName;
  final SubscriptionInfo? subscriptionInfo;
  final int? fallbackRemainingBytes;
  final bool legacy;
  final DevicePushError? error;
  final bool shareable;
  final bool shared;

  int? get remainingBytes {
    final info = subscriptionInfo;
    if (info != null && info.total > 0) {
      final remaining = info.total - info.upload - info.download;
      return remaining < 0 ? 0 : remaining;
    }
    return fallbackRemainingBytes;
  }

  Map<String, Object?> toJson() => {
    'displayName': displayName,
    'subscriptionInfo': subscriptionInfo?.toJson(),
    'fallbackRemainingBytes': fallbackRemainingBytes,
    'legacy': legacy,
    'shareable': shareable,
    'shared': shared,
    if (error != null) 'error': error!.name,
  };

  factory DevicePushSubscriptionSnapshot.fromJson(
    String id,
    Map<String, Object?> json,
  ) {
    final info = json['subscriptionInfo'];
    final fallback = json['fallbackRemainingBytes'];
    final name = json['displayName'];
    final errorName = json['error'];
    return DevicePushSubscriptionSnapshot(
      id: id,
      displayName: name is String && name.trim().isNotEmpty ? name : null,
      subscriptionInfo: info is Map
          ? SubscriptionInfo.fromJson(Map<String, Object?>.from(info))
          : null,
      fallbackRemainingBytes: fallback is num && fallback >= 0
          ? fallback.toInt()
          : null,
      legacy: json['legacy'] == true,
      error: errorName is String ? _errorByName(errorName) : null,
      shareable: json['shareable'] == true,
      shared: json['shared'] == true,
    );
  }
}

DevicePushError? _errorByName(String name) {
  for (final error in DevicePushError.values) {
    if (error.name == name) {
      return error;
    }
  }
  return null;
}

class DevicePushSnapshot {
  const DevicePushSnapshot({
    this.lastSyncAt,
    this.subscriptionInfo,
    this.fallbackRemainingBytes,
    this.displayName,
    this.provisioned = false,
    this.subscriptions = const {},
    this.revisions = const {},
    this.managedProfileIds,
    this.policy,
    this.trafficBaselineBytes,
    this.meterEpoch,
    this.pendingUsageBytes = 0,
    this.unreportedUsageBytes = 0,
    this.usageReportId,
    this.restorePending = false,
    this.deviceCodePromptDisabled = false,
  });

  final DateTime? lastSyncAt;

  /// v1 fields, read only to migrate an older cache.
  final SubscriptionInfo? subscriptionInfo;
  final int? fallbackRemainingBytes;
  final String? displayName;

  final bool provisioned;
  final Map<String, DevicePushSubscriptionSnapshot> subscriptions;

  /// Subscription id to the revision last downloaded or recorded for it.
  final Map<String, Object?> revisions;

  /// Null for a v1 snapshot that predates the managed profile set.
  final Set<int>? managedProfileIds;

  bool get needsLegacyBaseline =>
      subscriptions.isEmpty &&
      revisions.isEmpty &&
      managedProfileIds == null &&
      (lastSyncAt != null ||
          subscriptionInfo != null ||
          fallbackRemainingBytes != null ||
          displayName != null);

  final DevicePushPolicy? policy;
  final int? trafficBaselineBytes;
  final String? meterEpoch;
  final int pendingUsageBytes;
  final int unreportedUsageBytes;
  final String? usageReportId;
  final bool restorePending;
  final bool deviceCodePromptDisabled;

  DevicePushSnapshot copyWith({
    DateTime? lastSyncAt,
    Object? subscriptionInfo = _unset,
    Object? fallbackRemainingBytes = _unset,
    Object? displayName = _unset,
    bool? provisioned,
    Map<String, DevicePushSubscriptionSnapshot>? subscriptions,
    Map<String, Object?>? revisions,
    Object? managedProfileIds = _unset,
    Object? policy = _unset,
    Object? trafficBaselineBytes = _unset,
    Object? meterEpoch = _unset,
    int? pendingUsageBytes,
    int? unreportedUsageBytes,
    Object? usageReportId = _unset,
    bool? restorePending,
    bool? deviceCodePromptDisabled,
  }) {
    return DevicePushSnapshot(
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      subscriptionInfo: identical(subscriptionInfo, _unset)
          ? this.subscriptionInfo
          : subscriptionInfo as SubscriptionInfo?,
      fallbackRemainingBytes: identical(fallbackRemainingBytes, _unset)
          ? this.fallbackRemainingBytes
          : fallbackRemainingBytes as int?,
      displayName: identical(displayName, _unset)
          ? this.displayName
          : displayName as String?,
      provisioned: provisioned ?? this.provisioned,
      subscriptions: subscriptions ?? this.subscriptions,
      revisions: revisions ?? this.revisions,
      managedProfileIds: identical(managedProfileIds, _unset)
          ? this.managedProfileIds
          : managedProfileIds as Set<int>?,
      policy: identical(policy, _unset)
          ? this.policy
          : policy as DevicePushPolicy?,
      trafficBaselineBytes: identical(trafficBaselineBytes, _unset)
          ? this.trafficBaselineBytes
          : trafficBaselineBytes as int?,
      meterEpoch: identical(meterEpoch, _unset)
          ? this.meterEpoch
          : meterEpoch as String?,
      pendingUsageBytes: pendingUsageBytes ?? this.pendingUsageBytes,
      unreportedUsageBytes:
          unreportedUsageBytes ?? this.unreportedUsageBytes,
      usageReportId: identical(usageReportId, _unset)
          ? this.usageReportId
          : usageReportId as String?,
      restorePending: restorePending ?? this.restorePending,
      deviceCodePromptDisabled:
          deviceCodePromptDisabled ?? this.deviceCodePromptDisabled,
    );
  }

  Map<String, Object?> toJson() => {
    'lastSyncAt': lastSyncAt?.millisecondsSinceEpoch,
    'subscriptionInfo': subscriptionInfo?.toJson(),
    'fallbackRemainingBytes': fallbackRemainingBytes,
    'displayName': displayName,
    'provisioned': provisioned,
    'subscriptions': {
      for (final entry in subscriptions.entries)
        entry.key: entry.value.toJson(),
    },
    'revisions': revisions,
    'managedProfileIds': managedProfileIds?.toList(),
    'policy': policy?.toJson(),
    'trafficBaselineBytes': trafficBaselineBytes,
    'meterEpoch': meterEpoch,
    'pendingUsageBytes': pendingUsageBytes,
    'unreportedUsageBytes': unreportedUsageBytes,
    'usageReportId': usageReportId,
    'restorePending': restorePending,
    'deviceCodePromptDisabled': deviceCodePromptDisabled,
  };

  factory DevicePushSnapshot.fromJson(Map<String, Object?> json) {
    final lastSyncAt = json['lastSyncAt'];
    final info = json['subscriptionInfo'];
    final fallback = json['fallbackRemainingBytes'];
    final name = json['displayName'];
    final subscriptions = <String, DevicePushSubscriptionSnapshot>{};
    final rawSubscriptions = json['subscriptions'];
    if (rawSubscriptions is Map) {
      for (final entry in rawSubscriptions.entries) {
        if (entry.key is! String || entry.value is! Map) {
          continue;
        }
        try {
          subscriptions[entry.key as String] =
              DevicePushSubscriptionSnapshot.fromJson(
                entry.key as String,
                Map<String, Object?>.from(entry.value as Map),
              );
        } catch (_) {
          // One unreadable cached subscription does not discard the rest.
        }
      }
    }
    final revisions = <String, Object?>{};
    final rawRevisions = json['revisions'];
    if (rawRevisions is Map) {
      for (final entry in rawRevisions.entries) {
        if (entry.key is String &&
            (entry.value == null ||
                entry.value is num ||
                entry.value is String)) {
          revisions[entry.key as String] = entry.value;
        }
      }
    }
    final rawManaged = json['managedProfileIds'];
    Set<int>? managedProfileIds;
    if (rawManaged is List) {
      managedProfileIds = {
        for (final id in rawManaged)
          if (id is num) id.toInt(),
      };
    }
    final rawPolicy = json['policy'];
    final baseline = json['trafficBaselineBytes'];
    final pending = json['pendingUsageBytes'];
    final unreported = json['unreportedUsageBytes'];
    return DevicePushSnapshot(
      lastSyncAt: lastSyncAt is num
          ? DateTime.fromMillisecondsSinceEpoch(lastSyncAt.toInt())
          : null,
      subscriptionInfo: info is Map
          ? SubscriptionInfo.fromJson(Map<String, Object?>.from(info))
          : null,
      fallbackRemainingBytes: fallback is num && fallback >= 0
          ? fallback.toInt()
          : null,
      displayName: name is String && name.trim().isNotEmpty ? name : null,
      provisioned: json['provisioned'] == true,
      subscriptions: subscriptions,
      revisions: revisions,
      managedProfileIds: managedProfileIds,
      policy: rawPolicy is Map
          ? DevicePushPolicy.fromJson(
              Map<String, Object?>.from(rawPolicy),
            )
          : null,
      trafficBaselineBytes: baseline is num ? baseline.toInt() : null,
      meterEpoch: json['meterEpoch'] is String
          ? json['meterEpoch'] as String
          : null,
      pendingUsageBytes: pending is num && pending > 0 ? pending.toInt() : 0,
      unreportedUsageBytes: unreported is num && unreported > 0
          ? unreported.toInt()
          : 0,
      usageReportId: json['usageReportId'] is String
          ? json['usageReportId'] as String
          : null,
      restorePending: json['restorePending'] == true,
      deviceCodePromptDisabled: json['deviceCodePromptDisabled'] == true,
    );
  }
}

abstract interface class DevicePushSnapshotStore {
  Future<DevicePushSnapshot> read();

  Future<void> write(DevicePushSnapshot snapshot);
}

class SharedPreferencesDevicePushSnapshotStore
    implements DevicePushSnapshotStore {
  const SharedPreferencesDevicePushSnapshotStore();

  static const _key = 'devicePush.snapshot.v1';

  @override
  Future<DevicePushSnapshot> read() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final stored = preferences.getString(_key);
      if (stored == null) {
        return const DevicePushSnapshot();
      }
      final decoded = json.decode(stored);
      if (decoded is Map) {
        return DevicePushSnapshot.fromJson(
          Map<String, Object?>.from(decoded),
        );
      }
    } catch (_) {
      // A cache this build cannot read is only a missing cache.
    }
    return const DevicePushSnapshot();
  }

  @override
  Future<void> write(DevicePushSnapshot snapshot) async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString(_key, json.encode(snapshot.toJson()));
    } catch (_) {
      // Cached traffic and timestamps are optional; syncing still works.
    }
  }
}

const _unset = Object();
