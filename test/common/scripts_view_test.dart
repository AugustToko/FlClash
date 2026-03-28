import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('scripts deletion awaits cleanup before returning', () async {
    final scriptsView = await File('lib/views/config/scripts.dart')
        .readAsString();

    expect(scriptsView.contains('await _clearEffect(id);'), isTrue);
  });
}
