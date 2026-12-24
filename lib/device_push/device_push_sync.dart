import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_identity.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/models/models.dart';

enum DevicePushSubscriptionAction { download, recordOnly, skip }

typedef DevicePushSubscriptionSync =
    Future<DevicePushSubscriptionSnapshot> Function(
      DevicePushSubscription subscription,
      DevicePushSubscriptionSnapshot? previous,
    );

bool devicePushRevisionNewer(Object? remote, Object? local) {
  if (remote == local || remote == null) {
    return false;
  }
  if (local == null) {
    return true;
  }
  if (remote is num && local is num) {
    return remote > local;
  }
  return true;
}

DevicePushSubscriptionAction devicePushSubscriptionAction({
  required DevicePushSubscription subscription,
  required Map<String, Object?> revisions,
  required bool manual,
  bool legacyBaseline = false,
}) {
  if (manual) {
    return DevicePushSubscriptionAction.download;
  }
  if (!revisions.containsKey(subscription.id)) {
    return subscription.legacy && legacyBaseline
        ? DevicePushSubscriptionAction.recordOnly
        : DevicePushSubscriptionAction.download;
  }
  return devicePushRevisionNewer(
    subscription.revision,
    revisions[subscription.id],
  )
      ? DevicePushSubscriptionAction.download
      : DevicePushSubscriptionAction.skip;
}

class DevicePushSubscriptionBatch {
  const DevicePushSubscriptionBatch({
    required this.subscriptions,
    required this.revisions,
  });

  final Map<String, DevicePushSubscriptionSnapshot> subscriptions;
  final Map<String, Object?> revisions;
}

Future<DevicePushSubscriptionBatch> syncDevicePushSubscriptions({
  required List<DevicePushSubscription> subscriptions,
  required Map<String, DevicePushSubscriptionSnapshot> previous,
  required Map<String, Object?> revisions,
  required bool manual,
  bool legacyBaseline = false,
  required DevicePushSubscriptionSync syncOne,
}) async {
  final nextSubscriptions = <String, DevicePushSubscriptionSnapshot>{};
  final nextRevisions = Map<String, Object?>.from(revisions);
  for (final subscription in subscriptions) {
    final old =
        previous[subscription.id] ??
        (subscription.legacy
            ? previous[DevicePushIdentity.legacySubscriptionId]
            : null);
    final action = devicePushSubscriptionAction(
      subscription: subscription,
      revisions: revisions,
      manual: manual,
      legacyBaseline: legacyBaseline,
    );
    switch (action) {
      case DevicePushSubscriptionAction.download:
        try {
          nextSubscriptions[subscription.id] = await syncOne(
            subscription,
            old,
          );
          nextRevisions[subscription.id] = subscription.revision;
        } on DevicePushException catch (error) {
          nextSubscriptions[subscription.id] = _failedSnapshot(
            subscription,
            old,
            error.error,
          );
        } catch (_) {
          nextSubscriptions[subscription.id] = _failedSnapshot(
            subscription,
            old,
            DevicePushError.localSave,
          );
        }
      case DevicePushSubscriptionAction.recordOnly:
        nextRevisions[subscription.id] = subscription.revision;
        nextSubscriptions[subscription.id] = old == null
            ? DevicePushSubscriptionSnapshot(
                id: subscription.id,
                displayName: subscription.displayName,
                legacy: subscription.legacy,
                shareable: subscription.shareable,
                shared: subscription.shared,
              )
            : _withId(old, subscription);
      case DevicePushSubscriptionAction.skip:
        nextSubscriptions[subscription.id] = old == null
            ? DevicePushSubscriptionSnapshot(
                id: subscription.id,
                displayName: subscription.displayName,
                legacy: subscription.legacy,
                shareable: subscription.shareable,
                shared: subscription.shared,
              )
            : _withId(old, subscription);
    }
  }
  return DevicePushSubscriptionBatch(
    subscriptions: nextSubscriptions,
    revisions: nextRevisions,
  );
}

