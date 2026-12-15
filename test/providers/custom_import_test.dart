import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart' show ResponseBody;
import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';
import 'package:yaml/yaml.dart';

import '../helpers/app_paths.dart';
import '../helpers/rule_set_downloads.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

CustomImportApp _app({
  Map<String, String> profiles = const {},
  Map<ProviderSource, String> keyedProfiles = const {},
  Set<String> profileLabels = const {},
  Map<String, String> ruleProviders = const {},
  Map<String, String> surgeRuleProviders = const {},
  Set<String> ruleProviderLabels = const {},
  List<Map<String, dynamic>> proxies = const [],
  Set<String> groupNames = const {},
}) => (
  profileLabels: {
    ...profileLabels,
    ...profiles.values,
    ...keyedProfiles.values,
  },
  profileSources: {
    for (final MapEntry(:key, :value) in profiles.entries)
      (url: key, ageSecretKey: ''): value,
    ...keyedProfiles,
  },
  ruleProviderLabels: {
    ...ruleProviderLabels,
    ...ruleProviders.values,
    ...surgeRuleProviders.values,
  },
  ruleProviderSources: ruleProviders,
  surgeRuleProviderSources: {
    for (final MapEntry(:key, :value) in surgeRuleProviders.entries)
      (url: key, type: SurgeRuleSetType.ruleSet, updateInterval: 86400): value,
  },
  proxies: proxies,
  groupNames: groupNames,
);

CustomProfileImport _read(String config, [CustomImportApp? app]) =>
    readCustomProfileImport((bytes: utf8.encode(config), app: app ?? _app()));

Matcher _issue(CustomImportIssue issue, {String? item}) =>
    isA<CustomImportException>()
        .having((error) => error.issue, 'issue', issue)
        .having((error) => error.item, 'item', item ?? anything);

