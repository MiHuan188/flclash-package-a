import 'dart:convert';

import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('round trips the cached traffic snapshot', () {
    final snapshot = DevicePushSnapshot(
      lastSyncAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      subscriptionInfo: const SubscriptionInfo(
        upload: 10,
        download: 20,
        total: 100,
        expire: 1800000000,
      ),
      fallbackRemainingBytes: 70,
      displayName: '套餐A',
      provisioned: true,
    );
    final decoded = json.decode(json.encode(snapshot.toJson()));
    final restored = DevicePushSnapshot.fromJson(
      Map<String, Object?>.from(decoded as Map),
    );

    expect(restored.lastSyncAt, snapshot.lastSyncAt);
    expect(restored.subscriptionInfo?.upload, 10);
    expect(restored.subscriptionInfo?.download, 20);
    expect(restored.subscriptionInfo?.total, 100);
    expect(restored.subscriptionInfo?.expire, 1800000000);
    expect(restored.fallbackRemainingBytes, 70);
    expect(restored.displayName, '套餐A');
    expect(restored.provisioned, isTrue);
  });
}
