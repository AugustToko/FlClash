import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_profiles.dart';

void main() {
  const rule = HttpMapLocalRule(
    url: 'http://example.test/api',
    contentType: 'application/json; charset=utf-8',
    body: '{"status":"ok"}',
  );

  test('old settings keep Map Local off and an empty list', () {
    final settings = NetworkProps.fromJson({});
    expect(settings.httpMapLocalEnabled, isFalse);
    expect(settings.httpMapLocalRules, isEmpty);
    expect(CoreOptions.fromJson({'test-url': 'test'}).httpMapLocal, isEmpty);
  });

  NetworkProps restore(Object? rules, {Object? enabled = true}) =>
      Config.fromJson(
        jsonDecode(
          jsonEncode({
            'networkProps': {
              'systemProxy': false,
              'appendSystemDns': true,
              'httpMapLocalEnabled': enabled,
              'httpMapLocalRules': rules,
            },
          }),
        ),
      ).networkProps;

  test('restoring a malformed response disables the entire mapping', () {
    final valid = {'url': rule.url};
    for (final rules in <Object?>[
      null,
      valid,
      [valid, 1],
      [
        valid,
        {'body': 'no URL'},
      ],
      [
        valid,
        {'url': 42},
      ],
      for (final field in [
        {'status': 200.5},
        {'status': '404'},
        {'status': null},
        {'body': 12},
        {'contentType': false},
      ])
        [
          valid,
          {'url': 'http://other.test/', ...field},
        ],
    ]) {
      final network = restore(rules);
      expect(network.httpMapLocalEnabled, isFalse, reason: '$rules');
      expect(network.httpMapLocalRules, isEmpty, reason: '$rules');
      expect(network.systemProxy, isFalse);
      expect(network.appendSystemDns, isTrue);
    }
    final damagedSwitch = restore([valid], enabled: 'true');
    expect(damagedSwitch.httpMapLocalEnabled, isFalse);
    expect(damagedSwitch.httpMapLocalRules, isEmpty);
  });

  test('restoring omitted fields keeps defaults and editable invalid URLs', () {
    final working = restore([
      {'url': rule.url},
    ]);
    expect(working.httpMapLocalEnabled, isTrue);
    expect(working.httpMapLocalRules, [HttpMapLocalRule(url: rule.url)]);
    const invalid = HttpMapLocalRule(url: 'https://example.test/');
    final inactive = restore([invalid.toJson()]);
    expect(inactive.httpMapLocalEnabled, isFalse);
    expect(inactive.httpMapLocalRules, [invalid]);
  });

  test('saved rules survive settings and protocol JSON round trips', () {
    const settings = NetworkProps(
      httpMapLocalEnabled: true,
      httpMapLocalRules: [rule],
    );
    expect(NetworkProps.fromJson(jsonDecode(jsonEncode(settings))), settings);
    final json =
        jsonDecode(
              jsonEncode(
                const CoreOptions(testUrl: 'test', httpMapLocal: [rule]),
              ),
            )
            as Map<String, dynamic>;
    expect(json['http-map-local'], [
      {
        'url': rule.url,
        'status': 200,
        'contentType': rule.contentType,
        'body': rule.body,
      },
    ]);
    expect(CoreOptions.fromJson(json).httpMapLocal, [rule]);
  });

  test(
    'restoring invalid rules keeps other settings and disables only mapping',
    () {
      final invalid = rule.copyWith(url: 'https://example.test/api');
      final value = NetworkProps.fromJson(
        jsonDecode(
          jsonEncode(
            NetworkProps(
              systemProxy: false,
              bypassPrivateRoute: false,
              httpMapLocalEnabled: true,
              httpMapLocalRules: [invalid],
            ),
          ),
        ),
      );
      expect(value.httpMapLocalEnabled, isFalse);
      expect(value.httpMapLocalRules, [invalid]);
      expect(value.systemProxy, isFalse);
      expect(value.bypassPrivateRoute, isFalse);
    },
  );

  test('host and port normalize while escaped paths remain exact', () {
    expect(
      httpMapLocalUrlKey('http://EXAMPLE.test:080'),
      httpMapLocalUrlKey('http://example.test/'),
    );
    expect(
      httpMapLocalUrlKey('http://[0:0:0:0:0:0:0:1]:80/api'),
      httpMapLocalUrlKey('http://[::1]/api'),
    );
    expect(
      httpMapLocalUrlKey('http://example.test/a%2fb'),
      isNot(httpMapLocalUrlKey('http://example.test/a%2Fb')),
    );
    expect(
      httpMapLocalUrlKey('http://example.test/%61'),
      isNot(httpMapLocalUrlKey('http://example.test/a')),
    );
    expect(
      httpMapLocalUrlKey('http://example.test/API'),
      isNot(httpMapLocalUrlKey('http://example.test/api')),
    );
    expect(
      httpMapLocalUrlKey('http://[::1]/'),
      isNot(httpMapLocalUrlKey('http://00000000000000000000000000000001/')),
    );
  });

  test('credentials, ambiguous destinations and malformed escapes fail', () {
    for (final url in [
      '',
      'https://example.test/',
      'http://user:secret@example.test/',
      'http://@example.test/',
      'http://example.test/?',
      'http://example.test/#',
      'http://example.test/a?token=secret',
      'http://example.test/a#fragment',
      'http://example.test/a b',
      'http://example.test/a\\b',
      'http://example.test/%',
      'http://example.test/%xy',
      'http://example.test:0/',
      'http://example.test:65536/',
      'http://example.test:+80/',
      'http://example.test:0x50/',
      'http://example.test:${'9' * 100}/',
      'http://example.test:/',
      'http://example.test:-1/',
      'http://example..test/',
      'http://-example.test/',
      'http://.test/',
      'http://[fe80::1%25eth0]/',
      'http://%65xample.test/',
      'http://example.test/中文',
      'http://例子.test/',
      'http://example.test/a{b}',
      'http://example.test/a[b]',
    ]) {
      expect(
        validateHttpMapLocalRules([rule.copyWith(url: url)]),
        HttpMapLocalIssue.invalidUrl,
        reason: url,
      );
    }
  });

  test('duplicate normalized URLs are refused before sending to the Core', () {
    expect(
      validateHttpMapLocalRules([
        rule,
        rule.copyWith(url: 'http://EXAMPLE.test:80/api'),
      ]),
      HttpMapLocalIssue.duplicateUrl,
    );
    expect(
      validateHttpMapLocalRules([rule, rule.copyWith(url: '${rule.url}/')]),
      isNull,
    );
  });

  test('only statuses with supported response bodies are accepted', () {
    for (final status in [199, 204, 205, 300, 301, 304, 399, 600]) {
      expect(
        validateHttpMapLocalRules([rule.copyWith(status: status)]),
        HttpMapLocalIssue.invalidStatus,
      );
    }
    for (final status in [200, 201, 299, 400, 404, 500, 599]) {
      expect(
        validateHttpMapLocalRules([rule.copyWith(status: status)]),
        isNull,
      );
    }
  });

  test('content types cannot smuggle headers or wildcards', () {
    for (final type in [
      'text/plain\r\nSet-Cookie: token=x',
      'text/plain\u0000',
      '*/*',
      'text/*',
      'text',
      'text/plain; charset="unterminated',
      'text/plain; charset=utf-8; CHARSET=ascii',
      'text/plain; bad',
      'text/plain; charset=',
      'text/plain/extra',
      'text/plain charset=foo',
      r'text/plain; x="\a"; x=a',
      'a' * 257,
    ]) {
      expect(
        validateHttpMapLocalRules([rule.copyWith(contentType: type)]),
        HttpMapLocalIssue.invalidContentType,
        reason: type,
      );
    }
    for (final type in [
      '',
      'text/html; charset=utf-8',
      'application/problem+json',
    ]) {
      expect(
        validateHttpMapLocalRules([rule.copyWith(contentType: type)]),
        isNull,
      );
    }
  });

  test('body limits count UTF-8 bytes and the complete rule set', () {
    expect(
      validateHttpMapLocalRules([rule.copyWith(body: 'a' * 65536)]),
      isNull,
    );
    expect(
      validateHttpMapLocalRules([rule.copyWith(body: 'a' * 65537)]),
      HttpMapLocalIssue.bodyTooLarge,
    );
    expect(
      validateHttpMapLocalRules([rule.copyWith(body: '中' * 21846)]),
      HttpMapLocalIssue.bodyTooLarge,
    );
    final rules = [
      for (var i = 0; i < 5; i++)
        rule.copyWith(url: 'http://example.test/$i', body: 'a' * 65536),
    ];
    expect(validateHttpMapLocalRules(rules.take(4).toList()), isNull);
    expect(validateHttpMapLocalRules(rules), HttpMapLocalIssue.totalTooLarge);
    expect(
      validateHttpMapLocalRules(List.filled(65, rule)),
      HttpMapLocalIssue.tooManyRules,
    );
  });

  test('enable, edits and disable use the existing live options path', () {
    final container = ProviderContainer(
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );
    addTearDown(container.dispose);
    final hold = container.listen(coreOptionsProvider, (_, _) {});
    addTearDown(hold.close);
    final setupBefore = container.read(setupPatchProvider);
    final setting = container.read(networkSettingProvider.notifier);
    setting.update((value) => value.copyWith(httpMapLocalRules: [rule]));
    expect(container.read(coreOptionsProvider).httpMapLocal, isEmpty);
    setting.update((value) => value.copyWith(httpMapLocalEnabled: true));
    expect(container.read(coreOptionsProvider).httpMapLocal, [rule]);
    expect(container.read(updateParamsProvider).options.httpMapLocal, [rule]);
    expect(
      container.read(sharedStateProvider).setupParams!.options.httpMapLocal,
      [rule],
    );
    expect(container.read(setupPatchProvider), setupBefore);
    setting.update((value) => value.copyWith(httpMapLocalEnabled: false));
    expect(container.read(coreOptionsProvider).httpMapLocal, isEmpty);
    expect(container.read(networkSettingProvider).httpMapLocalRules, [rule]);
  });
}
