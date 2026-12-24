import 'dart:async';

import 'package:fl_clash/common/cloud_profile.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/device_push/device_push_policy.dart';
import 'package:fl_clash/device_push/device_push_share.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/device_push/device_push_sync.dart';
import 'package:fl_clash/device_push/device_push_traffic.dart';
import 'package:fl_clash/device_push/subscription_cleaner.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

part 'device_push_controller_policy.dart';

typedef _DevicePushMeter = ({
  int? baseline,
  String? epoch,
  int pending,
  int unreported,
  String? reportId,
});

final devicePushIdentitySourceProvider = Provider<AndroidIdSource>(
  (ref) => const MethodChannelAndroidIdSource(),
);

final devicePushApiProvider = Provider<DevicePushApiClient>(
  (ref) => DevicePushApiClient(),
);

final devicePushSnapshotStoreProvider = Provider<DevicePushSnapshotStore>(
  (ref) => const SharedPreferencesDevicePushSnapshotStore(),
);

final devicePushTrafficSourceProvider = Provider<DevicePushTrafficSource>(
  (ref) => const MethodChannelDevicePushTrafficSource(),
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
    this.policy,
    this.pendingUsageBytes = 0,
    this.unreportedUsageBytes = 0,
    this.restorePending = false,
    this.promptDisabled = false,
  });

  final DevicePushIdentity? identity;
  final bool syncing;
  final DevicePushError? error;
  final DateTime? lastSyncAt;
  final List<DevicePushSubscriptionSnapshot> subscriptions;
  final Map<String, Object?> revisions;
  final bool provisioned;
  final DevicePushPolicy? policy;
  final int pendingUsageBytes;
  final int unreportedUsageBytes;
  final bool restorePending;
  final bool promptDisabled;

  DevicePushState copyWith({
    DevicePushIdentity? identity,
    bool? syncing,
    DevicePushError? error,
    bool clearError = false,
    DateTime? lastSyncAt,
    List<DevicePushSubscriptionSnapshot>? subscriptions,
    Map<String, Object?>? revisions,
    bool? provisioned,
    bool updatePolicy = false,
    DevicePushPolicy? policy,
    int? pendingUsageBytes,
    int? unreportedUsageBytes,
    bool? restorePending,
    bool? promptDisabled,
  }) {
    return DevicePushState(
      identity: identity ?? this.identity,
      syncing: syncing ?? this.syncing,
      error: clearError ? null : (error ?? this.error),
      lastSyncAt: lastSyncAt ?? this.lastSyncAt,
      subscriptions: subscriptions ?? this.subscriptions,
      revisions: revisions ?? this.revisions,
      provisioned: provisioned ?? this.provisioned,
      policy: updatePolicy ? policy : this.policy,
      pendingUsageBytes: pendingUsageBytes ?? this.pendingUsageBytes,
      unreportedUsageBytes:
          unreportedUsageBytes ?? this.unreportedUsageBytes,
      restorePending: restorePending ?? this.restorePending,
      promptDisabled: promptDisabled ?? this.promptDisabled,
    );
  }
}

