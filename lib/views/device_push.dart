import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/device_push/device_push_controller.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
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

class DevicePushView extends ConsumerWidget {
  const DevicePushView({super.key});

  Future<void> _copyCode(BuildContext context, String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (context.mounted) {
      dialogs.showBanner(
        context.appLocalizations.copySuccess,
        level: BannerLevel.success,
      );
    }
  }

  String _errorMessage(BuildContext context, DevicePushError error) {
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

  String _statusText(BuildContext context, DevicePushState state) {
    final localizations = context.appLocalizations;
    if (state.syncing) {
      return localizations.devicePushStatusSyncing;
    }
    if (state.error != null) {
      return localizations.devicePushStatusFailed;
    }
    if (state.lastSyncAt == null) {
      return localizations.devicePushStatusIdle;
    }
    return state.provisioned
        ? localizations.devicePushStatusSynced
        : localizations.devicePushStatusAwaiting;
  }

  Widget _deviceSection(BuildContext context, DevicePushState state) {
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
                : () => _copyCode(context, identity.deviceCode),
            tooltip: localizations.copy,
            icon: const GlyphIcon(AppGlyphs.copy),
          ),
        ),
      ],
    );
  }

  Widget _statusSection(BuildContext context, DevicePushState state) {
    final localizations = context.appLocalizations;
    final error = state.error;
    final valueStyle = AppTextStyle.footnote.of(context).toLighter;
    return generateSection(
      title: localizations.devicePushSyncStatus,
      items: [
        ListItem(
          title: Text(_statusText(context, state)),
          subtitle: error == null
              ? null
              : Text(
                  _errorMessage(context, error),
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

  Widget _subscriptionItem(
    BuildContext context,
    DevicePushSubscriptionSnapshot subscription,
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
            Text(_errorMessage(context, error), style: errorStyle),
        ],
      ),
    );
  }

  Widget _subscriptionsSection(
    BuildContext context,
    List<DevicePushSubscriptionSnapshot> subscriptions,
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
                _subscriptionItem(context, subscription),
            ],
    );
  }

  Widget _syncButton(
    BuildContext context,
    DevicePushState state,
    VoidCallback onPressed,
  ) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: context.listInsets.margin),
      child: Center(
        child: TonalButton(
          size: TonalButtonSize.bar,
          glyph: AppGlyphs.sync,
          label: context.appLocalizations.devicePushSyncNow,
          onPressed: state.syncing ? null : onPressed,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(devicePushProvider);
    final profiles = ref.watch(profilesProvider);
    final subscriptions = devicePushVisibleSubscriptions(
      subscriptions: state.subscriptions,
      revisions: state.revisions,
      deviceId: state.identity?.deviceId,
      existingProfileIds: profiles.map((profile) => profile.id),
    );
    return Scaffold(
      title: context.appLocalizations.devicePush,
      body: ListView(
        padding: context.listInsets.page().copyWith(
          top: context.contentTopPadding,
          bottom: 32 + context.bottomInset,
        ),
        children: [
          _deviceSection(context, state),
          _statusSection(context, state),
          _subscriptionsSection(context, subscriptions),
          _syncButton(
            context,
            state,
            () => unawaited(
              ref.read(devicePushProvider.notifier).sync(manual: true),
            ),
          ),
        ],
      ),
    );
  }
}
