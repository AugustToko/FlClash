import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('hotkey update writes provider state once per action', () async {
    final hotkeyView = await File('lib/views/hotkey.dart').readAsString();
    final assignmentPattern =
        'ref.read(hotKeyActionsProvider.notifier).value =';

    expect(
      assignmentPattern.allMatches(hotkeyView).length,
      1,
    );
  });

  test('hotkey confirm flow awaits validation feedback', () async {
    final hotkeyView = await File('lib/views/hotkey.dart').readAsString();

    expect(hotkeyView.contains('Future<void> _handleConfirm() async {'), isTrue);
    expect(hotkeyView.contains('await globalState.showMessage('), isTrue);
    expect(hotkeyView.contains('await _handleConfirm();'), isTrue);
  });
}
