class DevicePushPolicy {
  const DevicePushPolicy({
    this.timeLimitSeconds = 0,
    this.activatedAt,
    this.expiresAt,
    this.dataLimitBytes = 0,
    this.dataUsedBytes = 0,
    this.policyEpoch,
    this.ipAllowlist = const [],
    this.ipAllowed = true,
    this.blocked = false,
    this.blockReason,
    this.serverTime,
    this.serverTimeOffsetMs = 0,
  });

  final int timeLimitSeconds;
  final DateTime? activatedAt;
  final DateTime? expiresAt;
  final int dataLimitBytes;
  final int dataUsedBytes;
  final String? policyEpoch;
  final List<String> ipAllowlist;
  final bool ipAllowed;
  final bool blocked;
  final String? blockReason;
  final DateTime? serverTime;
  final int serverTimeOffsetMs;

  bool get hasActiveCycle => activatedAt != null;

  String? get meterEpoch {
    if (policyEpoch != null && policyEpoch!.isNotEmpty) {
      return policyEpoch;
    }
    final activated = activatedAt;
    return activated == null ? null : '${activated.millisecondsSinceEpoch}';
  }

  DateTime effectiveNow(DateTime localNow) =>
      localNow.add(Duration(milliseconds: serverTimeOffsetMs));

  bool isTimeExpired(DateTime localNow) {
    final expires = expiresAt;
    return expires != null && !effectiveNow(localNow).isBefore(expires);
  }

  bool isDataExceeded(int pendingUsageBytes) {
    return dataLimitBytes > 0 &&
        dataUsedBytes + pendingUsageBytes >= dataLimitBytes;
  }

  Duration? remainingTime(DateTime localNow) {
    final expires = expiresAt;
    if (expires == null) {
      return null;
    }
    final remaining = expires.difference(effectiveNow(localNow));
    return remaining.isNegative ? Duration.zero : remaining;
  }

  int? remainingDataBytes(int pendingUsageBytes) {
    if (dataLimitBytes <= 0) {
      return null;
    }
    final remaining =
        dataLimitBytes - dataUsedBytes - pendingUsageBytes;
    return remaining < 0 ? 0 : remaining;
  }

  String? blockReasonAt(DateTime localNow, int pendingUsageBytes) {
    final reason = blockReason;
    if (blocked && reason != null && reason.isNotEmpty) {
      return reason;
    }
    if (!ipAllowed) {
      return 'ip_not_allowed';
    }
    if (isTimeExpired(localNow)) {
      return 'time_expired';
    }
    if (isDataExceeded(pendingUsageBytes)) {
      return 'data_limit';
    }
    if (blocked) {
      return 'blocked';
    }
    return null;
  }

  DevicePushPolicy copyWith({
    int? timeLimitSeconds,
    Object? activatedAt = _unset,
    Object? expiresAt = _unset,
    int? dataLimitBytes,
    int? dataUsedBytes,
    Object? policyEpoch = _unset,
    List<String>? ipAllowlist,
    bool? ipAllowed,
    bool? blocked,
    Object? blockReason = _unset,
    Object? serverTime = _unset,
    int? serverTimeOffsetMs,
  }) {
    return DevicePushPolicy(
      timeLimitSeconds: timeLimitSeconds ?? this.timeLimitSeconds,
      activatedAt: identical(activatedAt, _unset)
          ? this.activatedAt
          : activatedAt as DateTime?,
      expiresAt: identical(expiresAt, _unset)
          ? this.expiresAt
          : expiresAt as DateTime?,
      dataLimitBytes: dataLimitBytes ?? this.dataLimitBytes,
      dataUsedBytes: dataUsedBytes ?? this.dataUsedBytes,
      policyEpoch: identical(policyEpoch, _unset)
          ? this.policyEpoch
          : policyEpoch as String?,
      ipAllowlist: ipAllowlist ?? this.ipAllowlist,
      ipAllowed: ipAllowed ?? this.ipAllowed,
      blocked: blocked ?? this.blocked,
      blockReason: identical(blockReason, _unset)
          ? this.blockReason
          : blockReason as String?,
      serverTime: identical(serverTime, _unset)
          ? this.serverTime
          : serverTime as DateTime?,
      serverTimeOffsetMs: serverTimeOffsetMs ?? this.serverTimeOffsetMs,
    );
  }

  Map<String, Object?> toJson() => {
    'time_limit_seconds': timeLimitSeconds,
    'activated_at': activatedAt?.toIso8601String(),
    'expires_at': expiresAt?.toIso8601String(),
    'data_limit_bytes': dataLimitBytes,
    'data_used_bytes': dataUsedBytes,
    'policy_epoch': policyEpoch,
    'ip_allowlist': ipAllowlist,
    'ip_allowed': ipAllowed,
    'blocked': blocked,
    'block_reason': blockReason,
    'server_time': serverTime?.toIso8601String(),
    'server_time_offset_ms': serverTimeOffsetMs,
  };

  factory DevicePushPolicy.fromJson(Map<String, Object?> json) {
    final allowlist = json['ip_allowlist'];
    return DevicePushPolicy(
      timeLimitSeconds: _intOf(json['time_limit_seconds']),
      activatedAt: _dateOf(json['activated_at']),
      expiresAt: _dateOf(json['expires_at']),
      dataLimitBytes: _intOf(json['data_limit_bytes']),
      dataUsedBytes: _intOf(json['data_used_bytes']),
      policyEpoch: json['policy_epoch'] is String
          ? json['policy_epoch'] as String
          : null,
      ipAllowlist: allowlist is List
          ? [
              for (final item in allowlist)
                if (item is String) item,
            ]
          : const [],
      ipAllowed: json['ip_allowed'] is bool
          ? json['ip_allowed'] as bool
          : true,
      blocked: json['blocked'] == true,
      blockReason: json['block_reason'] is String
          ? json['block_reason'] as String
          : null,
      serverTime: _dateOf(json['server_time']),
      serverTimeOffsetMs: _intOf(json['server_time_offset_ms']),
    );
  }
}

const _unset = Object();

int _intOf(Object? value) {
  return value is num ? value.toInt() : 0;
}

DateTime? _dateOf(Object? value) {
  if (value is String) {
    return DateTime.tryParse(value);
  }
  if (value is num) {
    final millis = value.abs() < 100000000000 ? value * 1000 : value;
    return DateTime.fromMillisecondsSinceEpoch(
      millis.round(),
      isUtc: true,
    );
  }
  return null;
}
