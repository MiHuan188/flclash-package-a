import 'package:fl_clash/common/cloud_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const cloudBit = 1 << 62;

  test('recognizes ids in the cloud-managed namespace', () {
    expect(isCloudManagedProfileId(cloudBit), isTrue);
    expect(isCloudManagedProfileId(cloudBit | 42), isTrue);
    expect(isCloudManagedProfileId(cloudBit | 0x1FFFFFFFFFFFFFFF), isTrue);
  });

  test('leaves user profile ids untouched', () {
    expect(isCloudManagedProfileId(0), isFalse);
    expect(isCloudManagedProfileId(1), isFalse);
    expect(isCloudManagedProfileId(cloudBit - 1), isFalse);
  });
}
