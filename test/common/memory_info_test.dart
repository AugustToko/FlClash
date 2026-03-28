import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'memory info gc action awaits gc and refreshes memory immediately',
    () async {
      final source = await File(
        'lib/views/dashboard/widgets/memory_info.dart',
      ).readAsString();

      expect(source.contains('onPressed: () async {'), isTrue);
      expect(source.contains('await coreController.requestGc();'), isTrue);
      expect(source.contains('await _updateMemoryNow();'), isTrue);
    },
  );
}
