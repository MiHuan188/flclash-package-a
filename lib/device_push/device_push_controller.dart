import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/device_push/subscription_cleaner.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final devicePushIdentitySourceProvider = Provider<AndroidIdSource>(
  (ref) => const MethodChannelAndroidIdSource(),
);

final devicePushApiProvider = Provider<DevicePushApiClient>(
  (ref) => DevicePushApiClient(),
);

final devicePushSnapshotStoreProvider = Provider<DevicePushSnapshotStore>(
  (ref) => const SharedPreferencesDevicePushSnapshotStore(),
);

final devicePushProvider =
    NotifierProvider<DevicePushController, DevicePushState>(
      DevicePushController.new,
    );

class DevicePushState {
  const DevicePushState({
    this.identity,
    this.syncing = false,
    this.error,
    this.lastSyncAt,
    this.subscriptionInfo,
    this.fallbackRemainingBytes,
    this.displayName,
    this.provisioned = false,
  });

  final DevicePushIdentity? identity;
  final bool syncing;
  final DevicePushError? error;
  final DateTime? lastSyncAt;
  final SubscriptionInfo? subscriptionInfo;
  final int? fallbackRemainingBytes;
  final String? displayName;
  final bool provisioned;

  int? get remainingBytes {
    final info = subscriptionInfo;
    if (info != null && info.total > 0) {
      final remaining = info.total - info.upload - info.download;
      return remaining < 0 ? 0 : remaining;
    }
    return fallbackRemainingBytes;
  }

  DevicePushState copyWith({
    DevicePushIdentity? identity,
    bool? syncing,
    DevicePushError? error,
    bool clearError = false,
    DateTime? lastSyncAt,
    bool updateTraffic = false,
    SubscriptionInfo? subscriptionInfo,
    int? fallbackRemainingBytes,
    String? displayName,
    bool? provisioned,
  }) {
    return DevicePushState(
      identity: identity ?? this.identity,
      syncing: syncing ?? this.syncing,
      error: clearError ? null : (error ?? this.error),
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      subscriptionInfo: updateTraffic
          ? subscriptionInfo
          : this.subscriptionInfo,
      fallbackRemainingBytes: updateTraffic
          ? fallbackRemainingBytes
          : this.fallbackRemainingBytes,
      displayName: displayName ?? this.displayName,
      provisioned: provisioned ?? this.provisioned,
    );
  }
}

class DevicePushController extends Notifier<DevicePushState> {
  bool _syncing = false;
  Future<DevicePushSnapshot>? _snapshotFuture;
  Future<void>? _readyFuture;
  Future<DevicePushIdentity?>? _identityLoading;

  @override
  DevicePushState build() {
    unawaited(Future.microtask(_ready));
    return const DevicePushState();
  }

  Future<DevicePushSnapshot> _snapshot() {
    return _snapshotFuture ??= ref.read(devicePushSnapshotStoreProvider).read();
  }

  Future<void> _ready() {
    return _readyFuture ??= _restore();
  }

