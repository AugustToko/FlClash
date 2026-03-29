import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'tile manager awaits app status transitions before continuing',
    () async {
      final tileManager = await File(
        'lib/manager/tile_manager.dart',
      ).readAsString();
      final startButton = await File(
        'lib/views/dashboard/widgets/start_button.dart',
      ).readAsString();

      expect(
        tileManager.contains('await appController.updateStatus(true);'),
        isTrue,
      );
      expect(
        tileManager.contains('await appController.updateStatus(false);'),
        isTrue,
      );
      expect(
        startButton.contains(
          'debouncer.call(FunctionTag.updateStatus, () async {',
        ),
        isTrue,
      );
      expect(
        startButton.contains(
          'await appController.updateStatus(\n        isStart,\n        isInit: !ref.read(initProvider),\n      );',
        ),
        isTrue,
      );
    },
  );

  test('dashboard restart action awaits core restart completion', () async {
    final dashboardView = await File(
      'lib/views/dashboard/dashboard.dart',
    ).readAsString();

    expect(
      dashboardView.contains('await appController.restartCore();'),
      isTrue,
    );
  });

  test('add profile flows await import actions before continuing', () async {
    final addProfileView = await File(
      'lib/views/profiles/add.dart',
    ).readAsString();
    final appController = await File('lib/controller.dart').readAsString();

    expect(
      addProfileView.contains('await appController.addProfileFormFile();'),
      isTrue,
    );
    expect(
      addProfileView.contains('await appController.addProfileFormURL(url);'),
      isTrue,
    );
    expect(
      addProfileView.contains('await appController.addProfileFormQrCode();'),
      isTrue,
    );
    expect(
      addProfileView.contains('await _handleAddProfileFormURL(url);'),
      isTrue,
    );
    expect(appController.contains('await addProfileFormURL(url);'), isTrue);
  });

  test('about update check awaits result-aware handling before returning', () async {
    final aboutView = await File('lib/views/about.dart').readAsString();

    expect(
      aboutView.contains('await request.checkForUpdateResult();'),
      isTrue,
    );
    expect(
      aboutView.contains(
        'await appController.checkUpdateResultHandle(\n      data: result.data,\n      isUser: true,\n    );',
      ),
      isTrue,
    );
  });

  test('tools disclaimer action awaits exit handling', () async {
    final toolsView = await File('lib/views/tools.dart').readAsString();

    expect(toolsView.contains('await appController.handleExit();'), isTrue);
  });

  test('developer prune cache action awaits store cleanup', () async {
    final developerView = await File('lib/views/developer.dart').readAsString();

    expect(
      developerView.contains('await appController.shakingStore();'),
      isTrue,
    );
  });

  test('hotkey and window actions await async app controller calls', () async {
    final hotkeyManager = await File(
      'lib/manager/hotkey_manager.dart',
    ).readAsString();
    final windowManager = await File(
      'lib/manager/window_manager.dart',
    ).readAsString();
    final appController = await File('lib/controller.dart').readAsString();

    expect(
      hotkeyManager.contains('await appController.updateVisible();'),
      isTrue,
    );
    expect(appController.contains('await window?.show();'), isTrue);
    expect(appController.contains('await window?.hide();'), isTrue);
    expect(
      hotkeyManager.contains('await appController.updateStart();'),
      isTrue,
    );
    expect(
      hotkeyManager.contains(
        'onInvoke: (_) async => await appController.handleBackOrExit(),',
      ),
      isTrue,
    );
    expect(
      windowManager.contains('onPressed: () async {') &&
          windowManager.contains('await appController.handleBackOrExit();'),
      isTrue,
    );
    expect(
      windowManager.contains(
        '    final size = await windowManager.getSize();\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    ref\n'
        '        .read(windowSettingProvider.notifier)\n'
        '        .update(\n'
        '          (state) => state.copyWith(width: size.width, height: size.height),\n'
        '        );',
      ),
      isTrue,
    );
  });

  test('tray actions await async app controller calls', () async {
    final traySource = await File('lib/common/tray.dart').readAsString();
    final appController = await File('lib/controller.dart').readAsString();

    expect(traySource.contains('await appController.updateStart();'), isTrue);
    expect(
      traySource.contains('await appController.changeProxy('),
      isTrue,
    );
    expect(
      appController.contains('Future<void> updateStart() async {'),
      isTrue,
    );
    expect(
      appController.contains(
        'await updateStatus(!_ref.read(isStartProvider));',
      ),
      isTrue,
    );
  });

  test('controller cleanup paths await shutdown side effects', () async {
    final appController = await File('lib/controller.dart').readAsString();

    expect(appController.contains('await clearEffect(id);'), isTrue);
    expect(appController.contains('await updateStatus(false);'), isTrue);
    expect(appController.contains('await handleExit(false);'), isTrue);
  });

  test('controller awaits update and deep-link follow-up flows', () async {
    final appController = await File('lib/controller.dart').readAsString();

    expect(
      appController.contains('await checkUpdateResultHandle(data: res);'),
      isTrue,
    );
    expect(appController.contains('await addProfileFormURL(url);'), isTrue);
  });

  test('full setup awaits profile application completion', () async {
    final appController = await File('lib/controller.dart').readAsString();
    final coreManager = await File('lib/manager/core_manager.dart')
        .readAsString();

    expect(appController.contains('Future<void> fullSetup() async {'), isTrue);
    expect(appController.contains('await applyProfile(force: true);'), isTrue);
    expect(coreManager.contains('await appController.fullSetup();'), isTrue);
  });

  test('update checks await user-facing follow-up work', () async {
    final appController = await File('lib/controller.dart').readAsString();

    expect(
      appController.contains('await launchUrl('),
      isTrue,
    );
    expect(
      appController.contains(
        'else if (isUser) {\n      await globalState.showMessage(',
      ),
      isTrue,
    );
  });

  test('safeRun awaits non-silent error dialogs', () async {
    final appController = await File('lib/controller.dart').readAsString();

    expect(
      appController.contains(
        '      } else {\n        await globalState.showMessage(',
      ),
      isTrue,
    );
  });

  test('controller startup defers background checks until init completes', () async {
    final appController = await File('lib/controller.dart').readAsString();
    final initCompleteIndex = appController.indexOf(
      '_ref.read(initProvider.notifier).value = true;',
    );
    final autoUpdateIndex = appController.indexOf('await autoUpdateProfiles();');
    final autoCheckIndex = appController.indexOf('await autoCheckUpdate();');

    expect(initCompleteIndex, greaterThan(-1));
    expect(autoUpdateIndex, greaterThan(initCompleteIndex));
    expect(autoCheckIndex, greaterThan(initCompleteIndex));
  });

  test('controller startup awaits initial window visibility change', () async {
    final appController = await File('lib/controller.dart').readAsString();
    final windowShowIndex = appController.indexOf('await window?.show();');
    final windowHideIndex = appController.indexOf('await window?.hide();');
    final failedPreferenceIndex = appController.indexOf(
      'await _handleFailedPreference();',
    );

    expect(windowShowIndex, greaterThan(-1));
    expect(windowHideIndex, greaterThan(-1));
    expect(windowShowIndex, lessThan(failedPreferenceIndex));
    expect(windowHideIndex, lessThan(failedPreferenceIndex));
  });

  test('auto apply profile reuses debounced apply path after page disposal', () async {
    final appController = await File('lib/controller.dart').readAsString();
    final autoApplyStart = appController.indexOf('void autoApplyProfile() {');
    final applyProfileStart = appController.indexOf(
      'Future<void> applyProfile({',
    );
    final autoApplyBody = appController.substring(
      autoApplyStart,
      applyProfileStart,
    );

    expect(autoApplyStart, greaterThan(-1));
    expect(applyProfileStart, greaterThan(autoApplyStart));
    expect(
      autoApplyBody.contains('applyProfileDebounce(silence: true);'),
      isTrue,
    );
    expect(
      autoApplyBody.contains('applyProfile();'),
      isFalse,
    );
    expect(
      autoApplyBody.contains('applyProfileDebounce();'),
      isFalse,
    );
  });
}
