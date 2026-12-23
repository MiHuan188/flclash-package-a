import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DevicePushSnapshot {
  const DevicePushSnapshot({
    this.lastSyncAt,
    this.subscriptionInfo,
    this.fallbackRemainingBytes,
    this.displayName,
    this.provisioned = false,
  });

  final DateTime? lastSyncAt;
  final SubscriptionInfo? subscriptionInfo;
  final int? fallbackRemainingBytes;
  final String? displayName;
  final bool provisioned;

  Map<String, Object?> toJson() => {
    'lastSyncAt': lastSyncAt?.millisecondsSinceEpoch,
    'subscriptionInfo': subscriptionInfo?.toJson(),
    'fallbackRemainingBytes': fallbackRemainingBytes,
    'displayName': displayName,
    'provisioned': provisioned,
  };

  factory DevicePushSnapshot.fromJson(Map<String, Object?> json) {
    final lastSyncAt = json['lastSyncAt'];
    final info = json['subscriptionInfo'];
    final fallback = json['fallbackRemainingBytes'];
    final name = json['displayName'];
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
