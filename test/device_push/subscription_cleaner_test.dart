import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/yaml.dart';
import 'package:fl_clash/device_push/device_push_error.dart';
import 'package:fl_clash/device_push/subscription_cleaner.dart';
import 'package:flutter_test/flutter_test.dart';

const _promptNames = [
  '剩余流量：100 GB',
  '距离下次重置剩余：5 天',
  '套餐到期：2027-01-01',
  '官网：example.com',
];

const _config = '''
mixed-port: 7890
proxies:
  - name: "剩余流量：100 GB"
    type: ss
    server: 1.2.3.4
    port: 443
    cipher: aes-128-gcm
    password: "prompt-secret"
  - name: "距离下次重置剩余：5 天"
    type: ss
    server: 1.2.3.4
    port: 443
    cipher: aes-128-gcm
    password: "prompt-secret"
  - name: "套餐到期：2027-01-01"
    type: trojan
    server: 1.2.3.4
    port: 443
    password: "prompt-secret"
  - name: "官网：example.com"
    type: ss
    server: 1.2.3.4
    port: 443
    cipher: aes-128-gcm
    password: "prompt-secret"
  - name: "HK"
    type: ss
    server: hk.example.com
    port: 443
    cipher: aes-128-gcm
    password: "hk-secret"
proxy-groups:
  - name: "Proxy"
    type: select
    proxies:
      - "剩余流量：100 GB"
      - "HK"
      - "DIRECT"
rules:
  - "DOMAIN-SUFFIX,example.com,Proxy"
  - "MATCH,Proxy"
''';

CleanedSubscription _clean(String text) {
  return cleanSubscription(Uint8List.fromList(utf8.encode(text)));
}

Map<String, Object?> _rootOf(CleanedSubscription cleaned) {
  return Map<String, Object?>.from(
    loadPlainYaml(utf8.decode(cleaned.bytes)) as Map,
  );
}

void main() {
  test('removes prompt proxies and their group references', () {
    final cleaned = _clean(_config);
    final root = _rootOf(cleaned);
    final proxies = (root['proxies'] as List).cast<Map>();
    final groups = (root['proxy-groups'] as List).cast<Map>();

    expect(cleaned.removedProxies, _promptNames.toSet());
    expect(cleaned.retainedProxies, isEmpty);
    expect(proxies.map((proxy) => proxy['name']), ['HK']);
    expect(proxies.single['password'], 'hk-secret');
    expect(groups.single['proxies'], ['HK', 'DIRECT']);
    expect(root['rules'], [
      'DOMAIN-SUFFIX,example.com,Proxy',
      'MATCH,Proxy',
    ]);
    expect(root['mixed-port'], 7890);
    expect(cleaned.remainingBytesFallback, 100 * 1024 * 1024 * 1024);
  });

  test('keeps a prompt proxy that a rule still names', () {
    final config = '''
proxies:
  - name: "剩余流量：100 GB"
    type: ss
    password: "secret"
  - name: "HK"
    type: ss
    password: "secret"
proxy-groups:
  - name: "Proxy"
    type: select
    proxies:
      - "剩余流量：100 GB"
      - "HK"
rules:
  - "DOMAIN-SUFFIX,example.com,剩余流量：100 GB"
  - "MATCH,Proxy"
''';
    final cleaned = _clean(config);
    final root = _rootOf(cleaned);
    final proxies = (root['proxies'] as List).cast<Map>();
    final groups = (root['proxy-groups'] as List).cast<Map>();

    expect(cleaned.removedProxies, isEmpty);
    expect(cleaned.retainedProxies, {'剩余流量：100 GB'});
    expect(proxies.map((proxy) => proxy['name']), [
      '剩余流量：100 GB',
      'HK',
    ]);
    expect(groups.single['proxies'], ['剩余流量：100 GB', 'HK']);
    expect((root['rules'] as List).first, contains('剩余流量：100 GB'));
  });

  test('keeps prompt proxies that keep a group from becoming empty', () {
    final config = '''
proxies:
  - name: "官网：example.com"
    type: ss
    password: "secret"
proxy-groups:
  - name: "Notice"
    type: select
    proxies:
      - "官网：example.com"
rules:
  - "MATCH,Notice"
''';
    final cleaned = _clean(config);
    final root = _rootOf(cleaned);

    expect(cleaned.removedProxies, isEmpty);
    expect(cleaned.retainedProxies, {'官网：example.com'});
    expect((root['proxies'] as List), hasLength(1));
  });

  test('decodes a base64 encoded YAML subscription', () {
    final encoded = base64.encode(utf8.encode(_config));
    final cleaned = _clean(encoded);

    expect(cleaned.removedProxies, _promptNames.toSet());
    expect((_rootOf(cleaned)['proxies'] as List), hasLength(1));
  });

  test('rejects an empty body', () {
    expect(
      () => _clean(''),
      throwsA(
        isA<DevicePushException>().having(
          (error) => error.error,
          'error',
          DevicePushError.empty,
        ),
      ),
    );
  });

  test('rejects a base64 proxy link list', () {
    final encoded = base64.encode(
      utf8.encode('ss://aes-128-gcm:secret@example.com:443#HK\n'),
    );
    expect(
      () => _clean(encoded),
      throwsA(
        isA<DevicePushException>().having(
          (error) => error.error,
          'error',
          DevicePushError.invalidContent,
        ),
      ),
    );
  });

  test('rejects YAML that carries no Clash section', () {
    expect(
      () => _clean('hello: world\n'),
      throwsA(
        isA<DevicePushException>().having(
          (error) => error.error,
          'error',
          DevicePushError.invalidContent,
        ),
      ),
    );
  });
}
