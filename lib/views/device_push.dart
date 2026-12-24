import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_controller.dart';
import 'package:fl_clash/device_push/device_push_dialogs.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_share.dart';
import 'package:fl_clash/device_push/device_push_store.dart';
import 'package:fl_clash/device_push/device_push_sync.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class DevicePushView extends ConsumerStatefulWidget {
  const DevicePushView({super.key});

  @override
  ConsumerState<DevicePushView> createState() => _DevicePushViewState();
}

class _DevicePushViewState extends ConsumerState<DevicePushView> {
  String? _sharingId;
  var _redeeming = false;

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) {
      return;
    }
    dialogs.showBanner(
      context.appLocalizations.copySuccess,
      level: BannerLevel.success,
    );
  }

  String _errorMessage(DevicePushError error) {
    final localizations = context.appLocalizations;
    return switch (error) {
      DevicePushError.identityUnavailable =>
        localizations.devicePushErrorIdentity,
      DevicePushError.network => localizations.devicePushErrorNetwork,
      DevicePushError.timeout => localizations.devicePushErrorTimeout,
      DevicePushError.server => localizations.devicePushErrorServer,
      DevicePushError.invalidResponse =>
        localizations.devicePushErrorResponse,
      DevicePushError.invalidSubscriptionUrl =>
        localizations.devicePushErrorSubscriptionUrl,
      DevicePushError.redirect => localizations.devicePushErrorRedirect,
      DevicePushError.empty => localizations.devicePushErrorEmpty,
      DevicePushError.invalidContent =>
        localizations.devicePushErrorInvalidContent,
      DevicePushError.tooLarge => localizations.devicePushErrorTooLarge,
      DevicePushError.localSave => localizations.devicePushErrorLocal,
    };
  }

  String _blockReasonMessage(String? reason) {
    final localizations = context.appLocalizations;
    return switch (reason) {
      'revoked' => localizations.devicePushBlockRevoked,
      'ip_not_allowed' => localizations.devicePushBlockIp,
      'time_expired' => localizations.devicePushBlockTime,
      'data_limit' => localizations.devicePushBlockData,
      _ => localizations.devicePushBlockGeneric,
    };
  }

  String _statusText(DevicePushState state, String? blockReason) {
    final localizations = context.appLocalizations;
    if (state.syncing) {
      return localizations.devicePushStatusSyncing;
    }
    if (state.error != null) {
      return localizations.devicePushStatusFailed;
    }
    if (blockReason != null) {
      return localizations.devicePushStatusBlocked;
    }
    if (state.lastSyncAt == null) {
      return localizations.devicePushStatusIdle;
    }
    return state.provisioned
        ? localizations.devicePushStatusSynced
        : localizations.devicePushStatusAwaiting;
  }

  Future<void> _handleShare(
    DevicePushSubscriptionSnapshot subscription,
    bool blocked,
  ) async {
    final localizations = context.appLocalizations;
    if (blocked) {
      dialogs.showBanner(
        localizations.devicePushShareBlocked,
        level: BannerLevel.error,
      );
      return;
    }
    if (_sharingId != null) {
      return;
    }
    setState(() {
      _sharingId = subscription.id;
    });
    try {
      final share = await ref
          .read(devicePushProvider.notifier)
          .createShare(subscription.id);
      if (!mounted) {
        return;
      }
      final copied = await dialogs.showCommonDialog<bool>(
        child: DevicePushShareDialog(share: share),
      );
      if (copied == true) {
        await Clipboard.setData(ClipboardData(text: share.code));
        if (mounted) {
          dialogs.showBanner(
            context.appLocalizations.copySuccess,
            level: BannerLevel.success,
          );
        }
      }
    } on DevicePushException catch (error) {
      if (!mounted) {
        return;
      }
      final message = devicePushShareErrorMessage(
        context.appLocalizations,
        error,
        fallback: context.appLocalizations.devicePushShareFailed,
      );
      await dialogs.showAlert(
        title: context.appLocalizations.devicePushShareTitle,
        message: TextSpan(text: message),
      );
    } catch (_) {
      if (!mounted) {
        return;
      }
      await dialogs.showAlert(
        title: context.appLocalizations.devicePushShareTitle,
        message: TextSpan(text: context.appLocalizations.devicePushShareFailed),
      );
    } finally {
      if (mounted) {
        setState(() {
          _sharingId = null;
        });
      }
    }
  }

  Future<void> _handleRedeem(bool blocked) async {
    if (blocked) {
      dialogs.showBanner(
        context.appLocalizations.devicePushShareBlocked,
        level: BannerLevel.error,
      );
      return;
    }
    if (_redeeming) {
      return;
    }
    setState(() {
      _redeeming = true;
    });
    try {
      final result = await dialogs.showCommonDialog<DevicePushRedeemResult>(
        child: RedeemShareDialog(
          onRedeem: (code) =>
              ref.read(devicePushProvider.notifier).redeemShare(code),
        ),
      );
      if (!mounted) {
        return;
      }
      if (result != null) {
        dialogs.showBanner(
          context.appLocalizations.devicePushRedeemSuccess,
          level: BannerLevel.success,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _redeeming = false;
        });
      }
    }
  }

  Widget _deviceSection(DevicePushState state) {
    final localizations = context.appLocalizations;
    final identity = state.identity;
    return generateSection(
      title: localizations.devicePushDeviceCode,
      footer: localizations.devicePushDescription,
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.devices),
          title: Text(
            identity?.prettyDeviceCode ?? localizations.unknown,
            style: AppTextStyle.headline.of(context).toJetBrainsMono,
          ),
          trailing: IconButton(
            onPressed: identity == null
                ? null
                : () => _copyCode(identity.deviceCode),
            tooltip: localizations.copy,
            icon: const GlyphIcon(AppGlyphs.copy),
          ),
        ),
        ListItem(
          title: Text(localizations.devicePushShowCodeOnStartup),
          trailing: Switch(
            value: !state.promptDisabled,
            onChanged: (value) {
              unawaited(
                ref
                    .read(devicePushProvider.notifier)
                    .setDeviceCodePromptDisabled(!value),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _statusSection(DevicePushState state, String? blockReason) {
    final localizations = context.appLocalizations;
    final error = state.error;
    final valueStyle = AppTextStyle.footnote.of(context).toLighter;
    return generateSection(
      title: localizations.devicePushSyncStatus,
      items: [
        ListItem(
          title: Text(_statusText(state, blockReason)),
          subtitle: error == null
              ? null
              : Text(
                  _errorMessage(error),
                  style: AppTextStyle.footnote.of(context).copyWith(
                    color: context.colorScheme.error,
                  ),
                ),
          trailing: state.syncing ? const ActivityIndicator(size: 20) : null,
        ),
        ListItem(
          title: Text(localizations.devicePushLastSync),
          trailing: Text(
            state.lastSyncAt?.showFull ?? localizations.unknown,
            style: valueStyle,
          ),
        ),
      ],
    );
  }

  Widget _policySection(
    DevicePushState state,
    String? blockReason,
    DateTime now,
  ) {
    final policy = state.policy;
    if (policy == null) {
      return const SizedBox.shrink();
    }
    final localizations = context.appLocalizations;
    final valueStyle = AppTextStyle.footnote.of(context).toLighter;
    final remainingTime = policy.remainingTime(now);
    final timeText = remainingTime == null
        ? localizations.devicePushPolicyUnlimited
        : policy.isTimeExpired(now)
        ? localizations.devicePushPolicyExpired
        : getTimeText(remainingTime.inMilliseconds);
    final remainingData = policy.remainingDataBytes(
      state.pendingUsageBytes + state.unreportedUsageBytes,
    );
    final dataText = remainingData == null
        ? localizations.devicePushPolicyUnlimited
        : remainingData.traffic.show;
    return generateSection(
      title: localizations.devicePushPolicy,
      footer: blockReason == null
          ? null
          : localizations.devicePushPolicyBlocked,
      items: [
        ListItem(
          title: Text(localizations.devicePushPolicyRemainingTime),
          trailing: Text(timeText, style: valueStyle),
        ),
        ListItem(
          title: Text(localizations.devicePushPolicyRemainingData),
          trailing: Text(dataText, style: valueStyle),
        ),
        if (blockReason != null)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.error),
            title: Text(_blockReasonMessage(blockReason)),
          ),
      ],
    );
  }

  Widget _subscriptionItem(
    DevicePushSubscriptionSnapshot subscription,
    bool blocked,
  ) {
    final localizations = context.appLocalizations;
    final remaining = subscription.remainingBytes;
    final remainingText = remaining == null
        ? localizations.unknown
        : remaining.traffic.show;
    final error = subscription.error;
    final valueStyle = AppTextStyle.footnote.of(context).toLighter;
    final errorStyle = AppTextStyle.footnote.of(
      context,
    ).copyWith(color: context.colorScheme.error);
    final name = subscription.displayName ?? subscription.id;
    return ListItem(
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${localizations.devicePushRemainingTraffic} $remainingText',
            style: valueStyle,
          ),
          if (error != null)
            Text(_errorMessage(error), style: errorStyle),
        ],
      ),
      trailing: subscription.shareable
          ? _sharingId == subscription.id
                ? const ActivityIndicator(size: 20)
                : IconButton(
                    onPressed: () => _handleShare(subscription, blocked),
                    tooltip: localizations.devicePushShare,
                    icon: const GlyphIcon(AppGlyphs.send),
                  )
          : null,
    );
  }

  Widget _subscriptionsSection(
    List<DevicePushSubscriptionSnapshot> subscriptions,
    bool blocked,
  ) {
    final localizations = context.appLocalizations;
    return generateSection(
      title: localizations.devicePushSubscriptions,
      items: subscriptions.isEmpty
          ? [
              ListItem(
                title: Text(localizations.devicePushNoSubscriptions),
              ),
            ]
          : [
              for (final subscription in subscriptions)
                _subscriptionItem(subscription, blocked),
            ],
    );
  }

  Widget _syncButton(DevicePushState state) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.listInsets.margin),
      child: Center(
        child: TonalButton(
          size: TonalButtonSize.bar,
          glyph: AppGlyphs.sync,
          label: context.appLocalizations.devicePushSyncNow,
          onPressed: state.syncing
              ? null
              : () => unawaited(
                  ref.read(devicePushProvider.notifier).sync(manual: true),
                ),
        ),
      ),
    );
  }

  Widget _redeemButton(DevicePushState state, bool blocked) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.listInsets.margin),
      child: Center(
        child: TonalButton(
          size: TonalButtonSize.bar,
          glyph: AppGlyphs.link,
          label: context.appLocalizations.devicePushRedeemShare,
          onPressed: state.syncing || _redeeming
              ? null
              : () => _handleRedeem(blocked),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(devicePushProvider);
    final profiles = ref.watch(profilesProvider);
    final now = DateTime.now();
    final blockReason = state.policy?.blockReasonAt(
      now,
      state.pendingUsageBytes + state.unreportedUsageBytes,
    );
    final blocked = blockReason != null;
    final subscriptions = devicePushVisibleSubscriptions(
      subscriptions: state.subscriptions,
      revisions: state.revisions,
      deviceId: state.identity?.deviceId,
      existingProfileIds: profiles.map((profile) => profile.id),
      showAll: blocked || state.restorePending,
    );
    return Scaffold(
      title: context.appLocalizations.devicePush,
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        children: [
          _deviceSection(state),
          _statusSection(state, blockReason),
          _policySection(state, blockReason, now),
          _subscriptionsSection(subscriptions, blocked),
          _syncButton(state),
          const SizedBox(height: 12),
          _redeemButton(state, blocked),
        ],
      ),
    );
  }
}
