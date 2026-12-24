import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/device_push/device_push_sync.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

const _info = SubscriptionInfo(
  upload: 10,
  download: 20,
  total: 100,
  expire: 1800000000,
);

DevicePushSubscription _subscription(
  String id, {
  bool legacy = false,
  Object? revision,
}) {
  return DevicePushSubscription(
    id: id,
    displayName: '套餐$id',
    subscriptionUrl: 'https://example.com/$id.yaml',
    legacy: legacy,
    revision: revision,
    shareable: !legacy,
    shared: false,
  );
}

DevicePushSubscriptionSnapshot _old(String id, {bool legacy = false}) {
  return DevicePushSubscriptionSnapshot(
    id: id,
    displayName: 'old-$id',
    subscriptionInfo: _info,
    legacy: legacy,
  );
}

void main() {
  group('revision actions', () {
    test('manual sync always downloads, even at the same revision', () {
      expect(
        devicePushSubscriptionAction(
          subscription: _subscription('a', revision: 2),
          revisions: const {'a': 2},
          manual: true,
        ),
        DevicePushSubscriptionAction.download,
      );
    });

    test('an unchanged revision does not rebuild a deleted profile', () {
      expect(
        devicePushSubscriptionAction(
          subscription: _subscription('a', revision: 2),
          revisions: const {'a': 2},
          manual: false,
        ),
        DevicePushSubscriptionAction.skip,
      );
    });

    test('a newer revision downloads', () {
      expect(
        devicePushSubscriptionAction(
          subscription: _subscription('a', revision: 2),
          revisions: const {'a': 1},
          manual: false,
        ),
        DevicePushSubscriptionAction.download,
      );
    });

    test('a new non-legacy subscription downloads', () {
      expect(
        devicePushSubscriptionAction(
          subscription: _subscription('a', revision: 1),
          revisions: const {},
          manual: false,
        ),
        DevicePushSubscriptionAction.download,
      );
    });

    test('a legacy subscription without a local revision only records it', () {
      expect(
        devicePushSubscriptionAction(
          subscription: _subscription('legacy', legacy: true, revision: 1),
          revisions: const {},
          manual: false,
          legacyBaseline: true,
        ),
        DevicePushSubscriptionAction.recordOnly,
      );
    });

    test('a legacy subscription downloads on a fresh install', () {
      expect(
        devicePushSubscriptionAction(
          subscription: _subscription('legacy', legacy: true, revision: 1),
          revisions: const {},
          manual: false,
        ),
        DevicePushSubscriptionAction.download,
      );
    });

    test(
      'compares numeric revisions and treats changed opaque ones as new',
      () {
        expect(devicePushRevisionNewer(2, 1), isTrue);
        expect(devicePushRevisionNewer(1, 2), isFalse);
        expect(devicePushRevisionNewer(1, 1), isFalse);
        expect(devicePushRevisionNewer('rev-2', 'rev-1'), isTrue);
        expect(devicePushRevisionNewer('rev-1', 'rev-1'), isFalse);
        expect(devicePushRevisionNewer(null, null), isFalse);
      },
    );
  });

  test('a failed revision download keeps the old revision for retry', () async {
    final subscription = _subscription('a', revision: 2);
    final previous = {'a': _old('a')};
    var shouldFail = true;
    Future<DevicePushSubscriptionSnapshot> syncOne(
      DevicePushSubscription subscription,
      DevicePushSubscriptionSnapshot? old,
    ) async {
      if (shouldFail) {
        throw const DevicePushException(DevicePushError.network);
      }
      return DevicePushSubscriptionSnapshot(
        id: subscription.id,
        displayName: 'new-a',
      );
    }

    final failed = await syncDevicePushSubscriptions(
      subscriptions: [subscription],
      previous: previous,
      revisions: const {'a': 1},
      manual: false,
      syncOne: syncOne,
    );
    expect(failed.revisions['a'], 1);
    expect(failed.subscriptions['a']!.error, DevicePushError.network);

    shouldFail = false;
    final retried = await syncDevicePushSubscriptions(
      subscriptions: [subscription],
      previous: failed.subscriptions,
      revisions: failed.revisions,
      manual: false,
      syncOne: syncOne,
    );
    expect(retried.revisions['a'], 2);
    expect(retried.subscriptions['a']!.error, isNull);
    expect(retried.subscriptions['a']!.displayName, 'new-a');
  });

  test('one failed subscription does not stop the others', () async {
    final subscriptions = [
      _subscription('a', revision: 2),
      _subscription('b', revision: 2),
      _subscription('c', revision: 2),
    ];
    final previous = {
      'a': _old('a'),
      'b': _old('b'),
      'c': _old('c'),
    };
    var calls = 0;
    final batch = await syncDevicePushSubscriptions(
      subscriptions: subscriptions,
      previous: previous,
      revisions: const {'a': 1, 'b': 1, 'c': 1},
      manual: true,
      syncOne: (subscription, old) async {
        calls++;
        if (subscription.id == 'a') {
          throw const DevicePushException(DevicePushError.network);
        }
        if (subscription.id == 'b') {
          throw StateError('boom');
        }
        return DevicePushSubscriptionSnapshot(
          id: subscription.id,
          displayName: 'new-c',
        );
      },
    );

    expect(calls, 3);
    expect(batch.subscriptions['a']!.error, DevicePushError.network);
    expect(batch.subscriptions['a']!.displayName, 'old-a');
    expect(batch.subscriptions['a']!.subscriptionInfo, _info);
    expect(batch.subscriptions['b']!.error, DevicePushError.localSave);
    expect(batch.subscriptions['c']!.error, isNull);
    expect(batch.subscriptions['c']!.displayName, 'new-c');
    expect(batch.revisions['a'], 1);
    expect(batch.revisions['b'], 1);
    expect(batch.revisions['c'], 2);
  });

  test(
    'v1 legacy migration only records the revision and keeps the profile',
    () async {
      final legacy = _subscription('legacy', legacy: true, revision: 5);
      final old = DevicePushSubscriptionSnapshot(
        id: 'legacy',
        displayName: '套餐b',
        legacy: true,
      );
      var downloaded = false;
      final batch = await syncDevicePushSubscriptions(
        subscriptions: [legacy],
        previous: {'legacy': old},
        revisions: const {},
        manual: false,
        legacyBaseline: true,
        syncOne: (_, _) async {
          downloaded = true;
          return old;
        },
      );

      expect(downloaded, isFalse);
      expect(batch.revisions['legacy'], 5);
      expect(batch.subscriptions['legacy']!.displayName, '套餐b');

      var rebuilt = false;
      final deleted = await syncDevicePushSubscriptions(
        subscriptions: [legacy],
        previous: {'legacy': old},
        revisions: const {},
        manual: false,
        legacyBaseline: true,
        syncOne: (_, _) async {
          rebuilt = true;
          return old;
        },
      );
      expect(rebuilt, isFalse);
      expect(deleted.revisions['legacy'], 5);
    },
  );

  test(
    'v1 legacy metadata follows the server legacy subscription id',
    () async {
      final legacy = _subscription('server-legacy', legacy: true, revision: 5);
      final old = DevicePushSubscriptionSnapshot(
        id: DevicePushIdentity.legacySubscriptionId,
        displayName: '套餐b',
        subscriptionInfo: _info,
        legacy: true,
      );
      var downloaded = false;
      final batch = await syncDevicePushSubscriptions(
        subscriptions: [legacy],
        previous: {DevicePushIdentity.legacySubscriptionId: old},
        revisions: const {},
        manual: false,
        legacyBaseline: true,
        syncOne: (_, _) async {
          downloaded = true;
          return old;
        },
      );

      expect(downloaded, isFalse);
      expect(batch.revisions['server-legacy'], 5);
      final migrated = batch.subscriptions['server-legacy']!;
      expect(migrated.id, 'server-legacy');
      expect(migrated.displayName, '套餐b');
      expect(migrated.subscriptionInfo, _info);
    },
  );

  test('v1 snapshot maps the old single profile id', () {
    final snapshot = DevicePushSnapshot(
      subscriptionInfo: _info,
      displayName: '套餐b',
      provisioned: true,
    );
    final subscriptions = devicePushSubscriptionsFromSnapshot(snapshot);

    expect(subscriptions.single.id, DevicePushIdentity.legacySubscriptionId);
    expect(subscriptions.single.legacy, isTrue);
    expect(
      devicePushPreviousManagedIds(
        deviceId: 'device-id',
        snapshot: snapshot,
        subscriptions: subscriptions,
      ),
      {DevicePushIdentity.managedProfileId('device-id')},
    );
  });

  test('usages cover known downloaded subscriptions and prefer legacy', () {
    final legacy = DevicePushSubscriptionSnapshot(
      id: 'old',
      subscriptionInfo: _info,
      legacy: true,
    );
    final regular = DevicePushSubscriptionSnapshot(
      id: 'a',
      subscriptionInfo: _info,
    );
    final empty = const DevicePushSubscriptionSnapshot(id: 'empty');
    final list = [regular, legacy, empty];

    expect(
      devicePushUsagesOf(list).map((usage) => usage.subscriptionId),
      ['a', 'old'],
    );
    expect(devicePushLegacyUsageOf(list)?.total, 100);
    expect(devicePushLegacyUsageOf([regular, empty])?.total, 100);
  });

  test('deleted local profiles stay out of the visible list', () {
    const deviceId = 'device-id';
    final kept = _old('a');
    final deleted = _old('b');
    final newFailed = _old('c');
    final deletedLegacy = _old('d', legacy: true);
    final visible = devicePushVisibleSubscriptions(
      subscriptions: [kept, deleted, newFailed, deletedLegacy],
      revisions: const {'a': 1, 'b': 1},
      deviceId: deviceId,
      existingProfileIds: {
        DevicePushIdentity.profileIdFor(deviceId, 'a', legacy: false),
      },
    );

    expect(visible.map((subscription) => subscription.id), ['a', 'c']);
  });
}
