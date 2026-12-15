import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/managed_surge.dart';
import 'package:fl_clash/common/surge_profile.dart';
import 'package:fl_clash/common/yaml.dart';
import 'package:flutter_test/flutter_test.dart';

const _source = 'https://profile.test/sub?secret=private';
const _rules = '[Rule]\nFINAL,DIRECT';

ManagedSurgeDraft _prepare(String input, {String? path, int now = 1000}) =>
    prepareManagedSurge((
      bytes: utf8.encode(input),
      source: _source,
      cachePath: path,
      now: now,
    ));

String _encode(
  ManagedSurgeDraft draft, [
  Map<String, String> remote = const {},
]) {
  return utf8.decode(
    encodeManagedSurge((
      body: draft.body,
      sets: draft.sets,
      downloads: {
        for (final item in remote.entries) item.key: utf8.encode(item.value),
      },
    )),
  );
}

void main() {
  test('explicit subscriptions accept only safe HTTP(S) URLs', () {
    expect(isSurgeProfileUrl(_source), isTrue);
    expect(isSurgeProfileUrl('http://[::1]:8080/config'), isTrue);
    for (final url in [
      '',
      'ftp://a.test/',
      'file:///tmp/sub',
      'https://a.test/#frag',
      'https://user:password@a.test/',
      'https://a.test:99999/',
      'https://a.test/\x00',
      'https://a.test/\n',
    ]) {
      expect(isSurgeProfileUrl(url), isFalse, reason: url);
    }
  });

  test('managed header keeps seconds and original source line numbering', () {
    const header =
        '\ufeff#!MANAGED-CONFIG $_source strict=false interval=125\r\n';
    final draft = _prepare('$header$_rules');
    expect(draft.interval, const Duration(seconds: 125));
    expect(_prepare(_rules).interval, const Duration(days: 1));
    expect(_encode(draft), isNot(contains('private')));
    expect(
      () => _prepare('$header[Rule]\nFINAL,Unknown'),
      throwsA(isA<SurgeProfileException>().having((e) => e.line, 'line', 3)),
    );
    expect(
      () => tryParseSurgeProfile('$header$_rules'),
      throwsA(isA<SurgeProfileException>()),
    );
  });

  test('refuses unsupported strict expiry, bad headers and raw YAML', () {
    for (final (input, issue) in <(String, SurgeProfileIssue)>[
      ('#!MANAGED-CONFIG $_source strict=true\n$_rules', .strictManaged),
      ('#!MANAGED-CONFIG https://other.test/\n$_rules', .sourceMismatch),
      ('#!MANAGED-CONFIG https://profile.test/sub\n$_rules', .sourceMismatch),
      ('#!MANAGED-CONFIG $_source interval=0\n$_rules', .invalid),
      ('#!MANAGED-CONFIG $_source interval=2147483648\n$_rules', .invalid),
      ('#!MANAGED-CONFIG $_source strict=yes\n$_rules', .invalid),
      ('#!MANAGED-CONFIG $_source interval=1 interval=2\n$_rules', .invalid),
      ('#!MANAGED-CONFIG $_source other=true\n$_rules', .unsupported),
      ('#!MANAGED-CONFIG $_source\n#!include $_source\n$_rules', .unsupported),
      ('#!include $_source\n$_rules', .unsupported),
      ('proxies: []', .invalid),
      ('', .invalid),
    ]) {
      expect(
        () => _prepare(input),
        throwsA(
          isA<SurgeProfileException>()
              .having((e) => e.issue, 'issue', issue)
              .having(
                (e) => e.toString(),
                'message',
                isNot(contains('private')),
              ),
        ),
      );
    }
    expect(
      () => readManagedSurgeProfile(Uint8List.fromList([255]), _source),
      throwsA(isA<SurgeProfileException>()),
    );
    expect(
      () =>
          readManagedSurgeProfile(Uint8List(maxSurgeProfileBytes + 1), _source),
      throwsA(
        isA<SurgeProfileException>().having(
          (e) => e.issue,
          'issue',
          SurgeProfileIssue.limit,
        ),
      ),
    );
  });

  test('renders a self-contained YAML profile with DNS and named policies', () {
    final draft = _prepare('''
[General]
dns-server = 192.0.2.1
[Host]
*.example.com = server:192.0.2.2, 192.0.2.3
DOMAIN-SET:https://set.test/domain?key=secure = server:192.0.2.4
[Proxy]
Edge = http, proxy.test, 8080, user, password
[Proxy Group]
Group = select, Edge, DIRECT
[Ruleset Mine]
DEST-PORT,>=443
[Rule]
RULE-SET,Mine,Group
DOMAIN-SET,https://set.test/domain?key=secure,REJECT
RULE-SET,LAN,DIRECT
FINAL,Group''');
    expect(draft.proxies.single['name'], 'Edge');
    expect(draft.sets.where((set) => set.url != null).single.domainSet, isTrue);
    final text = _encode(draft, {
      'Surge 1': 'DOMAIN,blocked.test\nDOMAIN-SUFFIX,also.test\n',
    });
    final document = loadPlainYaml(text) as Map;
    expect(text, isNot(contains('secure')));
    expect(document['dns']['enable'], true);
    expect(document['dns']['nameserver'], ['192.0.2.1']);
    expect(document['dns']['nameserver-policy'], {
      '.example.com': ['192.0.2.2', '192.0.2.3'],
      'rule-set:Surge 1': ['192.0.2.4'],
    });
    expect(document['rules'], [
      'RULE-SET,Mine,Group',
      'RULE-SET,Surge 1,REJECT',
      'RULE-SET,LAN,DIRECT',
      'MATCH,Group',
    ]);
    final providers = document['rule-providers'] as Map;
    expect(providers['Mine']['payload'], ['DST-PORT,443-65535']);
    expect(providers['Surge 1'], {
      'type': 'inline',
      'behavior': 'domain',
      'payload': ['blocked.test', '+.also.test'],
    });
    expect(providers['LAN']['behavior'], 'classical');
  });

  test(
    'automatic reuse respects age, disabled sets, source and clock changes',
    () async {
      const rules = '''[Rule]
RULE-SET,https://a.test/s?token=private,DIRECT,update-interval=60
DOMAIN-SET,https://a.test/pinned,DIRECT,update-interval=-1
RULE-SET,https://a.test/always,DIRECT,update-interval=0
FINAL,DIRECT''';
      final folder = await Directory.systemTemp.createTemp('managed-cache-');
      addTearDown(() => folder.delete(recursive: true));
      final snapshot = File('${folder.path}/profile.yaml');
      final text = _encode(_prepare(rules), {
        'Surge 1': 'DOMAIN,first.test',
        'Surge 2': 'DOMAIN,pinned.test',
        'Surge 3': 'DOMAIN,always.test',
      });
      expect(text, isNot(contains('private')));
      await snapshot.writeAsString(text);
      List<bool> hits(int now, [String source = rules]) => [
        for (final set in _prepare(source, path: snapshot.path, now: now).sets)
          set.entries != null,
      ];
      expect(hits(999), [false, false, false]);
      expect(hits(60999), [true, true, false]);
      expect(hits(61000), [false, true, false]);
      expect(hits(2000, rules.replaceAll('private', 'new')), [
        false,
        true,
        false,
      ]);
      expect(hits(2000, rules.replaceFirst('RULE-SET', 'DOMAIN-SET')), [
        false,
        true,
        false,
      ]);
      await snapshot.writeAsBytes([255]);
      expect(hits(2000), [false, false, false]);
      for (final invalid in [
        '# flclash-surge {broken',
        '# flclash-surge []\nnot: [',
        '# flclash-surge {}\nproxies: []',
      ]) {
        await snapshot.writeAsString(invalid);
        expect(hits(2000), [false, false, false]);
      }
    },
  );
}
