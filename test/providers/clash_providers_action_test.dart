import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show ResponseBody;
import 'package:drift/native.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';
import '../helpers/rule_set_downloads.dart';
import '../helpers/test_profiles.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _RecordingSetupAction extends SetupAction {
  final forced = <bool>[];

  int get applies => forced.length;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    forced.add(force);
  }
}

/// Only a change the current custom profile can see is worth a reapply.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const profileId = 1;
  const standardProfileId = 2;
  const otherCustomId = 4;
  const rules = ClashProvider(
    id: 11,
    label: 'Ad block',
    behavior: RuleProviderBehavior.domain,
    format: RuleProviderFormat.text,
  );

  late Directory home;
  late db.Database testDatabase;
  late ProviderContainer container;
  late _RecordingSetupAction setup;
  late RuleSetInfo compiled;
  late Exception? compileError;
  late Completer<void>? compileGate;
  late List<({String name, String url})> compiles;
  late List<String> reloads;
  late Exception? reloadError;
  late List<String> converted;
  late RuleSetInfo indexInfo;
  late bool writeIndex;
  Completer<void>? validating;

  setUpAll(() async {
    home = Directory.systemTemp.createTempSync('flclash-providers-action-');
    await useAppPaths(home);
  });

  tearDownAll(() {
    if (home.existsSync()) home.deleteSync(recursive: true);
  });

  setUp(() async {
    testDatabase = db.Database(NativeDatabase.memory());
    db.database = testDatabase;
    setup = _RecordingSetupAction();
    const profile = Profile(
      id: profileId,
      label: 'Custom',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
    );
    const standardProfile = Profile(
      id: standardProfileId,
      label: 'Standard',
      autoUpdateDuration: Duration.zero,
    );
    const otherCustom = Profile(
      id: otherCustomId,
      label: 'Other custom',
      type: ProfileType.custom,
      autoUpdateDuration: Duration.zero,
    );
    for (final item in [profile, standardProfile, otherCustom]) {
      await testDatabase.profiles.put(item.toCompanion());
    }
    compiled = (
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );
    indexInfo = (behavior: .domain, format: .mrs);
    writeIndex = true;
    compileError = null;
    compileGate = null;
    validating = null;
    converted = [];
    compiles = [];
    reloads = [];
    reloadError = null;
    final cacheRoot = Directory(await appPath.providerCacheRootPath);
    if (cacheRoot.existsSync()) cacheRoot.deleteSync(recursive: true);
    final core = _MockCoreHandlerInterface();
    when(() => core.compileRuleSet(any(), validateClassical: true)).thenAnswer((
      invocation,
    ) async {
      final name = invocation.positionalArguments.single as String;
      converted.add(
        await File(await appPath.getProviderCachePath(name)).readAsString(),
      );
      validating?.complete();
      await compileGate?.future;
      if (compileError case final error?) throw error;
      return (
        behavior: RuleProviderBehavior.classical,
        format: RuleProviderFormat.text,
      );
    });
    when(() => core.updateExternalProvider(any())).thenAnswer((
      invocation,
    ) async {
      reloads.add(invocation.positionalArguments.single as String);
      if (reloadError case final error?) throw error;
    });
    when(() => core.compileRuleSet(any(), url: any(named: 'url'))).thenAnswer((
      invocation,
    ) async {
      final name = invocation.positionalArguments.single as String;
      final url = invocation.namedArguments[#url] as String;
      await compileGate?.future;
      compiles.add((name: name, url: url));
      if (compileError case final error?) throw error;
      if (name.endsWith('.new.mrs')) return indexInfo;
      final source = File(await appPath.getProviderCachePath(name));
      if (url.isNotEmpty) {
        source
          ..createSync(recursive: true)
          ..writeAsStringSync('downloaded');
      }
      if (writeIndex &&
          compiled.behavior != RuleProviderBehavior.classical &&
          compiled.format != RuleProviderFormat.mrs) {
        File(
          '${source.path}.mrs',
        ).writeAsStringSync('mrs of ${source.readAsStringSync()}');
      }
      return compiled;
    });
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(
          () => TestProfiles([profile, standardProfile, otherCustom]),
        ),
        setupActionProvider.overrideWith(() => setup),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    container.listen(currentProfileProvider, (_, _) {});
    container.read(currentProfileIdProvider.notifier).value = profileId;
    container.listen(clashProvidersProvider, (_, _) {});
    await pumpEventQueue();
  });

  tearDown(() async {
    container.dispose();
    await testDatabase.close();
  });

  ClashProvidersAction action() =>
      container.read(clashProvidersActionProvider.notifier);

  Future<void> useIn(int owner, String name, {required int id}) async {
    await testDatabase.proxyGroups.put(
      ProxyGroup(
        id: id,
        name: 'Auto',
        type: GroupType.URLTest,
        use: [name],
        order: 'a',
      ).toCompanion(owner),
    );
  }

  Future<void> ruleSetIn(int owner, String name, {required int id}) async {
    await testDatabase.rulesDao.putRule(
      Rule(
        id: id,
        ruleAction: RuleAction.RULE_SET,
        ruleProvider: name,
        ruleTarget: 'DIRECT',
        order: 'a',
      ),
      profileId: owner,
    );
  }

  Future<String?> ruleSetOf(int owner) async =>
      (await testDatabase.rulesDao.queryProfileRules(owner).get())
          .single
          .ruleProvider;

  test('a rule set a rule references reapplies', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);

    await action().putProvider(rules);
    await pumpEventQueue();

    expect(setup.forced, [false]);
  });

  test('new content for a used rule set forces a reapply', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);

    await action().putProvider(rules, content: 'payload: []'.codeUnits);
    await pumpEventQueue();

    expect(setup.forced, [true]);
  });

  test('renaming a used rule set reapplies under its old name', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);

    await action().putProvider(
      rules.copyWith(label: 'Renamed'),
      previous: rules,
    );
    await pumpEventQueue();

    expect(setup.applies, 1);
  });

  test('a rule set a rule still references is deleted', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);
    await testDatabase.clashProvidersDao.putAll([rules.toCompanion()]);
    await pumpEventQueue();

    action().delProvider(rules);
    await pumpEventQueue();

    expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
    expect(setup.applies, 0);
  });

  test('a rule set names every custom profile whose rules use it', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);
    await ruleSetIn(standardProfileId, 'Ad block', id: 31);
    await ruleSetIn(otherCustomId, 'Ad block', id: 32);

    expect((await action().profilesUsing(rules)).map((profile) => profile.id), [
      profileId,
      otherCustomId,
    ]);
  });

  test('a rule set only a custom profile\'s DNS names is in use, and its '
      'changes reapply', () async {
    container
        .read(profilesProvider.notifier)
        .updateProfile(
          profileId,
          (profile) => profile.copyWith(
            overrides: const ProfileOverrides(
              dns: Dns(nameserverPolicy: {'rule-set:Ad block': '223.5.5.5'}),
              dnsOverrideKeys: {DnsOverrideKey.nameserverPolicy},
            ),
          ),
        );

    expect((await action().profilesUsing(rules)).map((profile) => profile.id), [
      profileId,
    ]);
    await action().putProvider(rules);
    await pumpEventQueue();
    expect(setup.forced, [false]);
  });

  test('renaming a rule set renames it in every custom profile', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);
    await ruleSetIn(otherCustomId, 'Ad block', id: 31);
    await ruleSetIn(standardProfileId, 'Ad block', id: 32);
    container
        .read(profilesProvider.notifier)
        .updateProfile(
          otherCustomId,
          (profile) => profile.copyWith(
            overrides: const ProfileOverrides(
              sniffer: Sniffer(forceDomain: ['rule-set:Ad block']),
              snifferOverrideKeys: {SnifferOverrideKey.forceDomain},
            ),
          ),
        );
    await testDatabase.clashProvidersDao.putAll([rules.toCompanion()]);
    await pumpEventQueue();

    await action().putProvider(
      rules.copyWith(label: 'Renamed'),
      previous: rules,
    );
    await pumpEventQueue();

    expect(await ruleSetOf(profileId), 'Renamed');
    expect(await ruleSetOf(otherCustomId), 'Renamed');
    expect(await ruleSetOf(standardProfileId), 'Ad block');
    expect(
      container
          .read(profilesProvider)
          .getProfile(otherCustomId)!
          .overrides
          .sniffer
          .forceDomain,
      ['rule-set:Renamed'],
    );
  });

  group('what a delete names', () {
    ProfilesAction profiles() =>
        container.read(profilesActionProvider.notifier);

    Future<void> targetIn(int owner, String target, {required int id}) =>
        testDatabase.rulesDao.putRule(
          Rule(id: id, content: 'x', ruleTarget: target, order: 'a'),
          profileId: owner,
        );

    test('a local proxy is used by the custom profiles naming it where no '
        'group of theirs takes the name', () async {
      await targetIn(profileId, 'HK', id: 30);
      await targetIn(standardProfileId, 'HK', id: 31);
      await targetIn(otherCustomId, 'HK', id: 32);
      await testDatabase.proxyGroups.put(
        const ProxyGroup(
          id: 40,
          name: 'HK',
          type: GroupType.Selector,
          proxies: ['DIRECT'],
        ).toCompanion(otherCustomId),
      );

      expect(
        (await profiles().proxyUsers({'HK'})).map((profile) => profile.id),
        [profileId],
      );
      expect(await profiles().proxyUsers({'US'}), isEmpty);
    });

    test('a group is in use while the rest of its profile names it', () async {
      Future<void> group(int id, String name, List<String> proxies) =>
          testDatabase.proxyGroups.put(
            ProxyGroup(
              id: id,
              name: name,
              type: GroupType.Selector,
              proxies: proxies,
            ).toCompanion(profileId),
          );
      await group(40, 'Auto', ['DIRECT']);
      await group(41, 'Parent', ['Auto']);
      await group(42, 'Ruled', ['DIRECT']);
      await targetIn(profileId, 'Ruled', id: 30);

      expect(await profiles().groupsInUse(profileId, {40}), {'Auto'});
      expect(await profiles().groupsInUse(profileId, {40, 41}), isEmpty);
      expect(await profiles().groupsInUse(profileId, {42}), {'Ruled'});
      expect(await profiles().groupsInUse(otherCustomId, {40}), isEmpty);
    });
  });

  test('a rule set no rule references does not reapply', () async {
    await action().putProvider(rules);
    await pumpEventQueue();

    expect(setup.applies, 0);
  });

  test('a subscription profile never reapplies for a provider', () async {
    await ruleSetIn(standardProfileId, 'Ad block', id: 30);
    container.read(currentProfileIdProvider.notifier).value = standardProfileId;

    await action().putProvider(rules);
    await pumpEventQueue();

    expect(setup.applies, 0);
  });

  test('a rename follows the custom profiles and leaves a standard extension '
      'naming its own set', () async {
    await testDatabase.clashProvidersDao.putAll([rules.toCompanion()]);
    await ruleSetIn(profileId, 'Ad block', id: 30);
    await ruleSetIn(standardProfileId, 'Ad block', id: 31);
    await pumpEventQueue();

    final saved = await action().putProvider(
      rules.copyWith(label: 'Renamed "rules"'),
      previous: rules,
    );
    await pumpEventQueue();

    expect(saved.label, 'Renamed "rules"');
    expect(await ruleSetOf(profileId), 'Renamed "rules"');
    expect(await ruleSetOf(standardProfileId), 'Ad block');
  });

  Future<ClashProvider> stored(int id) async =>
      (await testDatabase.clashProvidersDao.query().get()).singleWhere(
        (provider) => provider.id == id,
      );

  Future<String?> read(Future<String> path) async {
    final file = File(await path);
    return file.existsSync() ? file.readAsStringSync() : null;
  }

  group('remote Surge rule sets', () {
    const provider = ClashProvider(
      id: 51,
      label: 'Surge 1',
      url: 'https://rules.test/list?token=signed-secret',
      surgeType: .ruleSet,
      format: RuleProviderFormat.text,
    );
    const original = 'NETWORK,TCP\n';

    setUp(() async {
      loadAppLocalizations(const Locale('en'));
      await ruleSetIn(profileId, provider.label, id: 30);
      await testDatabase.clashProvidersDao.putAll([provider.toCompanion()]);
      await File(await provider.path).safeWriteAsString(original);
      await pumpEventQueue();
    });

    Future<void> refresh() => container
        .read(resourcesActionProvider.notifier)
        .updateRuleProvider(provider);

    Future<void> checkOnlyCache(String? expected) async {
      final dir = Directory(await appPath.ruleProviderCacheDirPath);
      final contents = await dir.list().toList();
      expect(contents.map((entry) => entry.path), [
        if (expected != null) await provider.path,
      ]);
      expect(await read(provider.path), expected);
    }

    test(
      'manual, Core and missing-cache refreshes all convert first',
      () async {
        var port = 52;
        useRuleSetDownloads(
          (uri) => ResponseBody.fromString('DEST-PORT,${++port}', 200),
        );
        await refresh();
        await pumpEventQueue();
        await checkOnlyCache('DST-PORT,53\n');
        expect(reloads, [provider.label]);
        expect(await action().syncRemote(provider), isTrue);
        await checkOnlyCache('DST-PORT,54\n');
        await File(await provider.path).delete();
        expect(await action().prepare(provider), provider);
        await checkOnlyCache('DST-PORT,55\n');
        expect(await action().prepare(provider), provider);
        expect(converted, ['DST-PORT,53\n', 'DST-PORT,54\n', 'DST-PORT,55\n']);
        expect(compiles, isEmpty);
        expect(await stored(provider.id), provider);
      },
    );

    test(
      'domain sets publish only a verified domain index on every path',
      () async {
        final domain = provider.copyWith(
          surgeType: .domainSet,
          updateInterval: -1,
          behavior: .domain,
          format: .mrs,
        );
        var body = 'single.test\n.ads.test';
        useRuleSetDownloads((_) => ResponseBody.fromString(body, 200));
        expect(await action().putProvider(domain, previous: provider), domain);
        await pumpEventQueue();
        expect(await read(provider.path), isNull);
        expect(
          await read(domain.path),
          'mrs of DOMAIN,single.test\nDOMAIN-SUFFIX,ads.test\n',
        );
        expect(await stored(domain.id), domain);
        expect(await domain.corePath, await domain.path);
        expect(domain.definition(await domain.corePath)['format'], 'mrs');
        expect(
          compiles.singleWhere((call) => call.name.endsWith('.new')).url,
          isEmpty,
        );
        expect(compiles.last.name, '${compiles.first.name}.mrs');

        body = 'direct.test';
        await container
            .read(resourcesActionProvider.notifier)
            .updateRuleProvider(domain);
        await pumpEventQueue();
        expect(await read(domain.path), 'mrs of DOMAIN,direct.test\n');
        expect(reloads, [domain.label]);
        body = '.third.test';
        expect(await action().syncRemote(domain), isTrue);
        expect(await read(domain.path), 'mrs of DOMAIN-SUFFIX,third.test\n');
        await File(await domain.path).delete();
        expect(await action().prepare(domain), domain);
        expect(await read(domain.path), 'mrs of DOMAIN-SUFFIX,third.test\n');
        expect(await stored(domain.id), domain);
        expect(compiles, hasLength(8));
        expect(compiles.every((call) => call.url.isEmpty), isTrue);
        expect(converted, isEmpty);
      },
    );

    test(
      'malformed domains and unverified indexes keep the previous source',
      () async {
        final domain = provider.copyWith(surgeType: .domainSet);
        var body = 'good.test\n*.bad.test';
        useRuleSetDownloads((_) => ResponseBody.fromString(body, 200));
        Future<void> expectRejected() async {
          await expectLater(
            action().putProvider(domain, previous: provider),
            throwsA(isA<MessageException>()),
          );
          await checkOnlyCache(original);
          expect(await stored(provider.id), provider);
        }

        await expectRejected();
        expect(compiles, isEmpty);
        body = 'good.test';
        writeIndex = false;
        await expectRejected();
        writeIndex = true;
        indexInfo = (behavior: .ipcidr, format: .mrs);
        await expectRejected();
        indexInfo = (behavior: .domain, format: .text);
        await expectRejected();
        compiled = (behavior: .classical, format: .text);
        await expectRejected();
        expect(reloads, isEmpty);
        expect(setup.applies, 0);
      },
    );

    test(
      'an interval edit neither fetches nor resets an active refresh',
      () async {
        final seen = Completer<void>();
        final pending = Completer<ResponseBody>();
        useRuleSetDownloads((_) {
          seen.complete();
          return pending.future;
        });
        final loading = refresh();
        await seen.future;
        final changed = provider.copyWith(updateInterval: -1);
        expect(
          await action().putProvider(changed, previous: provider),
          changed,
        );
        await pumpEventQueue();
        await checkOnlyCache(original);
        expect(setup.applies, 0);
        expect(reloads, isEmpty);
        pending.complete(ResponseBody.fromString('PROTOCOL,UDP', 200));
        await loading;
        await pumpEventQueue();
        expect(await stored(provider.id), changed);
        await checkOnlyCache('NETWORK,UDP\n');
        expect(reloads, [provider.label]);
        expect(setup.applies, 0);
      },
    );

    test(
      'invalid or failed refreshes keep the working file and redact input',
      () async {
        var body = 'DOMAIN,ok.test\nPROTOCOL,private-value';
        var status = 200;
        useRuleSetDownloads((_) => ResponseBody.fromString(body, status));
        for (final input in [
          body,
          '',
          '# comment',
          'DOMAIN,ok.test\nUNKNOWN,private-value',
        ]) {
          body = input;
          await expectLater(
            refresh(),
            throwsA(
              isA<MessageException>()
                  .having(
                    (e) => e.message,
                    'body',
                    isNot(contains('private-value')),
                  )
                  .having(
                    (e) => e.message,
                    'URL',
                    isNot(contains('signed-secret')),
                  ),
            ),
          );
          await checkOnlyCache(original);
        }
        body = 'DOMAIN,torn.test';
        status = 206;
        await expectLater(refresh(), throwsA(isA<MessageException>()));
        await checkOnlyCache(original);
        status = 503;
        await expectLater(
          refresh(),
          throwsA(
            isA<MessageException>()
                .having((e) => e.message, 'HTTP status', contains('503'))
                .having(
                  (e) => e.message,
                  'URL',
                  isNot(contains('signed-secret')),
                ),
          ),
        );
        await checkOnlyCache(original);
        expect(converted, isEmpty);
        expect(reloads, isEmpty);
        expect(setup.applies, 0);
      },
    );

    test('an invalid row reported by the Core aborts publication', () async {
      useRuleSetDownloads(
        (_) => ResponseBody.fromString('# comment\nDOMAIN,x.test', 200),
      );
      compileError = const CoreMethodException(
        code: 'rule_set_bad_entry',
        message: 'private-value',
        details: {'line': 2},
      );
      await expectLater(
        action().syncRemote(provider),
        throwsA(
          isA<MessageException>()
              .having((e) => e.message, 'line', contains('2'))
              .having(
                (e) => e.message,
                'body',
                isNot(contains('private-value')),
              ),
        ),
      );
      expect(converted.single, '\nDOMAIN,x.test\n');
      await checkOnlyCache(original);
      expect(reloads, isEmpty);
    });

    test(
      'a replacement that cannot be written leaves the old source active',
      () async {
        useRuleSetDownloads(
          (_) => ResponseBody.fromString('PROTOCOL,UDP', 200),
        );
        final replacement = provider.copyWith(url: 'https://rules.test/new');
        final blocked = await Directory(await replacement.path).create();
        try {
          await expectLater(
            action().putProvider(replacement, previous: provider),
            throwsA(isA<FileSystemException>()),
          );
        } finally {
          await blocked.delete();
        }
        await checkOnlyCache(original);
        expect(await stored(provider.id), provider);
        expect(reloads, isEmpty);
      },
    );

    test(
      'setup shares the active refresh when restoring a missing cache',
      () async {
        await File(await provider.path).delete();
        final seen = Completer<void>();
        final pending = Completer<ResponseBody>();
        var calls = 0;
        useRuleSetDownloads((_) {
          if (++calls == 1) seen.complete();
          return pending.future;
        });
        final loading = refresh();
        await seen.future;
        final preparing = action().prepare(provider);
        await pumpEventQueue();
        pending.complete(ResponseBody.fromString('PROTOCOL,UDP', 200));
        await loading;
        expect(await preparing, provider);
        await pumpEventQueue();
        expect(calls, 1);
        await checkOnlyCache('NETWORK,UDP\n');
      },
    );

    test(
      'an older response cannot overwrite a newer response at the same URL',
      () async {
        final first = Completer<ResponseBody>();
        final seen = Completer<void>();
        useRuleSetDownloads((_) {
          if (seen.isCompleted) {
            return ResponseBody.fromString('PROTOCOL,UDP', 200);
          }
          seen.complete();
          return first.future;
        });
        final pending = refresh();
        await seen.future;
        expect(await action().syncRemote(provider), isTrue);
        first.complete(ResponseBody.fromString('DEST-PORT,443', 200));
        await pending;
        await checkOnlyCache('NETWORK,UDP\n');
        expect(converted, ['NETWORK,UDP\n']);
        expect(reloads, isEmpty);
      },
    );

    test('a queued refresh retains a newer name and its references', () async {
      useRuleSetDownloads((_) => ResponseBody.fromString('PROTOCOL,UDP', 200));
      final renamed = provider.copyWith(label: 'Renamed');
      container.read(clashProvidersProvider.notifier).put(renamed);
      await pumpEventQueue();
      await refresh();
      await pumpEventQueue();
      expect(await stored(provider.id), renamed);
      expect(await ruleSetOf(profileId), renamed.label);
      await checkOnlyCache('NETWORK,UDP\n');
    });

    test(
      'a queued refresh of the old URL cannot cancel a source edit',
      () async {
        final seen = Completer<void>();
        final pending = Completer<ResponseBody>();
        final fetched = <String>[];
        useRuleSetDownloads((uri) {
          fetched.add(uri.path);
          if (uri.path != '/new') {
            return ResponseBody.fromString('PROTOCOL,TCP', 200);
          }
          seen.complete();
          return pending.future;
        });
        final edited = provider.copyWith(url: 'https://rules.test/new');
        final loading = action().putProvider(edited, previous: provider);
        await seen.future;
        await refresh();
        pending.complete(ResponseBody.fromString('PROTOCOL,UDP', 200));
        await loading;
        await pumpEventQueue();
        expect(fetched, ['/new']);
        expect(await stored(provider.id), edited);
        expect(await read(edited.path), 'NETWORK,UDP\n');
        expect(await read(provider.path), isNull);
      },
    );

    test('deleting a set during validation cancels its staged write', () async {
      useRuleSetDownloads((_) => ResponseBody.fromString('PROTOCOL,UDP', 200));
      validating = Completer<void>();
      compileGate = Completer<void>();
      final pending = refresh();
      await validating!.future;
      action().delProvider(provider);
      compileGate!.complete();
      await pending;
      await pumpEventQueue();
      await checkOnlyCache(null);
      expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
      expect(reloads, isEmpty);
    });

    test(
      'an edit during validation keeps the replacement source and cache',
      () async {
        useRuleSetDownloads(
          (_) => ResponseBody.fromString('PROTOCOL,UDP', 200),
        );
        validating = Completer<void>();
        compileGate = Completer<void>();
        final pending = refresh();
        await validating!.future;
        final updated = provider.copyWith(url: 'https://rules.test/new');
        container.read(clashProvidersProvider.notifier).put(updated);
        await File(await updated.path).safeWriteAsString('NETWORK,UDP\n');
        compileGate!.complete();
        await pending;
        await pumpEventQueue();
        expect(await stored(provider.id), updated);
        expect(await read(updated.path), 'NETWORK,UDP\n');
        expect(await read(provider.path), original);
        expect(reloads, isEmpty);
      },
    );
  });

  test('saved content takes the behavior and format the Core reads', () async {
    compiled = (
      behavior: RuleProviderBehavior.ipcidr,
      format: RuleProviderFormat.yaml,
    );
    const local = ClashProvider(id: 40, label: 'Local');

    await action().putProvider(local, content: 'IP-CIDR,10.0.0.0/8'.codeUnits);
    await pumpEventQueue();

    expect(compiles.single, (name: '${local.fileName}.new', url: ''));
    final saved = await stored(local.id);
    expect(saved.behavior, RuleProviderBehavior.ipcidr);
    expect(saved.format, RuleProviderFormat.yaml);
    expect(await read(saved.path), 'IP-CIDR,10.0.0.0/8');
    expect(await read(saved.compiledPath), 'mrs of IP-CIDR,10.0.0.0/8');
    final staged = await appPath.getProviderCachePath('${local.fileName}.new');
    expect(File(staged).existsSync(), isFalse);
    expect(File('$staged.mrs').existsSync(), isFalse);
  });

  test('content the Core rejects leaves the saved set as it was', () async {
    await ruleSetIn(profileId, 'Ad block', id: 30);
    File(await rules.path)
      ..createSync(recursive: true)
      ..writeAsStringSync('example.com');
    compileError = const CoreMethodException(
      code: 'rule_set_mixed',
      message: 'mixed',
    );

    await expectLater(
      action().putProvider(rules, content: 'example.com\n10.0.0.0/8'.codeUnits),
      throwsA(isA<CoreMethodException>()),
    );
    await pumpEventQueue();

    expect(await read(rules.path), 'example.com');
    expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
    expect(setup.applies, 0);
    final staged = await appPath.getProviderCachePath('${rules.fileName}.new');
    expect(File(staged).existsSync(), isFalse);
  });

  test('a set that turns classical drops the mrs it had', () async {
    File(await rules.compiledPath)
      ..createSync(recursive: true)
      ..writeAsStringSync('old mrs');
    compiled = (
      behavior: RuleProviderBehavior.classical,
      format: RuleProviderFormat.text,
    );

    await action().putProvider(
      rules,
      previous: rules,
      content: 'DOMAIN-KEYWORD,ad'.codeUnits,
    );

    expect(await read(rules.path), 'DOMAIN-KEYWORD,ad');
    expect(File(await rules.compiledPath).existsSync(), isFalse);
  });

  test('a new remote set downloads, and a rename alone does not', () async {
    const remote = ClashProvider(
      id: 41,
      label: 'Remote',
      url: 'https://example.com/r.list',
    );
    await ruleSetIn(profileId, 'Remote', id: 30);

    await action().putProvider(remote);
    await pumpEventQueue();

    expect(compiles.single, (name: remote.fileName, url: remote.url));
    expect(setup.forced, [true]);
    final saved = await stored(remote.id);
    expect(saved.behavior, RuleProviderBehavior.domain);
    expect(await read(saved.compiledPath), 'mrs of downloaded');

    await action().putProvider(
      saved.copyWith(label: 'Renamed'),
      previous: saved,
    );
    await pumpEventQueue();

    expect(compiles, hasLength(1));
    expect(setup.forced, [true, false]);
  });

  group('a refreshed remote set', () {
    const remote = ClashProvider(
      id: 41,
      label: 'Remote',
      url: 'https://example.com/r.list',
    );
    late ClashProvider saved;

    setUp(() async {
      await ruleSetIn(profileId, 'Remote', id: 30);
      await action().putProvider(remote);
      await pumpEventQueue();
      saved = await stored(remote.id);
      setup.forced.clear();
    });

    Future<void> refresh() async {
      await action().putProvider(saved, previous: saved, refresh: true);
      await pumpEventQueue();
    }

    test('is read again in place while its definition holds', () async {
      await refresh();

      expect(reloads, ['Remote']);
      expect(setup.applies, 0);
    });

    test('reapplies once it changes shape', () async {
      compiled = (
        behavior: RuleProviderBehavior.classical,
        format: RuleProviderFormat.text,
      );

      await refresh();

      expect(reloads, isEmpty);
      expect(setup.forced, [true]);
    });

    test('reapplies when the Core does not run it', () async {
      reloadError = const CoreMethodException(
        code: 'provider_not_found',
        message: 'Remote',
      );

      await refresh();

      expect(reloads, ['Remote']);
      expect(setup.forced, [true]);
    });

    test('is left alone when the current profile does not use it', () async {
      container.read(currentProfileIdProvider.notifier).value = otherCustomId;

      await refresh();

      expect(reloads, isEmpty);
      expect(setup.applies, 0);
    });
  });

  group('a set changed while it downloads', () {
    const remote = ClashProvider(
      id: 41,
      label: 'Remote',
      url: 'https://example.com/r.list',
    );
    late ClashProvider saved;
    late Future<ClashProvider> updating;

    setUp(() async {
      await ruleSetIn(profileId, 'Remote', id: 30);
      await action().putProvider(remote);
      await pumpEventQueue();
      saved = await stored(remote.id);
      compileGate = Completer();
      updating = action().putProvider(saved, previous: saved, refresh: true);
      await pumpEventQueue();
    });

    Future<void> download() async {
      compileGate!.complete();
      await updating;
      await pumpEventQueue();
    }

    test('stays deleted, its cache too', () async {
      action().delProvider(saved);
      await pumpEventQueue();

      await download();

      expect(await testDatabase.clashProvidersDao.query().get(), isEmpty);
      expect(File(await saved.path).existsSync(), isFalse);
      expect(setup.forced, [true]);
    });

    test('keeps its new name', () async {
      container
          .read(clashProvidersProvider.notifier)
          .put(saved.copyWith(label: 'Renamed'));
      await pumpEventQueue();

      await download();

      expect((await stored(remote.id)).label, 'Renamed');
      expect(await ruleSetOf(profileId), 'Renamed');
    });

    test('drops the download of the url it no longer has', () async {
      final moved = saved.copyWith(url: 'https://example.com/moved.list');
      container.read(clashProvidersProvider.notifier).put(moved);
      await pumpEventQueue();

      await download();

      expect((await stored(remote.id)).url, moved.url);
      expect(File(await saved.path).existsSync(), isFalse);
    });
  });

  test('prepare builds a missing mrs and keeps what the Core found', () async {
    await testDatabase.clashProvidersDao.putAll([rules.toCompanion()]);
    File(await rules.path)
      ..createSync(recursive: true)
      ..writeAsStringSync('10.0.0.0/8');
    compiled = (
      behavior: RuleProviderBehavior.ipcidr,
      format: RuleProviderFormat.text,
    );

    final prepared = await action().prepare(rules);

    expect(compiles.single, (name: rules.fileName, url: ''));
    expect(prepared.behavior, RuleProviderBehavior.ipcidr);
    expect((await stored(rules.id)).behavior, RuleProviderBehavior.ipcidr);
    expect(await read(prepared.compiledPath), 'mrs of 10.0.0.0/8');

    expect(await action().prepare(prepared), prepared);
    expect(compiles, hasLength(1));
  });

  test('prepare downloads a remote set whose cache is gone', () async {
    const remote = ClashProvider(
      id: 42,
      label: 'Remote',
      url: 'https://example.com/r.list',
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );

    final prepared = await action().prepare(remote);

    expect(compiles.single, (name: remote.fileName, url: remote.url));
    expect(prepared, remote);
    expect(await read(remote.corePath), 'mrs of downloaded');
  });

  test('prepare leaves a set the Core cannot build to the Core', () async {
    compileError = const CoreMethodException(code: 'core_error', message: '');

    expect(await action().prepare(rules), rules);
  });

  test('a remote sync reloads in place unless the set changed shape', () async {
    const remote = ClashProvider(
      id: 43,
      label: 'Remote',
      url: 'https://example.com/r.list',
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );
    await testDatabase.clashProvidersDao.putAll([remote.toCompanion()]);
    await ruleSetIn(profileId, 'Remote', id: 30);

    expect(await action().syncRemote(remote), isTrue);
    await pumpEventQueue();
    expect(setup.applies, 0);

    compiled = (
      behavior: RuleProviderBehavior.classical,
      format: RuleProviderFormat.text,
    );
    expect(await action().syncRemote(remote), isFalse);
    await pumpEventQueue();

    expect(setup.forced, [true]);
    expect((await stored(remote.id)).behavior, RuleProviderBehavior.classical);
  });

  test('only an app-level remote set is found by the file it loads', () async {
    const remote = ClashProvider(
      id: 44,
      label: 'Remote',
      url: 'https://example.com/r.list',
      behavior: RuleProviderBehavior.domain,
      format: RuleProviderFormat.text,
    );
    await testDatabase.clashProvidersDao.putAll([
      remote.toCompanion(),
      rules.toCompanion(),
    ]);

    Future<ExternalProvider> loaded(
      Future<String> path, {
      String type = 'Rule',
      String vehicleType = 'File',
    }) async => ExternalProvider(
      name: 'Remote',
      type: type,
      path: await path,
      count: 1,
      vehicleType: vehicleType,
      updateAt: DateTime(2026),
    );

    expect(
      await action().remoteProviderOf(await loaded(remote.corePath)),
      remote,
    );
    expect(await action().remoteProviderOf(await loaded(remote.path)), isNull);
    expect(
      await action().remoteProviderOf(await loaded(rules.corePath)),
      isNull,
    );
    expect(
      await action().remoteProviderOf(
        await loaded(remote.corePath, vehicleType: 'HTTP'),
      ),
      isNull,
    );
  });

  group('a profile as a provider', () {
    const home = Profile(
      id: 3,
      label: 'Home',
      autoUpdateDuration: Duration.zero,
    );

    setUp(() async {
      container.read(profilesProvider.notifier).put(home);
      await useIn(profileId, 'Home', id: 20);
      await useIn(otherCustomId, 'Home', id: 21);
    });

    ProfilesAction profiles() =>
        container.read(profilesActionProvider.notifier);

    test('is used by the custom profiles its label reaches', () async {
      expect(
        (await profiles().providerUsers(home)).map((profile) => profile.id),
        [profileId, otherCustomId],
      );
    });

    test('a custom profile is never one, even under a label in use', () async {
      final custom = container
          .read(profilesProvider)
          .singleWhere((profile) => profile.id == profileId);
      await useIn(otherCustomId, custom.realLabel, id: 22);

      expect(await profiles().providerUsers(custom), isEmpty);
    });

    test('forces a reapply of the profile whose groups use it', () async {
      await action().applyIfReferenced(ProviderKind.proxy, {
        'Home',
      }, force: true);
      await action().applyIfReferenced(ProviderKind.proxy, {
        'Elsewhere',
      }, force: true);

      expect(setup.forced, [true]);
    });

    test(
      'a group taking in every provider or proxy reapplies only on the named',
      () async {
        await testDatabase.proxyGroups.put(
          const ProxyGroup(
            id: 23,
            name: 'All',
            type: GroupType.Selector,
            includeAllProxies: true,
            includeAllProviders: true,
            order: 'b',
          ).toCompanion(profileId),
        );

        await action().applyIfReferenced(ProviderKind.proxy, {
          'Elsewhere',
        }, force: true);
        await action().applyIfProxiesNamed({'Unnamed'});
        await action().applyIfReferenced(ProviderKind.proxy, {
          'Home',
        }, force: true);

        expect(setup.forced, [true]);
      },
    );
  });
}
