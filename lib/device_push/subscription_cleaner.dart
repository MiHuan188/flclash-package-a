import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/common/yaml_writer.dart';
import 'package:fl_clash/device_push/device_push_error.dart';

final _promptProxyName = RegExp(r'^(剩余流量|距离下次重置剩余|套餐到期|官网)\s*[:：]');
final _remainingTraffic = RegExp(
  r'^剩余流量\s*[:：]\s*([0-9]+(?:\.[0-9]+)?)\s*([KMGTP]?B)',
  caseSensitive: false,
);

const _clashKeys = {
  'proxies',
  'proxy-providers',
  'proxy-groups',
  'rules',
  'rule-providers',
};

class CleanedSubscription {
  const CleanedSubscription({
    required this.bytes,
    required this.removedProxies,
    required this.retainedProxies,
    required this.remainingBytesFallback,
  });

  final Uint8List bytes;
  final Set<String> removedProxies;
  final Set<String> retainedProxies;
  final int? remainingBytesFallback;
}

CleanedSubscription cleanSubscription(Uint8List input) {
  if (input.isEmpty) {
    throw const DevicePushException(DevicePushError.empty);
  }
  final raw = decompressUnlabeled(input);
  if (raw.isEmpty) {
    throw const DevicePushException(DevicePushError.empty);
  }
  String text;
  try {
    text = utf8.decode(raw);
  } on FormatException {
    throw const DevicePushException(DevicePushError.invalidContent);
  }
  text = _withoutBom(text);
  if (text.trim().isEmpty) {
    throw const DevicePushException(DevicePushError.empty);
  }
  var root = _tryParseClash(text);
  if (root == null) {
    final decoded = _tryDecodeBase64Text(text);
    if (decoded != null) {
      root = _tryParseClash(_withoutBom(decoded));
    }
  }
  if (root == null) {
    throw const DevicePushException(DevicePushError.invalidContent);
  }
  return _clean(root);
}

Map<String, Object?>? _tryParseClash(String text) {
  Object? loaded;
  try {
    loaded = loadPlainYaml(text);
  } catch (_) {
    return null;
  }
  if (loaded is! Map) {
    return null;
  }
  final root = Map<String, Object?>.from(loaded);
  if (!_clashKeys.any(root.containsKey)) {
    return null;
  }
  return root;
}

String _withoutBom(String text) {
  return text.startsWith('\uFEFF') ? text.substring(1) : text;
}

String? _tryDecodeBase64Text(String text) {
  final compact = text.replaceAll(RegExp(r'\s+'), '');
  if (compact.isEmpty) {
    return null;
  }
  final normalized = compact.replaceAll('-', '+').replaceAll('_', '/');
  if (!RegExp(r'^[A-Za-z0-9+/]+={0,2}$').hasMatch(normalized)) {
    return null;
  }
  final padded = normalized.padRight((normalized.length + 3) ~/ 4 * 4, '=');
  try {
    return utf8.decode(base64.decode(padded));
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

CleanedSubscription _clean(Map<String, Object?> root) {
  final promptNames = _promptNamesIn(root['proxies']);
  String? remainingName;
  for (final name in promptNames) {
    if (name.startsWith('剩余流量')) {
      remainingName = name;
      break;
    }
  }
  final remainingBytes = remainingName == null
      ? null
      : _parseRemainingBytes(remainingName);
  if (promptNames.isEmpty) {
    return CleanedSubscription(
      bytes: Uint8List.fromList(utf8.encode(writeYaml(root))),
      removedProxies: const {},
      retainedProxies: const {},
      remainingBytesFallback: remainingBytes,
    );
  }
  final retained = _retainedNames(root, promptNames);
  final removed = promptNames.difference(retained);
  _removePromptProxies(root, removed);
  return CleanedSubscription(
    bytes: Uint8List.fromList(utf8.encode(writeYaml(root))),
    removedProxies: removed,
    retainedProxies: retained,
    remainingBytesFallback: remainingBytes,
  );
}

Set<String> _promptNamesIn(Object? proxies) {
  final names = <String>{};
  if (proxies is! List) {
    return names;
  }
  for (final proxy in proxies) {
    if (proxy is! Map) {
      continue;
    }
    final name = proxy['name'];
    if (name is String && _promptProxyName.hasMatch(name)) {
      names.add(name);
    }
  }
  return names;
}

Set<String> _retainedNames(
  Map<String, Object?> root,
  Set<String> promptNames,
) {
  final retained = <String>{};
  final rules = root['rules'];
  if (rules is List) {
    for (final rule in rules) {
      if (rule is String) {
        _collectNamesInRule(rule, promptNames, retained);
      }
    }
  }
  final subRules = root['sub-rules'];
  if (subRules is Map) {
    for (final value in subRules.values) {
      if (value is List) {
        for (final rule in value) {
          if (rule is String) {
            _collectNamesInRule(rule, promptNames, retained);
          }
        }
      }
    }
  }
  final groups = root['proxy-groups'];
  if (groups is List) {
    for (final group in groups) {
      if (group is! Map) {
        continue;
      }
      final dialer = group['dialer-proxy'];
      if (dialer is String && promptNames.contains(dialer)) {
        retained.add(dialer);
      }
      final refs = group['proxies'];
      if (refs is! List) {
        continue;
      }
      final other = refs.where(
        (ref) => ref is String && !promptNames.contains(ref),
      );
      final use = group['use'];
      final hasOwnProxies =
          group['include-all'] == true ||
          group['include-all-proxies'] == true ||
          group['include-all-providers'] == true;
      if (other.isEmpty &&
          !hasOwnProxies &&
          (use is! List || use.isEmpty)) {
        retained.addAll(refs.whereType<String>().where(promptNames.contains));
      }
    }
  }
  final proxies = root['proxies'];
  if (proxies is List) {
    for (final proxy in proxies) {
      if (proxy is! Map) {
        continue;
      }
      final dialer = proxy['dialer-proxy'];
      if (dialer is String && promptNames.contains(dialer)) {
        retained.add(dialer);
      }
    }
  }
  return retained;
}

void _removePromptProxies(Map<String, Object?> root, Set<String> removed) {
  final proxies = root['proxies'];
  if (proxies is List) {
    proxies.removeWhere(
      (proxy) =>
          proxy is Map &&
          proxy['name'] is String &&
          removed.contains(proxy['name']),
    );
  }
  final groups = root['proxy-groups'];
  if (groups is List) {
    for (final group in groups) {
      if (group is! Map) {
        continue;
      }
      final refs = group['proxies'];
      if (refs is List) {
        refs.removeWhere(
          (ref) => ref is String && removed.contains(ref),
        );
      }
    }
  }
}

void _collectNamesInRule(
  String rule,
  Set<String> names,
  Set<String> found,
) {
  for (final field in rule.split(',')) {
    final trimmed = field.trim();
    if (names.contains(trimmed)) {
      found.add(trimmed);
    }
  }
}

int? _parseRemainingBytes(String name) {
  final match = _remainingTraffic.firstMatch(name.trim());
  if (match == null) {
    return null;
  }
  final value = double.tryParse(match.group(1)!);
  if (value == null || !value.isFinite || value < 0) {
    return null;
  }
  final multiplier = switch (match.group(2)!.toUpperCase()) {
    'KB' => 1024,
    'MB' => 1024 * 1024,
    'GB' => 1024 * 1024 * 1024,
    'TB' => 1024 * 1024 * 1024 * 1024,
    'PB' => 1024 * 1024 * 1024 * 1024 * 1024,
    _ => 1,
  };
  return (value * multiplier).round();
}