DevicePushSubscriptionSnapshot _withId(
  DevicePushSubscriptionSnapshot old,
  DevicePushSubscription subscription,
) {
  if (old.id == subscription.id &&
      old.legacy == subscription.legacy &&
      old.shareable == subscription.shareable &&
      old.shared == subscription.shared) {
    return old;
  }
  return DevicePushSubscriptionSnapshot(
    id: subscription.id,
    displayName: old.displayName,
    subscriptionInfo: old.subscriptionInfo,
    fallbackRemainingBytes: old.fallbackRemainingBytes,
    legacy: subscription.legacy,
    error: old.error,
    shareable: subscription.shareable,
    shared: subscription.shared,
  );
}

DevicePushSubscriptionSnapshot _failedSnapshot(
  DevicePushSubscription subscription,
  DevicePushSubscriptionSnapshot? old,
  DevicePushError error,
) {
  return DevicePushSubscriptionSnapshot(
    id: subscription.id,
    displayName: old?.displayName ?? subscription.displayName,
    subscriptionInfo: old?.subscriptionInfo,
    fallbackRemainingBytes: old?.fallbackRemainingBytes,
    legacy: subscription.legacy,
    error: error,
    shareable: subscription.shareable,
    shared: subscription.shared,
  );
}

List<DevicePushSubscriptionSnapshot> devicePushSubscriptionsFromSnapshot(
  DevicePushSnapshot snapshot,
) {
  if (snapshot.subscriptions.isNotEmpty) {
    return snapshot.subscriptions.values.toList(growable: false);
  }
  if (snapshot.subscriptionInfo == null &&
      snapshot.fallbackRemainingBytes == null &&
      snapshot.displayName == null) {
    return const [];
  }
  return [
    DevicePushSubscriptionSnapshot(
      id: DevicePushIdentity.legacySubscriptionId,
      displayName: snapshot.displayName,
      subscriptionInfo: snapshot.subscriptionInfo,
      fallbackRemainingBytes: snapshot.fallbackRemainingBytes,
      legacy: true,
    ),
  ];
}

Set<int> devicePushPreviousManagedIds({
  required String deviceId,
  required DevicePushSnapshot snapshot,
  required Iterable<DevicePushSubscriptionSnapshot> subscriptions,
}) {
  final stored = snapshot.managedProfileIds;
  if (stored != null) {
    return {...stored};
  }
  final ids = <int>{DevicePushIdentity.managedProfileId(deviceId)};
  for (final subscription in subscriptions) {
    ids.add(
      DevicePushIdentity.profileIdFor(
        deviceId,
        subscription.id,
        legacy: subscription.legacy,
      ),
    );
  }
  return ids;
}

List<DevicePushUsage> devicePushUsagesOf(
  Iterable<DevicePushSubscriptionSnapshot> subscriptions,
) {
  final result = <DevicePushUsage>[];
  for (final subscription in subscriptions) {
    final info = subscription.subscriptionInfo;
    if (info != null && devicePushHasUsage(info)) {
      result.add(
        DevicePushUsage(subscriptionId: subscription.id, info: info),
      );
    }
  }
  return result;
}

SubscriptionInfo? devicePushLegacyUsageOf(
  Iterable<DevicePushSubscriptionSnapshot> subscriptions,
) {
  final list = subscriptions.toList(growable: false);
  if (list.isEmpty) {
    return null;
  }
  DevicePushSubscriptionSnapshot? chosen;
  for (final subscription in list) {
    if (subscription.legacy) {
      chosen = subscription;
      break;
    }
  }
  chosen ??= list.first;
  final info = chosen.subscriptionInfo;
  return info != null && devicePushHasUsage(info) ? info : null;
}

List<DevicePushSubscriptionSnapshot> devicePushVisibleSubscriptions({
  required Iterable<DevicePushSubscriptionSnapshot> subscriptions,
  required Map<String, Object?> revisions,
  required String? deviceId,
  required Iterable<int> existingProfileIds,
  bool showAll = false,
}) {
  if (showAll) {
    return subscriptions.toList(growable: false);
  }
  final profiles = existingProfileIds.toSet();
  final result = <DevicePushSubscriptionSnapshot>[];
  for (final subscription in subscriptions) {
    if (deviceId == null) {
      result.add(subscription);
      continue;
    }
    final profileId = DevicePushIdentity.profileIdFor(
      deviceId,
      subscription.id,
      legacy: subscription.legacy,
    );
    final isNewFailure =
        !subscription.legacy && !revisions.containsKey(subscription.id);
    if (profiles.contains(profileId) || isNewFailure) {
      result.add(subscription);
    }
  }
  return result;
}
