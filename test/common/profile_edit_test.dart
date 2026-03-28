import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('profile edit back flow awaits confirm handling', () async {
    final editView = await File('lib/views/profiles/edit.dart').readAsString();

    expect(editView.contains('await _handleConfirm();'), isTrue);
  });
}
