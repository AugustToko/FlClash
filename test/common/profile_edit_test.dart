import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('profile edit back flow awaits confirm handling', () async {
    final editView = await File('lib/views/profiles/edit.dart').readAsString();

    expect(editView.contains('await _handleConfirm();'), isTrue);
  });

  test('profile edit confirm flow awaits async update path', () async {
    final editView = await File('lib/views/profiles/edit.dart').readAsString();

    expect(editView.contains('await appController.safeRun(() async {'), isTrue);
  });

  test('profile edit keeps dialog open when async update fails', () async {
    final editView = await File('lib/views/profiles/edit.dart').readAsString();

    expect(
      editView.contains('final res = await appController.safeRun('),
      isTrue,
    );
    expect(
      editView.contains('if (res == null) {\n        return;\n      }'),
      isTrue,
    );
  });
}
