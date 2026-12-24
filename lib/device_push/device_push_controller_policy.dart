part of 'device_push_controller.dart';

mixin _DevicePushPolicyMixin on Notifier<DevicePushState> {
  bool _syncing = false;
  Future<DevicePushSnapshot>? _snapshotFuture;
  Future<void>? _readyFuture;
  Future<DevicePushIdentity?>? _identityLoading;
  Future<void> _snapshotQueue = Future<void>.value();
  Future<bool>? _meterTask;
  Timer? _ticker;
  bool _metering = false;
  int _tickCount = 0;

  Future<void> sync({bool manual = false});

  Future<void> prepareForStartup() async {
    await _ready();
    if (!system.isAndroid) {
      return;
    }
    final now = DateTime.now();
    final reason = state.policy?.blockReasonAt(
      now,
      state.pendingUsageBytes + state.unreportedUsageBytes,
    );
    if (reason != null) {
      await _blockAndEnforce(reason, policy: state.policy);
    }
  }

  Future<DevicePushPolicy?> _policyFromResponse(
    DevicePushSyncResponse response,
    DevicePushPolicy? previous,
    DateTime now,
  ) {
    final received = response.policy;
    if (received == null) {
      return previous;
    }
    final serverTime = received.serverTime ?? response.serverTime;
    final offset = serverTime == null
        ? previous?.serverTimeOffsetMs ?? 0
        : serverTime.millisecondsSinceEpoch - now.millisecondsSinceEpoch;
    return received.copyWith(
      serverTime: serverTime,
      serverTimeOffsetMs: offset,
    );
  }

  Future<_DevicePushMeter> _nextMeter(
    DevicePushSnapshot snapshot,
    DevicePushPolicy? policy,
    DevicePushSyncResponse response,
    DevicePushClientUsage? clientUsage,
  ) async {
    if (policy == null) {
      return (
        baseline: snapshot.trafficBaselineBytes,
        epoch: snapshot.meterEpoch,
        pending: snapshot.pendingUsageBytes,
        unreported: snapshot.unreportedUsageBytes,
        reportId: snapshot.usageReportId,
      );
    }
    if (!policy.hasActiveCycle) {
      return (
        baseline: null,
        epoch: null,
        pending: 0,
        unreported: 0,
        reportId: null,
      );
    }
    final epoch = policy.meterEpoch;
    if (snapshot.meterEpoch != epoch) {
      final baseline = await _sampleTrafficCounter();
      return (
        baseline: baseline,
        epoch: epoch,
        pending: 0,
        unreported: 0,
        reportId: _newReportId(),
      );
    }
    var pending = snapshot.pendingUsageBytes;
    var unreported = snapshot.unreportedUsageBytes;
    var reportId = snapshot.usageReportId ?? _newReportId();
    if (clientUsage != null &&
        response.usageReportId == clientUsage.reportId) {
      pending = 0;
      reportId = _newReportId();
      if (unreported > 0) {
        pending = unreported;
        unreported = 0;
      }
    }
    return (
      baseline: snapshot.trafficBaselineBytes,
      epoch: epoch,
      pending: pending,
      unreported: unreported,
      reportId: reportId,
    );
  }

  Future<void> _handleBlocked({
    required DevicePushPolicy policy,
    required _DevicePushMeter meter,
    required DateTime now,
  }) async {
    final next = await _updateSnapshot(
      (current) => current.copyWith(
        lastSyncAt: now,
        policy: policy,
        trafficBaselineBytes: meter.baseline,
        meterEpoch: meter.epoch,
        pendingUsageBytes: meter.pending,
        unreportedUsageBytes: meter.unreported,
        usageReportId: meter.reportId,
        restorePending: true,
      ),
    );
    _setStateFromSnapshot(next);
    await _enforceBlockAccess();
  }

  Future<int?> _sampleTrafficCounter() async {
    try {
      return await ref
          .read(devicePushTrafficSourceProvider)
          .getUidTrafficBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _blockAndEnforce(
    String reason, {
    DevicePushPolicy? policy,
  }) async {
    final next = await _updateSnapshot((current) {
      final base = current.policy ?? policy;
      final blockedPolicy = base == null
          ? DevicePushPolicy(blocked: true, blockReason: reason)
          : base.copyWith(blocked: true, blockReason: reason);
      return current.copyWith(
        policy: blockedPolicy,
        restorePending: true,
      );
    });
    _setStateFromSnapshot(next);
    await _enforceBlockAccess();
  }

  Future<void> _enforceBlockAccess() async {
    if (globalState.isAttach) {
      try {
        await ref.read(setupActionProvider.notifier).setRunning(false);
      } catch (error) {
        commonPrint.log(
          'device push block stop failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
    }
    final profilesAction = ref.read(profilesActionProvider.notifier);
    final ids = [
      for (final profile in ref.read(profilesProvider)) profile.id,
    ];
    for (final id in ids) {
      if (ref.read(profilesProvider).getProfile(id) == null) {
        continue;
      }
      try {
        await profilesAction.deleteProfile(id);
      } catch (error) {
        commonPrint.log(
          'device push block remove $id failed: ${compactError(error)}',
          logLevel: LogLevel.warning,
        );
      }
    }
    if (ref.read(profilesProvider).isEmpty &&
        ref.read(currentProfileIdProvider) != null) {
      ref.read(currentProfileIdProvider.notifier).value = null;
    }
  }

  void _onTick() {
    if (!ref.mounted || !globalState.isAttach) {
      return;
    }
    if (_syncing || _metering) {
      return;
    }
    _metering = true;
    final task = _runMeterTask();
    _meterTask = task;
    unawaited(
      task.then(
        (requestSync) {
          if (identical(_meterTask, task)) {
            _meterTask = null;
          }
          _metering = false;
          if (!ref.mounted) {
            return;
          }
          if (requestSync && _canSyncNow()) {
            unawaited(sync());
            return;
          }
          _tickCount++;
          if (_tickCount >= 3 && _shouldPeriodicSync()) {
            _tickCount = 0;
            unawaited(sync());
          } else if (!_shouldPeriodicSync()) {
            _tickCount = 0;
          }
        },
        onError: (Object error, StackTrace stack) {
          if (identical(_meterTask, task)) {
            _meterTask = null;
          }
          _metering = false;
          commonPrint.log(
            'device push meter tick failed: ${compactError(error)}',
            logLevel: LogLevel.warning,
          );
        },
      ),
    );
  }

  bool _canSyncNow() {
    if (_syncing || _metering) {
      return false;
    }
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  bool _shouldPeriodicSync() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      return false;
    }
    final policy = state.policy;
    final currentId = ref.read(currentProfileIdProvider);
    final currentManaged =
        currentId != null &&
        isCloudManagedProfileId(currentId);
    final blocked =
        state.restorePending ||
        policy?.blockReasonAt(
              DateTime.now(),
              state.pendingUsageBytes + state.unreportedUsageBytes,
            ) !=
            null;
    if (blocked) {
      return true;
    }
    return currentManaged;
  }

  Future<bool> _runMeterTask() async {
    if (!system.isAndroid || !globalState.isAttach) {
      return false;
    }
    var requestSync = false;
    final snapshot = await _snapshot();
    final now = DateTime.now();
    final reason = snapshot.policy?.blockReasonAt(
      now,
      snapshot.pendingUsageBytes + snapshot.unreportedUsageBytes,
    );
    if (reason != null) {
      final alreadyBlocked =
          snapshot.policy?.blocked == true &&
          snapshot.policy?.blockReason == reason &&
          snapshot.restorePending;
      if (!alreadyBlocked) {
        await _blockAndEnforce(reason, policy: snapshot.policy);
        requestSync = true;
      } else if (_hasLocalProfiles() || ref.read(isStartProvider)) {
        await _enforceBlockAccess();
      }
    }
    final policy = snapshot.policy;
    if (policy == null || !policy.hasActiveCycle) {
      return requestSync;
    }
    final counter = await _sampleTrafficCounter();
    if (counter == null) {
      return requestSync;
    }
    final currentId = ref.read(currentProfileIdProvider);
    final managedCurrent =
        currentId != null &&
        isCloudManagedProfileId(currentId);
    final canAccumulate = managedCurrent && reason == null;
    final updated = await _updateSnapshot((current) {
      final currentPolicy = current.policy;
      if (currentPolicy == null || !currentPolicy.hasActiveCycle) {
        return current;
      }
      final baseline = current.trafficBaselineBytes;
      if (baseline == null || counter < baseline) {
        return current.copyWith(
          trafficBaselineBytes: counter,
          meterEpoch: currentPolicy.meterEpoch,
        );
      }
      final delta = counter - baseline;
      if (delta <= 0) {
        return current;
      }
      final canCount =
          canAccumulate &&
          currentPolicy.blocked != true &&
          currentPolicy.blockReasonAt(
                DateTime.now(),
                current.pendingUsageBytes + current.unreportedUsageBytes,
              ) ==
              null;
      if (!canCount) {
        return current.copyWith(trafficBaselineBytes: counter);
      }
      return current.copyWith(
        trafficBaselineBytes: counter,
        unreportedUsageBytes: current.unreportedUsageBytes + delta,
      );
    });
    _setStateFromSnapshot(updated);
    final latest = await _snapshot();
    final newReason = latest.policy?.blockReasonAt(
      DateTime.now(),
      latest.pendingUsageBytes + latest.unreportedUsageBytes,
    );
    if (newReason != null) {
      final alreadyBlocked =
          latest.policy?.blocked == true &&
          latest.policy?.blockReason == newReason &&
          latest.restorePending;
      if (!alreadyBlocked) {
        await _blockAndEnforce(newReason, policy: latest.policy);
        requestSync = true;
      }
    }
    return requestSync;
  }

  bool _hasLocalProfiles() {
    return ref.read(profilesProvider).isNotEmpty;
  }

  Future<DevicePushSnapshot> _snapshot() {
    return _snapshotFuture ??= ref.read(devicePushSnapshotStoreProvider).read();
  }
  Future<void> _ready() {
    return _readyFuture ??= _restore();
  }
  Future<DevicePushSnapshot> _updateSnapshot(
    DevicePushSnapshot Function(DevicePushSnapshot current) change,
  ) {
    final result = _snapshotQueue.then((_) async {
      final current = await _snapshot();
      final next = change(current);
      _snapshotFuture = Future.value(next);
      await ref.read(devicePushSnapshotStoreProvider).write(next);
      return next;
    });
    _snapshotQueue = result.then<void>(
      (_) {},
      onError: (Object _) {},
    );
    return result;
  }
  void _setStateFromSnapshot(DevicePushSnapshot snapshot) {
    if (!ref.mounted) {
      return;
    }
    state = state.copyWith(
      lastSyncAt: snapshot.lastSyncAt,
      subscriptions: devicePushSubscriptionsFromSnapshot(snapshot),
      revisions: snapshot.revisions,
      provisioned: snapshot.provisioned,
      updatePolicy: true,
      policy: snapshot.policy,
      pendingUsageBytes: snapshot.pendingUsageBytes,
      unreportedUsageBytes: snapshot.unreportedUsageBytes,
      restorePending: snapshot.restorePending,
      promptDisabled: snapshot.deviceCodePromptDisabled,
    );
  }
  Future<void> _restore() async {
    final snapshot = await _snapshot();
    _setStateFromSnapshot(snapshot);
    await _resolveIdentity();
  }
  Future<bool> shouldShowDeviceCodePrompt() async {
    await _ready();
    return !state.promptDisabled;
  }
  Future<void> setDeviceCodePromptDisabled(bool disabled) async {
    await _ready();
    final next = await _updateSnapshot(
      (current) => current.copyWith(deviceCodePromptDisabled: disabled),
    );
    _setStateFromSnapshot(next);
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
  void _fail(DevicePushError error) {
    if (ref.mounted) {
      state = state.copyWith(error: error);
    }
  }
  String _newReportId() => generateRandomSecret(24);
}
