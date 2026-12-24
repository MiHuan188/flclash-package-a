import 'package:fl_clash/common/constant.dart';
import 'package:flutter/services.dart';

abstract interface class DevicePushTrafficSource {
  Future<int?> getUidTrafficBytes();
}

class MethodChannelDevicePushTrafficSource implements DevicePushTrafficSource {
  const MethodChannelDevicePushTrafficSource();

  @override
  Future<int?> getUidTrafficBytes() async {
    try {
      return await const MethodChannel(
        '$packageName/device_push',
      ).invokeMethod<int>('getUidTraffic');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
