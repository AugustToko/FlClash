import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tray manager awaits tray refresh side effects', () async {
    final trayManagerSource = await File(
      'lib/manager/tray_manager.dart',
    ).readAsString();
    final appController = await File('lib/controller.dart').readAsString();
    final traySource = await File('lib/common/tray.dart').readAsString();

    expect(
      trayManagerSource.contains(
        'ref.listenManual(trayStateProvider, (prev, next) async {',
      ),
      isTrue,
    );
    expect(
      trayManagerSource.contains('await appController.updateTray();'),
      isTrue,
    );
    expect(
      trayManagerSource.contains('await tray?.updateTrayTitle('),
      isTrue,
    );
    expect(appController.contains('await updateTray();'), isTrue);
    expect(appController.contains('await tray?.update('), isTrue);
    expect(
      traySource.contains(
        '    await updateTrayTitle(\n'
        '      showTrayTitle: trayState.showTrayTitle,\n'
        '      traffic: traffic,\n'
        '    );',
      ),
      isTrue,
    );
  });
}
