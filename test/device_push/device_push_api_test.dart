import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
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
      'server_time': 1700000000,
      ...changes,
    };
  }

  test('parses the provisioning response', () {
    final parsed = parse(response());

    expect(parsed.subscriptionUrl, 'https://example.com/sub.yaml');
    expect(parsed.displayName, '套餐A');
    expect(parsed.syncAfterSeconds, 300);
  });

  test('treats null and empty provisioning values as unset', () {
    final parsed = parse(
      response({'subscription_url': null, 'display_name': '  '}),
    );

    expect(parsed.subscriptionUrl, isNull);
    expect(parsed.displayName, isNull);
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

  test('rejects an invalid field type', () {
    expect(
      () => parse(response({'subscription_url': 1})),
      throwsA(isA<DevicePushException>()),
    );
    expect(
      () => parse(response({'sync_after_seconds': 'soon'})),
      throwsA(isA<DevicePushException>()),
    );
  });

  test('uses the fixed API host', () {
    expect(devicePushApiBase, 'https://flclash-push-7e3b.pages.dev');
  });
}
