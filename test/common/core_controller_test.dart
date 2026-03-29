import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('connection control methods are awaitable futures', () {
    final Future<void> Function(String) closeConnection =
        coreController.closeConnection;
    final Future<void> Function() closeConnections =
        coreController.closeConnections;
    final Future<void> Function() resetConnections =
        coreController.resetConnections;

    expect(closeConnection, isA<Function>());
    expect(closeConnections, isA<Function>());
    expect(resetConnections, isA<Function>());
  });

  test('log control methods are awaitable futures', () {
    final Future<void> Function() startLog = coreController.startLog;
    final Future<void> Function() stopLog = coreController.stopLog;

    expect(startLog, isA<Function>());
    expect(stopLog, isA<Function>());
  });

  test(
    'connection control callers await side effects before continuing',
    () async {
      final connectionsView = await File(
        'lib/views/connection/connections.dart',
      ).readAsString();
      final appController = await File('lib/controller.dart').readAsString();

      expect(
        connectionsView.contains('await coreController.closeConnections();'),
        isTrue,
      );
      expect(
        connectionsView.contains('await coreController.closeConnection(id);'),
        isTrue,
      );
      expect(
        connectionsView.contains('onPressed: () async {'),
        isTrue,
      );
      expect(
        connectionsView.contains('await _handleBlockConnection(trackerInfo.id);'),
        isTrue,
      );
      expect(
        appController.contains('await coreController.closeConnections();'),
        isTrue,
      );
      expect(
        appController.contains('await coreController.resetConnections();'),
        isTrue,
      );
    },
  );

  test('developer crash action awaits core crash completion', () async {
    final developerView = await File('lib/views/developer.dart').readAsString();

    expect(developerView.contains('await coreController.crash();'), isTrue);
  });

  test('core manager awaits log start and stop side effects', () async {
    final coreManager = await File(
      'lib/manager/core_manager.dart',
    ).readAsString();

    expect(coreManager.contains('await coreController.startLog();'), isTrue);
    expect(coreManager.contains('await coreController.stopLog();'), isTrue);
  });

  test('core manager loaded callback stops after dispose before writing state', () async {
    final coreManager = await File(
      'lib/manager/core_manager.dart',
    ).readAsString();

    expect(
      coreManager.contains(
        '    final provider = await coreController.getExternalProvider(providerName);\n'
        '    if (!mounted) {\n'
        '      return;\n'
        '    }\n'
        '    ref.read(providersProvider.notifier).setProvider(provider);',
      ),
      isTrue,
    );
  });
}
