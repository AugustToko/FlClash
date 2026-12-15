import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/profiles/edit.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';
import '../helpers/host_scaffold.dart';

/// The edit page disposes the profile by scheduling an auto-apply; keep that a
/// no-op so the setup machinery never runs in a widget test.
class _NoopSetupAction extends SetupAction {
  @override
  void autoApplyProfile() {}
}

class _RecordingProfilesAction extends ProfilesAction {
  final updates = <Profile>[];

  @override
  Future<void> updateProfile(
    Profile profile, {
    bool showLoading = false,
    bool applyChanges = true,
  }) async {
    updates.add(profile);
  }
}

Profile _urlProfile() =>
    Profile.normal(label: 'test', url: 'https://example.com/sub');

/// Pumps [EditProfileView] inside a page route (as `showExtend` does), with an
/// outside focus node so escape behavior can be asserted.
Future<FocusNode> pumpEditProfile(
  WidgetTester tester, {
  Profile? profile,
  List<Override> overrides = const [],
}) async {
  tester.view.physicalSize = const Size(900, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final container = ProviderContainer(
    overrides: [
      setupActionProvider.overrideWith(() => _NoopSetupAction()),
      ...overrides,
    ],
  );
  addTearDown(container.dispose);
  // Unmount the widget tree before the container is disposed so State.dispose
  // (which reads a provider) runs against a live container. Teardowns run LIFO,
  // so this must be registered after `container.dispose`.
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
  });
  globalState.container = container;
  container.read(viewSizeProvider.notifier).value = const Size(900, 800);

  final outsideFocus = FocusNode();
  addTearDown(outsideFocus.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: HostApp(
        navigatorKey: globalState.navigatorKey,
        builder: (context, child) {
          return wrapAppScopes(context, child!);
        },
        home: HostScaffold(
          body: Column(
            children: [
              Focus(focusNode: outsideFocus, child: const SizedBox()),
              Expanded(
                child: Navigator(
                  pages: [
                    const RootPage(child: SizedBox.shrink()),
                    RootPage(
                      child: Builder(
                        builder: (context) => HostScaffold(
                          body: EditProfileView(
                            profile: profile ?? _urlProfile(),
                          ),
                        ),
                      ),
                    ),
                  ],
                  onDidRemovePage: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();

  outsideFocus.requestFocus();
  await tester.pump();
  return outsideFocus;
}

bool _isInAppBar() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<AppBar>() != null;
}

bool _isTextFieldFocused() {
  final context = FocusManager.instance.primaryFocus?.context;
  return context?.findAncestorWidgetOfExactType<EditableText>() != null;
}

Future<Finder> _waitForProfileFileRow(WidgetTester tester) async {
  final row = find.widgetWithText(
    DecorationListItem,
    currentAppLocalizations.profile,
  );
  for (var i = 0; i < 20 && row.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 400));
  }
  expect(row, findsOneWidget);
  return row;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('edit_profile_focus_test');
    await useAppPaths(tempDir);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets('tabbing into the edit page reaches the form past its bar', (
    tester,
  ) async {
    final outsideFocus = await pumpEditProfile(tester);
    expect(FocusManager.instance.primaryFocus, outsideFocus);

    for (var i = 0; i < 4 && !_isTextFieldFocused(); i++) {
      if (i > 0) {
        expect(_isInAppBar(), isTrue);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    expect(_isTextFieldFocused(), isTrue);
    expect(find.byTooltip('Save'), findsOneWidget);
  });

  testWidgets(
    'managed subscriptions hide the URL and lock the generated file',
    (tester) async {
      final profile = _urlProfile().copyWith(
        surgeSource: true,
        autoUpdateDuration: const Duration(seconds: 125),
      );
      await pumpEditProfile(tester, profile: profile);
      final strings = currentAppLocalizations;
      expect(find.text(strings.surgeSubscription), findsOneWidget);
      expect(find.text(strings.surgeSubscriptionTip), findsOneWidget);
      expect(find.text(strings.ageSecretKey), findsNothing);
      expect(find.text(strings.profile), findsNothing);
      expect(find.text(strings.seconds), findsOneWidget);
      final fields = tester.widgetList<EditableText>(find.byType(EditableText));
      expect(
        fields
            .singleWhere((field) => field.controller.text == profile.url)
            .obscureText,
        isTrue,
      );
      expect(fields.any((field) => field.controller.text == '125'), isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'the profile file row shows its size and update time without chips',
    (tester) async {
      final profile = _urlProfile();
      const content = 'mode: direct';
      await tester.runAsync(() async {
        await (await profile.file).writeAsString(content);
      });
      await pumpEditProfile(tester, profile: profile);
      final row = await _waitForProfileFileRow(tester);
      expect(
        find.descendant(of: row, matching: find.byType(LastUpdateTimeText)),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: row,
          matching: find.text(content.length.traffic.show),
        ),
        findsOneWidget,
      );
      expect(find.byType(MetaChip), findsNothing);
    },
  );

  testWidgets('opening a missing subscription leaves its file absent', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(tester, profile: profile);
    final row = await _waitForProfileFileRow(tester);
    expect(
      find.descendant(
        of: row,
        matching: find.text(currentAppLocalizations.unknown),
      ),
      findsOneWidget,
    );
    final exists = await tester.runAsync(() async {
      final path = await appPath.getProfilePath(profile.id.toString());
      return File(path).exists();
    });
    expect(exists, isFalse);
  });

  testWidgets('saving with auto update off ignores an emptied interval', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
      ],
    );
    final interval = find.byWidgetPredicate(
      (widget) =>
          widget is TextField &&
          widget.controller?.text == '${profile.autoUpdateDuration.inMinutes}',
    );

    await tester.enterText(interval, '');
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    final saved = globalState.container.read(profilesProvider).single;
    expect(saved.autoUpdate, isFalse);
    expect(saved.autoUpdateDuration, profile.autoUpdateDuration);
  });

  testWidgets(
    'a saved URL is visible before the refresh and later edits survive',
    (tester) async {
      final profile = _urlProfile();
      final actions = _RecordingProfilesAction();
      await pumpEditProfile(
        tester,
        profile: profile,
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          profilesActionProvider.overrideWith(() => actions),
        ],
      );
      final field = find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.controller?.text == profile.url,
      );
      const newUrl = 'https://example.com/updated';
      await tester.enterText(field, newUrl);
      await tester.tap(find.byTooltip('Save'));
      await tester.pump();

      final container = globalState.container;
      final saved = container.read(profilesProvider).single;
      expect(saved.url, newUrl);
      expect(actions.updates, isEmpty);
      final edited = saved.copyWith(label: 'Edited again');
      container.read(profilesProvider.notifier).put(edited);
      await tester.pump(commonDuration);
      expect(actions.updates, [edited]);
      expect(container.read(profilesProvider).single, edited);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('saving an editor left open cannot restore a deleted profile', (
    tester,
  ) async {
    final profile = _urlProfile();
    await pumpEditProfile(
      tester,
      profile: profile,
      overrides: [profilesProvider.overrideWith(TestProfiles.new)],
    );

    await tester.tap(find.byTooltip('Save'));
    await tester.pump();

    expect(globalState.container.read(profilesProvider), isEmpty);
    expect(tester.takeException(), isNull);
  });
}
