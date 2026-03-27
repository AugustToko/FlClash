import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'tile manager awaits app status transitions before continuing',
    () async {
      final tileManager = await File(
        'lib/manager/tile_manager.dart',
      ).readAsString();

      expect(
        tileManager.contains('await appController.updateStatus(true);'),
        isTrue,
      );
      expect(
        tileManager.contains('await appController.updateStatus(false);'),
        isTrue,
      );
    },
  );
}
