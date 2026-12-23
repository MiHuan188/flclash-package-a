import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:flutter/services.dart';

const _devicePushChannel = '$packageName/device_push';

/// Salt embedded in the app, not user data.
const _derivationSalt = 'sDcA394mjWi7zNtX36HolYtG8lUntu2uWLEvoq7CSs8=';

const _crockfordAlphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
const _codeLength = 12;

abstract interface class AndroidIdSource {
  Future<String?> getAndroidId();
}

class MethodChannelAndroidIdSource implements AndroidIdSource {
  const MethodChannelAndroidIdSource();

  @override
  Future<String?> getAndroidId() {
    return const MethodChannel(
      _devicePushChannel,
    ).invokeMethod<String>('getAndroidId');
  }
}

/// Three values derived from Android ID with one embedded salt. Android ID
/// identifies the device, the Android user and the app signing key; it changes
/// when any of those changes, including another phone or a factory reset.
class DevicePushIdentity {
  const DevicePushIdentity({
    required this.deviceId,
    required this.deviceCode,
    required this.deviceSecret,
  });

  final String deviceId;
  final String deviceCode;
  final String deviceSecret;

  String get prettyDeviceCode {
    return [
      deviceCode.substring(0, 4),
      deviceCode.substring(4, 8),
      deviceCode.substring(8, 12),
    ].join('-');
  }

  static DevicePushIdentity derive(String androidId) {
    final id = _hmac('device-id', androidId);
    final secret = _hmac('device-secret', androidId);
    final code = _hmac('device-code', androidId);
    return DevicePushIdentity(
      deviceId: _base64Url(id.sublist(0, 16)),
      deviceSecret: _base64Url(secret),
      deviceCode: _crockford(code),
    );
  }

  static const legacySubscriptionId = 'legacy';

  static int managedProfileId(String deviceId) {
    final digest = sha256.convert(
      utf8.encode('flclash.device_push.profile.v1:$deviceId'),
    );
    var value = 0;
    for (final byte in digest.bytes.take(8)) {
      value = ((value << 8) | byte) & 0x1FFFFFFFFFFFFFFF;
    }
    return (1 << 62) | value;
  }

  static int profileIdFor(
    String deviceId,
    String subscriptionId, {
    required bool legacy,
  }) {
    return legacy
        ? managedProfileId(deviceId)
        : managedProfileId('$deviceId:$subscriptionId');
  }

  static Uint8List _hmac(String domain, String androidId) {
    final digest = Hmac(
      sha256,
      base64.decode(_derivationSalt),
    ).convert(utf8.encode('flclash.device_push.v1:$domain:$androidId'));
    return Uint8List.fromList(digest.bytes);
  }

  static String _base64Url(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static String _crockford(List<int> bytes) {
    final out = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (final byte in bytes) {
      buffer = (buffer << 8) | byte;
      bits += 8;
      while (bits >= 5 && out.length < _codeLength) {
        bits -= 5;
        out.write(_crockfordAlphabet[(buffer >> bits) & 0x1F]);
      }
      if (out.length == _codeLength) {
        break;
      }
      buffer &= (1 << bits) - 1;
    }
    return out.toString();
  }
}
