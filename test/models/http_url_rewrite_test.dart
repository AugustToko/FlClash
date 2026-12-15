import 'dart:convert';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_profiles.dart';

void main() {
  const redirect = HttpUrlRewriteRule(
    pattern: 'http://example.test/old/*',
    action: HttpUrlRewriteAction.redirect307,
    destination: r'https://example.test/new/$1',
  );
  const reject = HttpUrlRewriteRule(
    pattern: 'http://example.test/old/private',
    action: HttpUrlRewriteAction.reject,
  );
  const map = HttpMapLocalRule(url: 'http://example.test/old/private');

  test('old settings have no active rewrites', () {
    final settings = NetworkProps.fromJson({});
    expect(settings.httpUrlRewriteEnabled, isFalse);
    expect(settings.httpUrlRewriteRules, isEmpty);
    expect(CoreOptions.fromJson({'test-url': 'test'}).httpUrlRewrite, isEmpty);
  });

  test('the settings and wire protocol retain rule order and actions', () {
    const settings = NetworkProps(
      httpUrlRewriteEnabled: true,
      httpUrlRewriteRules: [reject, redirect],
    );
    expect(NetworkProps.fromJson(jsonDecode(jsonEncode(settings))), settings);
    const options = CoreOptions(
      testUrl: 'test',
      httpMapLocal: [map],
      httpUrlRewrite: [reject, redirect],
    );
    final json = jsonDecode(jsonEncode(options)) as Map<String, Object?>;
    expect(json['http-url-rewrite'], [
      {'pattern': reject.pattern, 'action': 'reject', 'destination': ''},
      {
        'pattern': redirect.pattern,
        'action': '307',
        'destination': redirect.destination,
      },
    ]);
    expect(CoreOptions.fromJson(json), options);
  });

  NetworkProps restore(
    Object? rules, {
    Object? enabled = true,
    Object? mappings = const [map],
  }) => Config.fromJson(
    jsonDecode(
      jsonEncode({
        'networkProps': {
          'systemProxy': false,
          'httpMapLocalEnabled': true,
          'httpMapLocalRules': mappings,
          'httpUrlRewriteEnabled': enabled,
          'httpUrlRewriteRules': rules,
        },
      }),
    ),
  ).networkProps;

  test('a malformed backup disables only the affected rule group', () {
    final valid = redirect.toJson();
    for (final rules in <Object?>[
      null,
      valid,
      [valid, 1],
      [
        valid,
        {'action': 'reject'},
      ],
      [
        valid,
        {'pattern': 42, 'action': 'reject'},
      ],
      [
        valid,
        {'pattern': reject.pattern, 'action': 'header'},
      ],
      [
        valid,
        {'pattern': reject.pattern, 'action': 302},
      ],
      [
        valid,
        {'pattern': reject.pattern, 'action': 'reject', 'destination': null},
      ],
      List.filled(maxHttpUrlRewriteRules + 1, valid),
    ]) {
      final restored = restore(rules);
      expect(restored.httpUrlRewriteEnabled, isFalse);
      expect(restored.httpUrlRewriteRules, isEmpty);
      expect(restored.httpMapLocalEnabled, isTrue);
      expect(restored.httpMapLocalRules, [map]);
      expect(restored.systemProxy, isFalse);
    }
    final damagedSwitch = restore([valid], enabled: 'true');
    expect(damagedSwitch.httpUrlRewriteEnabled, isFalse);
    expect(damagedSwitch.httpUrlRewriteRules, isEmpty);
    final damagedMap = restore([valid], mappings: [null]);
    expect(damagedMap.httpMapLocalEnabled, isFalse);
    expect(damagedMap.httpUrlRewriteEnabled, isTrue);
    expect(damagedMap.httpUrlRewriteRules, [redirect]);
  });

  test('invalid rules stay editable and cannot activate on restore', () {
    final invalid = redirect.copyWith(destination: '//other.test');
    final settings = restore([reject, invalid]);
    expect(settings.httpUrlRewriteEnabled, isFalse);
    expect(settings.httpUrlRewriteRules, [reject, invalid]);
    expect(settings.httpMapLocalEnabled, isTrue);
    final brokenBoth = restore(
      [invalid],
      mappings: [map.copyWith(status: 302)],
    );
    expect(brokenBoth.httpUrlRewriteEnabled, isFalse);
    expect(brokenBoth.httpMapLocalEnabled, isFalse);
  });

  test(
    'an exact path and an overlapping wildcard may appear in either order',
    () {
      expect(validateHttpUrlRewriteRules([reject, redirect]), isNull);
      expect(validateHttpUrlRewriteRules([redirect, reject]), isNull);
      expect(
        validateHttpUrlRewriteRules([
          redirect,
          reject.copyWith(pattern: 'HTTP://EXAMPLE.test:080/old/*'),
        ]),
        HttpUrlRewriteIssue.duplicatePattern,
      );
      expect(
        validateHttpUrlRewriteRules([
          reject.copyWith(pattern: 'http://[0:0::1]:80/*'),
          reject.copyWith(pattern: 'http://[::1]/*'),
        ]),
        HttpUrlRewriteIssue.duplicatePattern,
      );
      expect(
        validateHttpUrlRewriteRules([
          reject.copyWith(pattern: 'http://a.test/%2F*'),
          reject.copyWith(pattern: 'http://a.test/%2f*'),
        ]),
        isNull,
      );
      final rules = [
        for (var i = 0; i < maxHttpUrlRewriteRules; i++)
          reject.copyWith(pattern: 'http://a.test/$i*'),
      ];
      expect(validateHttpUrlRewriteRules(rules), isNull);
      expect(
        validateHttpUrlRewriteRules([...rules, reject]),
        HttpUrlRewriteIssue.tooManyRules,
      );
    },
  );

  test('a wildcard is valid only once at the end of an HTTP path', () {
    for (final pattern in [
      '',
      'https://a.test/*',
      'http://*.test/',
      'http://a.test*',
      'http://a.test/*/b',
      'http://a.test/**',
      'http://a.test/%xy*',
      'http://u@a.test/*',
      'http://a.test/?token',
      'http://a.test/#',
      'http://a.test/${'a' * 4096}',
    ]) {
      expect(
        validateHttpUrlRewriteRules([reject.copyWith(pattern: pattern)]),
        HttpUrlRewriteIssue.invalidPattern,
        reason: pattern,
      );
    }
  });

  test('redirects require a fixed origin and an optional final capture', () {
    for (final destination in [
      '',
      '/relative',
      '//a.test/',
      'ftp://a.test/',
      'https://u@a.test/',
      'https://a.test:65536',
      'https://a.test/?',
      'https://a.test/#',
      'https://a.test/\r\nX: sample',
      'https://a.test/\\path',
      'https://a.test/%xy',
      'http://a.test/*',
      r'https://$1/',
      r'http://a.test/$2',
      r'https://a.test/$1/$1',
      r'https://a.test/$10',
      r'http://a.test/$1/b',
      'https://a.test/${'a' * 4096}',
    ]) {
      expect(
        validateHttpUrlRewriteRules([
          redirect.copyWith(destination: destination),
        ]),
        HttpUrlRewriteIssue.invalidDestination,
        reason: destination,
      );
    }
    expect(
      validateHttpUrlRewriteRules([redirect.copyWith(pattern: reject.pattern)]),
      HttpUrlRewriteIssue.invalidDestination,
    );
    expect(
      validateHttpUrlRewriteRules([
        reject.copyWith(destination: 'http://a.test/'),
      ]),
      HttpUrlRewriteIssue.invalidDestination,
    );
    for (final destination in [
      'https://a.test:8443',
      r'HTTPS://[::1]/files/$1',
      r'http://example.test/other/$1',
      r'https://example.test/old/$1',
    ]) {
      expect(
        validateHttpUrlRewriteRules([
          redirect.copyWith(destination: destination),
        ]),
        isNull,
      );
    }
  });

  test('a redirect must not send a request back through the same rule', () {
    for (final destination in [
      'http://example.test/old/loop',
      r'http://EXAMPLE.test:080/old/$1',
    ]) {
      expect(
        validateHttpUrlRewriteRules([
          redirect.copyWith(destination: destination),
        ]),
        HttpUrlRewriteIssue.redirectLoop,
      );
    }
    expect(
      validateHttpUrlRewriteRules([
        redirect.copyWith(
          pattern: 'http://a.test',
          destination: 'http://A.test:80/',
        ),
      ]),
      HttpUrlRewriteIssue.redirectLoop,
    );
  });

  test(
    'live changes and Android setup share the full options without a reload',
    () {
      final container = ProviderContainer(
        overrides: [profilesProvider.overrideWith(TestProfiles.new)],
      );
      addTearDown(container.dispose);
      final hold = container.listen(coreOptionsProvider, (_, _) {});
      addTearDown(hold.close);
      final setupBefore = container.read(setupPatchProvider);
      final setting = container.read(networkSettingProvider.notifier);
      setting.update(
        (value) => value.copyWith(
          httpUrlRewriteRules: [reject, redirect],
          httpMapLocalEnabled: true,
          httpMapLocalRules: [map],
        ),
      );
      expect(container.read(coreOptionsProvider).httpUrlRewrite, isEmpty);
      setting.update((value) => value.copyWith(httpUrlRewriteEnabled: true));
      final options = container.read(coreOptionsProvider);
      expect(options.httpUrlRewrite, [reject, redirect]);
      expect(options.httpMapLocal, [map]);
      expect(container.read(updateParamsProvider).options, options);
      expect(container.read(sharedStateProvider).setupParams!.options, options);
      setting.update(
        (value) => value.copyWith(httpUrlRewriteRules: [redirect, reject]),
      );
      expect(container.read(updateParamsProvider).options.httpUrlRewrite, [
        redirect,
        reject,
      ]);
      setting.update((value) => value.copyWith(httpUrlRewriteEnabled: false));
      expect(container.read(coreOptionsProvider).httpUrlRewrite, isEmpty);
      expect(container.read(networkSettingProvider).httpUrlRewriteRules, [
        redirect,
        reject,
      ]);
      expect(container.read(coreOptionsProvider).httpMapLocal, [map]);
      expect(container.read(setupPatchProvider), setupBefore);
    },
  );
}
