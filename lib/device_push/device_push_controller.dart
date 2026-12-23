import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/device_push/device_push_sync.dart';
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
    this.subscriptions = const [],
    this.revisions = const {},
    this.provisioned = false,
  });

  final DevicePushIdentity? identity;
  final bool syncing;
  final DevicePushError? error;
  final DateTime? lastSyncAt;
  final List<DevicePushSubscriptionSnapshot> subscriptions;
  final Map<String, Object?> revisions;
  final bool provisioned;

  DevicePushState copyWith({
    DevicePushIdentity? identity,
    bool? syncing,
    DevicePushError? error,
    bool clearError = false,
    DateTime? lastSyncAt,
    List<DevicePushSubscriptionSnapshot>? subscriptions,
    Map<String, Object?>? revisions,
    bool? provisioned,
  }) {
    return DevicePushState(
      identity: identity ?? this.identity,
      syncing: syncing ?? this.syncing,
      error: clearError ? null : (error ?? this.error),
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      subscriptions: subscriptions ?? this.subscriptions,
      revisions: revisions ?? this.revisions,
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
      subscriptions: devicePushSubscriptionsFromSnapshot(snapshot),
      revisions: snapshot.revisions,
      provisioned: snapshot.provisioned,
    );
    await _resolveIdentity();
  }

  Future<DevicePushIdentity?> loadIdentity() async {
    await _ready();
    final identity = await _resolveIdentity();
    if (identity == null) {
      _fail(DevicePushError.identityUnavailable);
    }
    return identity;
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

  Future<void> sync({bool manual = false}) async {
    if (_syncing) {
      return;
    }
    _syncing = true;
    if (ref.mounted) {
      state = state.copyWith(syncing: true, clearError: true);
    }
    try {
      await _runSync(manual);
    } finally {
      _syncing = false;
      if (ref.mounted) {
        state = state.copyWith(syncing: false);
      }
    }
  }

  Future<void> _runSync(bool manual) async {
    try {
      await _ready();
      final identity = await _resolveIdentity();
      if (identity == null) {
        _fail(DevicePushError.identityUnavailable);
        return;
      }
      final snapshot = await _snapshot();
      final response = await _requestSync(identity, snapshot);
      await _applyResponse(identity, snapshot, response, manual);
    } on DevicePushException catch (error) {
      _fail(error.error);
    } catch (_) {
      _fail(DevicePushError.localSave);
    }
  }

  Future<DevicePushSyncResponse> _requestSync(
    DevicePushIdentity identity,
    DevicePushSnapshot snapshot,
  ) {
    final previousList = devicePushSubscriptionsFromSnapshot(snapshot);
    final api = ref.read(devicePushApiProvider);
    final appVersion = globalState.packageInfo.version;
    return api.sync(
      identity: identity,
      appVersion: appVersion,
      userAgent: 'FlClash/$appVersion',
      usage: devicePushLegacyUsageOf(previousList),
      usages: devicePushUsagesOf(previousList),
    );
  }

  Future<void> _applyResponse(
    DevicePushIdentity identity,
    DevicePushSnapshot snapshot,
    DevicePushSyncResponse response,
    bool manual,
  ) async {
    final previousList = devicePushSubscriptionsFromSnapshot(snapshot);
    final previousSubs = {
      for (final subscription in previousList)
        subscription.id: subscription,
    };
    final previousManaged = devicePushPreviousManagedIds(
      deviceId: identity.deviceId,
      snapshot: snapshot,
      subscriptions: previousList,
    );
    final api = ref.read(devicePushApiProvider);
    final appVersion = globalState.packageInfo.version;
    final userAgent = 'FlClash/$appVersion';
    final batch = await syncDevicePushSubscriptions(
      subscriptions: response.subscriptions,
      previous: previousSubs,
      revisions: snapshot.revisions,
      manual: manual,
      legacyBaseline: snapshot.needsLegacyBaseline,
      syncOne: (subscription, old) => _syncSubscription(
        identity.deviceId,
        subscription,
        old,
        api,
        userAgent,
      ),
    );
    final hasList = response.hasSubscriptionList;
    final nextSubs = <String, DevicePushSubscriptionSnapshot>{
      if (!hasList) ...previousSubs,
      ...batch.subscriptions,
    };
    final desiredManaged = {
      for (final subscription in response.subscriptions)
        DevicePushIdentity.profileIdFor(
          identity.deviceId,
          subscription.id,
          legacy: subscription.legacy,
        ),
    };
    final Set<int> managed;
    final Map<String, Object?> nextRevisions;
    if (hasList) {
      managed = desiredManaged;
      nextRevisions = {
        for (final subscription in response.subscriptions)
          if (batch.revisions.containsKey(subscription.id))
            subscription.id: batch.revisions[subscription.id],
      };
      await _deleteRemovedManaged(previousManaged.difference(managed));
    } else {
      managed = {...previousManaged, ...desiredManaged};
      nextRevisions = batch.revisions;
    }
    final now = DateTime.now();
    final provisioned = response.subscriptions.any(
      (subscription) => subscription.subscriptionUrl != null,
    );
    final nextSnapshot = DevicePushSnapshot(
      lastSyncAt: now,
      provisioned: provisioned,
      subscriptions: nextSubs,
      revisions: nextRevisions,
      managedProfileIds: managed,
    );
    await _saveSnapshot(nextSnapshot);
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      lastSyncAt: now,
      subscriptions: nextSubs.values.toList(growable: false),
      revisions: nextRevisions,
      provisioned: provisioned,
    );
  }

  Future<DevicePushSubscriptionSnapshot> _syncSubscription(
    String deviceId,
    DevicePushSubscription subscription,
    DevicePushSubscriptionSnapshot? old,
    DevicePushApiClient api,
    String userAgent,
  ) async {
    final url = subscription.subscriptionUrl;
    if (url == null) {
      throw const DevicePushException(DevicePushError.invalidSubscriptionUrl);
    }
    final download = await api.downloadSubscription(url, userAgent: userAgent);
    final cleaned = cleanSubscription(download.bytes);
    final profileId = DevicePushIdentity.profileIdFor(
      deviceId,
      subscription.id,
      legacy: subscription.legacy,
    );
    final existing = ref.read(profilesProvider).getProfile(profileId);
    final label =
        subscription.displayName ??
        existing?.realLabel ??
        old?.displayName ??
        currentAppLocalizations.devicePushDefaultProfile;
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
    if (cleaned.retainedProxies.isNotEmpty) {
      commonPrint.log(
        'device push subscription ${subscription.id} kept prompt proxies that '
        'are still referenced: ${cleaned.retainedProxies.join(', ')}',
        logLevel: LogLevel.warning,
      );
    }
    return DevicePushSubscriptionSnapshot(
      id: subscription.id,
      displayName: label,
      subscriptionInfo: download.subscriptionInfo,
      fallbackRemainingBytes: cleaned.remainingBytesFallback,
      legacy: subscription.legacy,
    );
  }

  Future<void> _deleteRemovedManaged(Set<int> removed) async {
    final profilesAction = ref.read(profilesActionProvider.notifier);
    for (final id in removed) {
      if (ref.read(profilesProvider).getProfile(id) == null) {
        continue;
      }
      await profilesAction.deleteProfile(id);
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
