import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('profile_save_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Profile.saveFile', () {
    test('rejects an invalid config without touching the saved file', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('bad: ['));

      await expectLater(
        profile.saveFile(bytes, validate: (_, _) async => 'invalid config'),
        throwsA(
          isA<MessageException>().having(
            (e) => e.message,
            'message',
            'invalid config',
          ),
        ),
      );

      final savedFile = await profile.file;
      expect(await savedFile.length(), 0);
    });

    test('copies validated bytes and stamps the update time', () async {
      final profile = Profile.normal(label: 'p');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));

      final saved = await profile.saveFile(
        bytes,
        validate: (_, _) async => null,
      );

      expect(saved.lastUpdateDate, isNotNull);
      final savedFile = await profile.file;
      expect(await savedFile.readAsString(), 'proxies: []');
    });

    test('validates with the profile age key', () async {
      final profile = Profile.normal(
        label: 'p',
      ).copyWith(ageSecretKey: 'AGE-SECRET-KEY-1A');
      final bytes = Uint8List.fromList(utf8.encode('proxies: []'));
      String? ageSecretKey;

      await profile.saveFile(
        bytes,
        validate: (_, key) async {
          ageSecretKey = key;
          return null;
        },
      );

      expect(ageSecretKey, 'AGE-SECRET-KEY-1A');
    });

    test('preserves the last good file and removes rejected staging', () async {
      final profile = Profile.normal(label: 'last good');
      final savedFile = await profile.file;
      await savedFile.writeAsString('mode: rule');
      String? stagedPath;

      await expectLater(
        profile.saveFile(
          utf8.encode('bad: ['),
          validate: (path, _) async {
            stagedPath = path;
            expect(await savedFile.readAsString(), 'mode: rule');
            return 'invalid config';
          },
        ),
        throwsA(isA<MessageException>()),
      );

      expect(await savedFile.readAsString(), 'mode: rule');
      expect(await File(stagedPath!).exists(), isFalse);
    });

    test('removes staging when validation throws', () async {
      final profile = Profile.normal();
      String? stagedPath;
      await expectLater(
        profile.saveFile(
          utf8.encode('proxies: []'),
          validate: (path, _) async {
            stagedPath = path;
            throw const AgeSecretKeyRequiredException();
          },
        ),
        throwsA(isA<AgeSecretKeyRequiredException>()),
      );

      expect(await File(stagedPath!).exists(), isFalse);
      expect(
        await File(await appPath.getProfilePath('${profile.id}')).exists(),
        isFalse,
      );
    });

    test('commits the bytes transformed by validation', () async {
      final profile = Profile.normal();
      await profile.saveFile(
        utf8.encode('encrypted input'),
        validate: (path, _) async {
          await File(path).writeAsString('proxies: []');
          return null;
        },
      );

      expect(await (await profile.file).readAsString(), 'proxies: []');
    });

    test('a superseded validation cannot overwrite a newer file', () async {
      final profile = Profile.normal();
      final validating = Completer<void>();
      final release = Completer<void>();
      var current = true;
      String? stagedPath;
      final older = profile.saveFile(
        utf8.encode('mode: global'),
        canCommit: () => current,
        validate: (path, _) async {
          stagedPath = path;
          validating.complete();
          await release.future;
          return null;
        },
      );
      final rejected = expectLater(
        older,
        throwsA(isA<ProfileUpdateSuperseded>()),
      );
      await validating.future;
      current = false;
      await profile.saveFile(
        utf8.encode('mode: rule'),
        validate: (_, _) async => null,
      );
      release.complete();
      await rejected;

      expect(await (await profile.file).readAsString(), 'mode: rule');
      expect(await File(stagedPath!).exists(), isFalse);
    });

    test('deletion does not revive a rejected download', () async {
      final profile = Profile.normal();
      final path = await appPath.getProfilePath('${profile.id}');
      await (await profile.file).writeAsString('mode: rule');
      final validating = Completer<void>();
      final release = Completer<void>();
      var current = true;
      final pending = profile.saveFile(
        utf8.encode('mode: global'),
        canCommit: () => current,
        validate: (_, _) async {
          validating.complete();
          await release.future;
          return null;
        },
      );
      final rejected = expectLater(
        pending,
        throwsA(isA<ProfileUpdateSuperseded>()),
      );
      await validating.future;
      current = false;
      await deleteProfileFile(profile.id);
      release.complete();
      await rejected;

      expect(await File(path).exists(), isFalse);
      expect(
        Directory(
          await appPath.profilesPath,
        ).listSync().where((entry) => entry.path.startsWith('$path.')),
        isEmpty,
      );
    });
  });
}
