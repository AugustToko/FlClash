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
}
