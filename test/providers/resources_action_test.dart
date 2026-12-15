import 'dart:io';

import 'package:drift/native.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/file.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/database/database.dart' as db;
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:riverpod/riverpod.dart';

import '../helpers/app_paths.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

class _RecordingResources extends ResourcesAction {
  final refreshed = <String>[];

  @override
  Future<void> updateRuleProvider(ClashProvider provider) async {
    refreshed.add(provider.label);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late db.Database testDatabase;
  late ProviderContainer container;
  late Map<String, int> requests;

  setUpAll(() => loadAppLocalizations(const Locale('en')));

  setUp(() {
    testDatabase = db.Database(NativeDatabase.memory());
    db.database = testDatabase;
    requests = {};
    final core = _MockCoreHandlerInterface();
    when(() => core.updateGeoData(any())).thenAnswer((invocation) async {
      final name = invocation.positionalArguments.single as String;
      final count = requests[name] = (requests[name] ?? 0) + 1;
      if (count > 1) {
        throw const CoreMethodException(
          code: 'core_error',
          message: 'geo update already in progress',
        );
      }
    });
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await testDatabase.close();
  });

  test('automatic updates honor Surge seconds and the global switch', () async {
    final home = await Directory.systemTemp.createTemp('resource-refresh');
    addTearDown(() => home.delete(recursive: true));
    await useAppPaths(home);
    final resources = _RecordingResources();
    final scoped = ProviderContainer(
      overrides: [
        resourcesActionProvider.overrideWith(() => resources),
        coreStatusProvider.overrideWithBuild((_, _) => CoreStatus.connected),
      ],
    );
    addTearDown(scoped.dispose);
    final action = scoped.read(resourcesActionProvider.notifier);
    scoped.listen(patchClashConfigProvider, (_, _) {});
    const settings = PatchClashConfig(
      geoAutoUpdate: false,
      geoUpdateInterval: 1,
    );
    scoped.read(patchClashConfigProvider.notifier).value = settings;
    for (final (label, type, interval, age)
        in <(String, SurgeRuleSetType?, int, int?)>[
          ('disabled', .domainSet, -1, null),
          ('missing', .ruleSet, 86400, null),
          ('short', .ruleSet, 300, 600),
          ('fresh', .domainSet, 300, 100),
          ('daily', .domainSet, 86400, 90000),
          ('daily fresh', .ruleSet, 86400, 7200),
          ('always', .domainSet, 0, 1),
          ('native', null, 86400, 7200),
          ('native fresh', null, 0, 10),
        ]) {
      final provider = ClashProvider.create(
        label: label,
        url: 'https://rules.test/list',
        surgeType: type,
        updateInterval: interval,
      );
      await testDatabase.clashProviders.put(provider.toCompanion());
      if (age != null) {
        final file = await File(await provider.path).safeWriteAsString('rules');
        await file.setLastModified(
          DateTime.now().subtract(Duration(seconds: age)),
        );
      }
    }
    await action.autoUpdate();
    expect(resources.refreshed, isEmpty);
    scoped.read(patchClashConfigProvider.notifier).value = settings.copyWith(
      geoAutoUpdate: true,
    );
    await action.autoUpdate();
    expect(
      resources.refreshed,
      unorderedEquals(['missing', 'short', 'daily', 'always', 'native']),
    );
  });

  test(
    'an update all that overlaps one running skips what that one runs',
    () async {
      final action = container.read(resourcesActionProvider.notifier);

      final failures = await Future.wait([
        action.updateAll(),
        action.updateAll(),
      ]);

      expect(failures.expand((items) => items), isEmpty);
      expect(requests, {
        for (final geoResource in GeoResource.values) geoResource.name: 1,
      });
    },
  );
}