void main() {
  group('Surge profile import', () {
    test('keeps providers of the same URL separate by source format', () {
      const url = 'https://rules.test/one';
      final app = _app(
        ruleProviders: {url: 'Native'},
        surgeRuleProviders: {url: 'Converted'},
      );
      final surge = _read('[Rule]\nRULE-SET,$url,DIRECT\nFINAL,REJECT', app);
      final native = _read('''
rule-providers:
  new: {type: http, url: $url}
rules:
  - RULE-SET,new,REJECT
''', app);
      expect(surge.rules.first.ruleProvider, 'Converted');
      expect(native.rules.single.ruleProvider, 'Native');
      expect(surge.ruleProviders, isEmpty);
      expect(native.ruleProviders, isEmpty);
      final separate = _read(
        '[Rule]\nRULE-SET,$url,DIRECT\nFINAL,REJECT',
        _app(ruleProviders: {url: 'Native'}),
      );
      expect(separate.ruleProviders.single.url, url);
      final domain = _read('[Rule]\nDOMAIN-SET,$url,REJECT\nFINAL,DIRECT', app);
      expect(domain.ruleProviders.single.url, url);
      expect(
        domain.surgeRuleSets.values.single.type,
        SurgeRuleSetType.domainSet,
      );
      final manual = _read(
        '[Rule]\nRULE-SET,$url,DIRECT,update-interval=-1\nFINAL,REJECT',
        app,
      );
      expect(manual.ruleProviders.single.url, url);
      expect(manual.surgeRuleSets.values.single.updateInterval, -1);
    });

    test('maps collisions across policies, dialers and rule providers', () {
      final config = _read(
        '''
[Proxy]
Edge = https, edge.test, 443, name, secret, underlying-proxy=Relay
Relay = socks5, relay.test, 1080
[Proxy Group]
Auto = url-test, Edge, Relay
[Rule]
RULE-SET,Local,Auto
AND,((RULE-SET,Local),(PROTOCOL,TCP)),Edge
RULE-SET,https://rules.test/list,Edge,no-resolve
FINAL,Auto
[Ruleset Local]
DOMAIN-SUFFIX,example.test
''',
        _app(
          proxies: [
            {
              'name': 'Edge',
              'type': 'http',
              'server': 'edge.test',
              'port': 443,
              'username': 'name',
              'password': 'secret',
            },
            {'name': 'Auto', 'type': 'http', 'server': 'other.test'},
          ],
          groupNames: {'Relay'},
          ruleProviderLabels: {'Local'},
          surgeRuleProviders: {'https://rules.test/list': 'Existing'},
        ),
      );

      expect(config.proxies.first['tls'], isTrue);
      expect(config.proxies.map((proxy) => proxy['name']), [
        'Edge-01',
        'Relay-01',
      ]);
      expect(config.proxyGroups.single.name, 'Auto-01');
      expect(config.proxyGroups.single.proxies, ['Edge-01', 'Relay-01']);
      expect(config.dialers, {'Edge-01': 'Relay-01'});
      final added = config.ruleProviders.single;
      expect(added.label, 'Local-01');
      expect(config.rules[1].ruleSets, [added.label]);
      expect(added.content, 'DOMAIN-SUFFIX,example.test');
      expect(config.rules.map((rule) => rule.rawValue), [
        'RULE-SET,${added.label},Auto-01',
        'AND,((RULE-SET,${added.label}),(NETWORK,TCP)),Edge-01',
        'RULE-SET,Existing,Edge-01,no-resolve',
        'MATCH,Auto-01',
      ]);
    });

    test(
      'reuses only the exact named proxy when multiple names share a server',
      () {
        final config = _read(
          '''
[Proxy]
A = http, shared.test, 80
B = http, shared.test, 80, underlying-proxy=A
[Rule]
FINAL,B
''',
          _app(
            proxies: [
              {
                'name': 'A',
                'type': 'http',
                'server': 'shared.test',
                'port': '80',
              },
            ],
          ),
        );
        expect(config.proxies.single['name'], 'B');
        expect(config.dialers, {'B': 'A'});
        expect(config.proxyGroups.single.proxies, ['A', 'B']);
      },
    );
  });

  group('proxy providers', () {
    test('uses a provider the app already has under its label', () {
      final config = _read('''
proxy-providers:
  sub:
    type: http
    url: https://example.com/sub
proxy-groups:
  - {name: Proxy, type: select, use: [sub]}
''', _app(profiles: {'https://example.com/sub': 'My sub'}));

      expect(config.proxyProviders, isEmpty);
      expect(config.proxyGroups.single.use, ['My sub']);
    });

    test('places a renamed provider where use-position puts it', () {
      final config = _read('''
proxy-providers:
  sub:
    type: http
    url: https://example.com/sub
proxy-groups:
  - name: Proxy
    type: select
    proxies: [DIRECT, REJECT]
    use: [sub, other]
    use-position: {sub: 1, other: 2}
''', _app(profiles: {'https://example.com/sub': 'My sub'}));

      final group = config.proxyGroups.single;
      expect(group.use, ['My sub', 'other']);
      expect(group.usePosition, {'My sub': 1});
    });

    test('moves a new provider off a label the app uses', () {
      final config = _read('''
proxy-providers:
  sub:
    type: http
    url: https://example.com/new
    health-check: {enable: true, url: https://cp.example.com, interval: 300}
    override: {additional-prefix: '[sub] '}
proxy-groups:
  - {name: Proxy, type: select, use: [sub, other]}
''', _app(profileLabels: {'sub'}));

      expect(config.proxyProviders, [
        (
          label: 'sub(1)',
          url: 'https://example.com/new',
          ageSecretKey: '',
          content: '',
        ),
      ]);
      expect(config.proxyGroups.single.use, ['sub(1)', 'other']);
      expect(config.overrides.proxyProviders, {
        'sub(1)': const ProxyProviderOptions(
          healthCheck: ProviderHealthCheck(
            url: 'https://cp.example.com',
            interval: 300,
          ),
          proxyOverride: ProviderOverride(additionalPrefix: '[sub] '),
        ),
      });
    });

    test('adds file providers empty and inline ones with their proxies', () {
      final config = _read('''
proxy-providers:
  local: {type: file, path: ./local.yaml}
  inline:
    type: inline
    payload:
      - {name: A, type: ss, server: a.example.com}
''');

      expect(config.proxyProviders.first, (
        label: 'local',
        url: '',
        ageSecretKey: '',
        content: '',
      ));
      final inline = config.proxyProviders.last;
      expect(inline.label, 'inline');
      expect(inline.url, isEmpty);
      expect(loadYaml(inline.content), {
        'proxies': [
          {'name': 'A', 'type': 'ss', 'server': 'a.example.com'},
        ],
      });
    });

    test('matches a provider without a key by its url alone', () {
      final config = _read(
        '''
proxy-providers:
  sub: {type: http, url: https://example.com/sub}
proxy-groups:
  - {name: Proxy, type: select, use: [sub]}
''',
        _app(
          keyedProfiles: {
            (url: 'https://example.com/sub', ageSecretKey: 'AGE-SECRET-KEY-1A'):
                'Keyed',
          },
        ),
      );

      expect(config.proxyProviders, isEmpty);
      expect(config.proxyGroups.single.use, ['Keyed']);
    });

    test('matches a provider with a key by its url and key', () {
      final config = _read(
        '''
proxy-providers:
  same:
    type: http
    url: https://example.com/sub
    age-secret-key: AGE-SECRET-KEY-1A
  other:
    type: http
    url: https://example.com/sub
    age-secret-key: AGE-SECRET-KEY-1B
proxy-groups:
  - {name: Proxy, type: select, use: [same, other]}
''',
        _app(
          profiles: {'https://example.com/sub': 'Plain'},
          keyedProfiles: {
            (url: 'https://example.com/sub', ageSecretKey: 'AGE-SECRET-KEY-1A'):
                'Keyed',
          },
        ),
      );

      expect(config.proxyProviders, [
        (
          label: 'other',
          url: 'https://example.com/sub',
          ageSecretKey: 'AGE-SECRET-KEY-1B',
          content: '',
        ),
      ]);
      expect(config.proxyGroups.single.use, ['Keyed', 'other']);
    });

    test('adds one provider for two names sharing a url', () {
      final config = _read('''
proxy-providers:
  a: {type: http, url: https://example.com/sub}
  b: {type: http, url: https://example.com/sub}
proxy-groups:
  - {name: Proxy, type: select, use: [a, b]}
''');

      expect(config.proxyProviders.single.label, 'a');
      expect(config.proxyGroups.single.use, ['a']);
    });

    test('applies merge keys', () {
      final config = _read('''
p: &p
  type: http
  interval: 3600
proxy-providers:
  sub:
    <<: *p
    url: https://example.com/sub
''');

      expect(config.proxyProviders.single.url, 'https://example.com/sub');
    });
  });

  group('rule providers', () {
    test('renames every reference to a moved rule set', () {
      final config = _read(
        '''
rule-providers:
  ads: {type: http, url: https://example.com/ads.yaml, behavior: domain}
  cn: {type: http, url: https://example.com/cn.yaml, behavior: domain}
rules:
  - RULE-SET,ads,REJECT
  - AND,((RULE-SET,ads),(NETWORK,UDP)),REJECT
  - RULE-SET,cn,DIRECT
  - MATCH,DIRECT
dns:
  nameserver-policy:
    rule-set:ads,cn: https://dns.example.com/dns-query
  fake-ip-filter: ['rule-set:ads', '+.lan']
sniffer:
  skip-domain: ['rule-set:cn']
''',
        _app(
          ruleProviders: {'https://example.com/cn.yaml': 'China'},
          ruleProviderLabels: {'ads'},
        ),
      );

      expect(config.ruleProviders, [
        (
          label: 'ads(1)',
          url: 'https://example.com/ads.yaml',
          ageSecretKey: '',
          content: '',
        ),
      ]);
      expect(
        [for (final rule in config.rules) rule.rawValue],
        [
          'RULE-SET,ads(1),REJECT',
          'AND,((RULE-SET,ads(1)),(NETWORK,UDP)),REJECT',
          'RULE-SET,China,DIRECT',
          'MATCH,DIRECT',
        ],
      );
      expect(config.overrides.dns.nameserverPolicy.keys, [
        'rule-set:ads(1),China',
      ]);
      expect(config.overrides.dns.fakeIpFilter, ['rule-set:ads(1)', '+.lan']);
      expect(config.overrides.sniffer.skipDomain, ['rule-set:China']);
      expect(config.overrides.ruleSets, {'ads(1)', 'China'});
    });

    test('adds an inline set with its payload', () {
      final config = _read('''
rule-providers:
  local: {type: file, path: ./local.yaml, behavior: classical}
  inline: {type: inline, behavior: domain, payload: [+.example.com]}
''');

      expect(config.ruleProviders.first.content, isEmpty);
      expect(loadYaml(config.ruleProviders.last.content), {
        'payload': ['+.example.com'],
      });
    });
  });

  group('proxies and groups', () {
    test('keeps a proxy the app holds as it is under the app name', () {
      final config = _read(
        '''
proxies:
  - {name: Hong Kong, type: ss, server: hk.example.com, port: 443}
proxy-groups:
  - {name: Proxy, type: select, proxies: [Hong Kong, DIRECT]}
rules:
  - MATCH,Proxy
''',
        _app(
          proxies: [
            {
              'name': 'HK',
              'type': 'ss',
              'server': 'hk.example.com',
              'port': 443,
            },
          ],
        ),
      );

      expect(config.proxies, isEmpty);
      expect(config.proxyGroups.single.proxies, ['HK', 'DIRECT']);
    });

    test('reads the port a share link writes as text as a number', () {
      final config = _read(
        '''
proxies:
  - {name: Hong Kong, type: ss, server: hk.example.com, port: 443}
''',
        _app(
          proxies: [
            {
              'name': 'HK',
              'type': 'ss',
              'server': 'hk.example.com',
              'port': '443',
            },
          ],
        ),
      );

      expect(config.proxies, isEmpty);
    });

    test('takes a proxy keeping an app proxy name, server and credentials '
        'as that proxy, whatever else a share link changed', () {
      final config = _read(
        '''
proxies:
  - name: HK
    type: trojan
    server: hk.example.com
    port: 443
    password: secret
    sni: hk.example.com
  - {name: SG, type: trojan, server: sg.example.com, port: 443, password: new}
proxy-groups:
  - {name: Proxy, type: select, proxies: [HK, SG]}
''',
        _app(
          proxies: [
            {
              'name': 'HK',
              'type': 'trojan',
              'server': 'hk.example.com',
              'port': '443',
              'password': 'secret',
              'udp': true,
              'skip-cert-verify': false,
            },
            {
              'name': 'SG',
              'type': 'trojan',
              'server': 'sg.example.com',
              'port': '443',
              'password': 'old',
            },
          ],
        ),
      );

      expect([for (final proxy in config.proxies) proxy['name']], ['SG-01']);
      expect(config.proxyGroups.single.proxies, ['HK', 'SG-01']);
    });

    test('gives the dialers proxies carry to the profile', () {
      final config = _read(
        '''
proxies:
  - {name: Hong Kong, type: ss, server: hk.example.com, dialer-proxy: Relay}
  - {name: Relay, type: ss, server: relay.example.com, dialer-proxy: Chain}
proxy-groups:
  - {name: Chain, type: select, proxies: [DIRECT]}
''',
        _app(
          proxies: [
            {
              'name': 'HK',
              'type': 'ss',
              'server': 'hk.example.com',
              'dialer-proxy': 'Old',
            },
          ],
        ),
      );

      expect(config.proxies, [
        {'name': 'Relay', 'type': 'ss', 'server': 'relay.example.com'},
      ]);
      expect(config.dialers, {'HK': 'Relay', 'Relay': 'Chain'});
    });

    test('moves a proxy and a group off the names of app proxies', () {
      final config = _read(
        '''
proxies:
  - {name: HK, type: ss, server: new.example.com, port: 443}
  - {name: SG, type: ss, server: sg.example.com, dialer-proxy: Auto}
proxy-groups:
  - {name: Auto, type: url-test, proxies: [HK]}
  - {name: Proxy, type: select, proxies: [Auto, SG]}
rules:
  - DOMAIN,example.com,Auto
ntp: {enable: true, dialer-proxy: Auto}
''',
        _app(
          proxies: [
            {'name': 'HK', 'type': 'ss', 'server': 'old.example.com'},
            {'name': 'Auto', 'type': 'ss', 'server': 'auto.example.com'},
          ],
        ),
      );

      expect(
        [for (final proxy in config.proxies) proxy['name']],
        ['HK-01', 'SG'],
      );
      expect(config.proxies.last, isNot(contains('dialer-proxy')));
      expect(config.dialers, {'SG': 'Auto-01'});
      expect(
        [for (final group in config.proxyGroups) group.name],
        ['Auto-01', 'Proxy'],
      );
      expect(
        [for (final group in config.proxyGroups) group.proxies],
        [
          ['HK-01'],
          ['Auto-01', 'SG'],
        ],
      );
      expect(config.rules.single.ruleTarget, 'Auto-01');
      expect(config.overrides.ntp.dialerProxy, 'Auto-01');
    });

    test('moves a proxy, not a group, off another profile\'s groups', () {
      final config = _read('''
proxies:
  - {name: Auto, type: ss, server: new.example.com}
proxy-groups:
  - {name: Proxy, type: select, proxies: [Auto]}
rules:
  - MATCH,Proxy
''', _app(groupNames: {'Auto', 'Proxy'}));

      expect([for (final proxy in config.proxies) proxy['name']], ['Auto-01']);
      expect(config.proxyGroups.single.name, 'Proxy');
      expect(config.proxyGroups.single.proxies, ['Auto-01']);
    });

    test('moves a name the file repeats off its first holder', () {
      final config = _read('''
proxies:
  - {name: A, type: ss, server: a.example.com, dialer-proxy: G}
  - {name: A, type: ss, server: b.example.com}
proxy-groups:
  - {name: G, type: select, proxies: [A]}
  - {name: G, type: select, proxies: [DIRECT]}
rules:
  - MATCH,G
''');

      expect(
        [for (final proxy in config.proxies) proxy['name']],
        ['A', 'A-01'],
      );
      expect(
        [for (final group in config.proxyGroups) group.name],
        ['G', 'G-01'],
      );
      expect(config.proxyGroups.first.proxies, ['A']);
      expect(config.dialers, {'A': 'G'});
      expect(config.rules.single.ruleTarget, 'G');
    });

    test('takes a proxy the file repeats whole as its first holder', () {
      final config = _read('''
proxies:
  - {name: A, type: ss, server: a.example.com, dialer-proxy: G}
  - {name: A, type: ss, server: a.example.com, dialer-proxy: H}
proxy-groups:
  - {name: G, type: select, proxies: [A]}
  - {name: H, type: select, proxies: [A]}
''');

      expect([for (final proxy in config.proxies) proxy['name']], ['A']);
      expect(config.dialers, {'A': 'G'});
    });

    test('moves a proxy, not the file\'s group of its name, off another '
        'profile\'s groups', () {
      final config = _read('''
proxies:
  - {name: Auto, type: ss, server: a.example.com}
proxy-groups:
  - {name: Auto, type: select, proxies: [DIRECT]}
''', _app(groupNames: {'Auto'}));

      expect([for (final proxy in config.proxies) proxy['name']], ['Auto-01']);
      expect(config.proxyGroups.single.name, 'Auto');
    });

    test('tells accounts of a type without credentials by its key', () {
      List<Object?> namesOf(String proxy, String held) => [
        for (final item in _read(
          'proxies:\n  - $proxy\n',
          _app(proxies: [Map.of(loadYaml(held) as Map).cast()]),
        ).proxies)
          item['name'],
      ];
      const held = '{name: S, type: snell, server: s.example.com, psk: old}';

      expect(
        namesOf(
          '{name: S, type: snell, server: s.example.com, psk: old, udp: true}',
          held,
        ),
        isEmpty,
      );
      expect(
        namesOf(
          '{name: S, type: snell, server: s.example.com, psk: new}',
          held,
        ),
        ['S-01'],
      );
    });

    test('reads names trimmed, with references following', () {
      final config = _read(
        '''
proxies:
  - {name: "HK ", type: ss, server: new.example.com}
proxy-groups:
  - {name: " G", type: select, proxies: ["HK "]}
rules:
  - MATCH,G
''',
        _app(
          proxies: [
            {'name': 'HK', 'type': 'ss', 'server': 'old.example.com'},
          ],
        ),
      );

      expect([for (final proxy in config.proxies) proxy['name']], ['HK-01']);
      expect(config.proxyGroups.single.name, 'G');
      expect(config.proxyGroups.single.proxies, ['HK-01']);
    });

    test('names a proxy without one after its server', () {
      final config = _read('''
proxies:
  - {type: ss, server: a.example.com}
  - {type: ss, server: b.example.com}
''');

      expect(
        [for (final proxy in config.proxies) proxy['name']],
        ['a.example.com', 'b.example.com'],
      );
    });

    test('moves a proxy off a name the Core keeps, but not a group', () {
      final config = _read('''
proxies:
  - {name: GLOBAL, type: ss, server: a.example.com}
proxy-groups:
  - {name: GLOBAL, type: select, proxies: [DIRECT]}
''');

      expect(
        [for (final proxy in config.proxies) proxy['name']],
        ['GLOBAL-01'],
      );
      expect(config.proxyGroups.single.name, 'GLOBAL');
    });

    test('keeps the keys that take in every proxy or provider', () {
      final config = _read('''
proxy-groups:
  - {name: Plain, type: select, proxies: [DIRECT], include-all: false}
  - {name: All, type: select, proxies: [DIRECT], include-all: true}
  - {name: Providers, type: select, include-all-providers: true}
''');

      final [plain, all, providers] = config.proxyGroups;
      expect(plain.definition, {
        'name': 'Plain',
        'type': 'select',
        'proxies': ['DIRECT'],
      });
      expect(all.definition, {
        'name': 'All',
        'type': 'select',
        'proxies': ['DIRECT'],
        'include-all-proxies': true,
        'include-all-providers': true,
      });
      expect(providers.definition, {
        'name': 'Providers',
        'type': 'select',
        'include-all-providers': true,
      });
    });

    test('drops the SUB-RULE lines, since there are no sub-rules', () {
      final config = _read('''
rules:
  - SUB-RULE,(NETWORK,tcp),streaming
  - MATCH,DIRECT
sub-rules:
  streaming:
    - DOMAIN,video.example,DIRECT
''');

      expect(
        [for (final rule in config.rules) rule.rawValue],
        ['MATCH,DIRECT'],
      );
      expect(config.droppedSubRules, 1);
    });

    test('renames the proxies DNS servers dial through', () {
      final config = _read(
        '''
proxies:
  - {name: Auto, type: ss, server: new.example.com}
  - {name: TS, type: tailscale}
dns:
  nameserver:
    - https://dns.example.com/dns-query#Auto
    - tls://1.1.1.1#Auto&h3=true
    - ts://TS
    - https://dns.example.com/dns-query#DIRECT
  nameserver-policy:
    '+.example.com': https://dns.example.com/dns-query#Auto
''',
        _app(
          proxies: [
            {'name': 'Auto', 'type': 'ss', 'server': 'old.example.com'},
            {'name': 'TS', 'type': 'ss', 'server': 'ts.example.com'},
          ],
        ),
      );
      final dns = config.overrides.dns;

      expect(dns.nameserver, [
        'https://dns.example.com/dns-query#Auto-01',
        'tls://1.1.1.1#Auto-01&h3=true',
        'ts://TS-01',
        'https://dns.example.com/dns-query#DIRECT',
      ]);
      expect(dns.nameserverPolicy, {
        '+.example.com': 'https://dns.example.com/dns-query#Auto-01',
      });
    });

    test('leaves ids for the caller to assign', () {
      final config = _read('''
proxy-groups:
  - {name: Proxy, type: select, proxies: [DIRECT]}
rules:
  - MATCH,Proxy
''');

      expect(config.proxyGroups.single.id, 0);
      expect(config.rules.single.id, 0);
    });
  });

  group('overrides', () {
    test('takes the sections the profile can hold', () {
      final config = _read('''
dns:
  enable: true
  enhanced-mode: fake-ip
  nameserver: [https://dns.example.com/dns-query]
  unknown-key: 1
sniffer:
  enable: true
  sniff:
    tls: {ports: [443]}
tun:
  enable: true
  exclude-interface: [docker0]
''');
      final overrides = config.overrides;

      expect(overrides.dnsOverrideKeys, {
        DnsOverrideKey.enable,
        DnsOverrideKey.enhancedMode,
        DnsOverrideKey.nameserver,
      });
      expect(overrides.dns.nameserver, ['https://dns.example.com/dns-query']);
      expect(overrides.snifferOverrideKeys, {
        SnifferOverrideKey.enable,
        SnifferOverrideKey.sniffTls,
      });
      expect(overrides.sniffer.sniff['TLS']?.ports, ['443']);
      expect(overrides.tunOverrideKeys, {TunOverrideKey.excludeInterface});
      expect(overrides.tun.excludeInterface, ['docker0']);
      expect(overrides.ntpOverrideKeys, isEmpty);
    });
  });

  group('refuses', () {
    test('a file that is not a config', () {
      expect(() => _read('- a\n- b\n'), throwsA(_issue(.unreadable)));
      expect(() => _read('name: value\n'), throwsA(_issue(.unreadable)));
      expect(() => _read('proxies: [\n'), throwsA(_issue(.unreadable)));
    });

    test('a rule of a type the app does not know', () {
      expect(
        () => _read('rules:\n  - UNKNOWN,a,DIRECT\n'),
        throwsA(_issue(.ruleType, item: 'UNKNOWN,a,DIRECT')),
      );
    });

    test('a group the app cannot hold, naming it', () {
      expect(
        () => _read('proxy-groups:\n  - {name: Smart, type: smart}\n'),
        throwsA(_issue(.entry, item: 'Smart')),
      );
    });
  });

  group('importing into a custom profile', () {
    const profileId = 1;
    const custom = Profile(
      id: profileId,
      label: 'Custom',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
    );
    const hongKong = CustomProxy(
      id: 5,
      definition: {'name': 'HK', 'type': 'ss', 'server': 'hk.example.com'},
    );

    late Directory home;
    late db.Database testDatabase;
    late ProviderContainer container;
    late List<String> compiledUrls;
    late List<String> validated;
    late bool rejectInline;

    setUp(() async {
      loadAppLocalizations(const Locale('en'));
      home = Directory.systemTemp.createTempSync('flclash-custom-import-');
      await useAppPaths(home);
      testDatabase = db.Database(NativeDatabase.memory());
      db.database = testDatabase;
      await testDatabase.profiles.put(custom.toCompanion());
      await testDatabase.customProxies.put(hongKong.toCompanion('a0'));
      await testDatabase.proxyGroups.put(
        const ProxyGroup(
          id: 7,
          name: 'Old',
          type: GroupType.Selector,
          proxies: ['HK'],
          order: 'a0',
        ).toCompanion(profileId),
      );
      await testDatabase.rulesDao.putRule(
        const Rule(id: 8, ruleAction: RuleAction.MATCH, ruleTarget: 'Old'),
        profileId: profileId,
      );
      await testDatabase.proxyDialers.put(
        const ProxyDialer(
          profileId: profileId,
          proxyId: 5,
          target: 'Old',
        ).toCompanion(),
      );
      compiledUrls = [];
      validated = [];
      rejectInline = false;
      final core = _MockCoreHandlerInterface();
      when(() => core.validateConfig(any())).thenAnswer((_) async => null);
      when(
        () => core.compileRuleSet(any(), validateClassical: true),
      ).thenAnswer((invocation) async {
        final name = invocation.positionalArguments.single as String;
        final path = await appPath.getProviderCachePath(name);
        validated.add(await File(path).readAsString());
        if (rejectInline && validated.last.contains('DOMAIN,inline.test')) {
          throw const MessageException('invalid local rule');
        }
        return (
          behavior: RuleProviderBehavior.classical,
          format: RuleProviderFormat.text,
        );
      });
      when(() => core.compileRuleSet(any(), url: any(named: 'url'))).thenAnswer(
        (invocation) async {
          compiledUrls.add(invocation.namedArguments[#url] as String);
          final name = invocation.positionalArguments.single as String;
          if (name.endsWith('.new.mrs')) {
            return (
              behavior: RuleProviderBehavior.domain,
              format: RuleProviderFormat.mrs,
            );
          }
          if (name.endsWith('.new')) {
            final file = File(await appPath.getProviderCachePath(name));
            final text = await file.readAsString();
            if (text.startsWith('DOMAIN,')) {
              await File('${file.path}.mrs').writeAsString('mrs of $text');
              return (
                behavior: RuleProviderBehavior.domain,
                format: RuleProviderFormat.text,
              );
            }
          }
          return (
            behavior: RuleProviderBehavior.classical,
            format: RuleProviderFormat.text,
          );
        },
      );
      container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([custom])),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        ],
      );
      globalState.container = container;
      container
        ..listen(customProxiesProvider, (_, _) {})
        ..listen(clashProvidersProvider, (_, _) {})
        ..listen(proxyGroupsProvider(profileId), (_, _) {})
        ..listen(profileRulesProvider(profileId), (_, _) {})
        ..listen(proxyDialersProvider(profileId), (_, _) {});
      await pumpEventQueue();
    });

    tearDown(() async {
      container.dispose();
      await testDatabase.close();
      home.deleteSync(recursive: true);
    });

    test('prepares a remote Surge source once before publishing it', () async {
      var requests = 0;
      useRuleSetDownloads((uri) {
        requests++;
        return ResponseBody.fromString('PROTOCOL,UDP\nDEST-PORT,53', 200);
      });
      final action = container.read(profilesActionProvider.notifier);
      final bytes = utf8.encode('''
[Rule]
RULE-SET,https://rules.test/list,REJECT
RULE-SET,https://rules.test/list,DIRECT
FINAL,DIRECT
''');
      final config = await action.readCustomImport(profileId, bytes);
      expect(requests, 0);
      await action.importCustomProfile(profileId, config);
      await pumpEventQueue();

      final provider =
          (await testDatabase.clashProvidersDao.query().get()).single;
      expect(provider.surgeSource, isTrue);
      expect(provider.url, 'https://rules.test/list');
      expect(provider.format, RuleProviderFormat.text);
      expect(provider.behavior, RuleProviderBehavior.classical);
      expect(
        await File(await provider.corePath).readAsString(),
        validated.single,
      );
      expect(validated, ['NETWORK,UDP\nDST-PORT,53\n']);
      expect(requests, 1);
      final again = await action.readCustomImport(profileId, bytes);
      expect(again.ruleProviders, isEmpty);
      expect(again.rules.first.ruleProvider, provider.label);
      await action.importCustomProfile(profileId, again);
      expect(requests, 1);
      await File(await provider.corePath).delete();
      await action.importCustomProfile(profileId, again);
      expect(requests, 2);
      expect(
        await File(await provider.corePath).readAsString(),
        validated.last,
      );
      expect(await testDatabase.clashProvidersDao.query().get(), [provider]);
      expect(compiledUrls, isEmpty);
    });

    test(
      'host and routing entries share an indexed domain source and its schedule',
      () async {
        var requests = 0;
        useRuleSetDownloads((uri) {
          requests++;
          return ResponseBody.fromString('exact.test\n.ads.test', 200);
        });
        final action = container.read(profilesActionProvider.notifier);
        final bytes = utf8.encode('''
[Host]
DOMAIN-SET:https://rules.test/list = server:syslib
[Rule]
DOMAIN-SET,https://rules.test/list,REJECT,update-interval=3600
FINAL,DIRECT
''');
        final config = await action.readCustomImport(profileId, bytes);
        await action.importCustomProfile(profileId, config);
        await pumpEventQueue();
        final saved =
            (await testDatabase.clashProvidersDao.query().get()).single;
        expect(saved.surgeType, SurgeRuleSetType.domainSet);
        expect(saved.updateInterval, 3600);
        expect(saved.behavior, RuleProviderBehavior.domain);
        expect(saved.format, RuleProviderFormat.mrs);
        expect(
          await File(await saved.corePath).readAsString(),
          'mrs of DOMAIN,exact.test\nDOMAIN-SUFFIX,ads.test\n',
        );
        final again = await action.readCustomImport(profileId, bytes);
        expect(again.ruleProviders, isEmpty);
        expect(again.rules.first.ruleProvider, saved.label);
        expect(again.overrides.dns.nameserverPolicy, {
          'rule-set:${saved.label}': 'system://',
        });
        await action.importCustomProfile(profileId, again);
        await pumpEventQueue();
        expect(requests, 1);
        expect(compiledUrls, ['', '']);
        expect(await testDatabase.clashProvidersDao.query().get(), [saved]);
      },
    );

    test(
      'inline sets also pass Core validation before replacing a profile',
      () async {
        rejectInline = true;
        final action = container.read(profilesActionProvider.notifier);
        final config = _read('''
[Rule]
RULE-SET,Local,DIRECT
RULE-SET,LAN,DIRECT,no-resolve
FINAL,REJECT
[Ruleset Local]
DOMAIN,inline.test
''');
        await expectLater(
          action.importCustomProfile(profileId, config),
          throwsA(isA<MessageException>()),
        );
        expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
        final original = await testDatabase.rulesDao
            .queryProfileRules(profileId)
            .get();
        expect(original.single.rawValue, 'MATCH,Old');
        final cache = Directory(await appPath.ruleProviderCacheDirPath);
        expect(await cache.list().toList(), isEmpty);
        rejectInline = false;
        await action.importCustomProfile(profileId, config);
        await pumpEventQueue();
        final providers = await testDatabase.clashProvidersDao.query().get();
        expect(providers, hasLength(2));
        for (final provider in providers) {
          expect(provider.isRemote, isFalse);
          expect(provider.surgeSource, isFalse);
          expect(provider.format, RuleProviderFormat.text);
          expect(await File(await provider.path).exists(), isTrue);
        }
      },
    );

    test(
      'a failed provider batch restores the list, cache and profile',
      () async {
        const kept = ClashProvider(
          id: 51,
          label: 'Kept',
          url: 'https://rules.test/kept',
          surgeType: .ruleSet,
          format: .text,
        );
        await testDatabase.clashProviders.put(kept.toCompanion());
        final cache = await File(
          await kept.path,
        ).safeWriteAsString('NETWORK,TCP\n');
        await testDatabase.customStatement(
          'CREATE TRIGGER refuse_last BEFORE INSERT ON clash_providers '
          "WHEN NEW.url = 'https://rules.test/last' "
          "BEGIN SELECT RAISE(ABORT, 'refused'); END",
        );
        await pumpEventQueue();
        useRuleSetDownloads(
          (uri) => ResponseBody.fromString(
            uri.path == '/domains' ? 'exact.test\n.ads.test' : 'PROTOCOL,UDP',
            200,
          ),
        );
        final action = container.read(profilesActionProvider.notifier);
        final config = await action.readCustomImport(
          profileId,
          utf8.encode('''
[Rule]
RULE-SET,https://rules.test/kept,DIRECT
DOMAIN-SET,https://rules.test/domains,REJECT
RULE-SET,https://rules.test/last,DIRECT
FINAL,REJECT
'''),
        );
        await expectLater(
          action.importCustomProfile(profileId, config),
          throwsA(
            isA<MessageException>().having(
              (error) => error.message,
              'message',
              currentAppLocalizations.databaseWriteFailedTip,
            ),
          ),
        );
        await pumpEventQueue();
        expect(container.read(clashProvidersProvider).value, [kept]);
        expect(await testDatabase.clashProvidersDao.query().get(), [kept]);
        expect((await cache.parent.list().toList()).single.path, cache.path);
        expect(await cache.readAsString(), 'NETWORK,TCP\n');
        final original = await testDatabase.rulesDao
            .queryProfileRules(profileId)
            .get();
        expect(original.single.rawValue, 'MATCH,Old');
        expect(
          (await testDatabase.proxyGroupsDao.query(profileId).get())
              .single
              .name,
          'Old',
        );
      },
    );

    test('a rejected source leaves old rows and no sibling cache', () async {
      useRuleSetDownloads(
        (uri) => ResponseBody.fromString(
          uri.path == '/ok'
              ? 'PROTOCOL,TCP'
              : 'DOMAIN,x.test\nPRIVATE,sensitive-rule',
          200,
        ),
      );
      final action = container.read(profilesActionProvider.notifier);
      final config = await action.readCustomImport(
        profileId,
        utf8.encode('''
[Rule]
RULE-SET,https://rules.test/ok,DIRECT
RULE-SET,https://rules.test/bad?signature=sensitive-url,REJECT
FINAL,DIRECT
'''),
      );
      await expectLater(
        action.importCustomProfile(profileId, config),
        throwsA(
          isA<MessageException>()
              .having((e) => e.message, 'line', contains('2'))
              .having((e) => e.message, 'text', isNot(contains('sensitive'))),
        ),
      );
      expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
      final original = await testDatabase.rulesDao
          .queryProfileRules(profileId)
          .get();
      expect(original.single.rawValue, 'MATCH,Old');
      final cache = Directory(await appPath.ruleProviderCacheDirPath);
      if (await cache.exists()) expect(await cache.list().toList(), isEmpty);
    });

    test('a newer replacement supersedes a pending Surge import', () async {
      final seen = Completer<void>();
      final pending = Completer<ResponseBody>();
      useRuleSetDownloads((_) {
        seen.complete();
        return pending.future;
      });
      final action = container.read(profilesActionProvider.notifier);
      final old = _read(
        '[Rule]\nRULE-SET,https://rules.test/one,REJECT\nFINAL,DIRECT',
      );
      final loading = action.importCustomProfile(profileId, old);
      await seen.future;
      await action.importCustomProfile(
        profileId,
        _read('rules: ["MATCH,REJECT"]'),
      );
      pending.complete(ResponseBody.fromString('PROTOCOL,TCP', 200));
      await loading;
      await pumpEventQueue();
      final saved = await testDatabase.rulesDao
          .queryProfileRules(profileId)
          .get();
      expect(saved.single.rawValue, 'MATCH,REJECT');
      expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
    });

    test(
      'a conflicting provider added during preflight cancels the import',
      () async {
        final seen = Completer<void>();
        final pending = Completer<ResponseBody>();
        useRuleSetDownloads((_) {
          seen.complete();
          return pending.future;
        });
        final action = container.read(profilesActionProvider.notifier);
        final config = _read(
          '[Rule]\nRULE-SET,https://rules.test/one,REJECT\nFINAL,DIRECT',
        );
        final loading = action.importCustomProfile(profileId, config);
        await seen.future;
        final conflict = ClashProvider.create(
          label: config.ruleProviders.single.label,
          url: 'https://rules.test/other',
        );
        container.read(clashProvidersProvider.notifier).put(conflict);
        pending.complete(ResponseBody.fromString('PROTOCOL,TCP', 200));
        await expectLater(loading, throwsA(isA<MessageException>()));
        await pumpEventQueue();
        expect(await testDatabase.clashProvidersDao.query().get(), [conflict]);
        final saved = await testDatabase.rulesDao
            .queryProfileRules(profileId)
            .get();
        expect(saved.single.rawValue, 'MATCH,Old');
        expect(
          await Directory(
            await appPath.ruleProviderCacheDirPath,
          ).list().toList(),
          isEmpty,
        );
      },
    );

    test('a rule-only Surge proxy reaches the assembled profile', () async {
      final action = container.read(profilesActionProvider.notifier);
      final config = await action.readCustomImport(
        profileId,
        utf8.encode('''
[General]
dns-server = system, 192.0.2.53
[Proxy]
Surge = http, edge.test, 8080, user, "password,with,commas"
[Rule]
DOMAIN-SUFFIX,corp.test,Surge
FINAL,DIRECT
'''),
      );
      await action.importCustomProfile(profileId, config);
      await pumpEventQueue();

      final groups = await testDatabase.proxyGroupsDao.query(profileId).get();
      final proxies = await testDatabase.customProxiesDao.query().get();
      final rules = await testDatabase.rulesDao
          .queryProfileRules(profileId)
          .get();
      final profile = container.read(profileProvider(profileId))!;
      final result = await makeRealProfileTask(
        MakeRealProfileState(
          profileId: profileId,
          profilesPath: home.path,
          rawConfig: {
            'proxies': appProxiesPayload(
              proxies,
              dialers: const {},
              groups: groups,
            ),
          },
          realPatchConfig: const PatchClashConfig(),
          overrides: profile.overrides,
          appendSystemDns: false,
          proxyGroups: groups,
          rules: rules,
          addedRules: const [],
          defaultUA: 'FlClash-Test',
        ),
      );

      final generated = loadYaml(result.yaml) as YamlMap;
      expect(generated['rules'], [
        'DOMAIN-SUFFIX,corp.test,Surge',
        'MATCH,DIRECT',
      ]);
      expect(generated['proxies'].single['name'], 'Surge');
      expect(generated['proxies'].single['password'], 'password,with,commas');
      expect(generated['proxy-groups'].single['name'], isNot('Surge'));
      expect(generated['proxy-groups'].single['hidden'], isTrue);
      expect(generated['proxy-groups'].single['proxies'], ['Surge']);
      expect(generated['dns']['nameserver'], ['system://', '192.0.2.53']);
    });

    test(
      'fails before replacing the profile and redacts malformed credentials',
      () async {
        final action = container.read(profilesActionProvider.notifier);
        final strings = currentAppLocalizations;
        await expectLater(
          action.readCustomImport(
            profileId,
            utf8.encode('''
[Proxy]
Ok = http, example.test, 8080
Bad = https, example.test, 70000, user, sensitive-value
[Rule]
FINAL,Ok
'''),
          ),
          throwsA(
            isA<MessageException>().having(
              (error) => error.message,
              'message',
              strings.lineIssueTip(
                3,
                strings.failedItem(
                  'Surge [Proxy]',
                  strings.rulePreviewInvalidPort,
                ),
              ),
            ),
          ),
        );
        expect(
          (await testDatabase.proxyGroupsDao.query(profileId).get())
              .single
              .name,
          'Old',
        );
        expect(
          (await testDatabase.customProxiesDao.query().get()).single.name,
          'HK',
        );
        expect(compiledUrls, isEmpty);
      },
    );

    test('replaces the profile and adds what it brings to the app', () async {
      final action = container.read(profilesActionProvider.notifier);
      final config = await action.readCustomImport(
        profileId,
        utf8.encode('''
proxy-providers:
  local: {type: file, path: ./local.yaml}
rule-providers:
  ads: {type: http, url: https://example.com/ads.txt}
proxies:
  - {name: SG, type: ss, server: sg.example.com, dialer-proxy: HK}
proxy-groups:
  - {name: Proxy, type: select, proxies: [SG, HK], use: [local]}
rules:
  - RULE-SET,ads,REJECT
  - MATCH,Proxy
dns:
  enable: true
'''),
      );

      await action.importCustomProfile(profileId, config);
      await pumpEventQueue();

      final local = container
          .read(profilesProvider)
          .singleWhere((profile) => profile.label == 'local');
      expect(local.type, ProfileType.file);
      expect(local.lastUpdateDate, isNotNull);
      expect(await (await local.file).readAsString(), isEmpty);
      expect(
        [
          for (final provider
              in await testDatabase.clashProvidersDao.query().get())
            (provider.label, provider.url),
        ],
        [('ads', 'https://example.com/ads.txt')],
      );
      expect(compiledUrls, ['https://example.com/ads.txt']);
      final proxies = await testDatabase.customProxiesDao.query().get();
      expect([for (final proxy in proxies) proxy.name], ['HK', 'SG']);
      final groups = await testDatabase.proxyGroupsDao.query(profileId).get();
      expect([for (final group in groups) group.name], ['Proxy']);
      expect(groups.single.proxies, ['SG', 'HK']);
      expect(groups.single.use, ['local']);
      expect(
        [
          for (final rule
              in await testDatabase.rulesDao.queryProfileRules(profileId).get())
            rule.rawValue,
        ],
        ['RULE-SET,ads,REJECT', 'MATCH,Proxy'],
      );
      expect(await testDatabase.proxyDialersDao.query(profileId).get(), [
        ProxyDialer(
          profileId: profileId,
          proxyId: proxies.last.id,
          target: 'HK',
        ),
      ]);
      expect(
        container.read(profileProvider(profileId))?.overrides.dnsOverrideKeys,
        {DnsOverrideKey.enable},
      );
    });

    test('queued provider loads respect edits and deletions', () async {
      final action = container.read(profilesActionProvider.notifier);
      final config = _read(
        [
          'proxy-providers:',
          for (var i = 0; i < maxConcurrentImports; i++)
            '  active$i: {type: file, path: ./active$i.yaml}',
          '  removed: {type: file, path: ./removed.yaml}',
          '  renamed: {type: file, path: ./renamed.yaml}',
        ].join('\n'),
      );

      final pending = action.importCustomProfile(profileId, config);
      final profiles = container.read(profilesProvider);
      final removed = profiles.singleWhere((item) => item.label == 'removed');
      final renamed = profiles.singleWhere((item) => item.label == 'renamed');
      final notifier = container.read(profilesProvider.notifier);
      notifier.put(renamed.copyWith(label: 'New name'));
      await notifier.del(removed.id);
      await pending;
      await pumpEventQueue();

      final saved = container.read(profilesProvider);
      expect(saved.getProfile(removed.id), isNull);
      final path = await appPath.getProfilePath(removed.id.toString());
      expect(await File(path).exists(), isFalse);
      expect(saved.getProfile(renamed.id)?.label, 'New name');
      expect(saved.getProfile(renamed.id)?.lastUpdateDate, isNotNull);
    });

    test('takes an app proxy carrying a dialer for the same proxy and gives '
        'the dialer to the profile', () async {
      await testDatabase.customProxies.put(
        hongKong
            .copyWith(
              definition: {...hongKong.definition, 'dialer-proxy': 'Old'},
            )
            .toCompanion('a0'),
      );
      await pumpEventQueue();
      final action = container.read(profilesActionProvider.notifier);
      final config = await action.readCustomImport(
        profileId,
        utf8.encode('''
proxies:
  - {name: Hong Kong, type: ss, server: hk.example.com, dialer-proxy: Relay}
proxy-groups:
  - {name: Relay, type: select, proxies: [DIRECT]}
  - {name: Proxy, type: select, proxies: [Hong Kong]}
'''),
      );

      await action.importCustomProfile(profileId, config);
      await pumpEventQueue();

      expect(
        [
          for (final proxy in await testDatabase.customProxiesDao.query().get())
            proxy.id,
        ],
        [hongKong.id],
      );
      expect(await testDatabase.proxyDialersDao.query(profileId).get(), [
        ProxyDialer(
          profileId: profileId,
          proxyId: hongKong.id,
          target: 'Relay',
        ),
      ]);
    });

    test('reports what it cannot read in the app language', () async {
      final action = container.read(profilesActionProvider.notifier);

      await expectLater(
        action.readCustomImport(
          profileId,
          utf8.encode('rules:\n  - UNKNOWN,a,DIRECT\n'),
        ),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.failedItem(
              'UNKNOWN,a,DIRECT',
              currentAppLocalizations.ruleTextInvalid,
            ),
          ),
        ),
      );
      await expectLater(
        action.readCustomImport(profileId, utf8.encode('name: value\n')),
        throwsA(
          isA<MessageException>().having(
            (error) => error.message,
            'message',
            currentAppLocalizations.importConfigInvalid,
          ),
        ),
      );
    });
  });
}
