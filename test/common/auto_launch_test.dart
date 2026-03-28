import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('auto launch updates await implementation and callers', () async {
    final autoLaunchSource = await File('lib/common/launch.dart')
        .readAsString();
    final appController = await File('lib/controller.dart').readAsString();
    final windowManager = await File(
      'lib/manager/window_manager.dart',
    ).readAsString();

    expect(autoLaunchSource.contains('await enable();'), isTrue);
    expect(autoLaunchSource.contains('await disable();'), isTrue);
    expect(
      appController.contains(
        'await autoLaunch?.updateStatus(_ref.read(appSettingProvider).autoLaunch);',
      ),
      isTrue,
    );
    expect(windowManager.contains('await autoLaunch?.updateStatus(next);'), isTrue);
  });
}