class DevicePushController extends Notifier<DevicePushState>
    with _DevicePushPolicyMixin {
  @override
  DevicePushState build() {
    if (system.isAndroid) {
      _ticker = Timer.periodic(
        const Duration(seconds: 20),
        (_) => _onTick(),
      );
      ref.onDispose(() {
        _ticker?.cancel();
        _ticker = null;
      });
    }
    unawaited(Future.microtask(_ready));
    return const DevicePushState();
  }

  Future<String?> _validateProfile(String path, String key) async {
    return ref.read(coreHandlerProvider).validateProfile(path, key);
  }

  @override
  Future<void> sync({bool manual = false}) async {
    if (_syncing) {
      return;
    }
    _syncing = true;
    if (ref.mounted) {
      state = state.copyWith(syncing: true, clearError: true);
    }
    try {
      final meterTask = _meterTask;
      if (meterTask != null) {
        try {
          await meterTask;
        } catch (_) {
          // The ticker already reports its own failures.
        }
      }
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
      var snapshot = await _snapshot();
      if (snapshot.policy?.hasActiveCycle == true) {
        final needsSeal =
            snapshot.pendingUsageBytes == 0 &&
            snapshot.unreportedUsageBytes > 0;
        final needsReport =
            snapshot.pendingUsageBytes > 0 &&
            snapshot.usageReportId == null;
        if (needsSeal || needsReport) {
          snapshot = await _updateSnapshot((current) {
            if (current.policy?.hasActiveCycle != true) {
              return current;
            }
            var pending = current.pendingUsageBytes;
            var unreported = current.unreportedUsageBytes;
            var reportId = current.usageReportId;
            if (pending == 0 && unreported > 0) {
              pending = unreported;
              unreported = 0;
            }
            if (pending > 0 && reportId == null) {
              reportId = _newReportId();
            }
            return current.copyWith(
              pendingUsageBytes: pending,
              unreportedUsageBytes: unreported,
              usageReportId: reportId,
            );
          });
          _setStateFromSnapshot(snapshot);
        }
      }
      final clientUsage = _clientUsageOf(snapshot);
      final response = await _requestSync(
        identity,
        snapshot,
        clientUsage,
      );
      await _handleResponse(
        identity,
        snapshot,
        response,
        manual,
        clientUsage,
      );
    } on DevicePushException catch (error) {
      _fail(error.error);
    } catch (_) {
      _fail(DevicePushError.localSave);
    }
  }

  Future<DevicePushSyncResponse> _requestSync(
    DevicePushIdentity identity,
    DevicePushSnapshot snapshot,
    DevicePushClientUsage? clientUsage,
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
      clientUsage: clientUsage,
    );
  }

  DevicePushClientUsage? _clientUsageOf(DevicePushSnapshot snapshot) {
    final reportId = snapshot.usageReportId;
    if (snapshot.pendingUsageBytes <= 0 ||
        reportId == null ||
        snapshot.policy?.hasActiveCycle != true) {
      return null;
    }
    return DevicePushClientUsage(
      reportId: reportId,
      bytes: snapshot.pendingUsageBytes,
    );
  }

  Future<void> _handleResponse(
    DevicePushIdentity identity,
    DevicePushSnapshot snapshot,
    DevicePushSyncResponse response,
    bool manual,
    DevicePushClientUsage? clientUsage,
  ) async {
    final now = DateTime.now();
    final previousPolicy = snapshot.policy;
    var policy = await _policyFromResponse(response, previousPolicy, now);
    if (response.blocked) {
      final reason = response.blockCode ?? policy?.blockReason ?? 'blocked';
      policy = (policy ?? const DevicePushPolicy()).copyWith(
        blocked: true,
        blockReason: reason,
      );
    }
    final meter = await _nextMeter(
      snapshot,
      policy,
      response,
      clientUsage,
    );
    final blockReason = policy?.blockReasonAt(
      now,
      meter.pending + meter.unreported,
    );
    if (blockReason != null) {
      final blockedPolicy =
          (policy ?? const DevicePushPolicy()).copyWith(
            blocked: true,
            blockReason: blockReason,
          );
      await _handleBlocked(
        policy: blockedPolicy,
        meter: meter,
        now: now,
      );
      return;
    }
    final previousBlocked =
        snapshot.restorePending || previousPolicy?.blocked == true;
    await _applyResponseSubscriptions(
      identity: identity,
      snapshot: snapshot,
      response: response,
      policy: policy,
      meter: meter,
      previousBlocked: previousBlocked,
      manual: manual,
      now: now,
    );
  }

  Future<void> _applyResponseSubscriptions({
    required DevicePushIdentity identity,
    required DevicePushSnapshot snapshot,
    required DevicePushSyncResponse response,
    required DevicePushPolicy? policy,
    required _DevicePushMeter meter,
    required bool previousBlocked,
    required bool manual,
    required DateTime now,
  }) async {
    final forceDownload = manual || previousBlocked;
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
      manual: forceDownload,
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
    final restorePending = previousBlocked
        ? batch.subscriptions.values.any(
            (subscription) => subscription.error != null,
          )
        : snapshot.restorePending;
    final provisioned = response.subscriptions.any(
      (subscription) => subscription.subscriptionUrl != null,
    );
    final next = await _updateSnapshot(
      (current) => current.copyWith(
        lastSyncAt: now,
        subscriptionInfo: null,
        fallbackRemainingBytes: null,
        displayName: null,
        policy: policy,
        trafficBaselineBytes: meter.baseline,
        meterEpoch: meter.epoch,
        pendingUsageBytes: meter.pending,
        unreportedUsageBytes: meter.unreported,
        usageReportId: meter.reportId,
        restorePending: restorePending,
        subscriptions: nextSubs,
        revisions: nextRevisions,
        managedProfileIds: managed,
        provisioned: provisioned,
      ),
    );
    _setStateFromSnapshot(next);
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
      shareable: subscription.shareable,
      shared: subscription.shared,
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

  Future<DevicePushShare> createShare(String subscriptionId) async {
    if (_currentBlockReason() != null) {
      throw const DevicePushException(
        DevicePushError.server,
        code: 'blocked',
      );
    }
    final identity = await _requireIdentity();
    final subscription = _subscriptionById(subscriptionId);
    if (subscription == null) {
      throw const DevicePushException(
        DevicePushError.server,
        code: 'source_missing',
      );
    }
    if (!subscription.shareable) {
      throw const DevicePushException(
        DevicePushError.server,
        code: 'not_shareable',
      );
    }
    final api = ref.read(devicePushApiProvider);
    final appVersion = globalState.packageInfo.version;
    return api.createShare(
      identity: identity,
      subscriptionId: subscriptionId,
      userAgent: 'FlClash/$appVersion',
    );
  }

  Future<DevicePushRedeemResult> redeemShare(String code) async {
    final normalized = normalizeDevicePushShareCode(code);
    if (normalized.isEmpty) {
      throw const DevicePushException(
        DevicePushError.server,
        code: 'invalid_code',
      );
    }
    if (_currentBlockReason() != null) {
      throw const DevicePushException(
        DevicePushError.server,
        code: 'blocked',
      );
    }
    final identity = await _requireIdentity();
    final api = ref.read(devicePushApiProvider);
    final appVersion = globalState.packageInfo.version;
    final result = await api.redeemShare(
      identity: identity,
      code: normalized,
      userAgent: 'FlClash/$appVersion',
    );
    await sync();
    return result;
  }

  Future<DevicePushIdentity> _requireIdentity() async {
    await _ready();
    final identity = await _resolveIdentity();
    if (identity == null) {
      _fail(DevicePushError.identityUnavailable);
      throw const DevicePushException(DevicePushError.identityUnavailable);
    }
    return identity;
  }

  DevicePushSubscriptionSnapshot? _subscriptionById(String id) {
    for (final subscription in state.subscriptions) {
      if (subscription.id == id) {
        return subscription;
      }
    }
    return null;
  }

  String? _currentBlockReason() {
    return state.policy?.blockReasonAt(
      DateTime.now(),
      state.pendingUsageBytes + state.unreportedUsageBytes,
    );
  }
}