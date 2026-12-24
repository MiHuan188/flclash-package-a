import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/device_push/device_push_api.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/device_push_share.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class DeviceCodeDialogResult {
  const DeviceCodeDialogResult({
    required this.copy,
    required this.disablePrompt,
  });

  final bool copy;
  final bool disablePrompt;
}

class DeviceCodeDialog extends StatefulWidget {
  const DeviceCodeDialog({
    super.key,
    required this.code,
    this.onDisableChanged,
  });

  final String code;
  final ValueChanged<bool>? onDisableChanged;

  @override
  State<DeviceCodeDialog> createState() => _DeviceCodeDialogState();
}

class _DeviceCodeDialogState extends State<DeviceCodeDialog> {
  var _disablePrompt = false;

  void _setDisablePrompt(bool value) {
    if (_disablePrompt == value) {
      return;
    }
    setState(() {
      _disablePrompt = value;
    });
    widget.onDisableChanged?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final codeStyle = AppTextStyle.title1
        .of(context)
        .toJetBrainsMono;
    final promptStyle = AppTextStyle.subheadline
        .of(context)
        .copyWith(color: context.colorScheme.onSurfaceVariant);
    return AlertDialog(
      title: localizations.devicePushDeviceCode,
      trailing: const GlyphIcon(AppGlyphs.devices),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SelectableText(
            widget.code,
            textAlign: TextAlign.center,
            style: codeStyle,
          ),
          const SizedBox(height: 16),
          Text(
            localizations.devicePushAdminCodePrompt,
            textAlign: TextAlign.center,
            style: promptStyle,
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Checkbox(
                value: _disablePrompt,
                onChanged: (value) {
                  _setDisablePrompt(value ?? false);
                },
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  _setDisablePrompt(!_disablePrompt);
                },
                child: Text(localizations.devicePushDoNotShowAgain),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(
              DeviceCodeDialogResult(
                copy: false,
                disablePrompt: _disablePrompt,
              ),
            );
          },
          child: Text(localizations.close),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(
              DeviceCodeDialogResult(
                copy: true,
                disablePrompt: _disablePrompt,
              ),
            );
          },
          child: Text(localizations.devicePushCopyCode),
        ),
      ],
    );
  }
}

class DevicePushShareDialog extends StatelessWidget {
  const DevicePushShareDialog({super.key, required this.share});

  final DevicePushShare share;

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final valueStyle = AppTextStyle.footnote
        .of(context)
        .copyWith(color: context.colorScheme.onSurfaceVariant);
    return AlertDialog(
      title: localizations.devicePushShareTitle,
      trailing: const GlyphIcon(AppGlyphs.send),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            localizations.devicePushShareCode,
            style: valueStyle,
          ),
          const SizedBox(height: 8),
          SelectableText(
            formatDevicePushShareCode(share.code),
            textAlign: TextAlign.center,
            style: AppTextStyle.title2.of(context).toJetBrainsMono,
          ),
          const SizedBox(height: 16),
          Text(
            '${localizations.devicePushShareExpires} '
            '${share.expiresAt?.showFull ?? localizations.unknown}',
            textAlign: TextAlign.center,
            style: valueStyle,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(false);
          },
          child: Text(localizations.close),
        ),
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(true);
          },
          child: Text(localizations.devicePushShareCopy),
        ),
      ],
    );
  }
}

class _ShareCodeFormatter extends TextInputFormatter {
  const _ShareCodeFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = normalizeDevicePushShareCode(newValue.text);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}

class RedeemShareDialog extends StatefulWidget {
  const RedeemShareDialog({super.key, required this.onRedeem});

  final Future<DevicePushRedeemResult> Function(String code) onRedeem;

  @override
  State<RedeemShareDialog> createState() => _RedeemShareDialogState();
}

class _RedeemShareDialogState extends State<RedeemShareDialog> {
  final _controller = TextEditingController();
  var _submitting = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) {
      return;
    }
    final localizations = context.appLocalizations;
    final code = normalizeDevicePushShareCode(_controller.text);
    if (code.isEmpty) {
      setState(() {
        _error = localizations.devicePushShareErrorInvalidCode;
      });
      return;
    }
    if (_submitting) {
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.onRedeem(code);
      if (mounted) {
        Navigator.of(context).pop(result);
      }
    } on DevicePushException catch (error) {
      if (mounted) {
        setState(() {
          _error = devicePushShareErrorMessage(
            localizations,
            error,
            fallback: localizations.devicePushRedeemFailed,
          );
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = localizations.devicePushRedeemFailed;
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    return AlertDialog(
      title: localizations.devicePushRedeemShare,
      hasFields: true,
      actions: [
        TextButton(
          onPressed: _submitting
              ? null
              : () {
                  Navigator.of(context).pop();
                },
          child: Text(localizations.cancel),
        ),
        TextButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const ActivityIndicator(size: 16)
              : Text(localizations.devicePushRedeemAction),
        ),
      ],
      child: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        autocorrect: false,
        enableIMEPersonalizedLearning: false,
        inputFormatters: const [_ShareCodeFormatter()],
        onChanged: (_) {
          if (_error != null) {
            setState(() {
              _error = null;
            });
          }
        },
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          hintText: localizations.devicePushRedeemHint,
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
    );
  }
}
