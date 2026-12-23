import 'dart:convert';

import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('round trips per-subscription traffic and applied revisions', () {
    final snapshot = DevicePushSnapshot(
      lastSyncAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      provisioned: true,
      managedProfileIds: const {42, 43},
      revisions: const {'a': 7, 'b': 'rev-2'},
      subscriptions: const {
        'a': DevicePushSubscriptionSnapshot(
          id: 'a',
          displayName: '套餐A',
          subscriptionInfo: SubscriptionInfo(
            upload: 10,
            download: 20,
            total: 100,
            expire: 1800000000,
          ),
          fallbackRemainingBytes: 70,
          error: DevicePushError.network,
        ),
        'b': DevicePushSubscriptionSnapshot(
          id: 'b',
          displayName: '套餐B',
          legacy: true,
        ),
      },
    );
    final decoded = json.decode(json.encode(snapshot.toJson()));
    final restored = DevicePushSnapshot.fromJson(
      Map<String, Object?>.from(decoded as Map),
    );

    expect(restored.lastSyncAt, snapshot.lastSyncAt);
    expect(restored.provisioned, isTrue);
    expect(restored.managedProfileIds, {42, 43});
    expect(restored.revisions, {'a': 7, 'b': 'rev-2'});
    expect(restored.subscriptions['a']?.subscriptionInfo?.upload, 10);
    expect(restored.subscriptions['a']?.remainingBytes, 70);
    expect(restored.subscriptions['a']?.error, DevicePushError.network);
    expect(restored.subscriptions['b']?.legacy, isTrue);
  });

  test('reads a v1 snapshot without subscriptions or revisions', () {
    final restored = DevicePushSnapshot.fromJson({
      'lastSyncAt': 1700000000000,
      'subscriptionInfo': {
        'upload': 1,
        'download': 2,
        'total': 100,
        'expire': 1800000000,
      },
      'displayName': '套餐b',
      'provisioned': true,
    });

    expect(restored.subscriptionInfo?.total, 100);
    expect(restored.displayName, '套餐b');
    expect(restored.subscriptions, isEmpty);
    expect(restored.revisions, isEmpty);
    expect(restored.managedProfileIds, isNull);
    expect(restored.needsLegacyBaseline, isTrue);
  });

  test('a fresh or v2 snapshot does not need a legacy baseline', () {
    expect(const DevicePushSnapshot().needsLegacyBaseline, isFalse);
    expect(
      const DevicePushSnapshot(
        managedProfileIds: <int>{},
      ).needsLegacyBaseline,
      isFalse,
    );
  });

  test('clamps the remaining traffic at zero', () {
    const snapshot = DevicePushSubscriptionSnapshot(
      id: 'a',
      subscriptionInfo: SubscriptionInfo(
        upload: 90,
        download: 30,
        total: 100,
      ),
    );

    expect(snapshot.remainingBytes, 0);
  });
}
