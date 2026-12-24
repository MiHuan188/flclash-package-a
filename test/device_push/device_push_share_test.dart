import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_share.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('normalizes spaces and hyphens and uppercases the code', () {
    expect(
      normalizeDevicePushShareCode(' abcd-2345 efgh 6789 '),
      'ABCD2345EFGH6789',
    );
  });

  test('formats a share code as four groups of four', () {
    expect(
      formatDevicePushShareCode('ABCD2345EFGH6789'),
      'ABCD-2345-EFGH-6789',
    );
  });

  test('maps the share server error codes', () {
    final localizations = lookupAppLocalizations(const Locale('en'));
    String message(DevicePushException error) {
      return devicePushShareErrorMessage(
        localizations,
        error,
        fallback: 'fallback',
      );
    }

    expect(
      message(
        const DevicePushException(
          DevicePushError.server,
          code: 'invalid_code',
        ),
      ),
      'Invalid share code',
    );
    expect(
      message(
        const DevicePushException(
          DevicePushError.server,
          code: 'already_used',
        ),
      ),
      'The share code has already been used',
    );
    expect(
      message(
        const DevicePushException(
          DevicePushError.server,
          code: 'blocked',
        ),
      ),
      localizations.devicePushShareBlocked,
    );
    expect(
      message(
        const DevicePushException(
          DevicePushError.server,
          message: 'server says no',
        ),
      ),
      'server says no',
    );
    expect(
      message(const DevicePushException(DevicePushError.server)),
      'fallback',
    );
  });
}
