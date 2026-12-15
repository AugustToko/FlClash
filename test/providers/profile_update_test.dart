import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/database.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_profiles.dart';

class _Core extends Mock implements CoreHandlerInterface {}

class _Setup extends SetupAction {
  var applied = 0;

  @override
  void build() {}

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applied++;
  }

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    return true;
  }
}

class _Downloads implements HttpClientAdapter {
  final pending = <String, Completer<ResponseBody>>{};
  final received = <String, Completer<void>>{};

  Future<void> waitFor(String path) =>
      (received[path] ??= Completer<void>()).future;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    final path = options.uri.path;
    final result = Completer<ResponseBody>();
    pending[path] = result;
    (received[path] ??= Completer<void>()).complete();
    return result.future;
  }

  void complete(String path, String body, {String userinfo = ''}) {
    pending[path]!.complete(
      ResponseBody.fromString(
        body,
        200,
        headers: {
          'subscription-userinfo': [userinfo],
        },
      ),
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late _Core core;
  late _Downloads downloads;
  late HttpClientAdapter originalAdapter;
  late ProviderContainer container;
  late Profile profile;
  late _Setup setup;
  var disposed = false;

  setUp(() async {
    disposed = false;
    loadAppLocalizations(const Locale('en'));
    root = await Directory.systemTemp.createTemp('profile-update-');
    await useAppPaths(root);
    profile = Profile.normal(label: 'Original', url: 'https://example.com/old');
    await (await profile.file).writeAsString('mode: rule');
    core = _Core();
    when(() => core.validateConfig(any())).thenAnswer((_) async => null);
    when(() => core.clearEffect(any())).thenAnswer((_) async {});
    setup = _Setup();
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        setupActionProvider.overrideWith(() => setup),
      ],
    );
    downloads = _Downloads();
    originalAdapter = request.downloadDio.httpClientAdapter;
    request.downloadDio.httpClientAdapter = downloads;
  });

  tearDown(() async {
    request.downloadDio.httpClientAdapter = originalAdapter;
    if (!disposed) container.dispose();
    await root.delete(recursive: true);
  });

  ProfilesAction action() => container.read(profilesActionProvider.notifier);

  Future<String> saved() async => (await profile.file).readAsString();

  test('a slower earlier download cannot replace the latest update', () async {
    final older = action().updateProfile(profile, showLoading: true);
    await downloads.waitFor('/old');
    final edited = profile.copyWith(url: 'https://example.com/new');
    final newer = action().updateProfile(edited, showLoading: true);
    await downloads.waitFor('/new');
    downloads.complete('/new', 'mode: direct', userinfo: 'download=22');
    await newer;
    final latest = container.read(profilesProvider).single;
    downloads.complete('/old', 'mode: global', userinfo: 'download=11');
    await older;

    expect(await saved(), 'mode: direct');
    expect(container.read(profilesProvider).single, latest);
    expect(latest.url, edited.url);
    expect(latest.subscriptionInfo?.download, 22);
    expect(setup.applied, 1);
    expect(container.read(updatingKeysProvider), isEmpty);
  });

  test('two refreshes of the same URL keep the most recent intent', () async {
    final older = action().updateProfile(profile);
    await downloads.waitFor('/old');
    final oldResponse = downloads.pending['/old']!;
    downloads.received.remove('/old');
    final newer = action().updateProfile(profile);
    await downloads.waitFor('/old');
    downloads.complete('/old', 'mode: direct');
    await newer;
    oldResponse.complete(ResponseBody.fromString('mode: global', 200));
    await older;

    expect(await saved(), 'mode: direct');
    expect(setup.applied, 1);
  });

  test('source edits during validation discard the staged response', () async {
    final validating = Completer<void>();
    final release = Completer<void>();
    String? stagedPath;
    when(() => core.validateConfig(any())).thenAnswer((invocation) async {
      stagedPath = invocation.positionalArguments.single as String;
      validating.complete();
      await release.future;
      return null;
    });
    final update = action().updateProfile(profile);
    await downloads.waitFor('/old');
    downloads.complete('/old', 'mode: global');
    await validating.future;
    final edited = profile.copyWith(ageSecretKey: 'changed-key');
    container.read(profilesProvider.notifier).put(edited);
    release.complete();
    await update;

    expect(await saved(), 'mode: rule');
    expect(container.read(profilesProvider).single, edited);
    expect(await File(stagedPath!).exists(), isFalse);
    expect(setup.applied, 0);
  });

  test('keeps labels and selections edited while a download runs', () async {
    final update = action().updateProfile(profile);
    await downloads.waitFor('/old');
    final edited = profile.copyWith(
      label: 'My label',
      selectedMap: {'Group': 'Choice'},
      autoUpdate: false,
    );
    container.read(profilesProvider.notifier).put(edited);
    downloads.complete('/old', 'mode: direct', userinfo: 'download=99');
    await update;

    final latest = container.read(profilesProvider).single;
    expect(latest.label, edited.label);
    expect(latest.selectedMap, edited.selectedMap);
    expect(latest.autoUpdate, isFalse);
    expect(latest.subscriptionInfo?.download, 99);
    expect(await saved(), 'mode: direct');
    expect(setup.applied, 1);
  });

  test('deletion during download does not restore the row or file', () async {
    final update = action().updateProfile(profile, showLoading: true);
    await downloads.waitFor('/old');
    await action().deleteProfile(profile.id);
    downloads.complete('/old', 'mode: global');
    await update;

    expect(container.read(profilesProvider), isEmpty);
    expect(
      await File(await appPath.getProfilePath('${profile.id}')).exists(),
      isFalse,
    );
    expect(setup.applied, 0);
    expect(container.read(updatingKeysProvider), isEmpty);
  });

  test('an update called after deletion does not insert a profile', () async {
    await action().deleteProfile(profile.id);
    await action().updateProfile(profile, showLoading: true);

    expect(container.read(profilesProvider), isEmpty);
    expect(downloads.pending, isEmpty);
    expect(container.read(updatingKeysProvider), isEmpty);
  });

  test(
    'a manual file save supersedes a pending subscription download',
    () async {
      final update = action().updateProfile(profile);
      await downloads.waitFor('/old');
      final edited = profile.copyWith(label: 'Local edit', autoUpdate: false);
      final accepted = await action().saveProfileFile(
        edited,
        Uint8List.fromList('mode: direct'.codeUnits),
      );
      downloads.complete('/old', 'mode: global', userinfo: 'download=12');
      await update;

      expect(accepted, isTrue);
      expect(await saved(), 'mode: direct');
      expect(container.read(profilesProvider).single.label, 'Local edit');
      expect(container.read(profilesProvider).single.autoUpdate, isFalse);
      expect(container.read(profilesProvider).single.subscriptionInfo, isNull);
    },
  );

  test(
    'a deleted profile is not restored by a delayed edited refresh',
    () async {
      final edited = profile.copyWith(url: 'https://example.com/new');
      action().putProfile(edited);
      final delayed = action().refreshEditedProfile(edited);
      await action().deleteProfile(profile.id);
      await delayed;

      expect(container.read(profilesProvider), isEmpty);
      expect(downloads.pending, isEmpty);
    },
  );

  test(
    'missing-file setup uses the same guard without scheduling an apply',
    () async {
      await deleteProfileFile(profile.id);
      final ensure = action().ensureProfileFile(profile.id);
      await downloads.waitFor('/old');
      downloads.complete('/old', 'mode: direct');
      await ensure;

      expect(await saved(), 'mode: direct');
      expect(container.read(profilesProvider).single.lastUpdateDate, isNotNull);
      expect(setup.applied, 0);
    },
  );

  test('setup can use an existing file during an ongoing refresh', () async {
    final update = action().updateProfile(profile);
    await downloads.waitFor('/old');
    await action()
        .ensureProfileFile(profile.id)
        .timeout(const Duration(seconds: 1));
    expect(await saved(), 'mode: rule');
    downloads.complete('/old', 'mode: direct');
    await update;
  });

  test('missing-file setup cannot revive a deleted profile', () async {
    await deleteProfileFile(profile.id);
    final ensure = action().ensureProfileFile(profile.id);
    await downloads.waitFor('/old');
    await action().deleteProfile(profile.id);
    downloads.complete('/old', 'mode: global');
    await ensure;

    expect(container.read(profilesProvider), isEmpty);
    expect(
      await File(await appPath.getProfilePath('${profile.id}')).exists(),
      isFalse,
    );
    expect(setup.applied, 0);
  });

  test(
    'missing-file setup waits for a manual save without replacing it',
    () async {
      await deleteProfileFile(profile.id);
      final validating = Completer<void>();
      final release = Completer<void>();
      when(() => core.validateConfig(any())).thenAnswer((_) async {
        validating.complete();
        await release.future;
        return null;
      });
      final save = action().saveProfileFile(
        profile,
        Uint8List.fromList('mode: direct'.codeUnits),
      );
      await validating.future;
      final ensure = action().ensureProfileFile(profile.id);
      container
          .read(profilesProvider.notifier)
          .put(profile.copyWith(label: 'Renamed', autoUpdate: false));
      release.complete();
      expect(await save, isTrue);
      await ensure;

      expect(await saved(), 'mode: direct');
      expect(container.read(profilesProvider).single.label, 'Renamed');
      expect(container.read(profilesProvider).single.autoUpdate, isFalse);
      expect(downloads.pending, isEmpty);
      expect(setup.applied, 0);
    },
  );

  test('deletion releases setup waiting on a superseded download', () async {
    await deleteProfileFile(profile.id);
    final update = action().updateProfile(profile);
    await downloads.waitFor('/old');
    final ensure = action().ensureProfileFile(profile.id);
    await action().deleteProfile(profile.id);
    await ensure;
    downloads.complete('/old', 'mode: global');
    await update;

    expect(container.read(profilesProvider), isEmpty);
    expect(
      await File(await appPath.getProfilePath('${profile.id}')).exists(),
      isFalse,
    );
  });

  test('a failed new update does not make an older response current', () async {
    final older = action().updateProfile(profile);
    await downloads.waitFor('/old');
    final edited = profile.copyWith(url: 'https://example.com/new');
    final newer = action().updateProfile(edited);
    final failed = expectLater(newer, throwsA(isA<DioException>()));
    await downloads.waitFor('/new');
    downloads.pending['/new']!.complete(ResponseBody.fromString('', 503));
    await failed;
    downloads.complete('/old', 'mode: global');
    await older;

    expect(await saved(), 'mode: rule');
    expect(container.read(profilesProvider).single.url, edited.url);
    expect(container.read(profilesProvider).single.lastUpdateDate, isNull);
    expect(setup.applied, 0);
  });

  test(
    'disposal while downloading cannot commit or access a dead ref',
    () async {
      final update = action().updateProfile(profile, showLoading: true);
      await downloads.waitFor('/old');
      container.dispose();
      disposed = true;
      downloads.complete('/old', 'mode: global');
      await update;

      expect(await saved(), 'mode: rule');
      expect(setup.applied, 0);
    },
  );

  test('a validated encrypted response commits its decoded bytes', () async {
    final encrypted = profile.copyWith(ageSecretKey: 'test-key');
    when(
      () => core.decryptConfig(any(), 'test-key'),
    ).thenAnswer((_) async => 'mode: direct');
    final update = action().updateProfile(encrypted);
    await downloads.waitFor('/old');
    downloads.complete('/old', '-----BEGIN AGE ENCRYPTED FILE-----\nfixture');
    await update;

    expect(await saved(), 'mode: direct');
    expect(setup.applied, 1);
  });
}
