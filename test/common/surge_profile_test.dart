import 'dart:convert';
import 'dart:typed_data';

import 'package:fl_clash/common/surge_profile.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _read(String text) => tryParseSurgeProfile(text)!;

Matcher _error(int line, SurgeProfileIssue issue) =>
    isA<SurgeProfileException>()
        .having((error) => error.line, 'line', line)
        .having((error) => error.issue, 'issue', issue);

void main() {
  group('standalone Surge rule sets', () {
    test('accepts decimal seconds and normalizes disabled schedules', () {
      expect(parseSurgeUpdateInterval('  2147483647 '), 2147483647);
      expect(parseSurgeUpdateInterval('00030'), 30);
      expect(parseSurgeUpdateInterval('0'), 0);
      expect(parseSurgeUpdateInterval('-0'), 0);
      expect(parseSurgeUpdateInterval('-9223372036854775808'), -1);
      for (final invalid in [
        '  ',
        '+123',
        '1 2',
        '2147483648',
        '-9223372036854775809',
      ]) {
        expect(parseSurgeUpdateInterval(invalid), isNull, reason: invalid);
      }
    });

    test('maps exact and suffix domains and skips whole comment lines', () {
      final source = utf8.encode(
        '\ufeff# exact\r\n  WWW.Example.Test.  \r\n'
        '\r\n // includes the root\r\n.Ads.example.test',
      );
      expect(
        utf8.decode(convertSurgeDomainSet(source)),
        '\nDOMAIN,www.example.test\n\n\nDOMAIN-SUFFIX,ads.example.test\n',
      );
    });

    test('a malformed domain cannot be silently dropped or broadened', () {
      for (final invalid in [
        'DOMAIN,private.test',
        'example..test',
        '..example.test',
        '.',
        '*.example.test',
        '+.example.test',
        '192.0.2.0/24',
        'https://example.test/',
        'host.test # inline',
        '; not a domain',
        '-bad.test',
        '${'x' * 64}.test',
      ]) {
        expect(
          () => convertSurgeDomainSet(
            utf8.encode('# ok\nexample.test\n$invalid'),
          ),
          throwsA(_error(3, .invalidHost)),
          reason: invalid,
        );
      }
      expect(
        () => convertSurgeDomainSet(utf8.encode('// blank\n # empty')),
        throwsA(_error(1, .emptyRuleSet)),
      );
      expect(
        () => convertSurgeDomainSet(Uint8List.fromList([0xff])),
        throwsA(_error(1, .invalid)),
      );
    });

    test('preserves source line numbers while translating every condition', () {
      final source = utf8.encode(
        '\ufeff# first line\r\n'
        'DEST-PORT,>=443\r\n'
        'SRC-IP,192.0.2.8 ; client\r\n'
        '// comment\r\n'
        'PROTOCOL,udp\r\n'
        'AND,((PROTOCOL,tcp),(DEST-PORT,443))\r\n'
        'IP-CIDR6,2001:db8::/32,no-resolve',
      );
      expect(utf8.decode(convertSurgeRuleSet(source)), '''

DST-PORT,443-65535
SRC-IP-CIDR,192.0.2.8/32

NETWORK,UDP
AND,((NETWORK,TCP),(DST-PORT,443))
IP-CIDR6,2001:db8::/32,no-resolve
''');
    });

    test('refuses a partial result even if the broken line is last', () {
      for (final invalid in [
        'DOMAIN,a.test,REJECT',
        'FINAL,DIRECT',
        'RULE-SET,https://a.test/private',
        'PROTOCOL,QUIC',
        'AND,((PROTOCOL,tcp),(unknown,private))',
        '#!include https://a.test/private',
        '[Rule]',
        'payload: [private]',
      ]) {
        expect(
          () => convertSurgeRuleSet(utf8.encode('PROTOCOL,udp\n\n$invalid')),
          throwsA(
            isA<SurgeProfileException>()
                .having((e) => e.line, 'line', 3)
                .having(
                  (e) => e.toString(),
                  'error',
                  isNot(contains('private')),
                ),
          ),
          reason: invalid,
        );
      }
    });

    test('rejects empty, oversized and malformed source files', () {
      expect(
        () => convertSurgeRuleSet(utf8.encode('; comment\n# another\n')),
        throwsA(_error(1, .emptyRuleSet)),
      );
      expect(
        () => convertSurgeRuleSet(Uint8List.fromList([0xff])),
        throwsA(_error(1, .invalid)),
      );
      expect(
        () => convertSurgeRuleSet(Uint8List(maxSurgeRuleSetBytes + 1)),
        throwsA(_error(1, .limit)),
      );
      expect(
        () => convertSurgeRuleSet(utf8.encode('DOMAIN,a.test\n${'x' * 65537}')),
        throwsA(_error(2, .limit)),
      );
    });
  });

  test('keeps YAML on its own import path', () {
    for (final source in [
      '',
      '# [Proxy]\nrules: [MATCH,DIRECT]',
      '---\nproxies: []',
      '{"rules": ["MATCH,DIRECT"]}',
      'rules: |\n  [Rule]\n  FINAL,DIRECT',
    ]) {
      expect(tryParseSurgeProfile(source), isNull);
    }
  });

  test('handles CRLF, indented comments and quoted credentials', () {
    final profile = _read(
      r'''
     # separate credentials
     [Proxy] ; policies
     Plain = http, endpoint.test, 8080, user, "a,b # ; // c=\"quoted\"\\"
     Private = https, host.test, 443, username=name, password="a=b,c", sni=tls.test, skip-cert-verify=false // comment
     Secure = socks5-tls, 2001:db8::1, 443, udp-relay=true
     Local = direct
     [Proxy Group]
     Pick = select, Plain, Private, Secure, Local
     [Rule]
     FINAL,Pick
'''
          .replaceAll('\n', '\r\n'),
    );

    expect(profile['proxies'], [
      {
        'name': 'Plain',
        'type': 'http',
        'server': 'endpoint.test',
        'port': 8080,
        'username': 'user',
        'password': 'a,b # ; // c="quoted"\\',
      },
      {
        'name': 'Private',
        'type': 'http',
        'server': 'host.test',
        'port': 443,
        'username': 'name',
        'password': 'a=b,c',
        'tls': true,
        'sni': 'tls.test',
        'skip-cert-verify': false,
      },
      {
        'name': 'Secure',
        'type': 'socks5',
        'server': '2001:db8::1',
        'port': 443,
        'udp': true,
        'tls': true,
      },
    ]);
    expect(profile['proxy-groups'], [
      {
        'name': 'Pick',
        'type': 'select',
        'proxies': ['Plain', 'Private', 'Secure', 'DIRECT'],
      },
    ]);
  });

  test('preserves the protocol settings of supported encrypted proxies', () {
    const id = '00000000-0000-4000-8000-000000000001';
    final profile = _read('''
[Proxy]
A = ss, a.test, 1001, encrypt-method=aes-128-gcm, password="one,two", udp-relay=true
B = trojan, b.test, 1002, password=two, sni=b.test, underlying-proxy=A
C = vmess, c.test, 1003, username=$id, vmess-aead=true, tls=true, sni=v.test
D = vless, d.test, 1004, username=$id, ws=true, ws-path=/app, ws-headers=Host:edge.test|X-Token:abc
E = hysteria2, e.test, 1005, password=p, download-bandwidth=50
[Rule]
FINAL,DIRECT
''');
    final proxies = (profile['proxies']! as List).cast<Map>();
    expect(proxies[0]['cipher'], 'aes-128-gcm');
    expect(proxies[0]['password'], 'one,two');
    expect(proxies[0]['udp'], isTrue);
    expect(proxies[1]['dialer-proxy'], 'A');
    expect(proxies[1]['sni'], 'b.test');
    expect(proxies[2]['uuid'], id);
    expect(proxies[2]['servername'], 'v.test');
    expect(proxies[2]['alterId'], 0);
    expect(proxies[2]['cipher'], 'aes-128-gcm');
    expect(proxies[3]['ws-opts'], {
      'path': '/app',
      'headers': {'Host': 'edge.test', 'X-Token': 'abc'},
    });
    expect(proxies[4]['down'], '50');
  });

  test('resolves forward references and keeps test units and group order', () {
    final profile = _read('''
[Proxy Group]
Choose = select, Auto, Standby, Balance, hidden=false
Auto = url-test, Edge, tolerance=0, interval=300, icon-url=https://a.test/p.png
Standby = fallback, Edge, DIRECT
Balance = load-balance, Edge, DIRECT, persistent=true
[Rule]
FINAL,Choose
[Proxy]
Edge = socks5, edge.test, 1080
[General]
test-timeout = 3
proxy-test-url = https://probe.test/health?check=1
''');
    final groups = (profile['proxy-groups']! as List).cast<Map>();
    expect(groups.map((group) => group['name']), [
      'Choose',
      'Auto',
      'Standby',
      'Balance',
    ]);
    expect(groups.first['hidden'], isFalse);
    expect(groups[1]['interval'], 300);
    expect(groups[1]['tolerance'], 0);
    expect(groups[1]['icon'], 'https://a.test/p.png');
    expect(groups[2]['interval'], 600);
    expect(groups[2]['proxies'], ['Edge', 'DIRECT']);
    expect(groups[3]['strategy'], 'consistent-hashing');
    for (final group in groups.skip(1)) {
      expect(group['timeout'], 3000);
      expect(group['url'], 'https://probe.test/health?check=1');
    }
  });

  test('converts ordered rules, aliases, built-ins and named rule sets', () {
    final profile = _read('''
[Rule]
DOMAIN-SUFFIX,internal.test,Local
IP-CIDR,192.0.2.0/24,REJECT,no-resolve
IP-CIDR6,2001:db8::/32,REJECT-DROP
SRC-IP,192.0.2.1,Local
DEST-PORT,8000-8003,REJECT
PROTOCOL,udp,DIRECT
PROCESS-NAME,/path/to/app,DIRECT
RULE-SET,LAN,Local,no-resolve
RULE-SET,custom,REJECT
RULE-SET,https://a.test/rules?token=opaque,REJECT
RULE-SET,https://a.test/rules?token=opaque,Local,no-resolve
FINAL,Local
[Ruleset custom]
DOMAIN,a.test
DEST-PORT,123
[Proxy]
Local = direct
''');
    expect(profile['rules'], [
      'DOMAIN-SUFFIX,internal.test,DIRECT',
      'IP-CIDR,192.0.2.0/24,REJECT,no-resolve',
      'IP-CIDR6,2001:db8::/32,REJECT-DROP',
      'SRC-IP-CIDR,192.0.2.1/32,DIRECT',
      'DST-PORT,8000-8003,REJECT',
      'NETWORK,UDP,DIRECT',
      'PROCESS-PATH,/path/to/app,DIRECT',
      'RULE-SET,LAN,DIRECT,no-resolve',
      'RULE-SET,custom,REJECT',
      'RULE-SET,Surge 1,REJECT',
      'RULE-SET,Surge 1,DIRECT,no-resolve',
      'MATCH,DIRECT',
    ]);
    final providers = profile['rule-providers']! as Map;
    expect(providers, hasLength(3));
    expect(providers['custom'], {
      'type': 'inline',
      'payload': ['DOMAIN,a.test', 'DST-PORT,123'],
    });
    expect(providers['LAN']['payload'], contains('IP-CIDR,10.0.0.0/8'));
    expect(providers['Surge 1'], {
      'type': 'http',
      'url': 'https://a.test/rules?token=opaque',
      'surge-type': 'ruleSet',
      'update-interval': 86400,
    });
  });

  test(
    'first declaration owns the interval and no-resolve stays on each rule',
    () {
      final profile = _read('''
[Rule]
DOMAIN-SET,https://a.test/domains,REJECT,update-interval=-10
DOMAIN-SET,https://a.test/domains,DIRECT,update-interval=20
RULE-SET,https://a.test/rules,DIRECT,update-interval=900,no-resolve
RULE-SET,https://a.test/rules,REJECT
RULE-SET,https://a.test/other,REJECT,no-resolve,UPDATE-INTERVAL = 0
AND,((PROTOCOL,TCP),(DOMAIN-SET,https://a.test/more)),DIRECT
FINAL,DIRECT
''');
      final providers = profile['rule-providers']! as Map;
      expect(providers, hasLength(4));
      expect(providers['Surge 1']['surge-type'], 'domainSet');
      expect(providers['Surge 1']['update-interval'], -1);
      expect(providers['Surge 2']['update-interval'], 900);
      expect(providers['Surge 3']['update-interval'], 0);
      expect(providers['Surge 4']['update-interval'], 86400);
      expect(profile['rules'], [
        'RULE-SET,Surge 1,REJECT',
        'RULE-SET,Surge 1,DIRECT',
        'RULE-SET,Surge 2,DIRECT,no-resolve',
        'RULE-SET,Surge 2,REJECT',
        'RULE-SET,Surge 3,REJECT,no-resolve',
        'AND,((NETWORK,TCP),(RULE-SET,Surge 4)),DIRECT',
        'MATCH,DIRECT',
      ]);
    },
  );

  test('rejects mixed formats for the same URL in either order', () {
    for (final (first, second) in [
      ('RULE-SET', 'DOMAIN-SET'),
      ('DOMAIN-SET', 'RULE-SET'),
    ]) {
      expect(
        () => _read('''
[Rule]
$first,https://A.test:443/rules,REJECT
$second,https://a.test/rules,DIRECT
FINAL,DIRECT
'''),
        throwsA(_error(3, .duplicate)),
      );
    }
  });

  test('rejects unsupported rule-set fields and malformed intervals', () {
    for (final rule in [
      'DOMAIN-SET,LAN,REJECT',
      'RULE-SET,LAN,DIRECT,update-interval=2',
      'DOMAIN-SET,https://a.test/list,DIRECT,no-resolve',
      'RULE-SET,https://a.test/list,DIRECT,no-resolve,no-resolve',
      'RULE-SET,https://a.test/list,DIRECT,update-interval=1,update-interval=1',
      for (final value in ['', '3.5', '1h', '1e9', '0x10', '+1', '2147483648'])
        'DOMAIN-SET,https://a.test/list,DIRECT,update-interval=$value',
    ]) {
      expect(
        () => _read('[Rule]\n$rule\nFINAL,DIRECT'),
        throwsA(isA<SurgeProfileException>()),
        reason: rule,
      );
    }
  });

  test('recognizes a Windows profile with a byte-order mark', () {
    final profile = _read('\ufeff[Rule]\r\nFINAL,DIRECT\r\n');
    expect(profile['rules'], ['MATCH,DIRECT']);
  });

  test(
    'translates nested logic and port comparisons without broadening a rule',
    () {
      final profile = _read('''
[Rule]
AND,((SRC-IP,192.0.2.1), (NOT,((RULE-SET,LAN))), (OR,((DEST-PORT,>=443),(PROTOCOL,UDP)))),REJECT-DROP
IN-PORT,>1023,REJECT
SRC-PORT,<123,DIRECT
FINAL,DIRECT
''');
      expect(profile['rules'], [
        'AND,((SRC-IP-CIDR,192.0.2.1/32),(NOT,((RULE-SET,LAN))),(OR,((DST-PORT,443-65535),(NETWORK,UDP)))),REJECT-DROP',
        'IN-PORT,1024-65535,REJECT',
        'SRC-PORT,0-122,DIRECT',
        'MATCH,DIRECT',
      ]);
      expect(profile['rule-providers'] as Map, contains('LAN'));
    },
  );

  test('refuses malformed and over-nested logical rules', () {
    for (final rule in [
      'NOT,((PROTOCOL,TCP),(PROTOCOL,UDP)),DIRECT',
      'AND,((PROTOCOL,TCP),DOMAIN,a.test),DIRECT',
      'AND,((PROTOCOL,UDP),(FINAL,REJECT)),DIRECT',
      'OR,((PROTOCOL,UDP),(DOMAIN,b.test),DIRECT',
      'AND,((PROTOCOL,QUIC),(DOMAIN,b.test)),DIRECT',
    ]) {
      expect(
        () => _read('[Rule]\n$rule\nFINAL,DIRECT'),
        throwsA(isA<SurgeProfileException>()),
      );
    }
    var rule = 'DOMAIN,a.test';
    for (var depth = 0; depth < 11; depth++) {
      rule = 'NOT,(($rule))';
    }
    expect(
      () => _read('[Rule]\n$rule,DIRECT\nFINAL,DIRECT'),
      throwsA(_error(2, .limit)),
    );
  });

  test('turns off encrypted DNS without restoring the app DoH defaults', () {
    final config = _read('''
[General]
encrypted-dns-server = off
[Rule]
FINAL,DIRECT
''');
    expect(config['dns'], {
      'nameserver': ['system://'],
    });
  });

  test('keeps bootstrap servers separate from encrypted DNS', () {
    final profile = _read('''
[General]
dns-server = system, 192.0.2.1:5353
encrypted-dns-server = h3://resolver.test/dns-query, tls://dot.test
always-real-ip = *.test
[Host]
corp.test = server:system
[Rule]
FINAL,DIRECT
''');
    expect(profile['dns'], {
      'nameserver': [
        'https://resolver.test/dns-query#h3=true',
        'tls://dot.test',
      ],
      'default-nameserver': ['system://', '192.0.2.1:5353'],
      'fake-ip-filter': ['.test'],
      'fake-ip-filter-mode': 'blacklist',
      'nameserver-policy': {'corp.test': 'system://'},
    });
  });

  test('keeps multi-label host wildcards separate from the root', () {
    final profile = _read('''
[Host]
api.example.test = server:syslib
*.Example.test = server:192.0.2.3, tls://dns.test
example.test = server:system
DOMAIN-SET:https://rules.test/list?key=opaque = server:192.0.2.6
[Rule]
DOMAIN-SET,https://rules.test/list?key=opaque,REJECT,update-interval=300
FINAL,DIRECT
''');
    expect(profile['dns'], {
      'nameserver-policy': {
        'api.example.test': 'system://',
        '.example.test': '192.0.2.3, tls://dns.test',
        'example.test': 'system://',
        'rule-set:Surge 1': '192.0.2.6',
      },
    });
    final providers = profile['rule-providers']! as Map;
    expect(providers, hasLength(1));
    expect(providers['Surge 1']['update-interval'], 300);
  });

  test('rejects unsupported patterns and conflicting resolver priorities', () {
    for (final host in [
      'api.example.test',
      '*.api.example.test',
      'a.b.example.test',
      'a*.example.test',
      'api?.test',
      '*example.test',
    ]) {
      expect(
        () => _read('''
[Host]
*.example.test = server:syslib
$host = server:192.0.2.2
[Rule]
FINAL,DIRECT
'''),
        throwsA(_error(3, .unsupported)),
        reason: host,
      );
    }
    expect(
      () => _read('''
[Host]
DOMAIN-SET:https://rules.test/list = server:system
[Rule]
RULE-SET,https://rules.test/list,REJECT
FINAL,DIRECT
'''),
      throwsA(_error(2, .duplicate)),
    );
  });

  test('rejects unsupported sections, includes and conditional execution', () {
    for (final source in [
      '[Script]\na = type=http-request',
      '[MITM]\nhostname = a.test',
      '[URL Rewrite]\na reject',
      '#!include https://a.test/profile\n[Rule]\nFINAL,DIRECT',
    ]) {
      expect(() => _read(source), throwsA(_error(1, .unsupported)));
    }
    expect(
      () => _read('[Rule]\nFINAL,DIRECT #!IOS-ONLY'),
      throwsA(_error(2, .unsupported)),
    );
  });

  test('rejects ambiguous rules and unresolved or cyclic dependencies', () {
    for (final (text, line, issue) in <(String, int, SurgeProfileIssue)>[
      ('[Rule]\nDOMAIN,a.test,DIRECT', 2, .invalid),
      ('[Rule]\nFINAL,DIRECT\nFINAL,REJECT', 2, .invalid),
      ('[Rule]\nFINAL,Missing', 2, .missingPolicy),
      (
        '[Proxy Group]\nA = select, B\nB = select, A\n[Rule]\nFINAL,A',
        2,
        .loop,
      ),
      ('[Proxy Group]\nA = select\n[Rule]\nFINAL,A', 2, .emptyGroup),
      ('[Proxy Group]\nA = smart, DIRECT\n[Rule]\nFINAL,A', 2, .unsupported),
      ('[Proxy]\nA = direct\nA = reject\n[Rule]\nFINAL,A', 3, .duplicate),
      (
        '[Proxy]\nA = http,a.test,80,underlying-proxy=B\n[Proxy Group]\nB = select,include-all-proxies=true\n[Rule]\nFINAL,A',
        2,
        .loop,
      ),
      ('[Rule]\nPROTOCOL,QUIC,DIRECT\nFINAL,REJECT', 2, .unsupportedRule),
      (
        '[Rule]\nDOMAIN,a.test,REJECT,pre-matching\nFINAL,DIRECT',
        2,
        .unsupported,
      ),
      ('[Rule]\nIP-CIDR,192.0.2.1/33,DIRECT\nFINAL,REJECT', 2, .invalidCidr),
      ('[Rule]\nDEST-PORT,65536,DIRECT\nFINAL,REJECT', 2, .invalidPort),
    ]) {
      expect(() => _read(text), throwsA(_error(line, issue)), reason: text);
    }
  });

  test('reports only the lines in a cycle, excluding its callers', () {
    expect(
      () => _read(
        '[Proxy Group]\nPick = select, A\nA = select, B\nB = select, A\n[Rule]\nFINAL,Pick',
      ),
      throwsA(
        isA<SurgeProfileException>().having((error) => error.cycle, 'cycle', [
          3,
          4,
        ]),
      ),
    );
  });

  test('does not echo secrets from invalid profiles', () {
    for (final source in [
      '[Proxy]\nA = external,exec=/bin/a,secret=do-not-show',
      '[Proxy]\nA = http,a.test,0,account,do-not-show',
      '[Proxy]\nA = trojan,a.test,443,password="do-not-show',
      '[Proxy]\nA = trojan,a.test,443,password=do-not-show,typo=true',
      '[Rule]\nRULE-SET,file:///do-not-show,DIRECT',
      '[Rule]\nRULE-SET,https://user:do-not-show@a.test/rules,DIRECT',
      '[Rule]\nRULE-SET,https://a.test:65536/do-not-show,DIRECT',
      '[Proxy Group]\nPick = select,DIRECT,icon-url=data:do-not-show',
      '[General]\nencrypted-dns-server = ftp://a.test/do-not-show',
    ]) {
      expect(
        () => _read('$source\n[Rule]\nFINAL,DIRECT'),
        throwsA(
          isA<SurgeProfileException>().having(
            (error) => error.toString(),
            'redacted',
            isNot(contains('do-not-show')),
          ),
        ),
      );
    }
  });

  test('bounds input before expanding policy references', () {
    expect(
      () => _read('[Rule]\n${'X' * 65537}\nFINAL,DIRECT'),
      throwsA(_error(2, .limit)),
    );
    final references = List.generate(
      129,
      (index) => 'RULE-SET,https://a.test/$index,REJECT',
    );
    expect(
      () => _read('[Rule]\n${references.join('\n')}\nFINAL,DIRECT'),
      throwsA(_error(130, .limit)),
    );
  });
}
