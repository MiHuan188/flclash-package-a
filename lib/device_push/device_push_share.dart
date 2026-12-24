import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/l10n/l10n.dart';

String normalizeDevicePushShareCode(String value) {
  return value.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
}

String formatDevicePushShareCode(String code) {
  final normalized = normalizeDevicePushShareCode(code);
  final buffer = StringBuffer();
  for (var index = 0; index < normalized.length; index++) {
    if (index > 0 && index % 4 == 0) {
      buffer.write('-');
    }
    buffer.write(normalized[index]);
  }
  return buffer.toString();
}

String devicePushShareErrorMessage(
  AppLocalizations localizations,
  DevicePushException error, {
  required String fallback,
}) {
  final known = switch (error.code) {
    'invalid_code' => localizations.devicePushShareErrorInvalidCode,
    'expired' => localizations.devicePushShareErrorExpired,
    'already_used' => localizations.devicePushShareErrorAlreadyUsed,
    'revoked' => localizations.devicePushShareErrorRevoked,
    'self_share' => localizations.devicePushShareErrorSelfShare,
    'not_shareable' => localizations.devicePushShareErrorNotShareable,
    'source_missing' => localizations.devicePushShareErrorSourceMissing,
    'ip_not_allowed' => localizations.devicePushBlockIp,
    'time_expired' => localizations.devicePushBlockTime,
    'data_limit' => localizations.devicePushBlockData,
    'blocked' => localizations.devicePushShareBlocked,
    _ => null,
  };
  if (known != null) {
    return known;
  }
  final message = error.message?.trim();
  if (message != null && message.isNotEmpty) {
    return message;
  }
  return fallback;
}