  Future<void> _restore() async {
    final snapshot = await _snapshot();
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      lastSyncAt: snapshot.lastSyncAt,
      updateTraffic: true,
      subscriptionInfo: snapshot.subscriptionInfo,
      fallbackRemainingBytes: snapshot.fallbackRemainingBytes,
      displayName: snapshot.displayName,
      provisioned: snapshot.provisioned,
    );
    await _resolveIdentity();
  }

  Future<DevicePushIdentity?> _resolveIdentity() {
    final identity = state.identity;
    if (identity != null) {
      return Future.value(identity);
    }
    final loading = _identityLoading;
    if (loading != null) {
      return loading;
    }
    final future = _loadIdentity();
    _identityLoading = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_identityLoading, future)) {
          _identityLoading = null;
        }
      }),
    );
    return future;
  }

  Future<DevicePushIdentity?> _loadIdentity() async {
    try {
      final androidId = await ref
          .read(devicePushIdentitySourceProvider)
          .getAndroidId();
      if (androidId == null || androidId.trim().isEmpty) {
        return null;
      }
      final identity = DevicePushIdentity.derive(androidId);
      if (ref.mounted) {
        state = state.copyWith(identity: identity);
      }
      return identity;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _validateProfile(String path, String key) async {
    return ref.read(coreHandlerProvider).validateProfile(path, key);
  }

  void _fail(DevicePushError error) {
    if (ref.mounted) {
      state = state.copyWith(error: error);
    }
  }

  Future<void> _saveSnapshot(DevicePushSnapshot snapshot) async {
    _snapshotFuture = Future.value(snapshot);
    await ref.read(devicePushSnapshotStoreProvider).write(snapshot);
  }

  Future<void> sync() async {
    if (_syncing) {
      return;
    }
    _syncing = true;
    if (ref.mounted) {
      state = state.copyWith(syncing: true, clearError: true);
    }
    try {
      await _runSync();
    } finally {
      _syncing = false;
      if (ref.mounted) {
        state = state.copyWith(syncing: false);
      }
    }
  }

  Future<void> _runSync() async {
    try {
      await _ready();
      final identity = await _resolveIdentity();
      if (identity == null) {
        _fail(DevicePushError.identityUnavailable);
        return;
      }
      final snapshot = await _snapshot();
      final api = ref.read(devicePushApiProvider);
      final appVersion = globalState.packageInfo.version;
      final userAgent = 'FlClash/$appVersion';
      final response = await api.sync(
        identity: identity,
        appVersion: appVersion,
        userAgent: userAgent,
        usage: snapshot.subscriptionInfo,
      );
      final url = response.subscriptionUrl;
      if (url == null) {
        await _saveUnconfigured(snapshot);
        return;
      }
      final download = await api.downloadSubscription(
        url,
        userAgent: userAgent,
      );
      final cleaned = cleanSubscription(download.bytes);
      await _saveProvisioned(identity, response, download, cleaned);
    } on DevicePushException catch (error) {
      _fail(error.error);
    } catch (_) {
      _fail(DevicePushError.localSave);
    }
  }

  Future<void> _saveUnconfigured(DevicePushSnapshot snapshot) async {
    final now = DateTime.now();
    await _saveSnapshot(
      DevicePushSnapshot(
        lastSyncAt: now,
        subscriptionInfo: snapshot.subscriptionInfo,
        fallbackRemainingBytes: snapshot.fallbackRemainingBytes,
        displayName: snapshot.displayName,
      ),
    );
    if (ref.mounted) {
      state = state.copyWith(lastSyncAt: now, provisioned: false);
    }
  }

  Future<void> _saveProvisioned(
    DevicePushIdentity identity,
    DevicePushSyncResponse response,
    SubscriptionDownload download,
    CleanedSubscription cleaned,
  ) async {
    final profileId = DevicePushIdentity.managedProfileId(identity.deviceId);
    final existing = ref.read(profilesProvider).getProfile(profileId);
    final label =
        response.displayName ??
        (existing == null
            ? currentAppLocalizations.devicePushDefaultProfile
            : existing.realLabel);
    final base =
        existing ??
        Profile(
          id: profileId,
          type: ProfileType.file,
          label: label,
          autoUpdateDuration: defaultUpdateDuration,
          autoUpdate: false,
        );
    final prepared = base.copyWith(
      label: label,
      type: ProfileType.file,
      url: '',
      autoUpdate: false,
    );
    final saved = await prepared.saveFile(
      cleaned.bytes,
      validate: _validateProfile,
    );
    final updated = saved.copyWith(
      label: label,
      subscriptionInfo: download.subscriptionInfo,
    );
    ref.read(profilesActionProvider.notifier).putProfile(updated);
    _applyProfile(profileId);
    final now = DateTime.now();
    final fallback = cleaned.remainingBytesFallback;
    await _saveSnapshot(
      DevicePushSnapshot(
        lastSyncAt: now,
        subscriptionInfo: download.subscriptionInfo,
        fallbackRemainingBytes: fallback,
        displayName: label,
        provisioned: true,
      ),
    );
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      lastSyncAt: now,
      updateTraffic: true,
      subscriptionInfo: download.subscriptionInfo,
      fallbackRemainingBytes: fallback,
      displayName: label,
      provisioned: true,
    );
    if (cleaned.retainedProxies.isNotEmpty) {
      commonPrint.log(
        'device push kept prompt proxies that are still referenced: '
        '${cleaned.retainedProxies.join(', ')}',
        logLevel: LogLevel.warning,
      );
    }
  }

  void _applyProfile(int profileId) {
    if (ref.read(currentProfileIdProvider) == profileId) {
      ref
          .read(setupActionProvider.notifier)
          .applyProfileDebounce(silence: true);
      return;
    }
    final actualLabel = ref
        .read(profilesProvider)
        .getProfile(profileId)
        ?.realLabel;
    if (actualLabel == null) {
      return;
    }
    unawaited(
      ref
          .read(clashProvidersActionProvider.notifier)
          .applyIfReferenced(ProviderKind.proxy, {actualLabel}, force: true),
    );
  }
}
