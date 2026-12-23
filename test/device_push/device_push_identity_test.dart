import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('derives the documented shapes from one Android ID', () {
    final identity = DevicePushIdentity.derive('test-android-id');

    expect(identity.deviceId, 'YMBPwROdUeOWT7bFR8Z4LA');
    expect(
      identity.deviceSecret,
      '4mytJ7g7kIFAZtZgNC6bZZ-KbvRDc-TN2mdU5AfdY6A',
    );
    expect(identity.deviceCode, 'Q43AGF72X1YE');
    expect(identity.prettyDeviceCode, 'Q43A-GF72-X1YE');
  });

  test('uses only the Crockford alphabet and stays stable', () {
    final first = DevicePushIdentity.derive('android-id-2');
    final second = DevicePushIdentity.derive('android-id-2');

    expect(first.deviceId, second.deviceId);
    expect(first.deviceSecret, second.deviceSecret);
    expect(first.deviceCode, second.deviceCode);
    expect(first.deviceId.length, 22);
    expect(first.deviceSecret.length, 43);
    expect(first.deviceCode.length, 12);
    expect(
      RegExp(r'^[0-9A-HJKMNP-TV-Z]{12}$').hasMatch(first.deviceCode),
      isTrue,
    );
  });

  test('keeps the derived values in separate domains', () {
    final identity = DevicePushIdentity.derive('android-id-3');

    expect(identity.deviceId, isNot(identity.deviceCode));
    expect(identity.deviceId, isNot(identity.deviceSecret));
    expect(identity.deviceCode, isNot(identity.deviceSecret));
  });

  test('keeps the legacy profile id and namespaces new subscriptions', () {
    const deviceId = 'device-id';
    final legacyId = DevicePushIdentity.profileIdFor(
      deviceId,
      'sub-1',
      legacy: true,
    );
    final first = DevicePushIdentity.profileIdFor(
      deviceId,
      'sub-1',
      legacy: false,
    );
    final second = DevicePushIdentity.profileIdFor(
      deviceId,
      'sub-2',
      legacy: false,
    );

    expect(legacyId, DevicePushIdentity.managedProfileId(deviceId));
    expect(
      first,
      DevicePushIdentity.managedProfileId('$deviceId:sub-1'),
    );
    expect(first, isNot(legacyId));
    expect(first, isNot(second));
  });

  test('places managed profiles outside the snowflake id range', () {
    final id = DevicePushIdentity.managedProfileId('device-id');

    expect(id, greaterThanOrEqualTo(0x4000000000000000));
    expect(id, lessThanOrEqualTo(0x5FFFFFFFFFFFFFFF));
    expect(id, DevicePushIdentity.managedProfileId('device-id'));
  });
}
