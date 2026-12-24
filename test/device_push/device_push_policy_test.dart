import 'package:fl_clash/device_push/device_push_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final activated = DateTime.utc(2026, 1, 1);
  final expires = DateTime.utc(2026, 1, 1, 1);
  final policy = DevicePushPolicy(
    timeLimitSeconds: 3600,
    activatedAt: activated,
    expiresAt: expires,
    dataLimitBytes: 1000,
    dataUsedBytes: 200,
    policyEpoch: 'epoch-1',
    serverTime: DateTime.utc(2026, 1, 1),
    serverTimeOffsetMs: 60000,
  );

  test('reads the policy fields from the server payload', () {
    final parsed = DevicePushPolicy.fromJson({
      'time_limit_seconds': 3600,
      'activated_at': '2026-01-01T00:00:00Z',
      'expires_at': '2026-01-01T01:00:00Z',
      'data_limit_bytes': 1000,
      'data_used_bytes': 200,
      'policy_epoch': 'epoch-1',
      'ip_allowlist': ['1.2.3.4', '::1'],
      'ip_allowed': true,
      'blocked': false,
      'block_reason': null,
      'server_time': '2026-01-01T00:00:00Z',
      'server_time_offset_ms': 60000,
    });

    expect(parsed.hasActiveCycle, isTrue);
    expect(parsed.timeLimitSeconds, 3600);
    expect(parsed.activatedAt, activated);
    expect(parsed.expiresAt, expires);
    expect(parsed.dataLimitBytes, 1000);
    expect(parsed.dataUsedBytes, 200);
    expect(parsed.ipAllowlist, ['1.2.3.4', '::1']);
    expect(parsed.serverTimeOffsetMs, 60000);
    expect(parsed.meterEpoch, 'epoch-1');
  });

  test('uses the server time offset for expiry and remaining time', () {
    final localNow = DateTime.utc(2026, 1, 1, 0, 30);

    expect(policy.isTimeExpired(localNow), isFalse);
    expect(policy.remainingTime(localNow), const Duration(minutes: 29));

    expect(
      policy.isTimeExpired(DateTime.utc(2026, 1, 1, 0, 58)),
      isFalse,
    );
    expect(
      policy.isTimeExpired(DateTime.utc(2026, 1, 1, 0, 59)),
      isTrue,
    );
  });

  test('computes remaining data with pending usage and clamps at zero', () {
    expect(policy.remainingDataBytes(100), 700);
    expect(policy.remainingDataBytes(1000), 0);
    expect(policy.isDataExceeded(800), isTrue);
    expect(
      const DevicePushPolicy(dataLimitBytes: 0).remainingDataBytes(100),
      isNull,
    );
  });

  test('derives block reasons in server priority order', () {
    final now = DateTime.utc(2026, 1, 1);
    final blocked = policy.copyWith(
      ipAllowed: false,
      blocked: true,
      blockReason: 'time_expired',
    );

    expect(blocked.blockReasonAt(now, 0), 'time_expired');
    expect(
      policy.copyWith(ipAllowed: false).blockReasonAt(now, 0),
      'ip_not_allowed',
    );
    expect(
      policy.copyWith(
        expiresAt: DateTime.utc(2025, 12, 31),
      ).blockReasonAt(now, 0),
      'time_expired',
    );
    expect(policy.blockReasonAt(now, 800), 'data_limit');
    expect(policy.blockReasonAt(now, 0), isNull);
    expect(policy.copyWith(blocked: true).blockReasonAt(now, 0), 'blocked');
  });

  test('keeps the local offset when copying a policy', () {
    final copied = policy.copyWith(
      serverTimeOffsetMs: 120000,
      blocked: true,
      blockReason: 'data_limit',
    );

    expect(copied.serverTimeOffsetMs, 120000);
    expect(copied.blocked, isTrue);
    expect(copied.blockReason, 'data_limit');
    expect(copied.expiresAt, expires);
  });
}
