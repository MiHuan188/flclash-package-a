import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  DevicePushSyncResponse parse(Map<String, Object?> json) {
    return DevicePushSyncResponse.fromJson(json, expectedDeviceId: 'device');
  }

  Map<String, Object?> response([Map<String, Object?> changes = const {}]) {
    return {
      'ok': true,
      'device_id': 'device',
      'subscription_url': 'https://example.com/sub.yaml',
      'display_name': '套餐A',
      'revision': 3,
      'sync_after_seconds': 300,
      'server_time': '2026-01-01T00:00:00Z',
      ...changes,
    };
  }

  test('parses the legacy single subscription response', () {
    final parsed = parse(response());

    expect(parsed.hasSubscriptionList, isFalse);
    expect(parsed.subscriptionUrl, 'https://example.com/sub.yaml');
    expect(parsed.displayName, '套餐A');
    expect(parsed.syncAfterSeconds, 300);
    expect(parsed.subscriptions, hasLength(1));
    final legacy = parsed.subscriptions.single;
    expect(legacy.id, DevicePushIdentity.legacySubscriptionId);
    expect(legacy.legacy, isTrue);
    expect(legacy.subscriptionUrl, 'https://example.com/sub.yaml');
    expect(legacy.displayName, '套餐A');
    expect(legacy.revision, 3);
  });

  test('prefers subscriptions over the legacy top-level fields', () {
    final parsed = parse(
      response({
        'subscriptions': [
          {
            'id': 'a',
            'display_name': '套餐A',
            'subscription_url': 'https://example.com/a.yaml',
            'legacy': false,
            'revision': 2,
          },
          {
            'id': 'b',
            'display_name': '套餐B',
            'subscription_url': 'https://example.com/b.yaml',
            'legacy': true,
            'revision': '5',
          },
        ],
      }),
    );

    expect(parsed.hasSubscriptionList, isTrue);
    expect(parsed.subscriptions.map((item) => item.id), ['a', 'b']);
    expect(parsed.subscriptions.first.legacy, isFalse);
    expect(parsed.subscriptions.first.revision, 2);
    expect(parsed.subscriptions.last.legacy, isTrue);
    expect(parsed.subscriptions.last.revision, '5');
    expect(parsed.subscriptionUrl, 'https://example.com/sub.yaml');
    expect(parsed.displayName, '套餐A');
  });

  test('treats an empty subscription list as a complete list', () {
    final parsed = parse(response({'subscriptions': []}));

    expect(parsed.hasSubscriptionList, isTrue);
    expect(parsed.subscriptions, isEmpty);
  });

  test('an unconfigured legacy response has no subscription', () {
    final parsed = parse(
      response({'subscription_url': null, 'display_name': '  '}),
    );

    expect(parsed.hasSubscriptionList, isFalse);
    expect(parsed.subscriptionUrl, isNull);
    expect(parsed.displayName, isNull);
    expect(parsed.subscriptions, isEmpty);
  });

  test('rejects another device id', () {
    expect(
      () => parse(response({'device_id': 'other'})),
      throwsA(isA<DevicePushException>()),
    );
  });

  test('rejects an unsuccessful response', () {
    expect(
      () => parse(response({'ok': false})),
      throwsA(isA<DevicePushException>()),
    );
  });

  test('rejects invalid field types', () {
    expect(
      () => parse(response({'subscription_url': 1})),
      throwsA(isA<DevicePushException>()),
    );
    expect(
      () => parse(response({'sync_after_seconds': 'soon'})),
      throwsA(isA<DevicePushException>()),
    );
    expect(
      () => parse(
        response({
          'subscriptions': [
            {
              'id': 'a',
              'subscription_url': 'https://example.com/a.yaml',
              'legacy': 'yes',
            },
          ],
        }),
      ),
      throwsA(isA<DevicePushException>()),
    );
    expect(
      () => parse(
        response({
          'subscriptions': [
            {'id': 'a', 'revision': '1'},
            {'id': 'a', 'revision': '2'},
          ],
        }),
      ),
      throwsA(isA<DevicePushException>()),
    );
  });

  test('uses the fixed API host', () {
    expect(devicePushApiBase, 'https://flclash-push-7e3b.pages.dev');
  });

  test('serializes per-subscription usages alongside the legacy usage', () {
    final identity = DevicePushIdentity.derive('test-android-id');
    final payload = devicePushSyncPayload(
      identity: identity,
      appVersion: '0.9.7',
      usage: const SubscriptionInfo(
        upload: 1,
        download: 2,
        total: 100,
        expire: 1800000000,
      ),
      usages: const [
        DevicePushUsage(
          subscriptionId: 'a',
          info: SubscriptionInfo(
            upload: 3,
            download: 4,
            total: 200,
            expire: 1800000100,
          ),
        ),
        DevicePushUsage(
          subscriptionId: 'b',
          info: SubscriptionInfo(
            upload: 5,
            download: 6,
            total: 300,
          ),
        ),
      ],
    );

    expect(payload['usage'], {
      'used': 3,
      'total': 100,
      'expire': 1800000000,
    });
    expect(payload['usages'], [
      {
        'subscription_id': 'a',
        'used': 7,
        'total': 200,
        'expire': 1800000100,
      },
      {
        'subscription_id': 'b',
        'used': 11,
        'total': 300,
        'expire': 0,
      },
    ]);
  });

  test('omits usage when there is no data', () {
    final payload = devicePushSyncPayload(
      identity: DevicePushIdentity.derive('test-android-id'),
      appVersion: '0.9.7',
      usage: const SubscriptionInfo(),
      usages: const [
        DevicePushUsage(subscriptionId: 'a', info: SubscriptionInfo()),
      ],
    );

    expect(payload.containsKey('usage'), isFalse);
    expect(payload.containsKey('usages'), isFalse);
  });

  test('parses policy, sharing flags and usage acknowledgement', () {
    final parsed = parse(
      response({
        'usage_report_id': 'report-1',
        'server_time': '2026-01-01T00:00:00Z',
        'policy': {
          'time_limit_seconds': 3600,
          'activated_at': '2026-01-01T00:00:00Z',
          'expires_at': '2026-01-01T01:00:00Z',
          'data_limit_bytes': 1073741824,
          'data_used_bytes': 1024,
          'policy_epoch': 'epoch-1',
          'ip_allowlist': ['1.2.3.4'],
          'ip_allowed': true,
          'blocked': false,
          'block_reason': null,
          'server_time': '2026-01-01T00:00:00Z',
        },
        'subscriptions': [
          {
            'id': 'a',
            'display_name': '套餐A',
            'subscription_url': 'https://example.com/a.yaml',
            'legacy': false,
            'revision': 2,
            'shareable': true,
            'shared': false,
          },
        ],
      }),
    );

    expect(parsed.usageReportId, 'report-1');
    expect(parsed.serverTime?.toUtc().year, 2026);
    expect(parsed.policy?.timeLimitSeconds, 3600);
    expect(parsed.policy?.dataLimitBytes, 1073741824);
    expect(parsed.policy?.dataUsedBytes, 1024);
    expect(parsed.policy?.policyEpoch, 'epoch-1');
    expect(parsed.policy?.ipAllowlist, ['1.2.3.4']);
    expect(parsed.subscriptions.single.shareable, isTrue);
    expect(parsed.subscriptions.single.shared, isFalse);
  });

  test('parses a blocked sync response with its policy', () {
    final parsed = DevicePushSyncResponse.fromBlockedJson({
      'ok': false,
      'code': 'time_expired',
      'error': '当前设备访问受限',
      'usage_report_id': 'report-2',
      'policy': {
        'time_limit_seconds': 60,
        'activated_at': '2026-01-01T00:00:00Z',
        'expires_at': '2026-01-01T00:01:00Z',
        'data_limit_bytes': 0,
        'data_used_bytes': 0,
        'policy_epoch': 'epoch-2',
        'ip_allowed': true,
        'blocked': true,
        'block_reason': 'time_expired',
      },
    });

    expect(parsed.blocked, isTrue);
    expect(parsed.blockCode, 'time_expired');
    expect(parsed.blockError, '当前设备访问受限');
    expect(parsed.usageReportId, 'report-2');
    expect(parsed.policy?.blocked, isTrue);
    expect(parsed.policy?.blockReason, 'time_expired');
    expect(parsed.subscriptions, isEmpty);
  });

  test('serializes client usage and parses share results', () {
    final identity = DevicePushIdentity.derive('test-android-id');
    final payload = devicePushSyncPayload(
      identity: identity,
      appVersion: '0.9.7',
      clientUsage: const DevicePushClientUsage(
        reportId: 'report-abc',
        bytes: 1234,
      ),
    );

    expect(payload['client_usage'], {
      'report_id': 'report-abc',
      'bytes': 1234,
    });

    final share = DevicePushShare.fromJson({
      'ok': true,
      'share_id': 'share-1',
      'code': 'ABCD2345EFGH6789',
      'expires_at': '2026-01-02T00:00:00Z',
      'subscription_id': 'a',
    });
    expect(share.shareId, 'share-1');
    expect(share.code, 'ABCD2345EFGH6789');
    expect(share.expiresAt?.toUtc().day, 2);

    final redeemed = DevicePushRedeemResult.fromJson({
      'ok': true,
      'share_id': 'share-1',
      'subscription': {
        'id': 'b',
        'display_name': '套餐B',
        'shared': true,
        'shareable': false,
        'revision': 3,
      },
    });
    expect(redeemed.shareId, 'share-1');
    expect(redeemed.subscriptionId, 'b');
    expect(redeemed.displayName, '套餐B');
  });

  test('a malformed blocked response still blocks', () {
    final parsed = DevicePushSyncResponse.fromBlockedJson(const {});
    expect(parsed.blocked, isTrue);
    expect(parsed.policy, isNull);
    expect(parsed.blockCode, isNull);
    expect(parsed.subscriptions, isEmpty);
  });
}
